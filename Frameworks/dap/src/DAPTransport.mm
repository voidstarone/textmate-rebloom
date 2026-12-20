#import "DAPTransport.h"
#import "DAPMessageFramer.h"
#import <atomic>
#import <fcntl.h>
#import <poll.h>
#import <signal.h>
#import <spawn.h>
#import <sys/wait.h>

static size_t const kReadSize               = 64 * 1024;
static size_t const kMaximumUndelivered     = 4 * 1024 * 1024; // stop reading until the main thread catches up
static NSTimeInterval const kDeliveryBudget = 0.008;           // of the main thread, before letting it do other work
static NSTimeInterval const kOutputGrace    = 0.5;             // for output still in the pipe after the adapter quit
static NSTimeInterval const kKillGrace      = 0.5;             // from SIGTERM to SIGKILL

namespace
{
	struct event_t
	{
		enum class type_t { message, error_output, failure, exit } type;
		id payload;
		size_t size;
	};
}

@implementation DAPTransport
{
	NSString* _executable;
	NSArray<NSString*>* _arguments;
	NSString* _directory;
	NSDictionary<NSString*, NSString*>* _environment;

	dispatch_queue_t _queue;      // serial, never blocks: all state below unless noted
	dispatch_queue_t _writeQueue; // serial, waits while the adapter does not read
	dispatch_group_t _exitGroup;  // left when the process is gone

	int _stdin; // only used on _writeQueue
	std::atomic<bool> _stopWriting;
	BOOL _closing;

	dispatch_source_t _outputSource;
	dispatch_source_t _errorSource;
	BOOL _readingSuspended;
	BOOL _outputEnded;
	BOOL _failed;
	BOOL _exited;
	BOOL _finished;
	int _status;
	dap::framer_t _framer;

	std::mutex _eventsMutex; // guards the four below
	std::deque<event_t> _events;
	size_t _undelivered;
	BOOL _full;
	BOOL _deliveryScheduled;
}

- (instancetype)initWithExecutable:(NSString*)path arguments:(NSArray<NSString*>*)arguments workingDirectory:(NSString*)directory environment:(NSDictionary<NSString*, NSString*>*)environment
{
	if(self = [super init])
	{
		_executable  = path;
		_arguments   = arguments ?: @[ ];
		_directory   = directory;
		_environment = environment ?: NSProcessInfo.processInfo.environment;
		_queue       = dispatch_queue_create("com.macromates.dap.transport", DISPATCH_QUEUE_SERIAL);
		_writeQueue  = dispatch_queue_create("com.macromates.dap.write", DISPATCH_QUEUE_SERIAL);
		_exitGroup   = dispatch_group_create();
		_stdin       = -1;
	}
	return self;
}

// =============
// = Launching =
// =============

static std::vector<char*> c_array (std::vector<std::string>& strings)
{
	std::vector<char*> res;
	for(auto& str : strings)
		res.push_back(str.data());
	res.push_back(nullptr);
	return res;
}

// The application ignores some signals, which child processes would inherit: an adapter
// and the program it runs could then not be ended with SIGTERM. Its own process group
// allows ending helpers together with the adapter.
static int spawn_adapter (pid_t* pid, char const* executable, char const* directory, char* const* argv, char* const* envp, int const (&fds)[3])
{
	posix_spawnattr_t attributes;
	posix_spawn_file_actions_t actions;
	posix_spawnattr_init(&attributes);
	posix_spawn_file_actions_init(&actions);

	sigset_t none, all;
	sigemptyset(&none);
	sigfillset(&all);
	posix_spawnattr_setsigmask(&attributes, &none);
	posix_spawnattr_setsigdefault(&attributes, &all);
	posix_spawnattr_setpgroup(&attributes, 0);
	posix_spawnattr_setflags(&attributes, POSIX_SPAWN_SETPGROUP|POSIX_SPAWN_SETSIGDEF|POSIX_SPAWN_SETSIGMASK|POSIX_SPAWN_CLOEXEC_DEFAULT);

	if(directory)
		posix_spawn_file_actions_addchdir_np(&actions, directory);
	for(int fd = 0; fd < 3; ++fd)
		posix_spawn_file_actions_adddup2(&actions, fds[fd], fd);

	int const res = posix_spawn(pid, executable, &actions, &attributes, argv, envp);
	posix_spawn_file_actions_destroy(&actions);
	posix_spawnattr_destroy(&attributes);
	return res;
}

