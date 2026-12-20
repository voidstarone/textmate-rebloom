#import "DAPSession.h"
#import "DAPAdapter.h"
#import "DAPLaunchConfiguration.h"
#import "DAPProcess.h"
#import "DAPTransport.h"
#import <oak/debug.h>
#import <sys/wait.h>

static NSUInteger const kMaximumStackFrames       = 200;
static NSUInteger const kMaximumErrorOutput       = 2000;
static NSTimeInterval const kAdapterQuitGrace     = 1;    // after disconnecting
static NSTimeInterval const kProgramQuitGrace     = 1;    // after the adapter has quit
static NSTimeInterval const kProgramCheckInterval = 0.05;

typedef void (^ResponseHandler)(NSDictionary* body, NSString* error);

@interface DAPSession () <DAPTransportDelegate>
@property (nonatomic, readwrite) DAPSessionState state;
@end

@implementation DAPSession
{
	DAPAdapter* _adapter;
	NSString* _workingDirectory;
	NSDictionary<NSString*, NSString*>* _environment;
	DAPTransport* _transport;

	NSInteger _nextSequence;
	NSMutableDictionary<NSNumber*, ResponseHandler>* _pending;

	// Starting. The initialized event and the response to launch come in either order.
	BOOL _initializeFinished;
	BOOL _initializedEventReceived;
	BOOL _configurationStarted;
	BOOL _configurationFinished;
	BOOL _launchFinished;
	BOOL _programTerminated; // without us asking for it

	NSMutableDictionary<NSString*, NSArray<NSNumber*>*>* _breakpointLines;
	NSMutableDictionary<NSString*, NSArray<DAPBreakpoint*>*>* _breakpoints;
	NSMutableDictionary<NSString*, NSNumber*>* _breakpointGenerations;

	NSUInteger _stopGeneration; // changes when the program stops or resumes: what was fetched before is void
	NSString* _errorOutput;     // the end of what the adapter wrote to stderr

	timeval _startTime;
	dap::process_t _program; // launched by the adapter
}

static NSMutableSet<DAPSession*>* ActiveSessions ()
{
	static NSMutableSet* const res = [NSMutableSet set];
	return res;
}

+ (NSArray<DAPSession*>*)activeSessions
{
	return ActiveSessions().allObjects;
}

- (instancetype)initWithConfiguration:(DAPLaunchConfiguration*)configuration adapter:(DAPAdapter*)adapter workingDirectory:(NSString*)directory environment:(NSDictionary<NSString*, NSString*>*)environment
{
	if(self = [super init])
	{
		_configuration         = configuration;
		_adapter               = adapter;
		_workingDirectory      = directory;
		_environment           = environment;
		_capabilities          = @{ };
		_responseTimeout       = 15;
		_endingTimeout         = 3;
		_nextSequence          = 1;
		_pending               = [NSMutableDictionary dictionary];
		_breakpointLines       = [NSMutableDictionary dictionary];
		_breakpoints           = [NSMutableDictionary dictionary];
		_breakpointGenerations = [NSMutableDictionary dictionary];
		_errorOutput           = @"";
	}
	return self;
}

- (BOOL)isActive
{
	return _state == DAPSessionStateStarting || _state == DAPSessionStateRunning || _state == DAPSessionStateStopped;
}

- (void)setState:(DAPSessionState)newState
{
	_state = newState;
	[self.delegate sessionDidChangeState:self];
}

- (void)output:(NSString*)text category:(NSString*)category
{
	[self.delegate session:self didOutput:text category:category];
}

// ============
// = Requests =
// ============

- (void)sendRequest:(NSString*)command arguments:(NSDictionary*)arguments completion:(ResponseHandler)callback
{
	[self sendRequest:command arguments:arguments timeout:self.responseTimeout completion:callback];
}

- (void)sendRequest:(NSString*)command arguments:(NSDictionary*)arguments timeout:(NSTimeInterval)timeout completion:(ResponseHandler)callback
{
	ASSERT(NSThread.isMainThread);
	if(!self.isActive && ![command isEqualToString:@"disconnect"])
		return callback(nil, @"The debugging session has ended.");

	NSNumber* const sequence = @(_nextSequence++);
	_pending[sequence] = callback;
	[_transport sendMessage:@{ @"seq": sequence, @"type": @"request", @"command": command, @"arguments": arguments ?: @{ } }];

	if(timeout > 0)
	{
		__weak DAPSession* weakSelf = self;
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, timeout * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
			[weakSelf finishRequest:sequence body:nil error:[NSString stringWithFormat:@"The debug adapter did not respond to “%@”.", command]];
		});
	}
}

