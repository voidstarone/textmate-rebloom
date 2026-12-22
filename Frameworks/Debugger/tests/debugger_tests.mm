// The debugger in a window that is never shown, with the scripted adapter of the dap tests.
// With DEBUGGER_SNAPSHOT_DIR set, draws the window while debugging with lldb-dap instead.

#import <Debugger/DebuggerApproval.h>
#import <Debugger/DebuggerBreakpoints.h>
#import <Debugger/DebuggerConsoleView.h>
#import <Debugger/DebuggerController.h>
#import <Debugger/DebuggerDockView.h>
#import <Debugger/DebuggerPanelViewController.h>
#import <OakTextView/OakDocumentView.h>
#import <dap/DAPAdapter.h>
#import <dap/DAPLaunchConfiguration.h>
#import <dap/DAPSession.h>
#import <document/OakDocument.h>
#import <document/OakDocumentController.h>

static NSUInteger Failures = 0;

#define EXPECT(condition) do { if(!(condition)) { ++Failures; fprintf(stderr, "%s:%d: Assertion failed: %s\n", __FILE__, __LINE__, #condition); } } while(0)

static BOOL WaitUntil (BOOL(^predicate)(void), NSTimeInterval timeout = 10)
{
	NSDate* deadline = [NSDate dateWithTimeIntervalSinceNow:timeout];
	while(!predicate())
	{
		if(deadline.timeIntervalSinceNow <= 0)
			return NO;
		@autoreleasepool { CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true); }
	}
	return YES;
}

static NSString* TemporaryDirectory ()
{
	char path[] = "/tmp/debugger_tests.XXXXXX";
	char resolved[PATH_MAX];
	return [NSString stringWithUTF8String:realpath(mkdtemp(path), resolved)];
}

// A subview of the class, at any depth.
static id Find (NSView* view, Class type, NSString* label = nil)
{
	if([view isKindOfClass:type] && (!label || [view.accessibilityLabel isEqualToString:label]))
		return view;
	for(NSView* subview in view.subviews)
	{
		if(id res = Find(subview, type, label))
			return res;
	}
	return nil;
}

@interface Host : NSObject <DebuggerControllerDelegate>
@property (nonatomic, readonly) NSString* folder;
@property (nonatomic, readonly) NSString* source;
@property (nonatomic, readonly) NSWindow* window;
@property (nonatomic, readonly) OakDocumentView* documentView;
@property (nonatomic, readonly) DebuggerDockView* dockView;
@property (nonatomic, readonly) DebuggerController* debugger;
@property (nonatomic, readonly) NSMutableArray<NSString*>* shown;
@property (nonatomic, readonly) NSAlert* alert; // waiting for an answer
@end

@implementation Host
{
	NSString* _suiteName;
	void(^_alertHandler)(NSModalResponse);
}

- (instancetype)init
{
	if(self = [super init])
	{
		_folder = TemporaryDirectory();
		_source = [_folder stringByAppendingPathComponent:@"prog.c"];
		_shown  = [NSMutableArray array];

		NSMutableString* text = [NSMutableString string];
		for(NSUInteger line = 1; line <= 30; ++line)
			[text appendFormat:@"line %lu\n", (unsigned long)line];
		[text writeToFile:_source atomically:YES encoding:NSUTF8StringEncoding error:nil];
		[self setUpWindow];
	}
	return self;
}

- (void)setUpWindow
{
	_documentView = [[OakDocumentView alloc] initWithFrame:NSZeroRect];
	_dockView     = [[DebuggerDockView alloc] initWithContentView:_documentView];
	_window       = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1000, 640) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
	_window.releasedWhenClosed = NO;
	_window.contentView = _dockView;

	_suiteName = NSUUID.UUID.UUIDString;
	_debugger  = [DebuggerController new];
	_debugger.delegate     = self;
	_debugger.userDefaults = [[NSUserDefaults alloc] initWithSuiteName:_suiteName];
	_window.nextResponder  = _debugger;
	[self showDocument:_source];
}

