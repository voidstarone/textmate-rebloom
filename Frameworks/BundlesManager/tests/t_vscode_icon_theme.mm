#import "../src/VSCodeExtension.h"
#import "../src/VSCodeIconTheme.h"
#import <AppKit/AppKit.h>
#import <ns/ns.h>
#import <test/jail.h>

static std::string const kSVG = "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 16 16'><path fill='#f00' d='M0 0h16v16H0z'/></svg>";

static std::string IconSVG (std::string const& content, std::string const& prefix = "")
{
	return prefix + "<svg xmlns='http://www.w3.org/2000/svg' xmlns:xlink='http://www.w3.org/1999/xlink' viewBox='0 0 16 16'>" + content + "</svg>";
}

static BOOL IsAccepted (std::string const& svg)
{
	return SelfContainedSVG([NSData dataWithBytes:svg.data() length:svg.size()]) != nil;
}

void test_icon_theme_self_contained_svg ()
{
	OAK_ASSERT(IsAccepted(kSVG));
	OAK_ASSERT(IsAccepted(IconSVG("<style>.a{fill:url(#g)}</style><linearGradient id='g'/><path class='a' fill=\"url('#g')\"/><use xlink:href='#g'/>")));
	OAK_ASSERT(IsAccepted(IconSVG("<image xlink:href='data:image/png;base64,AAAA'/>")));
	OAK_ASSERT(IsAccepted(IconSVG("", "\xEF\xBB\xBF<?xml version='1.0' encoding='utf-8'?>\n<!DOCTYPE svg PUBLIC '-//W3C//DTD SVG 1.1//EN' 'http://www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd'>")));

	OAK_ASSERT(!IsAccepted("<html/>"));
	OAK_ASSERT(!IsAccepted("<svg>"));
	OAK_ASSERT(!IsAccepted(""));
	OAK_ASSERT(!IsAccepted(IconSVG("<image xlink:href='http://example.com/a.png'/>")));
	OAK_ASSERT(!IsAccepted(IconSVG("<image href=' file:///etc/passwd'/>")));
	OAK_ASSERT(!IsAccepted(IconSVG("<image href='other.png'/>")));
	OAK_ASSERT(!IsAccepted(IconSVG("<image href='data:image/svg+xml;base64,AAAA'/>")));
	OAK_ASSERT(!IsAccepted(IconSVG("<use href='other.svg#a'/>")));
	OAK_ASSERT(!IsAccepted(IconSVG("<style>@import 'http://example.com/a.css';</style>")));
	OAK_ASSERT(!IsAccepted(IconSVG("<style><![CDATA[.a{fill:URL( http://example.com/a)}]]></style>")));
	OAK_ASSERT(!IsAccepted(IconSVG("<style>.a{fill:u\\72l(http://example.com/a)}</style>")));
	OAK_ASSERT(!IsAccepted(IconSVG("<path style='filter:url(\"http://example.com/a\")'/>")));
	OAK_ASSERT(!IsAccepted(IconSVG("<script>1</script>")));
	OAK_ASSERT(!IsAccepted(IconSVG("<g xml:base='http://example.com/'/>")));
	OAK_ASSERT(!IsAccepted(IconSVG("<image><set attributeName='href' to='http://example.com/'/></image>")));
	OAK_ASSERT(!IsAccepted(IconSVG("", "<?xml-stylesheet href='http://example.com/a.css'?>")));
	OAK_ASSERT(!IsAccepted(IconSVG("<text>&x;</text>", "<!DOCTYPE svg [<!ENTITY x SYSTEM 'file:///etc/passwd'>]>")));

	// Expands to 10^8 elements, and to itself
	std::string bomb = "<g id='a0'><path/></g>";
	for(int i = 1; i <= 8; ++i)
	{
		bomb += "<g id='a" + std::to_string(i) + "'>";
		for(int j = 0; j < 10; ++j)
			bomb += "<use href='#a" + std::to_string(i-1) + "'/>";
		bomb += "</g>";
	}
	OAK_ASSERT(!IsAccepted(IconSVG(bomb)));
	OAK_ASSERT(!IsAccepted(IconSVG("<g id='a'><use href='#a'/></g>")));
}

void test_icon_theme_svg_size ()
{
	std::string const svg = "<svg xmlns='http://www.w3.org/2000/svg' width='1em' height=\"1em\" viewBox='0 0 24 24'/>";
	NSData* data = SelfContainedSVG([NSData dataWithBytes:svg.data() length:svg.size()]);
	OAK_ASSERT_EQ([[NSImage alloc] initWithData:data].size.width, 24);
	OAK_ASSERT_EQ([[NSImage alloc] initWithData:data].size.height, 24);
}