- (void)finishRequest:(NSNumber*)sequence body:(NSDictionary*)body error:(NSString*)error
{
	if(ResponseHandler callback = _pending[sequence])
	{
		[_pending removeObjectForKey:sequence];
		callback(body, error);
	}
}

- (void)cancelPendingRequests
{
	for(NSNumber* sequence in [_pending.allKeys sortedArrayUsingSelector:@selector(compare:)])
		[self finishRequest:sequence body:nil error:@"The debugging session has ended."];
}

static NSString* ErrorMessage (NSDictionary* response)
{
	NSDictionary* error = DAPDictionary(DAPDictionary(response, @"body"), @"error");
	if(NSString* format = DAPString(error, @"format"))
	{
		NSDictionary* variables = DAPDictionary(error, @"variables");
		for(NSString* name in variables)
		{
			if(NSString* value = DAPString(variables, name))
				format = [format stringByReplacingOccurrencesOfString:[NSString stringWithFormat:@"{%@}", name] withString:value];
		}
		return format;
	}
	return DAPString(response, @"message") ?: @"The debug adapter reported an error.";
}

// ============
// = Starting =
// ============

- (void)start
{
	ASSERT(NSThread.isMainThread);
	if(_state != DAPSessionStateNotStarted)
		return;

	gettimeofday(&_startTime, nullptr);
	_transport = [[DAPTransport alloc] initWithExecutable:_adapter.executable arguments:_adapter.arguments workingDirectory:_workingDirectory environment:_environment];
	_transport.delegate = self;

	NSString* error;
	if(![_transport launchAndReturnError:&error])
	{
		_transport    = nil;
		_errorMessage = error;
		self.state    = DAPSessionStateEnded;
		return;
	}

	[ActiveSessions() addObject:self];
	self.state = DAPSessionStateStarting;

	[self sendRequest:@"initialize" arguments:@{
		@"clientID":                     @"textmate",
		@"clientName":                   @"TextMate",
		@"adapterID":                    _configuration.type,
		@"locale":                       @"en-US",
		@"pathFormat":                   @"path",
		@"linesStartAt1":                @YES,
		@"columnsStartAt1":              @YES,
		@"supportsVariableType":         @YES,
		@"supportsVariablePaging":       @YES,
		@"supportsRunInTerminalRequest": @NO,
	} completion:^(NSDictionary* body, NSString* error){
		if(error)
			return [self failWithError:error];
		self->_capabilities       = body ?: @{ };
		self->_initializeFinished = YES;
		[self launch];
		[self configureIfReady];
	}];
}

// No timeout: starting a program can take long, for example while macOS asks for a
// password or the adapter waits for the program to attach to. The user can stop.
- (void)launch
{
	if(!self.isActive)
		return;
	[self sendRequest:_configuration.attaches ? @"attach" : @"launch" arguments:_configuration.requestArguments timeout:0 completion:^(NSDictionary* body, NSString* error){
		if(error)
			return [self failWithError:error];
		self->_launchFinished = YES;
		[self didFinishStartingStep];
	}];
}

- (void)configureIfReady
{
	if(!_initializeFinished || !_initializedEventReceived || _configurationStarted || !self.isActive)
		return;
	_configurationStarted = YES;

	dispatch_group_t group = dispatch_group_create();
	for(NSString* path in _breakpointLines.allKeys)
	{
		dispatch_group_enter(group);
		[self sendBreakpointsForPath:path completion:^{ dispatch_group_leave(group); }];
	}

	NSMutableArray* filters = [NSMutableArray array];
	NSArray<NSDictionary*>* available = DAPDictionaries(_capabilities, @"exceptionBreakpointFilters");
	for(NSDictionary* filter in available)
	{
		if(NSString* identifier = DAPFlag(filter, @"default") ? DAPString(filter, @"filter") : nil)
			[filters addObject:identifier];
	}
	if(available.count)
	{
		dispatch_group_enter(group);
		[self sendRequest:@"setExceptionBreakpoints" arguments:@{ @"filters": filters } completion:^(NSDictionary*, NSString*){ dispatch_group_leave(group); }];
	}

	dispatch_group_notify(group, dispatch_get_main_queue(), ^{ [self finishConfiguration]; });
}

