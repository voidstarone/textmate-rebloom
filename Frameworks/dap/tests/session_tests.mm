// Runs sessions against tests/fixtures/fake_dap.py ("fake") or the real lldb-dap ("lldb").
// A program of its own because sessions call back on the main queue. All waits have a limit.

#import <dap/DAPAdapter.h>
#import <dap/DAPLaunchConfiguration.h>
#import <dap/DAPProcess.h>
#import <dap/DAPSession.h>

static NSUInteger Failures = 0;

#define EXPECT(condition) do { if(!(condition)) { ++Failures; fprintf(stderr, "%s:%d: Assertion failed: %s\n", __FILE__, __LINE__, #condition); } } while(0)

static BOOL WaitUntil (BOOL(^predicate)(void), NSTimeInterval timeout = 10)
{
	NSDate* deadline = [NSDate dateWithTimeIntervalSinceNow:timeout];
	while(!predicate())
	{
		if(deadline.timeIntervalSinceNow <= 0)
			return NO;
		@autoreleasepool { CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true); }
	}
	return YES;
}

static NSString* TemporaryDirectory ()
{
	char path[] = "/tmp/dap_tests.XXXXXX";
	char resolved[PATH_MAX];
	return [NSString stringWithUTF8String:realpath(mkdtemp(path), resolved)]; // as adapters report it
}

@interface Recorder : NSObject <DAPSessionDelegate>
@property (nonatomic) NSMutableArray<NSNumber*>* states;
@property (nonatomic) NSMutableString* output; // what the program wrote
@property (nonatomic) NSMutableString* messages;
@property (nonatomic) NSMutableDictionary<NSString*, NSArray<DAPBreakpoint*>*>* breakpoints;
@property (nonatomic) NSUInteger stops;
@end

@implementation Recorder
- (instancetype)init
{
	if(self = [super init])
	{
		_states      = [NSMutableArray array];
		_output      = [NSMutableString string];
		_messages    = [NSMutableString string];
		_breakpoints = [NSMutableDictionary dictionary];
	}
	return self;
}

- (void)sessionDidChangeState:(DAPSession*)session
{
	[_states addObject:@(session.state)];
	_stops += session.state == DAPSessionStateStopped;
}

- (void)session:(DAPSession*)session didOutput:(NSString*)text category:(NSString*)category
{
	[[category isEqualToString:@"stdout"] ? _output : _messages appendString:text];
}

- (void)session:(DAPSession*)session didUpdateBreakpoints:(NSArray<DAPBreakpoint*>*)breakpoints forPath:(NSString*)path
{
	_breakpoints[path] = breakpoints;
}
@end

// ================
// = Fake adapter =
// ================

@interface Fixture : NSObject
@property (nonatomic, readonly) DAPSession* session;
@property (nonatomic, readonly) Recorder* recorder;
@end

@implementation Fixture
{
	NSString* _directory;
}

- (instancetype)initWithScenario:(NSString*)scenario request:(NSString*)request
{
	if(self = [super init])
	{
		_directory = TemporaryDirectory();
		_recorder  = [Recorder new];
		DAPAdapter* adapter = [[DAPAdapter alloc] initWithExecutable:@"/usr/bin/python3" arguments:@[ @DAP_TEST_FIXTURE_DIR "/fake_dap.py", scenario, self.logPath ]];
		DAPLaunchConfiguration* configuration = [[DAPLaunchConfiguration alloc] initWithDictionary:@{ @"name": scenario, @"type": @"fake", @"request": request, @"program": @"/x" }];
		_session = [[DAPSession alloc] initWithConfiguration:configuration adapter:adapter workingDirectory:_directory environment:nil];
		_session.delegate = _recorder;
	}
	return self;
}

- (NSString*)logPath { return [_directory stringByAppendingPathComponent:@"log"]; }

