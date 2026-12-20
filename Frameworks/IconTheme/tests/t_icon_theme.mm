#import "../src/IconTheme.h"
#import "../src/IconThemeManager.h"
#import "../src/FileLanguages.h"
#import "../tests/TestUserDefaults.h"
#import <TMFileReference/TMFileReference.h>
#import <bundles/bundles.h>
#import <ns/ns.h>
#import <test/jail.h>

static NSString* const kRedSVG  = @"<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 16 16'><path fill='#f00' d='M0 0h16v16H0z'/></svg>";
static NSString* const kBlueSVG = @"<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 16 16'><path fill='#00f' d='M0 0h16v16H0z'/></svg>";
static NSString* const kThemeId = @"AAAAAAAA-0000-4000-8000-000000000001";

static NSDictionary* Definitions ()
{
	NSMutableDictionary* res = [NSMutableDictionary dictionary];
	for(NSString* name in @[ @"file", @"folder", @"js", @"test.js", @"package", @"gh", @"python", @"src", @"root" ])
		res[name] = @{ @"image": @"red.svg" };
	for(NSString* name in @[ @"file-light", @"js-light", @"open", @"src-open", @"file-hc" ])
		res[name] = @{ @"image": @"blue.svg" };
	res[@"mask"]    = @{ @"mask": @"red.svg" };
	res[@"outside"] = @{ @"image": @"../../../red.svg" };
	return res;
}

static NSDictionary* ThemePlist ()
{
	return @{
		@"name": @"Test Icons", @"uuid": kThemeId, @"definitions": Definitions(),
		@"languageScopes": @{ @"python": @[ @"source.python" ], @"broken": @[ @1 ] },
		@"associations": @{
			@"default": @{
				@"file": @"file", @"folder": @"folder", @"folderExpanded": @"open", @"rootFolder": @"root",
				@"fileNames": @{ @"package.js": @"package", @".github/config.js": @"gh" },
				@"fileExtensions": @{ @"js": @"js", @"test.js": @"test.js", @"mask": @"mask", @"bad": @3 },
				@"languageIds": @{ @"python": @"python" },
				@"folderNames": @{ @"src": @"src", @"lib": @"src" }, @"folderNamesExpanded": @{ @"src": @"src-open" },
			},
			@"light": @{ @"file": @"file-light", @"fileExtensions": @{ @"js": @"js-light" } },
			@"highContrast": @{ @"file": @"file-hc" },
		},
	};
}

static void WritePlist (id plist, std::string const& path)
{
	[NSFileManager.defaultManager createDirectoryAtPath:to_ns(path).stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
	[[NSPropertyListSerialization dataWithPropertyList:plist format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil] writeToFile:to_ns(path) atomically:YES];
}

static void CreateBundle (test::jail_t& jail)
{
	WritePlist(@{ @"name": @"Test", @"uuid": @"AAAAAAAA-0000-4000-8000-000000000002", @"vscodeExtension": @{ @"languages": @{ @"python": @"source.special" } } }, jail.path("Bundles/Test.tmbundle/info.plist"));
	WritePlist(@{ @"name": @"Special", @"uuid": @"AAAAAAAA-0000-4000-8000-000000000003", @"scopeName": @"source.special", @"fileTypes": @[ @"special" ], @"patterns": @[ ] }, jail.path("Bundles/Test.tmbundle/Syntaxes/Special.tmLanguage"));
	std::string const folder = "Bundles/Test.tmbundle/Icon Themes/Test.tmIconTheme/";
	WritePlist(ThemePlist(), jail.path(folder + "info.plist"));
	jail.set_content(folder + "red.svg", to_s(kRedSVG));
	jail.set_content(folder + "blue.svg", to_s(kBlueSVG));
	jail.set_content("Bundles/red.svg", to_s(kRedSVG));
}

static NSBitmapImageRep* Render (NSImage* image, NSAppearanceName appearance = NSAppearanceNameAqua, NSUInteger side = 16)
{
	NSBitmapImageRep* res = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nullptr pixelsWide:side pixelsHigh:side bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
	[[NSAppearance appearanceNamed:appearance] performAsCurrentDrawingAppearance:^{
		[NSGraphicsContext saveGraphicsState];
		NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:res];
		[image drawInRect:NSMakeRect(0, 0, side, side) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];
		[NSGraphicsContext restoreGraphicsState];
	}];
	return res;
}