- (void)finishConfiguration
{
	if(!self.isActive)
		return;

	if(!DAPFlag(_capabilities, @"supportsConfigurationDoneRequest"))
	{
		_configurationFinished = YES;
		return [self didFinishStartingStep];
	}

	[self sendRequest:@"configurationDone" arguments:nil completion:^(NSDictionary*, NSString* error){
		if(error)
			return [self failWithError:error];
		self->_configurationFinished = YES;
		[self didFinishStartingStep];
	}];
}

- (void)didFinishStartingStep
{
	if(_state == DAPSessionStateStarting && _launchFinished && _configurationFinished)
		self.state = DAPSessionStateRunning;
}

// ===============
// = Breakpoints =
// ===============

- (void)setBreakpointLines:(NSArray<NSNumber*>*)lines forPath:(NSString*)path
{
	if([_breakpointLines[path] ?: @[ ] isEqualToArray:lines])
		return;
	_breakpointLines[path] = [lines copy]; // also when empty, to remove those the adapter has
	if(_configurationStarted && self.isActive)
		[self sendBreakpointsForPath:path completion:^{ }];
}

- (void)sendBreakpointsForPath:(NSString*)path completion:(void(^)())callback
{
	NSArray<NSNumber*>* const lines = _breakpointLines[path];
	NSUInteger const generation = _breakpointGenerations[path].unsignedIntegerValue + 1;
	_breakpointGenerations[path] = @(generation);

	NSMutableArray* requested = [NSMutableArray array];
	for(NSNumber* line in lines)
		[requested addObject:@{ @"line": line }];

	NSDictionary* arguments = @{
		@"source":         @{ @"path": path, @"name": path.lastPathComponent },
		@"breakpoints":    requested,
		@"lines":          lines, // deprecated, but still what some adapters read
		@"sourceModified": @NO,
	};
	[self sendRequest:@"setBreakpoints" arguments:arguments completion:^(NSDictionary* body, NSString* error){
		if(self->_breakpointGenerations[path].unsignedIntegerValue == generation && self.isActive)
		{
			NSArray<NSDictionary*>* responses = DAPDictionaries(body, @"breakpoints"); // in the order requested
			NSMutableArray<DAPBreakpoint*>* breakpoints = [NSMutableArray array];
			for(NSUInteger i = 0; i < lines.count; ++i)
			{
				NSDictionary* response = i < responses.count ? responses[i] : @{ @"verified": @NO, @"message": error ?: @"The debug adapter did not report this breakpoint." };
				[breakpoints addObject:[[DAPBreakpoint alloc] initWithRequestedLine:lines[i].integerValue response:response]];
			}
			self->_breakpoints[path] = breakpoints;
			[self.delegate session:self didUpdateBreakpoints:breakpoints forPath:path];
		}
		callback();
	}];
}

- (void)breakpointDidChange:(NSDictionary*)body
{
	NSDictionary* changed = DAPDictionary(body, @"breakpoint");
	NSNumber* identifier  = DAPNumber(changed, @"id");
	if(!identifier || !self.isActive)
		return;

	BOOL const removed = [DAPString(body, @"reason") isEqualToString:@"removed"];
	for(NSString* path in _breakpoints.allKeys)
	{
		for(DAPBreakpoint* breakpoint in _breakpoints[path])
		{
			if(![breakpoint.identifier isEqual:identifier])
				continue;
			[breakpoint updateWithResponse:removed ? @{ @"verified": @NO, @"message": @"The debug adapter removed this breakpoint." } : changed];
			[self.delegate session:self didUpdateBreakpoints:_breakpoints[path] forPath:path];
			return;
		}
	}
}

// =============
// = Execution =
// =============

- (void)resumeWithCommand:(NSString*)command
{
	if(_state != DAPSessionStateStopped)
		return;

	// The event for the next stop can come before the response.
	NSUInteger const generation = ++_stopGeneration;
	self.state = DAPSessionStateRunning;
	[self sendRequest:command arguments:@{ @"threadId": @(_stoppedThreadIdentifier) } completion:^(NSDictionary*, NSString* error){
		if(!error || self->_stopGeneration != generation || self->_state != DAPSessionStateRunning)
			return;
		[self output:[error stringByAppendingString:@"\n"] category:@"important"];
		++self->_stopGeneration;
		self.state = DAPSessionStateStopped;
	}];
}

