#ifndef DEBUGGER_CONSOLE_VIEW_H_2PB7VN9S
#define DEBUGGER_CONSOLE_VIEW_H_2PB7VN9S

#import <Cocoa/Cocoa.h>

// Output of a debugging session, above a field for expressions to evaluate.
@interface DebuggerConsoleView : NSView
@property (nonatomic, copy) void (^evaluateHandler)(NSString* expression);
@property (nonatomic) BOOL acceptsExpressions;
@property (nonatomic, readonly) NSTextField* inputField;
@property (nonatomic, readonly) NSString* text; // shown so far, without output of the last moment
- (void)appendOutput:(NSString*)text category:(NSString*)category; // a category of the protocol, or “input”
- (void)flush;
- (void)clear;
@end

#endif /* end of include guard: DEBUGGER_CONSOLE_VIEW_H_2PB7VN9S */