static std::string ColorAt (NSBitmapImageRep* rep, NSUInteger x, NSUInteger y)
{
	NSColor* color = [rep colorAtX:x y:y];
	if(color.alphaComponent < 0.1)
		return "clear";
	CGFloat const r = color.redComponent, g = color.greenComponent, b = color.blueComponent;
	if(r > 0.8 && g > 0.8 && b > 0.8)
		return "white";
	if(r < 0.2 && g < 0.2 && b < 0.2)
		return "black";
	return r > 0.8 && g < 0.3 && b < 0.3 ? "red" : (b > 0.8 && r < 0.3 && g < 0.3 ? "blue" : "other");
}

static void LoadBundles (std::string const& path)
{
	plist::cache_t cache;
	auto index = create_bundle_index({ path }, cache);
	bundles::set_index(index.first, index.second);
}

// Tests run in parallel, while the bundle index and the icon provider are global.
static void WithManager (void(^block)(test::jail_t const& jail, IconThemeManager* manager))
{
	test::jail_t jail;
	CreateBundle(jail);
	dispatch_sync(dispatch_get_main_queue(), ^{
		@autoreleasepool {
			LoadBundles(jail.path("Bundles"));
			IconThemeManager* manager = [[IconThemeManager alloc] initWithUserDefaults:[[TestUserDefaults alloc] init]];
			[manager startUsingSelectedTheme];
			block(jail, manager);
			manager.selectedThemeIdentifier = nil;
		}
		bundles::set_index({ });
	});
}

void test_icon_for_file ()
{
	test::jail_t jail;
	CreateBundle(jail);
	IconTheme* theme = [IconTheme themeWithContentsOfFolder:to_ns(jail.path("Bundles/Test.tmbundle/Icon Themes/Test.tmIconTheme"))];
	OAK_ASSERT(theme != nil);

	auto icon = [&](NSString* name, NSString* language = nil, IconThemeVariant variant = IconThemeVariantDark, NSString* parent = @"x"){
		return to_s([theme iconForFile:name parentName:parent language:language variant:variant]);
	};

	OAK_ASSERT_EQ(icon(@"package.js"), "package");
	OAK_ASSERT_EQ(icon(@"PACKAGE.JS"), "package");
	OAK_ASSERT_EQ(icon(@"config.js"), "js");
	OAK_ASSERT_EQ(icon(@"config.js", nil, IconThemeVariantDark, @".github"), "gh");
	OAK_ASSERT_EQ(icon(@"a.test.js"), "test.js");
	OAK_ASSERT_EQ(icon(@"a.b.js"), "js");
	OAK_ASSERT_EQ(icon(@"js"), "file");
	OAK_ASSERT_EQ(icon(@"a.js", @"python"), "js");
	OAK_ASSERT_EQ(icon(@"a.py", @"python"), "python");
	OAK_ASSERT_EQ(icon(@"a.py", @"other"), "file");
	OAK_ASSERT_EQ(icon(@"a.bad"), "file"); // not a string
	OAK_ASSERT_EQ(icon(nil), "file");

	OAK_ASSERT_EQ(icon(@"a.js",      nil,       IconThemeVariantLight), "js-light");
	OAK_ASSERT_EQ(icon(@"a.test.js", nil,       IconThemeVariantLight), "test.js");
	OAK_ASSERT_EQ(icon(@"a.py",      @"python", IconThemeVariantLight), "python");
	OAK_ASSERT_EQ(icon(@"a.txt",     nil,       IconThemeVariantLight), "file-light");
	OAK_ASSERT_EQ(icon(@"a.js",      nil,       IconThemeVariantHighContrast), "js");
	OAK_ASSERT_EQ(icon(@"a.txt",     nil,       IconThemeVariantHighContrast), "file-hc");
}