- (void)continueExecution { [self resumeWithCommand:@"continue"]; }
- (void)stepOver          { [self resumeWithCommand:@"next"];     }
- (void)stepInto          { [self resumeWithCommand:@"stepIn"];   }
- (void)stepOut           { [self resumeWithCommand:@"stepOut"];  }

- (void)pause
{
	if(_state != DAPSessionStateRunning)
		return;

	[self fetchThreadsWithCompletion:^(NSArray<DAPThread*>* threads, NSString* error){
		if(self->_state != DAPSessionStateRunning)
			return;
		[self sendRequest:@"pause" arguments:@{ @"threadId": @(threads.firstObject.identifier) } completion:^(NSDictionary*, NSString* error){
			if(error && self.isActive)
				[self output:[error stringByAppendingString:@"\n"] category:@"important"];
		}];
	}];
}

- (void)didStop:(NSDictionary*)body
{
	if(!self.isActive)
		return;

	++_stopGeneration;
	if(NSNumber* thread = DAPNumber(body, @"threadId"))
		_stoppedThreadIdentifier = thread.integerValue;

	NSString* text        = DAPString(body, @"text");
	NSString* description = DAPString(body, @"description") ?: DAPString(body, @"reason") ?: @"stopped";
	_stopReason = text.length && ![text isEqualToString:description] ? [NSString stringWithFormat:@"%@: %@", description, text] : description;
	self.state  = DAPSessionStateStopped;
}

- (void)didContinue:(NSDictionary*)body
{
	if(_state != DAPSessionStateStopped)
		return;

	// Another thread may have been resumed while the one shown is still stopped.
	NSNumber* thread = DAPNumber(body, @"threadId");
	id all = body[@"allThreadsContinued"];
	if(all && !DAPFlag(body, @"allThreadsContinued") && thread && thread.integerValue != _stoppedThreadIdentifier)
		return;

	++_stopGeneration;
	self.state = DAPSessionStateRunning;
}

// ==============
// = Inspecting =
// ==============

// Fails when the program resumes before the response: what it refers to is gone.
- (void)inspect:(NSString*)command arguments:(NSDictionary*)arguments completion:(ResponseHandler)callback
{
	NSUInteger const generation = _stopGeneration;
	[self sendRequest:command arguments:arguments completion:^(NSDictionary* body, NSString* error){
		if(!error && self->_stopGeneration != generation)
			return callback(nil, @"The program is running.");
		callback(body, error);
	}];
}

- (void)fetchThreadsWithCompletion:(void(^)(NSArray<DAPThread*>* threads, NSString* error))callback
{
	[self sendRequest:@"threads" arguments:nil completion:^(NSDictionary* body, NSString* error){
		NSMutableArray* threads = [NSMutableArray array];
		for(NSDictionary* response in DAPDictionaries(body, @"threads"))
			[threads addObject:[[DAPThread alloc] initWithResponse:response]];
		callback(threads, error);
	}];
}

- (void)fetchStackOfThread:(NSInteger)threadIdentifier completion:(void(^)(NSArray<DAPStackFrame*>* frames, NSString* error))callback
{
	[self inspect:@"stackTrace" arguments:@{ @"threadId": @(threadIdentifier), @"startFrame": @0, @"levels": @(kMaximumStackFrames) } completion:^(NSDictionary* body, NSString* error){
		NSMutableArray* frames = [NSMutableArray array];
		for(NSDictionary* response in DAPDictionaries(body, @"stackFrames"))
		{
			if(frames.count < kMaximumStackFrames)
				[frames addObject:[[DAPStackFrame alloc] initWithResponse:response]];
		}
		callback(frames, error);
	}];
}

static NSArray<DAPVariable*>* Variables (NSDictionary* body, NSString* key, NSUInteger limit)
{
	NSMutableArray* res = [NSMutableArray array];
	for(NSDictionary* response in DAPDictionaries(body, key))
	{
		if(res.count < limit)
			[res addObject:[[DAPVariable alloc] initWithResponse:response]];
	}
	return res;
}

- (void)fetchScopesOfFrame:(NSInteger)frameIdentifier completion:(void(^)(NSArray<DAPVariable*>* scopes, NSString* error))callback
{
	[self inspect:@"scopes" arguments:@{ @"frameId": @(frameIdentifier) } completion:^(NSDictionary* body, NSString* error){
		callback(Variables(body, @"scopes", NSUIntegerMax), error);
	}];
}