- (void)showDocument:(NSString*)path
{
	OakDocument* document = [OakDocumentController.sharedInstance documentWithPath:path];
	__block BOOL done = NO;
	[document loadModalForWindow:nil completionHandler:^(OakDocumentIOResult, NSString*, oak::uuid_t const&){ done = YES; }];
	EXPECT(WaitUntil(^{ return done; }));
	_documentView.document = document;
	[document close]; // loading opened it, and so did the view
	_documentView.textView.theme = parse_theme(nullptr);
	[_window layoutIfNeeded];
}

- (void)writeConfiguration:(NSDictionary*)settings
{
	NSString* path = [DAPLaunchConfiguration pathForWorkspaceFolder:_folder];
	[NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
	NSMutableDictionary* configuration = [@{ @"name": @"Test", @"type": @"fake", @"request": @"launch", @"program": @"${workspaceFolder}/prog" } mutableCopy];
	[configuration addEntriesFromDictionary:settings];
	[[NSJSONSerialization dataWithJSONObject:@{ @"configurations": @[ configuration ] } options:0 error:nil] writeToFile:path atomically:YES];
	[_debugger workspaceFolderDidChange];
}

- (void)writeFakeConfiguration:(NSString*)scenario
{
	[self writeConfiguration:@{ @"debugAdapter": @[ @"/usr/bin/python3", @DAP_TEST_FIXTURE_DIR "/fake_dap.py", scenario, [_folder stringByAppendingPathComponent:@"log"] ], @"source": _source, @"preLaunchTask": @"build" }];
}

- (void)close
{
	[DebuggerBreakpoints.sharedInstance removeAllBreakpoints];
	_window.nextResponder = nil;
	[_debugger invalidate];
	_documentView.document = nil;
	[_debugger.userDefaults removePersistentDomainForName:_suiteName];
	[NSFileManager.defaultManager removeItemAtPath:_folder error:nil];
}

- (NSString*)titleOf:(SEL)action enabled:(BOOL*)enabled
{
	NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:@"" action:action keyEquivalent:@""];
	*enabled = [_debugger validateMenuItem:item];
	return item.title;
}

- (BOOL)isPaused
{
	BOOL enabled;
	return [[self titleOf:@selector(debugStartOrContinue:) enabled:&enabled] isEqualToString:@"Continue"];
}

- (void)answerAlert:(NSModalResponse)response
{
	EXPECT(_alert != nil);
	void(^handler)(NSModalResponse) = _alertHandler;
	_alert        = nil;
	_alertHandler = nil;
	if(handler)
		handler(response);
}

- (NSArray<NSNumber*>*)executionLines { return [_documentView.document linesWithMarksOfType:OakDocumentExecutionLineIdentifier]; }
- (NSString*)console
{
	DebuggerConsoleView* console = Find(_debugger.panelView, DebuggerConsoleView.class);
	[console flush];
	return console.text;
}

- (void)debugger:(DebuggerController*)debugger showAlert:(NSAlert*)alert completionHandler:(void(^)(NSModalResponse))handler
{
	_alert        = alert;
	_alertHandler = handler;
}

- (NSString*)workspaceFolderForDebugger:(DebuggerController*)debugger    { return _folder; }
- (OakDocument*)currentDocumentForDebugger:(DebuggerController*)debugger { return _documentView.document; }
- (NSString*)selectionStringForDebugger:(DebuggerController*)debugger    { return _documentView.textView.selectionString; }
- (void)debuggerDidChangeDisplay:(DebuggerController*)debugger
{
	_dockView.panelView = debugger.panelVisible ? debugger.panelView : nil;
	_documentView.showsBreakpoints = debugger.showsBreakpoints;
}

- (void)debugger:(DebuggerController*)debugger showFile:(NSString*)path selection:(NSString*)selection
{
	[_shown addObject:[NSString stringWithFormat:@"%@:%@", path.lastPathComponent, selection]];
	if(selection)
		_documentView.textView.selectionString = selection;
}
@end

static DAPBreakpoint* Response (NSInteger requested, NSInteger line, BOOL verified)
{
	return [[DAPBreakpoint alloc] initWithRequestedLine:requested response:@{ @"line": @(line), @"verified": @(verified) }];
}