void test_icon_for_folder ()
{
	test::jail_t jail;
	CreateBundle(jail);
	IconTheme* theme = [IconTheme themeWithContentsOfFolder:to_ns(jail.path("Bundles/Test.tmbundle/Icon Themes/Test.tmIconTheme"))];
	auto icon = [&](NSString* name, BOOL expanded, BOOL root = NO){
		return to_s([theme iconForFolder:name parentName:nil expanded:expanded root:root variant:IconThemeVariantLight]);
	};
	OAK_ASSERT_EQ(icon(@"foo", NO),  "folder");
	OAK_ASSERT_EQ(icon(@"foo", YES), "open");
	OAK_ASSERT_EQ(icon(@"Src", NO),  "src");
	OAK_ASSERT_EQ(icon(@"Src", YES), "src-open");
	OAK_ASSERT_EQ(icon(@"lib", YES), "open");
	OAK_ASSERT_EQ(icon(@"src", NO,  YES), "root");
	OAK_ASSERT_EQ(icon(@"src", YES, YES), "open");
}

void test_icon_theme_with_wrong_types ()
{
	test::jail_t jail;
	OAK_ASSERT([IconTheme themeWithContentsOfFolder:to_ns(jail.path("missing"))] == nil);
	WritePlist(@[ ], jail.path("a/info.plist"));
	OAK_ASSERT([IconTheme themeWithContentsOfFolder:to_ns(jail.path("a"))] == nil);
	WritePlist(@{ @"name": @"x", @"uuid": @"y", @"definitions": @[ ], @"associations": @{ @"default": @{ @"file": @[ ], @"fileNames": @"x" }, @"light": @1 }, @"languageScopes": @2 }, jail.path("b/info.plist"));
	IconTheme* theme = [IconTheme themeWithContentsOfFolder:to_ns(jail.path("b"))];
	OAK_ASSERT(theme != nil);
	OAK_ASSERT([theme iconForFile:@"x" parentName:@"y" language:@"z" variant:IconThemeVariantLight] == nil);
}

void test_file_languages ()
{
	FileLanguages* languages = [[FileLanguages alloc] initWithScopesForFileTypes:@{ @"py": @"source.python.django", @"html.erb": @"text.html.erb", @"erb": @"source.ruby", @"Makefile": @"source.makefile", @"json": @"source.json", @"x": @"source.unknown" }
	                                                          scopesForLanguages:@{ @"python": @[ @"source.python" ], @"erb": @[ @"text.html.erb" ], @"ruby": @[ @"source.ruby" ], @"makefile": @[ @"source.makefile" ], @"json": @[ @"source.json" ], @"jsonc": @[ @"source.json" ] }];
	OAK_ASSERT_EQ(to_s([languages languageForFileName:@"a.b.py"]), "python");
	OAK_ASSERT_EQ(to_s([languages languageForFileName:@"a.html.erb"]), "erb");
	OAK_ASSERT_EQ(to_s([languages languageForFileName:@"a.erb"]), "ruby");
	OAK_ASSERT_EQ(to_s([languages languageForFileName:@"Makefile"]), "makefile");
	OAK_ASSERT_EQ(to_s([languages languageForFileName:@"a.json"]), "json");
	OAK_ASSERT([languages languageForFileName:@"a.x"] == nil);
	OAK_ASSERT([languages languageForFileName:@"a.txt"] == nil);
}