- (void)fetchChildrenOfVariable:(DAPVariable*)variable limit:(NSUInteger)limit completion:(void(^)(NSArray<DAPVariable*>* variables, NSString* error))callback
{
	NSMutableDictionary* arguments = [@{ @"variablesReference": @(variable.reference) } mutableCopy];
	if(variable.indexedCount > limit)
		[arguments addEntriesFromDictionary:@{ @"start": @0, @"count": @(limit) }];
	[self inspect:@"variables" arguments:arguments completion:^(NSDictionary* body, NSString* error){
		callback(Variables(body, @"variables", limit), error);
	}];
}

- (void)evaluate:(NSString*)expression inFrame:(NSNumber*)frameIdentifier completion:(void(^)(DAPVariable* result, NSString* error))callback
{
	NSMutableDictionary* arguments = [@{ @"expression": expression, @"context": @"repl" } mutableCopy];
	arguments[@"frameId"] = frameIdentifier;

	// No timeout: it can call functions of the program.
	[self sendRequest:@"evaluate" arguments:arguments timeout:0 completion:^(NSDictionary* body, NSString* error){
		NSMutableDictionary* response = [(body ?: @{ }) mutableCopy];
		response[@"name"]  = @"";
		response[@"value"] = DAPString(body, @"result") ?: @"";
		callback(error ? nil : [[DAPVariable alloc] initWithResponse:response], error);
	}];
}

// ==========
// = Ending =
// ==========

- (void)failWithError:(NSString*)error
{
	if(!self.isActive)
		return;
	_errorMessage = error;
	[self stop];
}

- (NSDictionary*)disconnectArguments
{
	// Adapters that can’t be told end what they launched, and detach otherwise.
	NSMutableDictionary* res = [@{ @"restart": @NO } mutableCopy];
	if(DAPFlag(_capabilities, @"supportTerminateDebuggee"))
		res[@"terminateDebuggee"] = @(!_configuration.attaches);
	return res;
}

- (void)stop
{
	ASSERT(NSThread.isMainThread);
	if(_state == DAPSessionStateNotStarted)
		self.state = DAPSessionStateEnded;
	if(_state == DAPSessionStateEnding)
		[_transport closeWithGracePeriod:0];
	if(!self.isActive)
		return;

	++_stopGeneration;
	_state = DAPSessionStateEnding;
	[self cancelPendingRequests];
	[self.delegate sessionDidChangeState:self];

	if(!_initializeFinished)
		return [_transport closeWithGracePeriod:kAdapterQuitGrace];

	[self sendRequest:@"disconnect" arguments:[self disconnectArguments] timeout:self.endingTimeout completion:^(NSDictionary*, NSString*){
		[self->_transport closeWithGracePeriod:kAdapterQuitGrace];
	}];
}

// Gives the program time to quit by itself, then ends it. Being killed takes a moment too,
// and a program stuck in the kernel must not keep the session from ending.
- (void)finishAfter:(NSTimeInterval)remaining
{
	if(!_configuration.attaches && remaining > -kProgramQuitGrace && _program.is_running())
	{
		if(remaining <= 0)
			_program.kill();
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kProgramCheckInterval * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
			[self finishAfter:remaining - kProgramCheckInterval];
		});
		return;
	}

	if(_state == DAPSessionStateEnded)
		return;
	_transport = nil;
	_state     = DAPSessionStateEnded;
	[ActiveSessions() removeObject:self];
	[self.delegate sessionDidChangeState:self];
}

+ (void)endAllSessionsWithTimeout:(NSTimeInterval)seconds
{
	ASSERT(NSThread.isMainThread);
	NSArray<DAPSession*>* sessions = self.activeSessions;
	for(DAPSession* session in sessions)
	{
		if(session.isActive)
			[session stop];
		[session->_transport closeWithGracePeriod:seconds]; // after the disconnect request
	}

	// The main queue is blocked from here on, and with it the sessions.
	NSTimeInterval const forced = seconds + 1; // the transport needs time for its signals
	NSDate* deadline = [NSDate dateWithTimeIntervalSinceNow:forced];
	for(DAPSession* session in sessions)
	{
		[session->_transport waitUntilExitWithTimeout:MAX(0, deadline.timeIntervalSinceNow)];
		if(!session->_configuration.attaches)
			session->_program.kill();
	}
}

// ============
// = Messages =
// ============

