#ifndef DEBUGGER_DOCK_VIEW_H_3LW9GC5T
#define DEBUGGER_DOCK_VIEW_H_3LW9GC5T

#import <Cocoa/Cocoa.h>

// Fills itself with a view, and shows a panel below it on demand. The height the panel is
// dragged to is kept for new windows.
@interface DebuggerDockView : NSView
- (instancetype)initWithContentView:(NSView*)contentView;
@property (nonatomic) NSView* panelView; // nil for none
@end

#endif /* end of include guard: DEBUGGER_DOCK_VIEW_H_3LW9GC5T */