void test_icon_theme_is_used_and_removed ()
{
	WithManager(^(test::jail_t const& jail, IconThemeManager* manager){
		OAK_ASSERT_EQ(manager.themes.count, 1);
		OAK_ASSERT(TMFileReference.iconProvider == nil);

		TMFileReference* ref = [TMFileReference fileReferenceWithURL:[NSURL fileURLWithPath:@"/tmp/no-such-folder/a.special" isDirectory:NO]];
		__block NSUInteger changes = 0;
		id observer = [NSNotificationCenter.defaultCenter addObserverForName:TMFileIconsDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification*){ ++changes; }];

		manager.selectedThemeIdentifier = kThemeId;
		OAK_ASSERT_EQ(changes, 1);
		OAK_ASSERT(TMFileReference.iconProvider != nil);
		OAK_ASSERT_EQ(ColorAt(Render([ref imageWithTraits:0]), 8, 8), "red"); // the language is that of the bundle’s grammar
		OAK_ASSERT_EQ(ColorAt(Render(TMFileReference.genericFileImage), 8, 8), "blue");

		// Uninstalled
		NSImage* before = [ref imageWithTraits:0];
		LoadBundles(jail.path("Empty"));
		OAK_ASSERT_EQ(changes, 2);
		OAK_ASSERT(manager.selectedThemeIdentifier == nil);
		OAK_ASSERT(TMFileReference.iconProvider == nil);
		OAK_ASSERT([ref imageWithTraits:0] != before);

		// Installed again
		LoadBundles(jail.path("Bundles"));
		OAK_ASSERT(TMFileReference.iconProvider != nil);
		[NSNotificationCenter.defaultCenter removeObserver:observer];
	});
}

void test_icon_images ()
{
	WithManager(^(test::jail_t const& jail, IconThemeManager* manager){
		manager.selectedThemeIdentifier = kThemeId;
		auto image = [](NSString* path, TMFileTraits traits = 0){
			return [TMFileReference.iconProvider imageForURL:[NSURL fileURLWithPath:path isDirectory:traits & TMFileTraitDirectory ? YES : NO] traits:traits];
		};

		// The same image has to follow the appearance, in both directions, and the resolution
		NSImage* js = image(@"/x/a.js");
		OAK_ASSERT_EQ(ColorAt(Render(js, NSAppearanceNameAqua), 8, 8), "blue");
		OAK_ASSERT_EQ(ColorAt(Render(js, NSAppearanceNameDarkAqua), 8, 8), "red");
		OAK_ASSERT_EQ(ColorAt(Render(js, NSAppearanceNameAqua), 8, 8), "blue");
		OAK_ASSERT_EQ(ColorAt(Render(js, NSAppearanceNameDarkAqua, 32), 31, 31), "red");
		OAK_ASSERT(image(@"/y/b.js") == js); // shared, so drawn once

		NSImage* mask = image(@"/x/a.mask");
		OAK_ASSERT_EQ(ColorAt(Render(mask, NSAppearanceNameAqua), 8, 8), "black");
		OAK_ASSERT_EQ(ColorAt(Render(mask, NSAppearanceNameDarkAqua), 8, 8), "white");

		OAK_ASSERT_EQ(ColorAt(Render(image(@"/x/foo", TMFileTraitDirectory)), 8, 8), "red");
		OAK_ASSERT_EQ(ColorAt(Render(image(@"/x/foo", TMFileTraitDirectory|TMFileTraitExpanded)), 8, 8), "blue");
		OAK_ASSERT(image(@"/x/Foo.app", TMFileTraitDirectory|TMFileTraitPackage) == nil);
		OAK_ASSERT(image(@"/Volumes/Foo", TMFileTraitDirectory) == nil);
		OAK_ASSERT(image(@"/Volumes/Foo/Bar", TMFileTraitDirectory) != nil);
		OAK_ASSERT([TMFileReference.iconProvider imageForURL:[NSURL URLWithString:@"computer:///"] traits:TMFileTraitDirectory] == nil);
	});
}

