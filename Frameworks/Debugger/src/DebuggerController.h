#ifndef DEBUGGER_CONTROLLER_H_9FK3RS7U
#define DEBUGGER_CONTROLLER_H_9FK3RS7U

#import <Cocoa/Cocoa.h>

@class DebuggerController;
@class OakDocument;

@protocol DebuggerControllerDelegate <NSObject>
- (void)debugger:(DebuggerController*)debugger showAlert:(NSAlert*)alert completionHandler:(void(^)(NSModalResponse))handler;
- (NSString*)workspaceFolderForDebugger:(DebuggerController*)debugger;
- (OakDocument*)currentDocumentForDebugger:(DebuggerController*)debugger;
- (NSString*)selectionStringForDebugger:(DebuggerController*)debugger;
// Show a file without taking the keyboard focus.
- (void)debugger:(DebuggerController*)debugger showFile:(NSString*)path selection:(NSString*)selection;
// The panel’s view or visibility, or showsBreakpoints has changed.
- (void)debuggerDidChangeDisplay:(DebuggerController*)debugger;
@end

// Debugging in one window: launch configurations, the session, and the panel. A responder
// for the actions of the Debug menu. One session runs at a time, in any window.
@interface DebuggerController : NSResponder <NSMenuItemValidation>
@property (nonatomic, weak) id <DebuggerControllerDelegate> delegate;
@property (nonatomic, readonly) NSView* panelView;   // nil until first needed
@property (nonatomic) BOOL panelVisible;
@property (nonatomic, readonly) BOOL showsBreakpoints; // whether gutters should offer them
@property (nonatomic) NSUserDefaults* userDefaults;  // for approvals; another than the standard ones for tests

- (void)workspaceFolderDidChange;
- (void)invalidate; // ends the session; call when the window closes

- (IBAction)debugStartOrContinue:(id)sender; // or pauses
- (IBAction)debugStop:(id)sender;
- (IBAction)debugStepOver:(id)sender;
- (IBAction)debugStepInto:(id)sender;
- (IBAction)debugStepOut:(id)sender;
- (IBAction)toggleDebuggerPanel:(id)sender;
- (IBAction)removeAllBreakpoints:(id)sender;
- (IBAction)editLaunchConfigurations:(id)sender;
- (IBAction)takeDebugConfigurationFrom:(NSMenuItem*)sender;
- (void)updateDebugConfigurationsMenu:(NSMenu*)menu;
@end

#endif /* end of include guard: DEBUGGER_CONTROLLER_H_9FK3RS7U */