- (BOOL)launchAndReturnError:(NSString**)error
{
	int pipes[3][2] = { { -1, -1 }, { -1, -1 }, { -1, -1 } };
	int status = 0;
	for(auto& fds : pipes)
	{
		if(status == 0 && pipe(fds) == -1)
			status = errno;
		for(int fd : fds)
		{
			if(fd != -1)
				fcntl(fd, F_SETFD, FD_CLOEXEC);
		}
	}

	if(status == 0)
	{
		std::vector<std::string> arguments{ _executable.fileSystemRepresentation }, environment;
		for(NSString* argument in _arguments)
			arguments.emplace_back(argument.UTF8String);
		for(NSString* key in _environment)
			environment.emplace_back([NSString stringWithFormat:@"%@=%@", key, _environment[key]].UTF8String);

		int const childEnds[] = { pipes[0][0], pipes[1][1], pipes[2][1] };
		status = spawn_adapter(&_processIdentifier, _executable.fileSystemRepresentation, _directory.fileSystemRepresentation, c_array(arguments).data(), c_array(environment).data(), childEnds);
	}

	for(int fd : { pipes[0][0], pipes[1][1], pipes[2][1] })
	{
		if(fd != -1)
			close(fd);
	}

	if(status != 0)
	{
		for(int fd : { pipes[0][1], pipes[1][0], pipes[2][0] })
		{
			if(fd != -1)
				close(fd);
		}
		if(error)
			*error = [NSString stringWithFormat:@"Could not run “%@”: %s.", _executable, strerror(status)];
		return NO;
	}

	_stdin = pipes[0][1];
	fcntl(_stdin, F_SETNOSIGPIPE, 1);
	fcntl(_stdin, F_SETFL, O_NONBLOCK);

	_outputSource = [self readFrom:pipes[1][0] handler:^(char const* bytes, size_t length){ [self didReadOutput:bytes length:length]; }];
	_errorSource  = [self readFrom:pipes[2][0] handler:^(char const* bytes, size_t length){ [self didReadErrorOutput:bytes length:length]; }];
	[self waitForExit];
	return YES;
}

// The handler gets no bytes at the end. Its reference to self goes away with the source.
- (dispatch_source_t)readFrom:(int)fd handler:(void(^)(char const* bytes, size_t length))handler
{
	fcntl(fd, F_SETFL, O_NONBLOCK);
	dispatch_source_t source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, fd, 0, _queue);
	__weak dispatch_source_t weakSource = source;
	dispatch_source_set_event_handler(source, ^{
		std::vector<char> buffer(kReadSize);
		ssize_t const length = read(fd, buffer.data(), buffer.size());
		if(length < 0 && (errno == EAGAIN || errno == EINTR))
			return;
		if(length <= 0 && weakSource)
			dispatch_source_cancel(weakSource);
		handler(buffer.data(), std::max<ssize_t>(0, length));
	});
	dispatch_source_set_cancel_handler(source, ^{ close(fd); });
	dispatch_resume(source);
	return source;
}

// A thread that waits can’t miss a process that has already quit.
- (void)waitForExit
{
	pid_t const pid = _processIdentifier;
	dispatch_group_enter(_exitGroup);
	[NSThread detachNewThreadWithBlock:^{
		siginfo_t info;
		while(waitid(P_PID, pid, &info, WEXITED|WNOWAIT) == -1 && errno == EINTR)
			;
		dispatch_async(self->_queue, ^{ [self didExit]; });
	}];
}

// ===========
// = Reading =
// ===========

- (void)didReadOutput:(char const*)bytes length:(size_t)length
{
	if(length == 0)
	{
		_outputEnded = YES;
		if(_exited)
			[self finish];
		else if(!_closing)
			[self closeAfterGracePeriod:kOutputGrace]; // of no use without its output
		return;
	}

	if(_failed)
		return; // only drained

	_framer.append(bytes, length);
	std::string body;
	dap::framer_t::result_t result;
	while((result = _framer.next(body)) == dap::framer_t::result_t::message)
	{
		@autoreleasepool {
			NSData* data = [NSData dataWithBytesNoCopy:body.data() length:body.size() freeWhenDone:NO];
			NSDictionary* message = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
			if([message isKindOfClass:NSDictionary.class])
				[self enqueue:{ event_t::type_t::message, message, body.size() }];
			else
				[self enqueue:{ event_t::type_t::error_output, @"Ignored a message from the debug adapter that is not a JSON object.\n", 0 }];
		}
	}

	if(result == dap::framer_t::result_t::error)
	{
		_failed = YES;
		[self enqueue:{ event_t::type_t::failure, [NSString stringWithUTF8String:_framer.error().c_str()], 0 }];
	}
}

- (void)didReadErrorOutput:(char const*)bytes length:(size_t)length
{
	if(length == 0)
		return;
	NSString* text = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding] ?: [[NSString alloc] initWithBytes:bytes length:length encoding:NSISOLatin1StringEncoding];
	[self enqueue:{ event_t::type_t::error_output, text, length }];
}

- (void)setReadingSuspended:(BOOL)flag
{
	if(_readingSuspended == flag)
		return;
	_readingSuspended = flag;
	for(dispatch_source_t source : { _outputSource, _errorSource })
		flag ? dispatch_suspend(source) : dispatch_resume(source);
}

