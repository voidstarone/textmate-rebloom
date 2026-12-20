#ifndef DEBUGGER_PANEL_VIEW_CONTROLLER_H_5XJ8UD3Q
#define DEBUGGER_PANEL_VIEW_CONTROLLER_H_5XJ8UD3Q

#import <Cocoa/Cocoa.h>
#import <dap/DAPSession.h>

@class DebuggerPanelViewController;

@protocol DebuggerPanelDelegate <NSObject>
- (void)debuggerPanel:(DebuggerPanelViewController*)panel didSelectFrame:(DAPStackFrame*)frame;
- (void)debuggerPanelDidRequestClose:(DebuggerPanelViewController*)panel;
// The buttons send the actions of the Debug menu to it.
- (IBAction)debugStartOrContinue:(id)sender;
- (IBAction)debugStop:(id)sender;
- (IBAction)debugStepOver:(id)sender;
- (IBAction)debugStepInto:(id)sender;
- (IBAction)debugStepOut:(id)sender;
@end

// Call stack, variables, and console of one session at a time.
@interface DebuggerPanelViewController : NSViewController
@property (nonatomic, weak) id <DebuggerPanelDelegate> delegate;
@property (nonatomic) DAPSession* session;       // of which it shows the state; clears the panel
- (void)sessionDidChangeState;
- (void)appendOutput:(NSString*)text category:(NSString*)category;
- (void)focusConsole;
@end

#endif /* end of include guard: DEBUGGER_PANEL_VIEW_CONTROLLER_H_5XJ8UD3Q */
