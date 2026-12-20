#ifndef DAP_SESSION_H_5KD2PV8J
#define DAP_SESSION_H_5KD2PV8J

#import "DAPTypes.h"

@class DAPAdapter;
@class DAPLaunchConfiguration;
@class DAPSession;

typedef NS_ENUM(NSInteger, DAPSessionState) {
	DAPSessionStateNotStarted = 0,
	DAPSessionStateStarting,
	DAPSessionStateRunning,
	DAPSessionStateStopped, // the program is paused and can be inspected
	DAPSessionStateEnding,
	DAPSessionStateEnded,   // neither the adapter nor a program it launched is running
};

@protocol DAPSessionDelegate <NSObject>
// Also sent when the program stops again without a change of state.
- (void)sessionDidChangeState:(DAPSession*)session;
// category is as in the protocol: console, important, stdout, stderr.
- (void)session:(DAPSession*)session didOutput:(NSString*)text category:(NSString*)category;
- (void)session:(DAPSession*)session didUpdateBreakpoints:(NSArray<DAPBreakpoint*>*)breakpoints forPath:(NSString*)path;
@end

// One debugging session with an adapter. Use it on the main thread, where it calls back.
// It retains itself from -start until it has ended. Completion handlers are always
// called, with an error when the session ends or the adapter does not respond.
@interface DAPSession : NSObject
- (instancetype)initWithConfiguration:(DAPLaunchConfiguration*)configuration adapter:(DAPAdapter*)adapter workingDirectory:(NSString*)directory environment:(NSDictionary<NSString*, NSString*>*)environment;

@property (nonatomic, weak) id <DAPSessionDelegate> delegate;
@property (nonatomic, readonly) DAPLaunchConfiguration* configuration;
@property (nonatomic, readonly) DAPSessionState state;
@property (nonatomic, readonly) NSDictionary* capabilities;

@property (nonatomic, readonly) NSInteger stoppedThreadIdentifier;
@property (nonatomic, readonly) NSString* stopReason;  // for showing it
@property (nonatomic, readonly) NSNumber* exitCode;    // of the program, nil when unknown
@property (nonatomic, readonly) NSString* errorMessage; // why the session failed, nil when it did not

@property (nonatomic) NSTimeInterval responseTimeout; // 15 seconds
@property (nonatomic) NSTimeInterval endingTimeout;   // 3 seconds, to let the adapter end the program

- (void)start;
// Ends a launched program and detaches from one attached to. The second call does not wait.
- (void)stop;

// Lines start at 1. They replace the file’s breakpoints, and can be set in any state.
- (void)setBreakpointLines:(NSArray<NSNumber*>*)lines forPath:(NSString*)path;

- (void)continueExecution;
- (void)pause;
- (void)stepOver;
- (void)stepInto;
- (void)stepOut;

- (void)fetchThreadsWithCompletion:(void(^)(NSArray<DAPThread*>* threads, NSString* error))callback;
- (void)fetchStackOfThread:(NSInteger)threadIdentifier completion:(void(^)(NSArray<DAPStackFrame*>* frames, NSString* error))callback;
- (void)fetchScopesOfFrame:(NSInteger)frameIdentifier completion:(void(^)(NSArray<DAPVariable*>* scopes, NSString* error))callback;
// At most the given number of children.
- (void)fetchChildrenOfVariable:(DAPVariable*)variable limit:(NSUInteger)limit completion:(void(^)(NSArray<DAPVariable*>* variables, NSString* error))callback;
// frameIdentifier may be nil. The result can have children, and has no name.
- (void)evaluate:(NSString*)expression inFrame:(NSNumber*)frameIdentifier completion:(void(^)(DAPVariable* result, NSString* error))callback;

@property (class, readonly) NSArray<DAPSession*>* activeSessions;
// For quitting: ends all sessions before returning, by force after the timeout.
+ (void)endAllSessionsWithTimeout:(NSTimeInterval)seconds;
@end

#endif /* end of include guard: DAP_SESSION_H_5KD2PV8J */
