// Replaces CocoaDialog 2 in the Bundle Support bundle, for the dialogs that the default
// bundles use: msgbox, ok-msgbox, yesno-msgbox, fileselect and progressbar.
//
// For any other it runs the original, which is kept next to it, and needs Rosetta.

#import <AppKit/AppKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <mach-o/dyld.h>

static char const* const kOriginalSuffix = "-intel"; // also in BundleTools.mm

// Options that take a value; the rest are flags. As with the original, unknown ones are ignored.
static NSSet<NSString*>* OptionsWithValue ()
{
	return [NSSet setWithArray:@[
		@"title", @"text", @"informative-text", @"button1", @"button2", @"button3", @"icon", @"icon-file", @"timeout",
		@"width", @"height", @"posX", @"posY", @"percent", @"with-directory", @"with-file",
	]];
}

@interface Options : NSObject
@property (nonatomic, readonly) NSMutableDictionary<NSString*, NSString*>* values;
@property (nonatomic, readonly) NSMutableSet<NSString*>* flags;
@property (nonatomic, readonly) NSMutableArray<NSString*>* extensions;
@end

@implementation Options
- (instancetype)initWithArguments:(NSArray<NSString*>*)arguments
{
	if(self = [super init])
	{
		_values     = [NSMutableDictionary dictionary];
		_flags      = [NSMutableSet set];
		_extensions = [NSMutableArray array];

		NSSet* const withValue = OptionsWithValue();
		for(NSUInteger i = 0; i < arguments.count; ++i)
		{
			if(![arguments[i] hasPrefix:@"--"])
				continue;

			NSString* const name = [arguments[i] substringFromIndex:2];
			if([name isEqualToString:@"with-extensions"])
			{
				while(i + 1 < arguments.count && ![arguments[i+1] hasPrefix:@"--"])
				{
					NSString* extension = arguments[++i];
					[_extensions addObject:[extension hasPrefix:@"."] ? [extension substringFromIndex:1] : extension];
				}
			}
			else if([withValue containsObject:name] && i + 1 < arguments.count)
				_values[name] = arguments[++i];
			else
				[_flags addObject:name];
		}
	}
	return self;
}
@end

static void PrintLine (NSString* str, Options* options)
{
	printf("%s%s", str.UTF8String, [options.flags containsObject:@"no-newline"] ? "" : "\n");
	fflush(stdout);
}

static int RunMessageBox (Options* options, NSArray<NSString*>* buttons)
{
	if(buttons.count == 0)
	{
		fprintf(stderr, "CocoaDialog: Must supply at least --button1\n");
		return EXIT_FAILURE;
	}

	NSAlert* alert = [[NSAlert alloc] init];
	alert.messageText     = options.values[@"text"] ?: @"";
	alert.informativeText = options.values[@"informative-text"] ?: @"";
	alert.window.title    = options.values[@"title"] ?: @"";
	for(NSString* title in buttons)
		[alert addButtonWithTitle:title];
	if([options.flags containsObject:@"float"])
		alert.window.level = NSFloatingWindowLevel;

	double const timeout = options.values[@"timeout"].doubleValue;
	if(timeout > 0)
	{
		NSTimer* timer = [NSTimer timerWithTimeInterval:timeout repeats:NO block:^(NSTimer*){ [NSApp abortModal]; }];
		[NSRunLoop.mainRunLoop addTimer:timer forMode:NSModalPanelRunLoopMode];
	}

	[NSApp activateIgnoringOtherApps:YES];
	NSModalResponse const response = [alert runModal];

	BOOL const asString = [options.flags containsObject:@"string-output"];
	if(response < NSAlertFirstButtonReturn)
	{
		PrintLine(asString ? @"timeout" : @"0", options);
	}
	else
	{
		NSUInteger const index = response - NSAlertFirstButtonReturn;
		PrintLine(asString ? buttons[index] : @(index + 1).stringValue, options);
	}
	return EXIT_SUCCESS;
}

static int RunFileSelect (Options* options)
{
	NSOpenPanel* panel = [NSOpenPanel openPanel];
	panel.title                   = options.values[@"title"] ?: @"";
	panel.message                 = options.values[@"text"] ?: @"";
	panel.canChooseFiles          = ![options.flags containsObject:@"select-only-directories"];
	panel.canChooseDirectories    = !panel.canChooseFiles || [options.flags containsObject:@"select-directories"];
	panel.allowsMultipleSelection = [options.flags containsObject:@"select-multiple"];
	panel.treatsFilePackagesAsDirectories = [options.flags containsObject:@"packages-as-directories"];

	if(NSString* directory = options.values[@"with-directory"]; directory.length)
		panel.directoryURL = [NSURL fileURLWithPath:directory];

	NSMutableArray<UTType*>* types = [NSMutableArray array];
	for(NSString* extension in options.extensions)
	{
		if(UTType* type = [UTType typeWithFilenameExtension:extension])
			[types addObject:type];
	}
	if(types.count)
		panel.allowedContentTypes = types;

	[NSApp activateIgnoringOtherApps:YES];
	if([panel runModal] == NSModalResponseOK)
	{
		for(NSURL* url in panel.URLs)
			printf("%s\n", url.fileSystemRepresentation);
	}
	return EXIT_SUCCESS;
}