- (void)transport:(DAPTransport*)transport didReceiveMessage:(NSDictionary*)message
{
	NSString* type = DAPString(message, @"type");
	if([type isEqualToString:@"response"])
	{
		BOOL const success = DAPFlag(message, @"success");
		if(NSNumber* sequence = DAPNumber(message, @"request_seq"))
			[self finishRequest:sequence body:success ? (DAPDictionary(message, @"body") ?: @{ }) : nil error:success ? nil : ErrorMessage(message)];
	}
	else if([type isEqualToString:@"event"])
	{
		[self didReceiveEvent:DAPString(message, @"event") body:DAPDictionary(message, @"body")];
	}
	else if([type isEqualToString:@"request"])
	{
		[self didReceiveRequest:message];
	}
}

// runInTerminal and startDebugging, neither of which we offer. An adapter left without a
// response would wait for it.
- (void)didReceiveRequest:(NSDictionary*)message
{
	NSString* command = DAPString(message, @"command") ?: @"";
	[_transport sendMessage:@{
		@"seq":         @(_nextSequence++),
		@"type":        @"response",
		@"request_seq": DAPNumber(message, @"seq") ?: @0,
		@"command":     command,
		@"success":     @NO,
		@"message":     [NSString stringWithFormat:@"TextMate does not support “%@”.", command],
	}];
}

- (void)didReceiveEvent:(NSString*)event body:(NSDictionary*)body
{
	if([event isEqualToString:@"initialized"])
	{
		_initializedEventReceived = YES;
		[self configureIfReady];
	}
	else if([event isEqualToString:@"stopped"])
	{
		[self didStop:body];
	}
	else if([event isEqualToString:@"continued"])
	{
		[self didContinue:body];
	}
	else if([event isEqualToString:@"breakpoint"])
	{
		[self breakpointDidChange:body];
	}
	else if([event isEqualToString:@"output"])
	{
		NSString* category = DAPString(body, @"category") ?: @"console";
		NSString* text     = DAPString(body, @"output");
		if(text.length && ![category isEqualToString:@"telemetry"])
			[self output:text category:category];
	}
	else if([event isEqualToString:@"process"])
	{
		// Only to end it if the adapter fails to. A process older than the session can’t be it.
		dap::process_t const program = dap::process_t::with_pid(DAPNumber(body, @"systemProcessId").intValue);
		if(!_configuration.attaches && program.pid() != _transport.processIdentifier && program.started_after(_startTime))
			_program = program;
	}
	else if([event isEqualToString:@"capabilities"])
	{
		NSMutableDictionary* capabilities = [_capabilities mutableCopy];
		[capabilities addEntriesFromDictionary:DAPDictionary(body, @"capabilities") ?: @{ }];
		_capabilities = capabilities;
	}
	else if([event isEqualToString:@"exited"])
	{
		if(self.isActive || _programTerminated) // not when we ended it
			_exitCode = DAPNumber(body, @"exitCode");
	}
	else if([event isEqualToString:@"terminated"])
	{
		_programTerminated = YES;
		[self stop];
	}
}

- (void)transport:(DAPTransport*)transport didReceiveErrorOutput:(NSString*)text
{
	_errorOutput = [_errorOutput stringByAppendingString:text];
	if(_errorOutput.length > kMaximumErrorOutput)
		_errorOutput = [_errorOutput substringFromIndex:[_errorOutput rangeOfComposedCharacterSequenceAtIndex:_errorOutput.length - kMaximumErrorOutput].location];
}

- (void)transport:(DAPTransport*)transport didFailWithError:(NSString*)message
{
	if(self.isActive)
		_errorMessage = [NSString stringWithFormat:@"The debug adapter sent something that is not the Debug Adapter Protocol. %@", message];
	[self stop];
	[_transport closeWithGracePeriod:kAdapterQuitGrace]; // no response can be read
}

- (void)transport:(DAPTransport*)transport didExitWithStatus:(int)status
{
	if(self.isActive)
	{
		NSString* reason = WIFSIGNALED(status) ? [NSString stringWithFormat:@"signal %d", WTERMSIG(status)] : [NSString stringWithFormat:@"exit status %d", WEXITSTATUS(status)];
		NSString* output = [_errorOutput stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
		_errorMessage = [NSString stringWithFormat:@"The debug adapter quit unexpectedly (%@).%@%@", reason, output.length ? @"\n" : @"", output];
		++_stopGeneration;
		_state = DAPSessionStateEnding;
		[self cancelPendingRequests];
		[self.delegate sessionDidChangeState:self];
	}
	else
	{
		[self cancelPendingRequests];
	}
	[self finishAfter:kProgramQuitGrace];
}
@end
