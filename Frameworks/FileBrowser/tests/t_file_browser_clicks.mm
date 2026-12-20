#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import <Preferences/Keys.h>
#import "FileBrowserClickRecorder.h"

static NSEventModifierFlags const kOption = NSEventModifierFlagOption;

static void on_main (void(^block)(void))
{
	dispatch_sync(dispatch_get_main_queue(), block);
}

static BOOL wait_for (BOOL(^condition)(void))
{
	for(int i = 0; i < 500; ++i)
	{
		__block BOOL done = NO;
		on_main(^{ done = condition(); });
		if(done)
			return YES;
		usleep(10000);
	}
	return NO;
}

static NSInteger row_named (NSOutlineView* outlineView, NSString* name)
{
	for(NSInteger row = 0; row < outlineView.numberOfRows; ++row)
	{
		if([((FileItem*)[outlineView itemAtRow:row]).URL.lastPathComponent isEqualToString:name])
			return row;
	}
	return -1;
}

// Makes NSApp.currentEvent the one that ends a click.
static void set_current_event (NSOutlineView* outlineView, NSEventModifierFlags flags, NSInteger count)
{
	NSEvent* event = [NSEvent mouseEventWithType:NSEventTypeLeftMouseUp location:NSZeroPoint modifierFlags:flags timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:outlineView.window.windowNumber context:nil eventNumber:0 clickCount:count pressure:0];
	[NSApp postEvent:event atStart:YES];
	[NSApp nextEventMatchingMask:NSEventMaskLeftMouseUp untilDate:nil inMode:NSDefaultRunLoopMode dequeue:YES];
}