static NSDictionary* ThemeIn (NSString* bundle, NSString** folder = nullptr)
{
	NSString* themes = [bundle stringByAppendingPathComponent:@"Icon Themes"];
	NSArray* names   = [NSFileManager.defaultManager contentsOfDirectoryAtPath:themes error:nil];
	OAK_ASSERT_EQ(names.count, 1);
	NSString* path = [themes stringByAppendingPathComponent:names.firstObject];
	if(folder)
		*folder = path;
	return [NSDictionary dictionaryWithContentsOfFile:[path stringByAppendingPathComponent:@"info.plist"]];
}

void test_icon_theme_conversion ()
{
	test::jail_t jail;
	jail.set_content("ext/package.json",
		R"JSON({ "name": "icons", "publisher": "Test", "engines": { "vscode": "*" }, "contributes": {)JSON"
		R"JSON("languages": [ { "id": "foo", "extensions": [ ".foo" ] } ], "grammars": [ { "language": "foo", "scopeName": "source.foo-script", "path": "./foo.json" } ],)JSON"
		R"JSON("productIconThemes": [ { "id": "p", "label": "P", "path": "./p.json" } ],)JSON"
		R"JSON("iconThemes": [ { "id": "a", "label": "Icons/../A", "path": "./themes/a.json" }, { "id": "b", "label": "B", "path": "../outside.json" } ] } })JSON");
	jail.set_content("ext/foo.json", R"JSON({ "patterns": [] })JSON");
	jail.set_content("ext/themes/a.json",
		"{ // comment\n"
		R"JSON("iconDefinitions": {)JSON"
		R"JSON("file": { "iconPath": "../images/a.svg" }, "same": { "iconPath": "../images/a.svg" }, "unused": { "iconPath": "../images/b.svg" },)JSON"
		R"JSON("up": { "iconPath": "../../outside.svg" }, "link": { "iconPath": "../images/link.svg" }, "remote": { "iconPath": "https://example.com/a.svg" },)JSON"
		R"JSON("evil": { "iconPath": "../images/evil.svg" }, "fake": { "iconPath": "../images/fake.png" }, "none": { "iconPath": "" }, "number": { "iconPath": 1 }, "char": { "fontCharacter": "\\E001" } },)JSON"
		R"JSON("file": "file", "folder": "missing", "folderExpanded": 7,)JSON"
		R"JSON("fileExtensions": { "FOO": "same", "up": "up", "link": "link", "remote": "remote", "evil": "evil", "fake": "fake", "none": "none", "number": "number", "char": "char" },)JSON"
		R"JSON("fileNames": [ "x" ], "languageIds": { "foo": "file", "json": "same", "javascriptreact": "file", "un known": "file" }, "light": { "file": "same" }, "highContrast": null, "fonts": [ 1, { "id": "x", "src": [ { "path": "../images/a.svg" } ] } ],)JSON"
		"}");
	jail.set_content("outside.json", "{ \"iconDefinitions\": { \"a\": { \"iconPath\": \"ext/images/a.svg\" } }, \"file\": \"a\" }");
	jail.set_content("outside.svg", kSVG);
	jail.set_content("ext/images/a.svg", kSVG);
	jail.set_content("ext/images/b.svg", kSVG);
	jail.set_content("ext/images/fake.png", kSVG);
	jail.set_content("ext/images/evil.svg", IconSVG("<image href='http://example.com/a.png'/>"));
	[NSFileManager.defaultManager createSymbolicLinkAtPath:to_ns(jail.path("ext/images/link.svg")) withDestinationPath:to_ns(jail.path("outside.svg")) error:nil];

	VSCodeExtension* extension = [VSCodeExtension extensionWithFolder:to_ns(jail.path("ext")) error:nil];
	OAK_ASSERT([extension.unsupportedContributions isEqualToArray:@[ @"1 product icon theme" ]]);

	NSString* bundle = to_ns(jail.path("Bundles/icons.tmbundle"));
	VSCodeConversion* conversion = [extension writeBundleToPath:bundle scopeProviders:@{ } error:nil];
	OAK_ASSERT_EQ(conversion.iconThemeCount, 1);
	OAK_ASSERT_EQ(conversion.problems.count, 2); // the theme outside of the extension, and the icons that can’t be used
	OAK_ASSERT([conversion.problems.firstObject containsString:@"6 icons"]);

	NSString* folder;
	NSDictionary* theme = ThemeIn(bundle, &folder);
	OAK_ASSERT([theme[@"name"] isEqualToString:@"Icons/../A"]);
	OAK_ASSERT_EQ([theme[@"definitions"] count], 2);
	OAK_ASSERT([theme[@"definitions"][@"file"] isEqual:theme[@"definitions"][@"same"]]);
	OAK_ASSERT_EQ([NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:nil].count, 2); // info.plist and one image

	NSDictionary* associations = theme[@"associations"];
	OAK_ASSERT([associations[@"default"] isEqual:(@{ @"file": @"file", @"fileExtensions": @{ @"foo": @"same" }, @"languageIds": @{ @"foo": @"file", @"json": @"same", @"jsonc": @"same", @"javascriptreact": @"file", @"un known": @"file" } })]);
	OAK_ASSERT([associations[@"light"] isEqual:@{ @"file": @"same" }]);
	OAK_ASSERT([theme[@"languageScopes"] isEqual:(@{ @"foo": @[ @"source.foo-script" ], @"json": @[ @"source.json" ], @"jsonc": @[ @"source.json" ], @"javascriptreact": @[ @"source.js.jsx", @"source.jsx" ] })]);

	NSDictionary* info = [NSDictionary dictionaryWithContentsOfFile:[bundle stringByAppendingPathComponent:@"info.plist"]];
	OAK_ASSERT([info[@"vscodeExtension"][@"languages"] isEqual:@{ @"foo": @"source.foo-script" }]);
}

