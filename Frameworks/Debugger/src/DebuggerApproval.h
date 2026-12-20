#ifndef DEBUGGER_APPROVAL_H_8MB6TY1K
#define DEBUGGER_APPROVAL_H_8MB6TY1K

#import <Cocoa/Cocoa.h>

@class DAPAdapter;
@class DAPLaunchConfiguration;

// A project’s launch.json names programs to run. Before the first time, and again when the
// configuration or the adapter is another one, the user is shown what will run.
@interface DebuggerApproval : NSObject
// configuration is as in the file. resolved has its variables replaced.
- (instancetype)initWithConfiguration:(DAPLaunchConfiguration*)configuration resolved:(DAPLaunchConfiguration*)resolved adapter:(DAPAdapter*)adapter workspaceFolder:(NSString*)folder;
@property (nonatomic) NSUserDefaults* userDefaults;     // the standard ones; another for tests
@property (nonatomic, readonly) BOOL isGiven;
@property (nonatomic, readonly) NSString* explanation; // the full text shown
- (void)remember;
- (NSAlert*)alert; // the first button approves
@end

#endif /* end of include guard: DEBUGGER_APPROVAL_H_8MB6TY1K */