- (NSArray<NSDictionary*>*)log
{
	NSMutableArray* res = [NSMutableArray array];
	for(NSString* line in [[NSString stringWithContentsOfFile:self.logPath encoding:NSUTF8StringEncoding error:nil] componentsSeparatedByString:@"\n"])
	{
		if(NSDictionary* message = line.length ? [NSJSONSerialization JSONObjectWithData:[line dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil] : nil)
			[res addObject:message];
	}
	return res;
}

- (NSArray<NSString*>*)commands
{
	NSMutableArray* res = [NSMutableArray array];
	for(NSDictionary* message in self.log)
	{
		if(NSString* command = [message[@"type"] isEqual:@"request"] ? message[@"command"] : nil)
			[res addObject:command];
	}
	return res;
}

- (NSDictionary*)argumentsOf:(NSString*)command
{
	for(NSDictionary* message in self.log.reverseObjectEnumerator)
	{
		if([message[@"command"] isEqual:command])
			return message[@"arguments"];
	}
	return nil;
}

- (pid_t)processNamed:(NSString*)key
{
	for(NSDictionary* message in self.log)
	{
		if(message[key])
			return [message[key] intValue];
	}
	return 0;
}

- (BOOL)reaches:(DAPSessionState)state { return WaitUntil(^{ return BOOL(self.session.state == state); }); }
- (BOOL)stopsTimes:(NSUInteger)count   { return WaitUntil(^{ return BOOL(self.recorder.stops >= count); }); }

- (void)end
{
	[_session stop];
	EXPECT([self reaches:DAPSessionStateEnded]);
	EXPECT(![DAPSession.activeSessions containsObject:_session]);
	EXPECT(!dap::process_t::with_pid([self processNamed:@"program"]).is_running());
	[NSFileManager.defaultManager removeItemAtPath:_directory error:nil];
}
@end

static Fixture* Start (NSString* scenario, NSString* request = @"launch")
{
	Fixture* res = [[Fixture alloc] initWithScenario:scenario request:request];
	[res.session start];
	return res;
}

static void test_order ()
{
	for(NSString* scenario in @[ @"normal", @"late-launch-response", @"early-initialized", @"split", @"chatter-first", @"wrong-types" ])
	{
		Fixture* fixture = [[Fixture alloc] initWithScenario:scenario request:@"launch"];
		[fixture.session setBreakpointLines:@[ @3, @100 ] forPath:@"/tmp/a.c"];
		[fixture.session start];
		EXPECT([fixture stopsTimes:1]);
		NSArray* expected = @[ @"initialize", @"launch", @"setBreakpoints", @"configurationDone" ];
		EXPECT([fixture.commands isEqualToArray:expected]);
		EXPECT([fixture.recorder.states.firstObject isEqual:@(DAPSessionStateStarting)]);

		NSArray<DAPBreakpoint*>* breakpoints = fixture.recorder.breakpoints[@"/tmp/a.c"];
		EXPECT(breakpoints.count == 2);
		EXPECT(breakpoints.firstObject.verified && breakpoints.firstObject.requestedLine == 3 && breakpoints.firstObject.line == 4);
		EXPECT(!breakpoints.lastObject.verified && breakpoints.lastObject.line == 100 && [breakpoints.lastObject.message isEqualToString:@"No code here."]);
		[fixture end];
		EXPECT(fixture.session.errorMessage == nil);
	}
}

static void test_configuration_variants ()
{
	Fixture* fixture = Start(@"no-configuration-done");
	EXPECT([fixture reaches:DAPSessionStateRunning]);
	EXPECT(![fixture.commands containsObject:@"configurationDone"]);
	[fixture end];

	fixture = Start(@"filters");
	EXPECT([fixture stopsTimes:1]);
	EXPECT([[fixture argumentsOf:@"setExceptionBreakpoints"][@"filters"] isEqual:@[ @"uncaught" ]]);
	[fixture end];
}

static void test_inspect ()
{
	Fixture* fixture = Start(@"normal");
	EXPECT([fixture stopsTimes:1]);
	DAPSession* session = fixture.session;
	EXPECT(session.stoppedThreadIdentifier == 1);

	__block NSUInteger finished = 0;
	[session fetchThreadsWithCompletion:^(NSArray<DAPThread*>* threads, NSString* error){
		EXPECT(threads.count == 2 && [threads.lastObject.name isEqualToString:@"worker"]);
		++finished;
	}];
	[session fetchStackOfThread:1 completion:^(NSArray<DAPStackFrame*>* frames, NSString* error){
		EXPECT(frames.count == 2);
		EXPECT([frames.firstObject.path isEqualToString:@"/tmp/a.c"] && frames.firstObject.line == 4);
		EXPECT(frames.lastObject.path == nil);
		++finished;
	}];
	[session fetchScopesOfFrame:10 completion:^(NSArray<DAPVariable*>* scopes, NSString* error){
		EXPECT(scopes.count == 1 && scopes.firstObject.reference == 100);
		[session fetchChildrenOfVariable:scopes.firstObject limit:50 completion:^(NSArray<DAPVariable*>* variables, NSString* error){
			EXPECT(variables.count == 50 && [variables.lastObject.value isEqualToString:@"49"]);
			++finished;
		}];
	}];
	[session evaluate:@"good" inFrame:@10 completion:^(DAPVariable* result, NSString* error){
		EXPECT([result.value isEqualToString:@"42"] && !error);
		++finished;
	}];
	[session evaluate:@"bad" inFrame:nil completion:^(DAPVariable* result, NSString* error){
		EXPECT(!result && [error isEqualToString:@"undeclared"]);
		++finished;
	}];
	EXPECT(WaitUntil(^{ return BOOL(finished == 5); }));

	[session setBreakpointLines:@[ @5 ] forPath:@"/tmp/b.c"]; // while stopped
	EXPECT(WaitUntil(^{ return BOOL(fixture.recorder.breakpoints[@"/tmp/b.c"].firstObject.verified); }));
	[session setBreakpointLines:@[ ] forPath:@"/tmp/b.c"];
	EXPECT(WaitUntil(^{ return BOOL(fixture.recorder.breakpoints[@"/tmp/b.c"].count == 0); }));
	[fixture end];
}

static void test_stepping ()
{
	Fixture* fixture = Start(@"normal");
	EXPECT([fixture stopsTimes:1]);
	[fixture.session stepOver];
	EXPECT(fixture.session.state == DAPSessionStateRunning);
	EXPECT([fixture stopsTimes:2]);
	[fixture.session continueExecution];
	[fixture.session stepOver]; // ignored while running
	[fixture.session pause];
	EXPECT([fixture stopsTimes:3]);
	EXPECT([fixture.session.stopReason isEqualToString:@"pause"]);
	[fixture end];

	// The event overtakes the response: the program is stopped.
	fixture = Start(@"stop-before-response");
	EXPECT([fixture stopsTimes:1]);
	[fixture.session stepOver];
	EXPECT([fixture stopsTimes:2]);
	EXPECT(!WaitUntil(^{ return BOOL(fixture.session.state != DAPSessionStateStopped); }, 0.2));
	EXPECT(fixture.session.stoppedThreadIdentifier == 2);
	[fixture end];

	fixture = Start(@"step-fails");
	EXPECT([fixture stopsTimes:1]);
	[fixture.session stepOver];
	EXPECT([fixture stopsTimes:2]);
	EXPECT([fixture.recorder.messages containsString:@"cannot step"]);
	[fixture end];
}

static void test_stale_response ()
{
	Fixture* fixture = Start(@"stale");
	EXPECT([fixture stopsTimes:1]);
	__block NSString* result;
	[fixture.session fetchStackOfThread:1 completion:^(NSArray<DAPStackFrame*>* frames, NSString* error){ result = error ?: @"frames"; }];
	[fixture.session stepOver];
	EXPECT(WaitUntil(^{ return BOOL(result != nil); }));
	EXPECT([result isEqualToString:@"The program is running."]);
	[fixture end];
}

static void test_reverse_request ()
{
	Fixture* fixture = Start(@"reverse-request");
	EXPECT(WaitUntil(^{ return [fixture.recorder.messages containsString:@"reverse request: False"]; }));
	[fixture end];
}

static void test_program_exits ()
{
	Fixture* fixture = Start(@"exits");
	EXPECT([fixture reaches:DAPSessionStateEnded]);
	EXPECT(fixture.session.exitCode.intValue == 7);
	EXPECT([fixture.recorder.output isEqualToString:@"hello\n"]);
	EXPECT(fixture.session.errorMessage == nil);
	[fixture end];
}

static void test_failures ()
{
	NSDictionary<NSString*, NSString*>* expected = @{
		@"exit-at-once":    @"cannot start",
		@"crash-at-launch": @"adapter bug",
		@"garbage":         @"no Content-Length",
		@"close-output":    @"quit unexpectedly",
		@"launch-fails":    @"No program /x.",
	};
	for(NSString* scenario in expected)
	{
		Fixture* fixture = Start(scenario);
		__block BOOL called = NO;
		[fixture.session fetchThreadsWithCompletion:^(NSArray<DAPThread*>* threads, NSString* error){ called = YES; }];
		EXPECT([fixture reaches:DAPSessionStateEnded]);
		if(![fixture.session.errorMessage containsString:expected[scenario]])
			fprintf(stderr, "%s: %s\n", scenario.UTF8String, fixture.session.errorMessage.UTF8String);
		EXPECT([fixture.session.errorMessage containsString:expected[scenario]]);
		EXPECT(called);
		[fixture end];
	}

	DAPSession* session = [[DAPSession alloc] initWithConfiguration:[[DAPLaunchConfiguration alloc] initWithDictionary:@{ }] adapter:[[DAPAdapter alloc] initWithExecutable:@"/no/such/adapter" arguments:nil] workingDirectory:@"/" environment:nil];
	[session start];
	EXPECT(session.state == DAPSessionStateEnded && [session.errorMessage containsString:@"/no/such/adapter"]);
}

static void test_timeouts ()
{
	Fixture* fixture = [[Fixture alloc] initWithScenario:@"silent" request:@"launch"];
	fixture.session.responseTimeout = 1;
	[fixture.session start];
	EXPECT([fixture reaches:DAPSessionStateEnded]);
	EXPECT([fixture.session.errorMessage containsString:@"did not respond to “initialize”"]);
	[fixture end];

	// Breakpoints that get no response don’t keep the program from starting.
	fixture = [[Fixture alloc] initWithScenario:@"slow-breakpoints" request:@"launch"];
	fixture.session.responseTimeout = 1;
	[fixture.session setBreakpointLines:@[ @1 ] forPath:@"/tmp/a.c"];
	[fixture.session start];
	EXPECT([fixture stopsTimes:1]);
	EXPECT(!fixture.recorder.breakpoints[@"/tmp/a.c"].firstObject.verified);
	[fixture end];
}

static void test_nothing_left_running ()
{
	// Adapters that don’t end the program, don’t respond to disconnect, or ignore signals.
	for(NSString* scenario in @[ @"leak-program", @"stubborn", @"ignore-signals" ])
	{
		for(BOOL quitting : { NO, YES })
		{
			Fixture* fixture = Start(scenario);
			fixture.session.endingTimeout = 0.5;
			EXPECT([fixture stopsTimes:1]);
			dap::process_t const program = dap::process_t::with_pid([fixture processNamed:@"program"]);
			EXPECT(program.is_running());

			if(quitting)
			{
				NSDate* started = [NSDate date];
				[DAPSession endAllSessionsWithTimeout:0.5];
				EXPECT(-started.timeIntervalSinceNow < 3);
				EXPECT(WaitUntil(^{ return BOOL(!program.is_running()); }, 1));
			}
			[fixture end];
			EXPECT(!program.is_running());
			pid_t const adapter = [fixture processNamed:@"pid"];
			EXPECT(!adapter || !dap::process_t::with_pid(adapter).is_running());
		}
	}

	// A program attached to is the user’s.
	Fixture* fixture = Start(@"leak-program", @"attach");
	EXPECT([fixture stopsTimes:1]);
	dap::process_t const program = dap::process_t::with_pid([fixture processNamed:@"program"]);
	[fixture.session stop];
	EXPECT([fixture reaches:DAPSessionStateEnded]);
	EXPECT([[fixture argumentsOf:@"disconnect"][@"terminateDebuggee"] isEqual:@NO]);
	EXPECT(program.is_running());
	program.kill();
	EXPECT(WaitUntil(^{ return BOOL(!program.is_running()); }));
	[fixture end];
}

// An adapter that never stops writing must not keep the main thread from other work.
static void test_flood ()
{
	Fixture* fixture = Start(@"flood");
	EXPECT([fixture reaches:DAPSessionStateRunning]);
	NSDate* started = [NSDate date];
	__block NSTimeInterval longest = 0;
	__block NSDate* last = started;
	NSTimer* timer = [NSTimer scheduledTimerWithTimeInterval:0.01 repeats:YES block:^(NSTimer*){
		longest = MAX(longest, -last.timeIntervalSinceNow);
		last    = [NSDate date];
		fixture.recorder.output.string = @"";
	}];
	WaitUntil(^{ return BOOL(-started.timeIntervalSinceNow > 1); });
	[timer invalidate];
	EXPECT(longest < 0.5);
	fixture.session.endingTimeout = 0.2;
	[fixture end];
}

// ============
// = lldb-dap =
// ============

static NSString* const kSource = [@[
	@"#include <stdio.h>",
	@"#include <unistd.h>",
	@"struct point { int x, y; };",
	@"static int add (int a, int b)",
	@"{",
	@"	int sum = a + b;",
	@"	return sum;",
	@"}",
	@"int main (int argc, char** argv)",
	@"{",
	@"	struct point p = { 3, 4 };",
	@"	int total = add(p.x, p.y);",
	@"	printf(\"total %d %s\\n\", total, argv[1]);",
	@"	fflush(stdout);",
	@"	while(argc > 2)",
	@"		usleep(1000);",
	@"	return 5;",
	@"}",
	@"",
] componentsJoinedByString:@"\n"];

static BOOL Run (NSString* executable, NSArray<NSString*>* arguments)
{
	NSTask* task = [NSTask new];
	task.launchPath = executable;
	task.arguments  = arguments;
	[task launch];
	[task waitUntilExit];
	return task.terminationStatus == 0;
}

static DAPSession* LLDBSession (NSString* adapterPath, NSDictionary* settings, NSString* directory, Recorder* recorder, pid_t pid = 0)
{
	NSMutableDictionary* dictionary = [@{ @"name": @"test", @"type": @"lldb-dap", @"request": @"launch", @"program": @"${workspaceFolder}/prog", @"cwd": @"${workspaceFolder}", @"args": @[ @"hello" ] } mutableCopy];
	[dictionary addEntriesFromDictionary:settings];
	DAPVariableContext* context = [DAPVariableContext new];
	context.workspaceFolder   = directory;
	context.processIdentifier = pid ? @(pid).stringValue : nil;
	DAPLaunchConfiguration* configuration = [[[DAPLaunchConfiguration alloc] initWithDictionary:dictionary] configurationByReplacingVariables:context error:nil];
	DAPSession* session = [[DAPSession alloc] initWithConfiguration:configuration adapter:[[DAPAdapter alloc] initWithExecutable:adapterPath arguments:nil] workingDirectory:directory environment:nil];
	session.delegate = recorder;
	return session;
}

static dap::process_t ProgramIn (NSString* directory)
{
	NSTask* task = [NSTask new];
	NSPipe* pipe = [NSPipe pipe];
	task.launchPath     = @"/usr/bin/pgrep";
	task.arguments      = @[ @"-f", [directory stringByAppendingPathComponent:@"prog"] ];
	task.standardOutput = pipe;
	[task launch];
	NSData* data = [pipe.fileHandleForReading readDataToEndOfFile];
	[task waitUntilExit];
	return dap::process_t::with_pid([[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding].intValue);
}

static NSArray<DAPStackFrame*>* Stack (DAPSession* session)
{
	__block NSArray* res;
	[session fetchStackOfThread:session.stoppedThreadIdentifier completion:^(NSArray<DAPStackFrame*>* frames, NSString* error){ res = frames; }];
	WaitUntil(^{ return BOOL(res != nil); });
	return res;
}

static NSArray<DAPVariable*>* Children (DAPSession* session, DAPVariable* variable)
{
	__block NSArray* res;
	[session fetchChildrenOfVariable:variable limit:100 completion:^(NSArray<DAPVariable*>* variables, NSString* error){ res = variables; }];
	WaitUntil(^{ return BOOL(res != nil); });
	return res;
}

static int lldb_tests ()
{
	NSString* adapter = [DAPAdapter pathForLLDBWithSearchPath:nil];
	if(!adapter)
	{
		fprintf(stderr, "lldb-dap is not installed\n");
		return 77;
	}

	NSString* directory = TemporaryDirectory();
	NSString* source    = [directory stringByAppendingPathComponent:@"prog.c"];
	[kSource writeToFile:source atomically:YES encoding:NSUTF8StringEncoding error:nil];
	EXPECT(Run(@"/usr/bin/clang", @[ @"-g", @"-O0", @"-o", [directory stringByAppendingPathComponent:@"prog"], source ]));

	// Breakpoint, stop, stack, variables, steps, continue, exit
	Recorder* recorder = [Recorder new];
	DAPSession* session = LLDBSession(adapter, @{ }, directory, recorder);
	[session setBreakpointLines:@[ @4, @999 ] forPath:source];
	[session start];
	EXPECT(WaitUntil(^{ return BOOL(recorder.stops == 1 || session.state == DAPSessionStateEnded); }, 60));
	if(session.state == DAPSessionStateEnded)
		fprintf(stderr, "could not debug: %s\n%s\n", session.errorMessage.UTF8String, recorder.messages.UTF8String);
	else
	{
		EXPECT(recorder.breakpoints[source].firstObject.verified && recorder.breakpoints[source].firstObject.line == 6); // moved from 4
		EXPECT(!recorder.breakpoints[source].lastObject.verified);

		NSArray<DAPStackFrame*>* frames = Stack(session);
		EXPECT(frames.count >= 2);
		EXPECT([frames[0].name hasPrefix:@"add"] && frames[0].line == 6 && [frames[0].path isEqualToString:source]);
		EXPECT([frames[1].name hasPrefix:@"main"] && frames[1].line == 12);

		__block NSArray<DAPVariable*>* scopes;
		[session fetchScopesOfFrame:frames[1].identifier completion:^(NSArray<DAPVariable*>* variables, NSString* error){ scopes = variables; }];
		EXPECT(WaitUntil(^{ return BOOL(scopes != nil); }));
		DAPVariable* point;
		for(DAPVariable* variable in Children(session, scopes.firstObject))
			point = [variable.name isEqualToString:@"p"] ? variable : point;
		EXPECT(point.reference != 0);
		NSArray<DAPVariable*>* members = Children(session, point);
		EXPECT(members.count == 2 && [members[1].name isEqualToString:@"y"] && [members[1].value isEqualToString:@"4"]);

		__block NSString* value;
		[session evaluate:@"a + b" inFrame:@(frames[0].identifier) completion:^(DAPVariable* result, NSString* error){ value = result.value ?: error; }];
		EXPECT(WaitUntil(^{ return BOOL(value != nil); }));
		EXPECT([value containsString:@"7"]);

		[session stepOver];
		EXPECT(WaitUntil(^{ return BOOL(recorder.stops == 2); }));
		EXPECT(Stack(session).firstObject.line == 7);
		[session stepOut];
		EXPECT(WaitUntil(^{ return BOOL(recorder.stops == 3); }));
		EXPECT([Stack(session).firstObject.name hasPrefix:@"main"]);
		[session continueExecution];
		EXPECT(WaitUntil(^{ return BOOL(session.state == DAPSessionStateEnded); }));
		EXPECT(session.exitCode.intValue == 5);
		EXPECT(session.errorMessage == nil);
		EXPECT([recorder.output containsString:@"total 7 hello"]);

		// Pause a running program, then end it, and once more while it runs as when quitting
		for(BOOL quitting : { NO, YES })
		{
			recorder = [Recorder new];
			session  = LLDBSession(adapter, @{ @"args": @[ @"a", @"b" ] }, directory, recorder);
			[session start];
			EXPECT(WaitUntil(^{ return [recorder.output containsString:@"total"]; }, 60));
			dap::process_t const program = ProgramIn(directory);
			EXPECT(program.is_running());
			if(quitting)
			{
				[DAPSession endAllSessionsWithTimeout:2];
				EXPECT(WaitUntil(^{ return BOOL(!program.is_running()); }, 1));
			}
			else
			{
				[session pause];
				EXPECT(WaitUntil(^{ return BOOL(recorder.stops == 1); }));
				[session stepInto];
				EXPECT(WaitUntil(^{ return BOOL(recorder.stops == 2); }));
				[session stop];
			}
			EXPECT(WaitUntil(^{ return BOOL(session.state == DAPSessionStateEnded); }));
			EXPECT(!program.is_running());
		}

		// Attach, and leave the program running
		NSTask* task = [NSTask new];
		task.launchPath     = [directory stringByAppendingPathComponent:@"prog"];
		task.arguments      = @[ @"a", @"b" ];
		task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
		[task launch];
		recorder = [Recorder new];
		session  = LLDBSession(adapter, @{ @"request": @"attach", @"pid": @"${command:pickProcess}" }, directory, recorder, task.processIdentifier);
		[session start];
		EXPECT(WaitUntil(^{ return BOOL(session.state == DAPSessionStateStopped || session.state == DAPSessionStateRunning || session.state == DAPSessionStateEnded); }, 60));
		EXPECT(session.state != DAPSessionStateEnded);
		[session stop];
		EXPECT(WaitUntil(^{ return BOOL(session.state == DAPSessionStateEnded); }));
		if(session.errorMessage)
			fprintf(stderr, "attach: %s\n", session.errorMessage.UTF8String);
		EXPECT(task.isRunning);
		kill(task.processIdentifier, SIGKILL);
		[task waitUntilExit];

		// A program that does not exist
		recorder = [Recorder new];
		session  = LLDBSession(adapter, @{ @"program": @"/no/such/program" }, directory, recorder);
		[session start];
		EXPECT(WaitUntil(^{ return BOOL(session.state == DAPSessionStateEnded); }));
		EXPECT([session.errorMessage containsString:@"/no/such/program"]);
	}

	EXPECT(recorder.states.count > 0);
	[NSFileManager.defaultManager removeItemAtPath:directory error:nil];
	return Failures ? 1 : 0;
}

int main (int argc, char const* argv[])
{
	signal(SIGTERM, SIG_IGN); // as the application does

	@autoreleasepool {
		if(argc > 1 && strcmp(argv[1], "lldb") == 0)
			return lldb_tests();

		std::pair<char const*, void(*)()> const tests[] = {
			{ "order", test_order }, { "configuration", test_configuration_variants }, { "inspect", test_inspect }, { "stepping", test_stepping },
			{ "stale response", test_stale_response }, { "reverse request", test_reverse_request }, { "program exits", test_program_exits },
			{ "failures", test_failures }, { "timeouts", test_timeouts }, { "nothing left running", test_nothing_left_running }, { "flood", test_flood },
		};
		for(auto const& test : tests)
		{
			NSUInteger const before = Failures;
			NSDate* started = [NSDate date];
			@autoreleasepool { test.second(); }
			fprintf(stderr, "%s: %s (%.1f s)\n", test.first, Failures == before ? "passed" : "FAILED", -started.timeIntervalSinceNow);
		}
		return Failures ? 1 : 0;
	}
}