void test_icon_theme_is_installable ()
{
	test::jail_t jail;
	jail.set_content("ext/package.json", R"JSON({ "name": "icons", "engines": { "vscode": "*" }, "contributes": { "iconThemes": [ { "id": "a", "path": "a.json" } ] } })JSON");
	jail.set_content("ext/a.json", R"JSON({ "iconDefinitions": { "f": { "iconPath": "a.svg" } }, "file": "f" })JSON");
	VSCodeExtension* extension = [VSCodeExtension extensionWithFolder:to_ns(jail.path("ext")) error:nil];
	OAK_ASSERT([extension writeBundleToPath:to_ns(jail.path("a.tmbundle")) scopeProviders:@{ } error:nil].isEmpty); // no image
	jail.set_content("ext/a.svg", kSVG);
	OAK_ASSERT(![extension writeBundleToPath:to_ns(jail.path("b.tmbundle")) scopeProviders:@{ } error:nil].isEmpty);
	OAK_ASSERT_EQ(extension.unsupportedContributions.count, 0);
}

void test_icon_theme_fonts ()
{
	NSData* font = [NSData dataWithContentsOfFile:@"/System/Library/Fonts/Monaco.ttf"];
	OAK_ASSERT(font != nil);

	NSDictionary* document = @{
		@"fonts": @[ @{ @"id": @"bad", @"src": @[ @{ @"path": @"./bad.woff" } ] }, @{ @"id": @"f", @"size": @"200%", @"src": @[ @{ @"path": @"./bad.woff" }, @{ @"path": @"./f.ttf" } ] } ],
		@"iconDefinitions": @{
			@"a": @{ @"fontCharacter": @"\\0041", @"fontColor": @"#f00" },
			@"b": @{ @"fontCharacter": @"B", @"fontId": @"f", @"fontSize": @"10px", @"fontColor": @"red; x: url(y)" },
			@"unknown font": @{ @"fontCharacter": @"B", @"fontId": @"bad" },
			@"no glyph":     @{ @"fontCharacter": @"\\E001" },
		},
		@"fileExtensions": @{ @"a": @"a", @"b": @"b", @"c": @"unknown font", @"d": @"no glyph" },
	};
	VSCodeIconTheme* theme = [[VSCodeIconTheme alloc] initWithDocument:document path:@"icons/a.json" dataForFile:^NSData*(NSString* path){
		return [path.lastPathComponent isEqualToString:@"f.ttf"] ? font : [NSData dataWithBytes:"wOFF" length:4];
	}];
	OAK_ASSERT_EQ(theme.iconCount, 2);
	OAK_ASSERT_EQ(theme.unusableCount, 2);

	test::jail_t jail;
	NSString* folder = to_ns(jail.path("theme"));
	OAK_ASSERT([theme writeToFolder:folder name:@"A" identifier:@"B" languageScopes:@{ } error:nil]);
	NSDictionary* definitions = [NSDictionary dictionaryWithContentsOfFile:[folder stringByAppendingPathComponent:@"info.plist"]][@"definitions"];
	OAK_ASSERT([definitions[@"a"] isEqual:(@{ @"font": @"font-1", @"characters": @"A", @"size": @26, @"color": @"#f00" })]);
	OAK_ASSERT([definitions[@"b"] isEqual:(@{ @"font": @"font-1", @"characters": @"B", @"size": @10 })]);
	OAK_ASSERT([[NSData dataWithContentsOfFile:[folder stringByAppendingPathComponent:@"font-1"]] isEqualToData:font]);
}
