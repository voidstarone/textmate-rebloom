#ifndef DEBUGGER_VARIABLES_VIEW_H_6ZC1HW4Y
#define DEBUGGER_VARIABLES_VIEW_H_6ZC1HW4Y

#import <Cocoa/Cocoa.h>

@class DAPSession;
@class DAPStackFrame;

// The variables of a stack frame as a tree. Children are fetched when a row is expanded,
// and rows expanded before are again after a step.
@interface DebuggerVariablesView : NSScrollView
- (void)showFrame:(DAPStackFrame*)frame ofSession:(DAPSession*)session; // nil for none
@property (nonatomic, readonly) NSOutlineView* outlineView;
@end

#endif /* end of include guard: DEBUGGER_VARIABLES_VIEW_H_6ZC1HW4Y */