static NSString* ContentAtLine (OakDocument* document, NSUInteger line)
{
	__block NSString* res;
	[document enumerateBookmarksAtLine:line - 1 block:^(text::pos_t const& pos, NSString* type, NSString* payload){
		if([type isEqualToString:OakDocumentBreakpointIdentifier])
			res = payload;
	}];
	return res;
}

static void test_breakpoints ()
{
	Host* host = [Host new];
	DebuggerBreakpoints* breakpoints = DebuggerBreakpoints.sharedInstance;
	OakTextView* textView = host.documentView.textView;
	EXPECT(!host.debugger.showsBreakpoints);

	for(NSString* line in @[ @"3", @"7", @"9" ])
	{
		textView.selectionString = line;
		[host.documentView toggleBreakpoint:nil];
	}
	EXPECT(host.debugger.showsBreakpoints);
	EXPECT([breakpoints.paths isEqual:@[ host.source ]]);
	EXPECT([[breakpoints linesForPath:host.source] isEqual:(@[ @3, @7, @9 ])]);

	[host.documentView toggleBreakpoint:nil]; // line 9
	EXPECT([[breakpoints linesForPath:host.source] isEqual:(@[ @3, @7 ])]);

	// They move with the text.
	textView.selectionString = @"1";
	[textView insertText:@"new\n"];
	EXPECT([[breakpoints linesForPath:host.source] isEqual:(@[ @4, @8 ])]);

	// Moved by the adapter, rejected, and one removed in the meantime
	[breakpoints takeStatusFrom:@[ Response(4, 5, YES), Response(8, 8, NO), Response(12, 12, YES) ] forPath:host.source];
	EXPECT([[breakpoints linesForPath:host.source] isEqual:(@[ @5, @8 ])]);
	EXPECT([ContentAtLine(host.documentView.document, 5) isEqualToString:@""]);
	EXPECT(ContentAtLine(host.documentView.document, 8).length);
	[breakpoints takeStatusFrom:@[ Response(4, 5, NO) ] forPath:host.source]; // known by its new line
	EXPECT(ContentAtLine(host.documentView.document, 5).length);
	[breakpoints resetStatus];
	EXPECT([ContentAtLine(host.documentView.document, 5) isEqualToString:@""]);
	EXPECT([ContentAtLine(host.documentView.document, 8) isEqualToString:@""]);

	// Kept while the document is not open
	NSString* other = [host.folder stringByAppendingPathComponent:@"other.c"];
	[@"\n" writeToFile:other atomically:YES encoding:NSUTF8StringEncoding error:nil];
	[host showDocument:other];
	EXPECT([[breakpoints linesForPath:host.source] isEqual:(@[ @5, @8 ])]);
	[host.debugger removeAllBreakpoints:nil];
	EXPECT(breakpoints.paths.count == 0);
	EXPECT(!host.debugger.showsBreakpoints);
	[host close];
}

static NSString* TitleOf (OakDocumentView* documentView, SEL action)
{
	NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:@"" action:action keyEquivalent:@""];
	[(id <NSMenuItemValidation>)documentView validateMenuItem:item];
	return item.title;
}

