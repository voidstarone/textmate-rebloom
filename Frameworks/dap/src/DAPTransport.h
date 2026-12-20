#ifndef DAP_TRANSPORT_H_2MV7QF5C
#define DAP_TRANSPORT_H_2MV7QF5C

#import <Foundation/Foundation.h>

@class DAPTransport;

// All called on the main thread, in the order the adapter wrote them.
@protocol DAPTransportDelegate <NSObject>
- (void)transport:(DAPTransport*)transport didReceiveMessage:(NSDictionary*)message;
- (void)transport:(DAPTransport*)transport didReceiveErrorOutput:(NSString*)text;
// No message follows. The adapter is still running.
- (void)transport:(DAPTransport*)transport didFailWithError:(NSString*)message;
// Always sent, once and last. status is as from waitpid().
- (void)transport:(DAPTransport*)transport didExitWithStatus:(int)status;
@end

// Runs a debug adapter as a child process and exchanges messages over its standard
// input and output. An adapter that does not read, writes endlessly, or does not quit
// never blocks the caller.
@interface DAPTransport : NSObject
@property (nonatomic, weak) id <DAPTransportDelegate> delegate;
@property (nonatomic, readonly) pid_t processIdentifier;

- (instancetype)initWithExecutable:(NSString*)path arguments:(NSArray<NSString*>*)arguments workingDirectory:(NSString*)directory environment:(NSDictionary<NSString*, NSString*>*)environment;
- (BOOL)launchAndReturnError:(NSString**)error;
- (void)sendMessage:(NSDictionary*)message;

// Closes the adapter’s input after the messages sent so far. If it has not quit after the
// grace period, it and the processes in its group are ended. Retains itself until then.
- (void)closeWithGracePeriod:(NSTimeInterval)seconds;

// For quitting: blocks without needing the main queue. Returns NO on timeout.
- (BOOL)waitUntilExitWithTimeout:(NSTimeInterval)seconds;
@end

#endif /* end of include guard: DAP_TRANSPORT_H_2MV7QF5C */