void test_icon_badges ()
{
	WithManager(^(test::jail_t const& jail, IconThemeManager* manager){
		manager.selectedThemeIdentifier = kThemeId;
		TMFileReference* ref = [TMFileReference fileReferenceWithURL:[NSURL fileURLWithPath:@"/tmp/no-such-folder/a.test.js" isDirectory:NO]];
		NSImage* plain = [ref imageWithTraits:0];
		OAK_ASSERT([ref imageWithTraits:0] == plain); // cached

		NSData* plainData = Render(plain).TIFFRepresentation;
		OAK_ASSERT(![Render([ref imageWithTraits:TMFileTraitSymbolicLink]).TIFFRepresentation isEqualToData:plainData]);

		// What has no icon in the theme gets the standard one, not that for other traits
		TMFileReference* app = [TMFileReference fileReferenceWithURL:[NSURL fileURLWithPath:@"/System/Applications/Calculator.app" isDirectory:YES]];
		NSBitmapImageRep* standard = Render([app imageWithTraits:TMFileTraitDirectory|TMFileTraitPackage]);
		OAK_ASSERT_EQ(ColorAt(Render([app imageWithTraits:TMFileTraitDirectory]), 8, 8), "red");
		OAK_ASSERT(ColorAt(standard, 8, 8) != "red" && ColorAt(standard, 8, 8) != "clear");

		ref.SCMStatus = scm::status::modified;
		OAK_ASSERT([ref imageWithTraits:0] != plain);
		OAK_ASSERT_EQ(ColorAt(Render([ref imageWithTraits:0]), 8, 8), "red");
		ref.SCMStatus = scm::status::deleted; // still the icon for its name
		OAK_ASSERT_EQ(ColorAt(Render([ref imageWithTraits:0]), 8, 8), "red");
	});
}

void test_icon_file_outside_of_theme ()
{
	test::jail_t jail;
	CreateBundle(jail);
	IconTheme* theme = [IconTheme themeWithContentsOfFolder:to_ns(jail.path("Bundles/Test.tmbundle/Icon Themes/Test.tmIconTheme"))];
	NSImage* image = [NSImage imageWithSize:NSMakeSize(16, 16) flipped:NO drawingHandler:^BOOL(NSRect rect){
		[theme drawIcon:@"outside" inRect:rect];
		[theme drawIcon:@"unknown" inRect:rect];
		return YES;
	}];
	OAK_ASSERT_EQ(ColorAt(Render(image), 8, 8), "clear");
}

void test_icon_from_font ()
{
	test::jail_t jail;
	WritePlist(@{ @"name": @"x", @"uuid": @"y", @"definitions": @{
		@"red":  @{ @"font": @"font-1", @"characters": @"\u2588", @"size": @100, @"color": @"#f00" }, // a full block, larger than the icon
		@"text": @{ @"font": @"font-1", @"characters": @"\u2588", @"size": @100 },
	} }, jail.path("info.plist"));
	[NSFileManager.defaultManager copyItemAtPath:@"/System/Library/Fonts/Menlo.ttc" toPath:to_ns(jail.path("font-1")) error:nil];

	IconTheme* theme = [IconTheme themeWithContentsOfFolder:to_ns(jail.path())];
	auto image = [&](NSString* icon){
		return [NSImage imageWithSize:NSMakeSize(16, 16) flipped:NO drawingHandler:^BOOL(NSRect rect){
			[theme drawIcon:icon inRect:rect];
			return YES;
		}];
	};
	NSBitmapImageRep* red = Render(image(@"red"));
	OAK_ASSERT_EQ(ColorAt(red, 8, 8), "red");
	OAK_ASSERT_EQ(ColorAt(red, 8, 1), "red");   // scaled to the height…
	OAK_ASSERT_EQ(ColorAt(red, 8, 14), "red");
	OAK_ASSERT_EQ(ColorAt(red, 0, 8), "clear"); // …and centered
	OAK_ASSERT_EQ(ColorAt(red, 15, 8), "clear");
	OAK_ASSERT_EQ(ColorAt(Render(image(@"text"), NSAppearanceNameAqua), 8, 8), "black");
	OAK_ASSERT_EQ(ColorAt(Render(image(@"text"), NSAppearanceNameDarkAqua), 8, 8), "white");
}
