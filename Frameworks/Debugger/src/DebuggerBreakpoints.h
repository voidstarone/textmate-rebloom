#ifndef DEBUGGER_BREAKPOINTS_H_7RN4QX2E
#define DEBUGGER_BREAKPOINTS_H_7RN4QX2E

#import <Foundation/Foundation.h>

@class DAPBreakpoint;

// userInfo has the path.
extern NSNotificationName const DebuggerBreakpointsDidChangeNotification;
extern NSString* const DebuggerBreakpointsPathKey;

// The breakpoints of all files. They are marks in the documents, which move with the
// text as it is edited; this knows which files have any, and keeps up with the marks.
// Lines start at 1.
@interface DebuggerBreakpoints : NSObject
@property (class, readonly) DebuggerBreakpoints* sharedInstance;
@property (nonatomic, readonly) NSArray<NSString*>* paths;
- (NSArray<NSNumber*>*)linesForPath:(NSString*)path;
- (void)removeAllBreakpoints;

// Moves marks to where the adapter placed the breakpoints, and shows which it rejected.
// Breakpoints removed since they were sent are not added again. Does not notify.
- (void)takeStatusFrom:(NSArray<DAPBreakpoint*>*)breakpoints forPath:(NSString*)path;
- (void)resetStatus; // after a session
@end

#endif /* end of include guard: DEBUGGER_BREAKPOINTS_H_7RN4QX2E */