// Each line on stdin is «percent» «text», and the dialog goes away at the end of input.
static int RunProgressBar (Options* options)
{
	NSProgressIndicator* bar = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
	bar.indeterminate = [options.flags containsObject:@"indeterminate"];
	bar.doubleValue   = options.values[@"percent"].doubleValue;
	if(bar.indeterminate)
		[bar startAnimation:nil];

	NSTextField* label = [NSTextField labelWithString:options.values[@"text"] ?: @""];
	label.lineBreakMode = NSLineBreakByTruncatingMiddle;

	NSStackView* stack = [NSStackView stackViewWithViews:@[ label, bar ]];
	stack.orientation = NSUserInterfaceLayoutOrientationVertical;
	stack.alignment   = NSLayoutAttributeLeading;
	stack.edgeInsets  = NSEdgeInsetsMake(16, 20, 16, 20);

	double const width = options.values[@"width"].doubleValue ?: 400;
	[stack.widthAnchor constraintEqualToConstant:width].active = YES;
	[label setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];

	NSWindow* window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, width, 80) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
	window.title       = options.values[@"title"] ?: @"";
	window.contentView = stack;
	if([options.flags containsObject:@"float"])
		window.level = NSFloatingWindowLevel;
	[window setContentSize:stack.fittingSize];
	[window center];
	[window orderFrontRegardless];

	dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
		char* line  = nullptr;
		size_t size = 0;
		while(getline(&line, &size, stdin) != -1)
		{
			NSString* const str = [@(line) ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet];
			NSRange const space = [str rangeOfString:@" "];
			double const percent  = str.doubleValue;
			NSString* const text  = space.location == NSNotFound ? nil : [str substringFromIndex:NSMaxRange(space)];
			dispatch_async(dispatch_get_main_queue(), ^{
				bar.doubleValue = percent;
				if(text.length)
					label.stringValue = text;
			});
		}
		free(line);
		dispatch_async(dispatch_get_main_queue(), ^{ exit(EXIT_SUCCESS); });
	});

	[NSApp run];
	return EXIT_SUCCESS;
}

static int RunOriginal (char* const argv[])
{
	char path[MAXPATHLEN];
	uint32_t size = sizeof(path);
	if(_NSGetExecutablePath(path, &size) == 0)
	{
		std::string const original = std::string(path) + kOriginalSuffix;
		if(access(original.c_str(), X_OK) == 0)
		{
			execv(original.c_str(), argv);
			perror("CocoaDialog: execv");
			return EXIT_FAILURE;
		}
	}
	fprintf(stderr, "CocoaDialog: ‘%s’ is not supported\n", argv[1] ?: "");
	return EXIT_FAILURE;
}

int main (int argc, char* const argv[])
{
	@autoreleasepool {
		NSArray<NSString*>* const arguments = NSProcessInfo.processInfo.arguments;
		NSString* const mode = argc > 1 ? arguments[1] : @"";
		if(![@[ @"msgbox", @"ok-msgbox", @"yesno-msgbox", @"fileselect", @"progressbar" ] containsObject:mode])
			return RunOriginal(argv);

		Options* options = [[Options alloc] initWithArguments:[arguments subarrayWithRange:NSMakeRange(2, arguments.count - 2)]];
		[NSApplication sharedApplication];
		NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;

		if([mode isEqualToString:@"fileselect"])
			return RunFileSelect(options);
		if([mode isEqualToString:@"progressbar"])
			return RunProgressBar(options);

		NSMutableArray<NSString*>* buttons = [NSMutableArray array];
		if([mode isEqualToString:@"msgbox"])
		{
			for(NSString* key in @[ @"button1", @"button2", @"button3" ])
			{
				if(NSString* title = options.values[key])
					[buttons addObject:title];
			}
		}
		else
		{
			[buttons addObjectsFromArray:[mode isEqualToString:@"ok-msgbox"] ? @[ @"Ok" ] : @[ @"Yes", @"No" ]];
			if(![options.flags containsObject:@"no-cancel"])
				[buttons addObject:@"Cancel"];
		}
		return RunMessageBox(options, buttons);
	}
}