// What a table view does for a click, without tracking the mouse of whoever runs
// the test: select the row, then send the action, or for a second click the double action.
static void click (NSOutlineView* outlineView, NSString* name, NSEventModifierFlags flags, NSInteger count = 1)
{
	NSInteger const row = row_named(outlineView, name);
	[outlineView selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
	set_current_event(outlineView, flags, count);
	((ClickTestOutlineView*)outlineView).testClickedRow = row;
	[NSApp sendAction:count == 1 ? outlineView.action : outlineView.doubleAction to:outlineView.target from:outlineView];
	((ClickTestOutlineView*)outlineView).testClickedRow = -1;
}

static void double_click (NSOutlineView* outlineView, NSString* name, NSEventModifierFlags flags)
{
	click(outlineView, name, flags, 1);
	click(outlineView, name, flags, 2);
}

static void select_names (NSOutlineView* outlineView, NSArray<NSString*>* names)
{
	NSMutableIndexSet* rows = [NSMutableIndexSet indexSet];
	for(NSString* name in names)
		[rows addIndex:row_named(outlineView, name)];
	[outlineView selectRowIndexes:rows byExtendingSelection:NO];
}

static NSMenuItem* other_pane_item (FileBrowserViewController* browser)
{
	NSMenu* menu = browser.outlineView.menu;
	[browser menuNeedsUpdate:menu];
	return [menu itemWithTitle:@"Open in Other Pane"];
}

static std::string take_log (FileBrowserClickRecorder* recorder)
{
	std::string const res = [recorder.log componentsJoinedByString:@"; "].UTF8String;
	[recorder.log removeAllObjects];
	return res;
}

void test_option_click_opens_in_other_pane ()
{
	NSString* folder = [NSTemporaryDirectory().stringByResolvingSymlinksInPath stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
	NSFileManager* fm = NSFileManager.defaultManager;
	for(NSString* dir in @[ @"folder/nested", @"pack.rtfd" ])
		OAK_ASSERT([fm createDirectoryAtPath:[folder stringByAppendingPathComponent:dir] withIntermediateDirectories:YES attributes:nil error:nil]);
	for(NSString* file in @[ @"a.txt", @"b.txt", @"c.txt", @"image.tmbinary", @"folder/nested/deep.txt" ])
		OAK_ASSERT([@"text\n" writeToFile:[folder stringByAppendingPathComponent:file] atomically:YES encoding:NSUTF8StringEncoding error:nil]);
	OAK_ASSERT([@"binary = \"*.tmbinary\"\n" writeToFile:[folder stringByAppendingPathComponent:@".tm_properties"] atomically:YES encoding:NSUTF8StringEncoding error:nil]);
	OAK_ASSERT([fm createSymbolicLinkAtPath:[folder stringByAppendingPathComponent:@"link"] withDestinationPath:@"folder" error:nil]);

	FileBrowserClickRecorder* recorder = [[FileBrowserClickRecorder alloc] init];
	__block FileBrowserViewController* browser;
	__block NSWindow* window;
	__block NSOutlineView* outlineView;
	__block IMP openURL;
	NSURL* const folderURL = [NSURL fileURLWithPath:folder isDirectory:YES];
	Method const openMethod = class_getInstanceMethod(NSWorkspace.class, @selector(openURL:));

	void (^setSingleClickToOpen)(BOOL) = ^(BOOL flag){
		[NSUserDefaults.standardUserDefaults registerDefaults:@{ kUserDefaultsFileBrowserSingleClickToOpenKey: @(flag), kUserDefaultsFileBrowserOpenAnimationDisabled: @YES }];
	};

	on_main(^{
		[NSApplication sharedApplication];
		setSingleClickToOpen(NO);
		openURL = method_setImplementation(openMethod, imp_implementationWithBlock(^BOOL(id, NSURL* url){
			[recorder.log addObject:[@"application: " stringByAppendingString:url.lastPathComponent]];
			return YES;
		}));

		browser = [[FileBrowserViewController alloc] init];
		browser.delegate = recorder;
		window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 600) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
		window.releasedWhenClosed = NO;
		window.contentView = browser.view;
		outlineView = browser.outlineView;
		object_setClass(outlineView, ClickTestOutlineView.class);
		[browser goToURL:folderURL];
	});
	OAK_ASSERT(wait_for(^BOOL{ return row_named(outlineView, @"image.tmbinary") != -1 && row_named(outlineView, @"link") != -1; }));

	// Exceptions can’t leave a block on the main queue, so collect what went wrong.
	NSMutableArray<NSString*>* failures = [NSMutableArray array];
	on_main(^{
		auto const check = [=](char const* what, std::string const& expected) {
			std::string const actual = take_log(recorder);
			if(actual != expected)
				[failures addObject:[NSString stringWithFormat:@"%s: expected “%s”, got “%s”", what, expected.c_str(), actual.c_str()]];
		};

		[window.contentView layoutSubtreeIfNeeded];
		for(BOOL singleClickToOpen : { NO, YES })
		{
			setSingleClickToOpen(singleClickToOpen);
			click(outlineView, @"a.txt", 0);
			check("plain click", singleClickToOpen ? "active: a.txt" : "");
			click(outlineView, @"a.txt", kOption);
			check("option-click", "other: a.txt");
			double_click(outlineView, @"b.txt", kOption);
			check("option-double-click", "other: b.txt");
			double_click(outlineView, @"b.txt", kOption);
			check("same option-double-click again", "other: b.txt");
			click(outlineView, @"b.txt", kOption);
			click(outlineView, @"b.txt", 0, 2);
			check("option released before the second click", "other: b.txt");
			click(outlineView, @"image.tmbinary", kOption);
			check("binary file", "application: image.tmbinary");
			double_click(outlineView, @"image.tmbinary", kOption);
			check("binary file, double-click", "application: image.tmbinary");

			for(NSEventModifierFlags flags : { NSEventModifierFlagShift, NSEventModifierFlagCommand, NSEventModifierFlagControl })
			{
				click(outlineView, @"c.txt", kOption|flags);
				std::string const log = take_log(recorder);
				if(log.find("other") != std::string::npos)
					[failures addObject:[NSString stringWithFormat:@"other modifiers: %s", log.c_str()]];
			}

			for(NSString* name in @[ @"folder", @"pack.rtfd", @"link" ])
			{
				click(outlineView, name, kOption);
				check("folder, package or link", "");
			}
		}
		setSingleClickToOpen(NO);

		double_click(outlineView, @"c.txt", 0);
		check("plain double-click", "active: c.txt");

		// The menu item opens the files, in one go.
		select_names(outlineView, @[ @"a.txt", @"c.txt", @"folder", @"image.tmbinary" ]);
		NSMenuItem* item = other_pane_item(browser);
		if(!item || ![browser validateMenuItem:item] || item.hidden)
			[failures addObject:@"menu item not enabled"];
		[NSApp sendAction:item.action to:item.target from:item];
		check("menu item", "other: a.txt c.txt");

		// The right-clicked file is the one to select.
		((ClickTestOutlineView*)outlineView).testClickedRow = row_named(outlineView, @"a.txt");
		[NSApp sendAction:item.action to:item.target from:item];
		check("menu item, right-clicked file", "other: c.txt a.txt");
		((ClickTestOutlineView*)outlineView).testClickedRow = -1;

		for(NSArray* names in @[ @[ ], @[ @"folder" ], @[ @"pack.rtfd" ], @[ @"link" ], @[ @"image.tmbinary" ] ])
		{
			select_names(outlineView, names);
			if([browser validateMenuItem:other_pane_item(browser)])
				[failures addObject:[@"menu item enabled for " stringByAppendingString:[names componentsJoinedByString:@" "]]];
		}

		// The disclosure triangle still expands all levels.
		NSInteger const row = row_named(outlineView, @"folder");
		NSRect const triangle = [outlineView convertRect:[outlineView frameOfOutlineCellAtRow:row] toView:nil];
		NSView* button = [window.contentView.superview hitTest:NSMakePoint(NSMidX(triangle), NSMidY(triangle))];
		if(![button isKindOfClass:NSButton.class])
			[failures addObject:[@"no disclosure triangle but " stringByAppendingString:button.className ?: @"nil"]];
		set_current_event(outlineView, kOption, 1);
		[(NSButton*)button sendAction:((NSButton*)button).action to:((NSButton*)button).target];
		check("disclosure triangle", "");
	});
	OAK_MASSERT([failures componentsJoinedByString:@"\n"].UTF8String, failures.count == 0);
	OAK_ASSERT(wait_for(^BOOL{ return row_named(outlineView, @"deep.txt") != -1; }));

	// An option-double-click shows packages and links to folders in the file browser, as before.
	for(NSString* name in @[ @"pack.rtfd", @"link" ])
	{
		on_main(^{ double_click(outlineView, name, kOption); });
		NSString* const target = [name isEqualToString:@"link"] ? @"folder" : name;
		OAK_MASSERT(name.UTF8String, wait_for(^BOOL{ return [browser.URL.lastPathComponent isEqualToString:target]; }));
		on_main(^{ [browser goToURL:folderURL]; });
		OAK_ASSERT(wait_for(^BOOL{ return row_named(outlineView, @"a.txt") != -1; }));
	}

	on_main(^{
		method_setImplementation(openMethod, openURL);
		[window close];
	});
	OAK_ASSERT_EQ(take_log(recorder), "");
	OAK_ASSERT([fm removeItemAtPath:folder error:nil]);
}