- (void)enqueue:(event_t const&)event
{
	BOOL schedule, full;
	{
		std::lock_guard<std::mutex> lock(_eventsMutex);
		_events.push_back(event);
		_undelivered += event.size;
		full     = !_full && _undelivered > kMaximumUndelivered;
		_full    = _full || full;
		schedule = !std::exchange(_deliveryScheduled, YES);
	}

	if(full && !_finished)
		[self setReadingSuspended:YES];
	if(schedule)
		dispatch_async(dispatch_get_main_queue(), ^{ [self deliverEvents]; });
}

- (void)deliverEvents
{
	NSDate* started = [NSDate date];
	while(true)
	{
		event_t event;
		BOOL drained = NO;
		{
			std::lock_guard<std::mutex> lock(_eventsMutex);
			if(_events.empty())
			{
				_deliveryScheduled = NO;
				return;
			}
			event = _events.front();
			_events.pop_front();
			_undelivered -= event.size;
			drained = _full && _undelivered < kMaximumUndelivered / 2;
			_full   = _full && !drained;
		}

		if(drained)
			dispatch_async(_queue, ^{ [self setReadingSuspended:NO]; });

		id <DAPTransportDelegate> delegate = self.delegate;
		switch(event.type)
		{
			case event_t::type_t::message:      [delegate transport:self didReceiveMessage:event.payload];                        break;
			case event_t::type_t::error_output: [delegate transport:self didReceiveErrorOutput:event.payload];                    break;
			case event_t::type_t::failure:      [delegate transport:self didFailWithError:event.payload];                         break;
			case event_t::type_t::exit:         [delegate transport:self didExitWithStatus:((NSNumber*)event.payload).intValue]; break;
		}

		if(-started.timeIntervalSinceNow > kDeliveryBudget)
			return dispatch_async(dispatch_get_main_queue(), ^{ [self deliverEvents]; });
	}
}

// ===========
// = Writing =
// ===========

- (void)sendMessage:(NSDictionary*)message
{
	NSData* data = [NSJSONSerialization isValidJSONObject:message] ? [NSJSONSerialization dataWithJSONObject:message options:0 error:nil] : nil;
	if(!data)
		return;

	std::string const bytes = dap::framer_t::frame(std::string((char const*)data.bytes, data.length));
	dispatch_async(_writeQueue, ^{ [self write:bytes]; });
}

- (void)write:(std::string const&)bytes
{
	for(size_t offset = 0; offset < bytes.size() && _stdin != -1 && !_stopWriting; )
	{
		ssize_t const length = write(_stdin, bytes.data() + offset, bytes.size() - offset);
		if(length >= 0)
		{
			offset += length;
		}
		else if(errno == EAGAIN)
		{
			pollfd fd = { .fd = _stdin, .events = POLLOUT };
			poll(&fd, 1, 100); // then see whether to give up
		}
		else if(errno != EINTR)
		{
			return [self closeInput]; // the adapter has quit, or closed its input
		}
	}
}

- (void)closeInput
{
	if(_stdin != -1)
		close(_stdin);
	_stdin = -1;
}

// ==========
// = Ending =
// ==========

- (void)closeWithGracePeriod:(NSTimeInterval)seconds
{
	dispatch_async(_queue, ^{ [self closeAfterGracePeriod:seconds]; });
}

- (void)closeAfterGracePeriod:(NSTimeInterval)seconds
{
	_closing = YES;
	if(_processIdentifier == 0 || _exited)
		return;

	dispatch_async(_writeQueue, ^{ [self closeInput]; });
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, seconds * NSEC_PER_SEC), _queue, ^{
		self->_stopWriting = true;
		[self signalGroup:SIGTERM];
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kKillGrace * NSEC_PER_SEC), self->_queue, ^{
			[self signalGroup:SIGKILL];
		});
	});
}

- (void)signalGroup:(int)signal
{
	if(!_exited) // until then the ID can’t belong to another process
		killpg(_processIdentifier, signal);
}

- (void)didExit
{
	[self signalGroup:SIGKILL]; // helpers the adapter left behind
	_exited = YES;
	while(waitpid(_processIdentifier, &_status, 0) == -1 && errno == EINTR)
		;
	dispatch_group_leave(_exitGroup);

	_stopWriting = true;
	dispatch_async(_writeQueue, ^{ [self closeInput]; });

	if(_outputEnded)
		return [self finish];

	// Another process may keep the pipe open.
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kOutputGrace * NSEC_PER_SEC), _queue, ^{ [self finish]; });
}

- (void)finish
{
	if(std::exchange(_finished, YES))
		return;

	[self setReadingSuspended:NO]; // a suspended source can’t be released
	dispatch_source_cancel(_outputSource);
	dispatch_source_cancel(_errorSource);
	[self enqueue:{ event_t::type_t::exit, @(_status), 0 }];
}

- (BOOL)waitUntilExitWithTimeout:(NSTimeInterval)seconds
{
	return dispatch_group_wait(_exitGroup, dispatch_time(DISPATCH_TIME_NOW, seconds * NSEC_PER_SEC)) == 0;
}
@end