static void test_gutter_columns ()
{
	NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
	NSString* const breakpointsKey = @"DocumentView Show Breakpoints";
	NSArray* const keys = @[ @"DocumentView Disable Bookmarks", @"DocumentView Disable Folding Arrows", breakpointsKey ];
	for(NSString* key in keys)
		[defaults removeObjectForKey:key];

	OakDocumentView* view = [[OakDocumentView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
	CGFloat const width = [view widthForColumns:80];
	EXPECT([TitleOf(view, @selector(toggleBookmarks:)) isEqualToString:@"Hide Bookmarks"]);
	EXPECT([TitleOf(view, @selector(toggleFoldingArrows:)) isEqualToString:@"Hide Folding Arrows"]);
	EXPECT([TitleOf(view, @selector(toggleBreakpoints:)) isEqualToString:@"Show Breakpoints"]);

	[view toggleBookmarks:nil];
	[view toggleFoldingArrows:nil];
	EXPECT([view widthForColumns:80] < width);
	EXPECT([TitleOf(view, @selector(toggleBookmarks:)) isEqualToString:@"Show Bookmarks"]);
	EXPECT([TitleOf(view, @selector(toggleFoldingArrows:)) isEqualToString:@"Show Folding Arrows"]);

	// New views take the choice.
	OakDocumentView* other = [[OakDocumentView alloc] initWithFrame:view.frame];
	EXPECT(!other.showsBookmarks && !other.showsFoldingArrows);

	[view toggleBookmarks:nil];
	[view toggleFoldingArrows:nil];
	EXPECT([view widthForColumns:80] == width);

	// Shown without a debugger, and back to automatic
	[view toggleBreakpoints:nil];
	EXPECT([view widthForColumns:80] > width);
	[view toggleBreakpoints:nil];
	EXPECT([view widthForColumns:80] == width);
	EXPECT(![defaults objectForKey:breakpointsKey]);
	view.showsBreakpoints = YES;
	EXPECT([view widthForColumns:80] > width);

	// Hidden although there is a debugger, and back to automatic
	[view toggleBreakpoints:nil];
	EXPECT([view widthForColumns:80] == width);
	view.showsBreakpoints = NO;
	view.showsBreakpoints = YES;
	EXPECT([view widthForColumns:80] == width);
	[view toggleBreakpoints:nil];
	EXPECT([view widthForColumns:80] > width);
	EXPECT(![defaults objectForKey:breakpointsKey]);

	for(NSString* key in keys)
		[defaults removeObjectForKey:key];
}

static void test_approval ()
{
	NSString* suiteName = NSUUID.UUID.UUIDString;
	NSUserDefaults* defaults = [[NSUserDefaults alloc] initWithSuiteName:suiteName];
	auto approval = [&](NSString* program, NSString* adapter, NSString* folder){
		DAPLaunchConfiguration* configuration = [[DAPLaunchConfiguration alloc] initWithDictionary:@{ @"name": @"a", @"type": @"t", @"program": program, @"args": @[ @"--wipe" ], @"initCommands": @[ @"shell ls" ] }];
		DebuggerApproval* res = [[DebuggerApproval alloc] initWithConfiguration:configuration resolved:configuration adapter:[[DAPAdapter alloc] initWithExecutable:adapter arguments:@[ @"-x" ]] workspaceFolder:folder];
		res.userDefaults = defaults;
		return res;
	};

	DebuggerApproval* first = approval(@"/p", @"/adapter", @"/work");
	EXPECT(!first.isGiven);
	for(NSString* text in @[ @"/p", @"/adapter -x", @"--wipe", @"shell ls" ])
		EXPECT([first.explanation containsString:text]);
	[first remember];
	EXPECT(approval(@"/p", @"/adapter", @"/work").isGiven);
	EXPECT(!approval(@"/q", @"/adapter", @"/work").isGiven);
	EXPECT(!approval(@"/p", @"/other", @"/work").isGiven);
	EXPECT(!approval(@"/p", @"/adapter", @"/elsewhere").isGiven);
	[defaults removePersistentDomainForName:suiteName];
}

static void test_console ()
{
	DebuggerConsoleView* console = [[DebuggerConsoleView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
	[console appendOutput:@"\x1b[31mred\x1b[0m\r\n\x1b]0;title\x07tab\there\n" category:@"stdout"];
	[console flush];
	EXPECT([console.text isEqualToString:@"red\ntab\there\n"]);

	NSString* line = [[@"" stringByPaddingToLength:999 withString:@"x" startingAtIndex:0] stringByAppendingString:@"\n"];
	for(NSUInteger i = 0; i < 1000; ++i)
		[console appendOutput:line category:@"stdout"];
	[console flush];
	EXPECT(console.text.length > 100000 && console.text.length <= 200000);

	__block NSString* evaluated;
	console.evaluateHandler    = ^(NSString* expression){ evaluated = expression; };
	console.acceptsExpressions = YES;
	console.inputField.stringValue = @" a + b ";
	[console.inputField sendAction:console.inputField.action to:console.inputField.target];
	EXPECT([evaluated isEqualToString:@"a + b"]);
}

static void test_session ()
{
	Host* host = [Host new];
	DebuggerController* debugger = host.debugger;
	BOOL enabled;

	// Without launch.json nothing starts, and no file is made unasked.
	[debugger debugStartOrContinue:nil];
	[host answerAlert:NSAlertSecondButtonReturn];
	EXPECT(![NSFileManager.defaultManager fileExistsAtPath:[DAPLaunchConfiguration pathForWorkspaceFolder:host.folder]]);

	[host writeFakeConfiguration:@"normal"];
	EXPECT(debugger.showsBreakpoints);
	for(NSString* line in @[ @"3", @"20" ])
	{
		host.documentView.textView.selectionString = line;
		[host.documentView toggleBreakpoint:nil];
	}

	// Not approved
	[debugger debugStartOrContinue:nil];
	[host answerAlert:NSAlertSecondButtonReturn];
	EXPECT(DAPSession.activeSessions.count == 0 && !debugger.panelVisible);

	[debugger debugStartOrContinue:nil];
	[host answerAlert:NSAlertFirstButtonReturn];
	EXPECT(DAPSession.activeSessions.count == 1 && debugger.panelVisible);
	EXPECT(WaitUntil(^{ return BOOL(host.shown.count == 1); }));
	EXPECT([host.shown.lastObject isEqualToString:@"prog.c:4"]);
	EXPECT([host.executionLines isEqual:@[ @3 ]]);
	EXPECT([[DebuggerBreakpoints.sharedInstance linesForPath:host.source] isEqual:(@[ @4, @20 ])]); // 3 was moved
	EXPECT([host.console containsString:@"prog.c:3 was moved to line 4"]);
	EXPECT([host.console containsString:@"Settings without effect in TextMate: preLaunchTask"]);

	NSOutlineView* variables = Find(debugger.panelView, NSOutlineView.class, @"Variables");
	EXPECT(WaitUntil(^{ return BOOL(variables.numberOfRows == 502); })); // the scope, 500 children, and a note
	EXPECT(((NSOutlineView*)Find(debugger.panelView, NSOutlineView.class, @"Call Stack")).numberOfRows == 4);

	EXPECT(host.isPaused);
	[debugger debugStepOver:nil];
	[host titleOf:@selector(debugStepOver:) enabled:&enabled];
	EXPECT(!enabled && host.executionLines.count == 0);
	EXPECT(WaitUntil(^{ return BOOL(host.shown.count == 2 && host.isPaused); }));

	// Only one at a time
	Host* second = [Host new];
	[second writeFakeConfiguration:@"normal"];
	[second.debugger debugStartOrContinue:nil];
	[second answerAlert:NSAlertFirstButtonReturn];
	EXPECT(DAPSession.activeSessions.count == 1);
	[second close]; // also removes the breakpoints, which all windows share
	EXPECT(DAPSession.activeSessions.count == 1);
	host.documentView.textView.selectionString = @"3";
	[host.documentView toggleBreakpoint:nil];

	[debugger debugStop:nil];
	EXPECT(WaitUntil(^{ return BOOL(DAPSession.activeSessions.count == 0); }));
	EXPECT(host.executionLines.count == 0);
	EXPECT([host.console containsString:@"The debugging session has ended."]);

	// Approved before, so no question. A breakpoint is rejected.
	host.documentView.textView.selectionString = @"1";
	[debugger debugStartOrContinue:nil];
	EXPECT(host.alert == nil);
	EXPECT(WaitUntil(^{ return BOOL(host.shown.count == 3); }));

	[host close]; // ends the session
}

static void test_failure ()
{
	Host* host = [Host new];
	[host writeFakeConfiguration:@"exit-at-once"];
	[host.debugger debugStartOrContinue:nil];
	[host answerAlert:NSAlertFirstButtonReturn];
	EXPECT(WaitUntil(^{ return [host.console containsString:@"cannot start"]; }));
	EXPECT(DAPSession.activeSessions.count == 0);

	for(NSDictionary* settings in @[ @{ }, @{ @"type": @"lldb-dap", @"program": @"${input:program}" }, @{ @"debugAdapter": @"no-such-adapter" } ])
	{
		[host writeConfiguration:settings];
		[host.debugger debugStartOrContinue:nil];
		[host answerAlert:NSAlertFirstButtonReturn]; // dismisses the message
		EXPECT(DAPSession.activeSessions.count == 0);
	}
	[host close];
}

static void test_dock ()
{
	Host* host = [Host new];
	CGFloat const height = NSHeight(host.documentView.frame);
	EXPECT(height == NSHeight(host.dockView.bounds));
	[host.debugger toggleDebuggerPanel:nil];
	[host.window layoutIfNeeded];
	EXPECT(NSHeight(host.debugger.panelView.frame) >= 120);
	EXPECT(!host.documentView.translatesAutoresizingMaskIntoConstraints && !host.debugger.panelView.translatesAutoresizingMaskIntoConstraints);
	EXPECT(NSWidth(host.debugger.panelView.frame) == NSWidth(host.dockView.bounds));
	EXPECT(NSWidth(((NSView*)Find(host.debugger.panelView, NSOutlineView.class, @"Call Stack")).enclosingScrollView.frame) >= 200);
	EXPECT(NSWidth(((NSView*)Find(host.debugger.panelView, NSOutlineView.class, @"Variables")).enclosingScrollView.frame) >= 240);
	EXPECT(NSHeight(host.documentView.frame) + NSHeight(host.debugger.panelView.frame) < NSHeight(host.dockView.bounds) + 1);

	// Drag the divider up by 50 points, and then beyond the limits. No mouse up, which would save the height.
	auto event = [&](NSEventType type, CGFloat y){
		return [NSEvent mouseEventWithType:type location:NSMakePoint(50, y) modifierFlags:0 timestamp:0 windowNumber:host.window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
	};
	CGFloat const panelHeight = NSHeight(host.debugger.panelView.frame);
	EXPECT([host.dockView hitTest:NSMakePoint(50, panelHeight + 1)] == host.dockView);
	EXPECT([host.dockView hitTest:NSMakePoint(50, panelHeight + 20)] != host.dockView);
	[host.dockView mouseDown:event(NSEventTypeLeftMouseDown, panelHeight)];
	for(auto const& [y, expected] : std::vector<std::pair<CGFloat, CGFloat>>{ { panelHeight + 50, panelHeight + 50 }, { -100, 120 }, { 5000, height - 101 } })
	{
		[host.dockView mouseDragged:event(NSEventTypeLeftMouseDragged, y)];
		[host.window layoutIfNeeded];
		EXPECT(std::abs(NSHeight(host.debugger.panelView.frame) - expected) <= 1);
	}

	[host.debugger toggleDebuggerPanel:nil];
	[host.window layoutIfNeeded];
	EXPECT(NSHeight(host.documentView.frame) == height);

	// Menu items reach the controller through the window.
	EXPECT([host.window tryToPerform:@selector(toggleDebuggerPanel:) with:nil] && host.debugger.panelVisible);
	[host close];
}

// =============
// = Snapshots =
// =============

static void Snapshot (NSWindow* window, NSView* view, NSString* name)
{
	for(NSAppearanceName appearance in @[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ])
	{
		window.appearance = [NSAppearance appearanceNamed:appearance];
		[view layoutSubtreeIfNeeded];
		[view displayIfNeeded];
		NSBitmapImageRep* bitmap = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
		[NSGraphicsContext saveGraphicsState];
		NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
		[window.effectiveAppearance performAsCurrentDrawingAppearance:^{
			[NSColor.windowBackgroundColor setFill];
			NSRectFill(view.bounds);
		}];
		[NSGraphicsContext restoreGraphicsState];
		[view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
		NSString* file = [NSString stringWithFormat:@"%s/%@-%@.png", getenv("DEBUGGER_SNAPSHOT_DIR"), name, appearance == NSAppearanceNameAqua ? @"light" : @"dark"];
		[[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{ }] writeToFile:file atomically:YES];
	}
	window.appearance = nil;
}

static void make_snapshots ()
{
	Host* host = [Host new];
	NSString* program = [@[
		@"#include <stdio.h>", @"", @"struct point { int x, y; const char* name; };", @"",
		@"static int add (struct point p, int* counts)", @"{",
		@"	int sum = p.x + p.y;", @"	counts[0] += sum;", @"	return sum;", @"}", @"",
		@"int main (int argc, char** argv)", @"{", @"	int counts[3] = { 1, 2, 3 };",
		@"	struct point p = { 3, 4, \"corner\" };", @"	printf(\"starting\\n\");", @"	fflush(stdout);", @"	printf(\"%d\\n\", add(p, counts));", @"	return 0;", @"}", @"",
	] componentsJoinedByString:@"\n"];
	host.documentView.document = nil;
	[program writeToFile:host.source atomically:YES encoding:NSUTF8StringEncoding error:nil];
	NSTask* task = [NSTask launchedTaskWithLaunchPath:@"/usr/bin/clang" arguments:@[ @"-g", @"-O0", @"-o", [host.folder stringByAppendingPathComponent:@"prog"], host.source ]];
	[task waitUntilExit];

	[host showDocument:host.source];
	[host writeConfiguration:@{ @"type": @"lldb-dap", @"cwd": @"${workspaceFolder}", @"args": @[ @"--verbose" ], @"preLaunchTask": @"build" }];
	for(NSString* line in @[ @"7", @"12", @"100" ])
	{
		host.documentView.textView.selectionString = line;
		[host.documentView toggleBreakpoint:nil];
	}
	[host.debugger debugStartOrContinue:nil];
	[host.alert layout];
	Snapshot(host.alert.window, host.alert.window.contentView, @"approval");
	[host answerAlert:NSAlertFirstButtonReturn];

	NSOutlineView* variables = Find(host.debugger.panelView, NSOutlineView.class, @"Variables");
	for(NSUInteger stop = 1; stop <= 2; ++stop)
	{
		EXPECT(WaitUntil(^{ return BOOL(host.shown.count == stop && variables.numberOfRows > 3); }, 30));
		if(stop == 1)
			[host.debugger debugStartOrContinue:nil];
	}
	NSInteger const point = 1;
	[variables expandItem:[variables itemAtRow:point]];
	EXPECT(WaitUntil(^{ return BOOL(variables.numberOfRows > 6); }));
	DebuggerConsoleView* console = Find(host.debugger.panelView, DebuggerConsoleView.class);
	console.inputField.stringValue = @"p.x * 10";
	[console.inputField sendAction:console.inputField.action to:console.inputField.target];
	WaitUntil(^{ return [host.console containsString:@"30"]; });
	WaitUntil(^{ return NO; }, 0.3);
	[console flush];
	Snapshot(host.window, host.dockView, @"paused");
	EXPECT(![host.console containsString:@"prog.c:7 is not active"]);
	[host.debugger debugStartOrContinue:nil];
	EXPECT(WaitUntil(^{ return BOOL(DAPSession.activeSessions.count == 0); }));
	WaitUntil(^{ return NO; }, 0.2);
	Snapshot(host.window, host.dockView, @"ended");
	[host close];
}

int main (int argc, char const* argv[])
{
	@autoreleasepool {
		[NSApplication sharedApplication];
		if(getenv("DEBUGGER_SNAPSHOT_DIR"))
			return make_snapshots(), Failures ? 1 : 0;

		std::pair<char const*, void(*)()> const tests[] = {
			{ "breakpoints", test_breakpoints }, { "gutter columns", test_gutter_columns }, { "approval", test_approval }, { "console", test_console },
			{ "session", test_session }, { "failure", test_failure }, { "dock", test_dock },
		};
		for(auto const& test : tests)
		{
			NSUInteger const before = Failures;
			@autoreleasepool { test.second(); }
			EXPECT(WaitUntil(^{ return BOOL(DAPSession.activeSessions.count == 0); })); // closing the window ends them
			fprintf(stderr, "%s: %s\n", test.first, Failures == before ? "passed" : "FAILED");
		}
		return Failures ? 1 : 0;
	}
}
