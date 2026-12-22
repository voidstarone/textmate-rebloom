#import "VSCodeExtension.h"
#import "VSCodeSnippet.h"
#import "InstallVSCodeExtensions.h"
#import "VSCodeIconTheme.h"
#import <CommonCrypto/CommonDigest.h>
#import <bundles/bundles.h>
#import <regexp/regexp.h>
#import <ns/ns.h>
#import <oak/oak.h>

static NSUInteger const kMaxNesting = 16;

// ==========================================================
// = Typed access, as nothing is known about the input JSON =
// ==========================================================

static NSString* AsString (id obj)         { return [obj isKindOfClass:NSString.class] ? obj : nil; }
static NSArray* AsArray (id obj)           { return [obj isKindOfClass:NSArray.class] ? obj : nil; }
static NSDictionary* AsDictionary (id obj) { return [obj isKindOfClass:NSDictionary.class] ? obj : nil; }

static NSArray<NSDictionary*>* Dictionaries (id obj)
{
	NSMutableArray* res = [NSMutableArray array];
	for(id item in AsArray(obj))
	{
		if(AsDictionary(item))
			[res addObject:item];
	}
	return res;
}

static NSArray<NSString*>* Strings (id obj) // a string is an array of one
{
	if(AsString(obj))
		return @[ obj ];

	NSMutableArray* res = [NSMutableArray array];
	for(id item in AsArray(obj))
	{
		if(AsString(item))
			[res addObject:item];
	}
	return res;
}

static id ParseJSON (NSData* data)
{
	if(data.length >= 3 && memcmp(data.bytes, "\xEF\xBB\xBF", 3) == 0)
		data = [data subdataWithRange:NSMakeRange(3, data.length-3)];
	// VS Code allows comments and trailing commas
	return [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] ?: [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingJSON5Allowed error:nil];
}

static id ParseJSONOrPropertyList (NSData* data)
{
	return ParseJSON(data) ?: [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:nil error:nil];
}

// Property lists have no null
static id WithoutNull (id obj)
{
	if(NSDictionary* dict = AsDictionary(obj))
	{
		NSMutableDictionary* res = [NSMutableDictionary dictionaryWithCapacity:dict.count];
		for(NSString* key in dict)
		{
			if(dict[key] != NSNull.null)
				res[key] = WithoutNull(dict[key]);
		}
		return res;
	}
	else if(NSArray* array = AsArray(obj))
	{
		NSMutableArray* res = [NSMutableArray arrayWithCapacity:array.count];
		for(id item in array)
		{
			if(item != NSNull.null)
				[res addObject:WithoutNull(item)];
		}
		return res;
	}
	return obj;
}

static NSString* SafeName (NSString* str)
{
	NSCharacterSet* unsafe = [NSCharacterSet characterSetWithCharactersInString:@"/:\\"];
	str = [[str componentsSeparatedByCharactersInSet:unsafe] componentsJoinedByString:@"-"];
	str = [[str componentsSeparatedByCharactersInSet:NSCharacterSet.controlCharacterSet] componentsJoinedByString:@""];
	while([str hasPrefix:@"."])
		str = [str substringFromIndex:1];
	if(str.length > 60) // at most 180 bytes as UTF-8
		str = [str substringToIndex:[str rangeOfComposedCharacterSequenceAtIndex:60].location];
	return str.length ? str : @"untitled";
}

static NSUUID* StableUUID (NSString* key)
{
	NSData* data = [[@"vscode-extension:" stringByAppendingString:key] dataUsingEncoding:NSUTF8StringEncoding];
	unsigned char digest[CC_SHA256_DIGEST_LENGTH];
	CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
	digest[6] = (digest[6] & 0x0F) | 0x80; // version 8: custom
	digest[8] = (digest[8] & 0x3F) | 0x80;
	return [[NSUUID alloc] initWithUUIDBytes:digest];
}

static NSError* ConversionError (NSString* format, ...) NS_FORMAT_FUNCTION(1, 2);
static NSError* ConversionError (NSString* format, ...)
{
	va_list args;
	va_start(args, format);
	NSString* message = [[NSString alloc] initWithFormat:format arguments:args];
	va_end(args);
	return [NSError errorWithDomain:@"VSCodeExtension" code:1 userInfo:@{ NSLocalizedDescriptionKey: message }];
}

// =============
// = Languages =
// =============

// Scopes of languages that snippets are written for without the extension having a grammar
static NSDictionary<NSString*, NSString*>* ListedLanguageScopes ()
{
	static NSDictionary* const scopes = @{
		@"bat":             @"source.batchfile",
		@"bibtex":          @"text.bibtex",
		@"c":               @"source.c",
		@"cpp":             @"source.c++",
		@"csharp":          @"source.cs",
		@"dockerfile":      @"source.dockerfile",
		@"erb":             @"text.html.erb",
		@"fsharp":          @"source.fsharp",
		@"git-commit":      @"text.git-commit",
		@"handlebars":      @"text.html.handlebars",
		@"html":            @"text.html",
		@"javascript":      @"source.js",
		@"javascriptreact": @"source.js.jsx, source.jsx",
		@"jsonc":           @"source.json",
		@"latex":           @"text.tex.latex",
		@"less":            @"source.css.less",
		@"makefile":        @"source.makefile",
		@"markdown":        @"text.html.markdown",
		@"objective-c":     @"source.objc",
		@"objective-cpp":   @"source.objc++",
		@"php":             @"source.php, text.html.php",
		@"plaintext":       @"text.plain",
		@"restructuredtext":@"text.restructuredtext",
		@"scss":            @"source.css.scss, source.scss",
		@"shellscript":     @"source.shell",
		@"svelte":          @"source.svelte, text.html.svelte",
		@"tex":             @"text.tex",
		@"typescript":      @"source.ts",
		@"typescriptreact": @"source.tsx",
		@"vue":             @"text.html.vue, source.vue",
		@"xml":             @"text.xml",
		@"xsl":             @"text.xml.xsl",
	};
	return scopes;
}

static NSString* ScopeForKnownLanguage (NSString* languageId)
{
	if(NSString* scope = ListedLanguageScopes()[languageId])
		return scope;

	// Must not add anything to the selector it becomes a part of
	static NSCharacterSet* const invalid = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_+"].invertedSet;
	return languageId.length && [languageId rangeOfCharacterFromSet:invalid].location == NSNotFound ? [@"source." stringByAppendingString:languageId] : nil;
}

// The root scope of other grammars for the language, for those with another one to be
// recognized as alternatives. Nil if there may be none with exactly this language.
static NSString* RootScopeForLanguage (NSString* languageId)
{
	if([languageId isEqualToString:@"jsonc"]) // JSON, but with comments
		return nil;
	static NSDictionary* const scopes = @{
		@"html":   @"text.html.basic",
		@"php":    @"text.html.php", // ‘source.php’ is without the HTML around it
		@"svelte": @"source.svelte",
	};
	return scopes[languageId] ?: [ScopeForKnownLanguage(languageId) componentsSeparatedByString:@", "].firstObject;
}

static NSArray<NSString*>* FileTypes (NSDictionary* language)
{
	NSMutableOrderedSet* res = [NSMutableOrderedSet orderedSet];
	for(NSString* ext in Strings(language[@"extensions"]))
		[res addObject:[ext hasPrefix:@"."] ? [ext substringFromIndex:1] : ext];
	[res addObjectsFromArray:Strings(language[@"filenames"])];

	for(NSString* pattern in Strings(language[@"filenamePatterns"]))
	{
		// TextMate matches the end of the path, so only a leading wildcard has an equivalent
		NSString* suffix = pattern;
		for(NSString* prefix in @[ @"**/", @"*." ])
		{
			if([suffix hasPrefix:prefix])
				suffix = [suffix substringFromIndex:prefix.length];
		}
		if([suffix rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"*?[]{}"]].location == NSNotFound)
			[res addObject:suffix];
	}
	[res removeObject:@""];
	return res.array;
}

// ============
// = Grammars =
// ============

static NSArray<NSString*>* SplitSelector (NSString* selector)
{
	NSMutableArray* res = [NSMutableArray array];
	NSUInteger from = 0, depth = 0;
	for(NSUInteger i = 0; i <= selector.length; ++i)
	{
		unichar const ch = i < selector.length ? [selector characterAtIndex:i] : ',';
		if(ch == '(')
			++depth;
		else if(ch == ')' && depth)
			--depth;
		else if(ch == ',' && (depth == 0 || i == selector.length))
		{
			NSString* part = [[selector substringWithRange:NSMakeRange(from, i - from)] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
			if(part.length)
				[res addObject:part];
			from = i + 1;
		}
	}
	return res;
}

// In VS Code a leading ‘L:’ or ‘R:’ is for all of the selector (up to a comma), and
// the manifest lists the grammars to inject into. TextMate’s prefix is for a single
// term, and everything has to be in the selector.
static NSString* InjectionSelector (NSString* selector, NSArray<NSString*>* targets)
{
	NSMutableArray* res = [NSMutableArray array];
	for(__strong NSString* part in SplitSelector(selector))
	{
		NSString* side = [part hasPrefix:@"L:"] ? @"L:" : @"R:";
		for(NSString* prefix in @[ @"L:", @"R:", @"B:" ])
			part = [part stringByReplacingOccurrencesOfString:prefix withString:@""];
		[res addObject:[NSString stringWithFormat:@"%@(%@ & (%@))", side, [part stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet], [targets componentsJoinedByString:@", "]]];
	}
	return [res componentsJoinedByString:@", "];
}

static BOOL IsPatternKey (NSString* key)
{
	static NSSet* const keys = [NSSet setWithObjects:@"match", @"begin", @"end", @"while", nil];
	return [keys containsObject:key];
}

static BOOL IsValidPattern (NSString* pattern, NSString* key)
{
	// The end of a rule can refer to captures of its beginning, and is only complete when parsing
	BOOL mayReferToBegin = [key isEqualToString:@"end"] || [key isEqualToString:@"while"];
	if(mayReferToBegin && [pattern rangeOfString:@"\\\\\\d" options:NSRegularExpressionSearch].location != NSNotFound)
		return YES;
	return regexp::validate(to_s(pattern)) == NULL_STR;
}

static NSUInteger CountInvalidPatterns (id obj)
{
	NSUInteger res = 0;
	if(NSDictionary* dict = AsDictionary(obj))
	{
		for(NSString* key in dict)
		{
			NSString* pattern = AsString(dict[key]);
			if(pattern && IsPatternKey(key))
				res += IsValidPattern(pattern, key) ? 0 : 1;
			else if(!pattern)
				res += CountInvalidPatterns(dict[key]);
		}
	}
	else if(NSArray* array = AsArray(obj))
	{
		for(id item in array)
			res += CountInvalidPatterns(item);
	}
	return res;
}

// ==========================
// = Language Configuration =
// ==========================

static NSString* PatternFromConfiguration (id obj)
{
	NSString* pattern = AsString(obj) ?: AsString(AsDictionary(obj)[@"pattern"]);
	if([AsString(AsDictionary(obj)[@"flags"]) containsString:@"i"])
		pattern = [@"(?i)" stringByAppendingString:pattern ?: @""];
	// In JavaScript the hyphen in ‘[\w-.]’ is literal, here it is an error
	pattern = [pattern stringByReplacingOccurrencesOfString:@"(?<!\\\\)((?:\\\\\\\\)*\\\\[wdsWDS])-" withString:@"$1\\\\-" options:NSRegularExpressionSearch range:NSMakeRange(0, pattern.length)];
	// The syntax is JavaScript’s, so not all are valid here
	return pattern.length && regexp::validate(to_s(pattern)) == NULL_STR ? pattern : nil;
}

static NSArray<NSArray<NSString*>*>* Pairs (id obj, NSString* excludedFrom)
{
	NSMutableArray* res = [NSMutableArray array];
	for(id item in AsArray(obj))
	{
		NSArray* pair = Strings(AsArray(item));
		if(NSDictionary* dict = AsDictionary(item))
		{
			if([Strings(dict[@"notIn"]) containsObject:excludedFrom ?: @""])
				continue;
			pair = AsString(dict[@"open"]) && AsString(dict[@"close"]) ? @[ dict[@"open"], dict[@"close"] ] : nil;
		}
		if(pair.count == 2 && [pair[0] length] && [pair[1] length])
			[res addObject:pair];
	}
	return res;
}

static NSArray<NSDictionary*>* CommentVariables (NSDictionary* comments)
{
	NSMutableArray* res = [NSMutableArray array];
	auto add = [&](NSString* name, NSString* value){
		// The value is a format string
		value = [value stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
		value = [value stringByReplacingOccurrencesOfString:@"$" withString:@"\\$"];
		value = [value stringByReplacingOccurrencesOfString:@"(" withString:@"\\("];
		[res addObject:@{ @"name": name, @"value": value }];
	};

	NSString* line  = AsString(comments[@"lineComment"]) ?: AsString(AsDictionary(comments[@"lineComment"])[@"comment"]);
	NSArray* block  = Strings(AsArray(comments[@"blockComment"]));
	NSString* blockSuffix = @"";
	if(line.length)
	{
		add(@"TM_COMMENT_START", [line stringByAppendingString:@" "]);
		blockSuffix = @"_2";
	}

	if(block.count == 2)
	{
		add([@"TM_COMMENT_START" stringByAppendingString:blockSuffix], [block[0] stringByAppendingString:@" "]);
		add([@"TM_COMMENT_END" stringByAppendingString:blockSuffix], [@" " stringByAppendingString:block[1]]);
	}
	return res;
}

static NSString* AnyOf (NSArray<NSString*>* patterns)
{
	return patterns.count ? [NSString stringWithFormat:@"(?:%@)", [patterns componentsJoinedByString:@"|"]] : nil;
}

static NSDictionary* FoldingSettings (NSDictionary* config)
{
	NSMutableArray* openers = [NSMutableArray array];
	NSMutableArray* closers = [NSMutableArray array];
	for(NSArray<NSString*>* pair in Pairs(config[@"brackets"], nil))
	{
		if(pair[0].length == 1 && pair[1].length == 1)
		{
			[openers addObject:to_ns(regexp::escape(to_s(pair[0])))];
			[closers addObject:to_ns(regexp::escape(to_s(pair[1])))];
		}
	}

	NSDictionary* folding = AsDictionary(config[@"folding"]);
	NSMutableArray* start = [NSMutableArray array];
	NSMutableArray* stop  = [NSMutableArray array];

	if(openers.count)
	{
		NSDictionary* comments = AsDictionary(config[@"comments"]);
		NSString* line = AsString(comments[@"lineComment"]) ?: AsString(AsDictionary(comments[@"lineComment"])[@"comment"]);
		[start addObject:[NSString stringWithFormat:@"%@\\s*%@$", AnyOf(openers), line.length ? [NSString stringWithFormat:@"(?:%@.*)?", to_ns(regexp::escape(to_s(line)))] : @""]];
		[stop addObject:[NSString stringWithFormat:@"^\\s*%@", AnyOf(closers)]];
	}

	NSDictionary* markers = AsDictionary(folding[@"markers"]);
	NSString* startMarker = PatternFromConfiguration(markers[@"start"]);
	NSString* stopMarker  = PatternFromConfiguration(markers[@"end"]);
	if(startMarker && stopMarker)
	{
		[start addObject:startMarker];
		[stop addObject:stopMarker];
	}

	NSMutableDictionary* res = [NSMutableDictionary dictionary];
	res[@"foldingStartMarker"] = PatternFromConfiguration(AnyOf(start));
	res[@"foldingStopMarker"]  = PatternFromConfiguration(AnyOf(stop));
	return res;
}

static NSArray<NSDictionary*>* OnEnterRules (NSDictionary* config)
{
	NSMutableArray* res = [NSMutableArray array];
	for(NSDictionary* item in Dictionaries(config[@"onEnterRules"]))
	{
		NSMutableDictionary* rule = [NSMutableDictionary dictionary];
		rule[@"beforeText"] = PatternFromConfiguration(item[@"beforeText"]);
		BOOL valid = rule[@"beforeText"] != nil;
		for(NSString* key in @[ @"afterText", @"previousLineText" ])
		{
			id pattern = item[key];
			if(!pattern || pattern == NSNull.null || [pattern isEqual:@""])
				continue;
			// Without the condition, the rule would apply where it should not
			rule[key] = PatternFromConfiguration(pattern);
			valid = valid && rule[key];
		}

		NSDictionary* action = AsDictionary(item[@"action"]);
		NSString* indent = AsString(action[@"indent"]);
		if(!valid || !indent || ![@[ @"none", @"indent", @"indentOutdent", @"outdent" ] containsObject:indent])
			continue;

		NSMutableDictionary* convertedAction = [NSMutableDictionary dictionaryWithObject:indent forKey:@"indent"];
		convertedAction[@"appendText"] = AsString(action[@"appendText"]);
		if([action[@"removeText"] isKindOfClass:NSNumber.class])
			convertedAction[@"removeText"] = @(std::clamp<NSInteger>([action[@"removeText"] integerValue], 0, 1000));
		rule[@"action"] = convertedAction;
		[res addObject:rule];
	}
	return res;
}

static NSDictionary* SettingsFromConfiguration (NSDictionary* config)
{
	NSMutableDictionary* res = [NSMutableDictionary dictionary];

	NSArray* variables = CommentVariables(AsDictionary(config[@"comments"]));
	if(variables.count)
		res[@"shellVariables"] = variables;

	NSArray* brackets = Pairs(config[@"brackets"], nil);
	if(brackets.count)
		res[@"highlightPairs"] = brackets;

	NSArray* typingPairs = Pairs(config[@"autoClosingPairs"] ?: config[@"brackets"], nil);
	if(typingPairs.count)
		res[@"smartTypingPairs"] = typingPairs;

	NSDictionary* indentation = AsDictionary(config[@"indentationRules"]);
	for(NSString* key in @[ @"increaseIndentPattern", @"decreaseIndentPattern", @"indentNextLinePattern", @"unIndentedLinePattern" ])
		res[key] = PatternFromConfiguration(indentation[key]);

	NSArray* onEnterRules = OnEnterRules(config);
	if(onEnterRules.count)
		res[@"onEnterRules"] = onEnterRules;

	[res addEntriesFromDictionary:FoldingSettings(config)];
	return res;
}

// ===================
// = Editor Defaults =
// ===================

// The languages of a key such as ‘[c][cpp]’. Empty for a setting that is not limited to languages.
static NSArray<NSString*>* LanguagesFromOverrideKey (NSString* key)
{
	static NSRegularExpression* const whole = [NSRegularExpression regularExpressionWithPattern:@"\\A(?:\\[[^\\[\\]]+\\])+\\z" options:0 error:nil];
	if(![whole firstMatchInString:key options:0 range:NSMakeRange(0, key.length)])
		return @[ ];
	NSString* inner = [key substringWithRange:NSMakeRange(1, key.length-2)];
	return [inner componentsSeparatedByString:@"]["];
}

static NSNumber* AsNumber (id obj)  { return [obj isKindOfClass:NSNumber.class] ? obj : nil; }
static NSNumber* AsBoolean (id obj) { return obj == (id)kCFBooleanTrue || obj == (id)kCFBooleanFalse ? obj : nil; }

// What VS Code uses for the language unless the user has settings. Only those with a counterpart.
static NSDictionary* EditorDefaults (NSDictionary* overrides)
{
	NSMutableDictionary* res = [NSMutableDictionary dictionary];

	NSNumber* tabSize = AsNumber(overrides[@"editor.tabSize"]);
	if(!AsBoolean(tabSize) && 1 <= tabSize.integerValue && tabSize.integerValue <= 32)
		res[@"tabSize"] = @(tabSize.integerValue);

	res[@"softTabs"] = AsBoolean(overrides[@"editor.insertSpaces"]);

	NSString* wordWrap = AsString(overrides[@"editor.wordWrap"]);
	if([@[ @"on", @"wordWrapColumn", @"bounded" ] containsObject:wordWrap])
		res[@"softWrap"] = @YES;
	else if([wordWrap isEqualToString:@"off"])
		res[@"softWrap"] = @NO;
	return res;
}

// ==========
// = Themes =
// ==========

static BOOL IsColor (NSString* str)
{
	return str && [str rangeOfString:@"\\A#([0-9a-fA-F]{3,4}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})\\z" options:NSRegularExpressionSearch].location != NSNotFound;
}

static NSDictionary* StyleFromTokenSettings (NSDictionary* settings)
{
	NSMutableDictionary* res = [NSMutableDictionary dictionary];
	for(NSString* key in @[ @"foreground", @"background" ])
	{
		if(IsColor(AsString(settings[key])))
			res[key] = settings[key];
	}
	// VS Code’s value replaces the inherited style, which TextMate does for ‘plain’
	if(NSString* fontStyle = AsString(settings[@"fontStyle"]))
		res[@"fontStyle"] = [[@"plain " stringByAppendingString:fontStyle] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
	return res;
}

// ====================
// = VSCodeConversion =
// ====================

@interface VSCodeConversion ()
@property (nonatomic, readwrite) NSUInteger grammarCount;
@property (nonatomic, readwrite) NSUInteger settingsCount;
@property (nonatomic, readwrite) NSUInteger editorDefaultsCount;
@property (nonatomic, readwrite) NSUInteger snippetCount;
@property (nonatomic, readwrite) NSUInteger themeCount;
@property (nonatomic, readwrite) NSUInteger iconThemeCount;
@property (nonatomic, readonly) NSMutableArray<NSString*>* mutableScopes;
@property (nonatomic, readonly) NSMutableArray<NSString*>* mutableDisabledScopes;
@property (nonatomic, readonly) NSMutableArray<NSString*>* mutableProblems;
@end

@implementation VSCodeConversion
- (instancetype)init
{
	if(self = [super init])
	{
		_mutableScopes         = [NSMutableArray array];
		_mutableDisabledScopes = [NSMutableArray array];
		_mutableProblems       = [NSMutableArray array];
	}
	return self;
}

- (NSArray<NSString*>*)scopes         { return _mutableScopes; }
- (NSArray<NSString*>*)disabledScopes { return _mutableDisabledScopes; }
- (NSArray<NSString*>*)problems       { return _mutableProblems; }
- (BOOL)isEmpty                       { return _grammarCount + _settingsCount + _editorDefaultsCount + _snippetCount + _themeCount + _iconThemeCount == 0; }
@end

// ================
// = BundleWriter =
// ================

@interface VSCodeBundleWriter : NSObject
{
	NSString* _path;
	NSMutableSet<NSString*>* _usedPaths;
}
@end

@implementation VSCodeBundleWriter
- (instancetype)initWithPath:(NSString*)path
{
	if(self = [super init])
	{
		_path      = path;
		_usedPaths = [NSMutableSet set];
	}
	return self;
}

// Binary, since XML has no way to represent the control characters that can be in a pattern
- (BOOL)writePropertyList:(NSDictionary*)plist toPath:(NSString*)path error:(NSError**)error
{
	NSData* data = [NSPropertyListSerialization dataWithPropertyList:plist format:NSPropertyListBinaryFormat_v1_0 options:0 error:error];
	return data
		&& [NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:error]
		&& [data writeToFile:path options:NSDataWritingAtomic error:error];
}

- (BOOL)writeInfo:(NSDictionary*)plist error:(NSError**)error
{
	return [self writePropertyList:plist toPath:[_path stringByAppendingPathComponent:@"info.plist"] error:error];
}

- (BOOL)writeItem:(NSDictionary*)plist folder:(NSString*)folder extension:(NSString*)extension error:(NSError**)error
{
	NSString* base = SafeName(plist[@"name"]);
	NSString* path;
	NSUInteger i = 1;
	do {
		NSString* name = i == 1 ? base : [NSString stringWithFormat:@"%@ %lu", base, i];
		path = [NSString pathWithComponents:@[ _path, folder, [name stringByAppendingPathExtension:extension] ]];
		++i;
	} while([_usedPaths containsObject:path.lowercaseString]);
	[_usedPaths addObject:path.lowercaseString];
	return [self writePropertyList:plist toPath:path error:error];
}
@end

// ===================
// = VSCodeExtension =
// ===================

@interface VSCodeExtension ()
{
	NSString* _folder; // a real path
	NSDictionary* _manifest;
	NSDictionary* _contributes;
	NSDictionary* _localizedStrings;
}
@end

@implementation VSCodeExtension
+ (NSString*)identifierForExtensionNamed:(NSString*)name publisher:(NSString*)publisher
{
	return SafeName([NSString stringWithFormat:@"%@.%@", publisher, name].lowercaseString);
}

+ (instancetype)extensionWithFolder:(NSString*)folder error:(NSError**)error
{
	return [[self alloc] initWithFolder:folder error:error];
}

- (instancetype)initWithFolder:(NSString*)folder error:(NSError**)error
{
	if(self = [super init])
	{
		char* realPath = realpath(folder.fileSystemRepresentation, nullptr);
		_folder = realPath ? [NSFileManager.defaultManager stringWithFileSystemRepresentation:realPath length:strlen(realPath)] : folder;
		free(realPath);

		_manifest         = AsDictionary([self parseFile:@"package.json"]);
		_localizedStrings = AsDictionary([self parseFile:@"package.nls.json"]);
		_contributes      = AsDictionary(_manifest[@"contributes"]) ?: @{ };

		NSString* name      = AsString(_manifest[@"name"]);
		NSString* publisher = AsString(_manifest[@"publisher"]);
		if(!name.length || !AsDictionary(_manifest[@"engines"])[@"vscode"])
		{
			if(error)
				*error = ConversionError(@"“%@” is not a VS Code extension.", folder.lastPathComponent);
			return nil;
		}

		_identifier       = [VSCodeExtension identifierForExtensionNamed:name publisher:publisher ?: @"unknown"];
		_name             = [self localize:_manifest[@"displayName"]] ?: name;
		_version          = AsString(_manifest[@"version"]);
		_bundleIdentifier = StableUUID(_identifier);
	}
	return self;
}

// Only files in the extension’s folder, also when following links.
- (NSData*)dataForFile:(NSString*)relativePath
{
	if(!relativePath.length)
		return nil;
	char* realPath = realpath([_folder stringByAppendingPathComponent:relativePath].fileSystemRepresentation, nullptr);
	if(!realPath)
		return nil;
	NSString* path = [NSFileManager.defaultManager stringWithFileSystemRepresentation:realPath length:strlen(realPath)];
	free(realPath);
	return [path hasPrefix:[_folder stringByAppendingString:@"/"]] ? [NSData dataWithContentsOfFile:path] : nil;
}

- (id)parseFile:(NSString*)relativePath
{
	NSData* data = [self dataForFile:relativePath];
	return data ? ParseJSONOrPropertyList(data) : nil;
}

// Returns nil for an empty string
- (NSString*)localize:(id)obj
{
	NSString* str = AsString(obj);
	if(str.length > 2 && [str hasPrefix:@"%"] && [str hasSuffix:@"%"])
	{
		id value = _localizedStrings[[str substringWithRange:NSMakeRange(1, str.length-2)]];
		str = AsString(value) ?: AsString(AsDictionary(value)[@"message"]) ?: str;
	}
	return str.length ? str : nil;
}

- (NSString*)uuidForItem:(NSString*)key
{
	return StableUUID([NSString stringWithFormat:@"%@/%@", _identifier, key]).UUIDString;
}

- (NSArray<NSString*>*)unsupportedContributions
{
	NSMutableArray* res = [NSMutableArray array];
	if(_manifest[@"main"] || _manifest[@"browser"])
		[res addObject:@"extension code"];

	NSArray<NSArray<NSString*>*>* const kinds = @[
		@[ @"commands",          @"command",           @"commands"            ],
		@[ @"keybindings",       @"key binding",       @"key bindings"        ],
		@[ @"debuggers",         @"debugger",          @"debuggers"           ],
		@[ @"taskDefinitions",   @"task type",         @"task types"          ],
		@[ @"customEditors",     @"custom editor",     @"custom editors"      ],
		@[ @"productIconThemes", @"product icon theme", @"product icon themes" ],
	];
	for(NSArray<NSString*>* kind in kinds)
	{
		id value = _contributes[kind[0]];
		if(NSUInteger count = AsDictionary(value) ? 1 : AsArray(value).count)
			[res addObject:[NSString stringWithFormat:@"%lu %@", count, count == 1 ? kind[1] : kind[2]]];
	}
	return res;
}

// ==============
// = Conversion =
// ==============

- (VSCodeConversion*)writeBundleToPath:(NSString*)path scopeProviders:(NSDictionary<NSString*, NSSet<NSUUID*>*>*)scopeProviders error:(NSError**)error
{
	VSCodeConversion* conversion = [[VSCodeConversion alloc] init];
	VSCodeBundleWriter* writer   = [[VSCodeBundleWriter alloc] initWithPath:path];
	NSMutableArray* menuItems    = [NSMutableArray array];

	if(![self writeGrammarsWithWriter:writer scopeProviders:scopeProviders conversion:conversion error:error]
	|| ![self writeSettingsWithWriter:writer conversion:conversion error:error]
	|| ![self writeEditorDefaultsWithWriter:writer conversion:conversion error:error]
	|| ![self writeSnippetsWithWriter:writer menuItems:menuItems conversion:conversion error:error]
	|| ![self writeThemesWithWriter:writer conversion:conversion error:error]
	|| ![self writeIconThemesToFolder:[path stringByAppendingPathComponent:@"Icon Themes"] conversion:conversion error:error])
		return nil;

	NSMutableDictionary* origin = [NSMutableDictionary dictionaryWithDictionary:@{ kVSCodeExtensionIdentifierKey: _identifier, kVSCodeExtensionVersionKey: _version ?: @"" }];
	origin[kVSCodeExtensionFolderKey] = _permanentFolder;
	origin[@"languages"] = self.languageScopes;

	NSMutableDictionary* info = [NSMutableDictionary dictionaryWithDictionary:@{
		@"name":     _name,
		@"uuid":     _bundleIdentifier.UUIDString,
		@"mainMenu": @{ @"items": menuItems },
		kBundleInfoVSCodeExtensionKey: origin,
	}];
	info[@"description"] = [self localize:_manifest[@"description"]];
	info[@"contactName"] = AsString(_manifest[@"publisher"]);
	return [writer writeInfo:info error:error] ? conversion : nil;
}

- (NSString*)scopeForLanguage:(NSString*)languageId
{
	for(NSDictionary* grammar in Dictionaries(_contributes[@"grammars"]))
	{
		if([AsString(grammar[@"language"]) isEqualToString:languageId] && AsString(grammar[@"scopeName"]).length)
			return grammar[@"scopeName"];
	}
	return nil;
}
- (NSSet<NSString*>*)languagesForScope:(NSString*)scope
{
	NSMutableSet* res = [NSMutableSet set];
	for(NSDictionary* grammar in Dictionaries(_contributes[@"grammars"]))
	{
		if([AsString(grammar[@"scopeName"]) isEqualToString:scope] && AsString(grammar[@"language"]))
			[res addObject:grammar[@"language"]];
	}
	return res;
}

// A language can be listed more than once
- (NSDictionary<NSString*, NSDictionary*>*)languages
{
	NSMutableDictionary* res = [NSMutableDictionary dictionary];
	for(NSDictionary* language in Dictionaries(_contributes[@"languages"]))
	{
		NSString* languageId = AsString(language[@"id"]);
		if(!languageId.length)
			continue;

		NSMutableDictionary* merged = res[languageId] ?: (res[languageId] = [NSMutableDictionary dictionary]);
		for(NSString* key in @[ @"extensions", @"filenames", @"filenamePatterns", @"aliases" ])
			merged[key] = [(merged[key] ?: @[ ]) arrayByAddingObjectsFromArray:Strings(language[key])];
		for(NSString* key in @[ @"firstLine", @"configuration" ])
			merged[key] = merged[key] ?: AsString(language[key]);
	}
	return res;
}

- (BOOL)writeGrammarsWithWriter:(VSCodeBundleWriter*)writer scopeProviders:(NSDictionary<NSString*, NSSet<NSUUID*>*>*)scopeProviders conversion:(VSCodeConversion*)conversion error:(NSError**)error
{
	NSDictionary* languages = self.languages;
	NSMutableSet* didWrite  = [NSMutableSet set];
	for(NSDictionary* contribution in Dictionaries(_contributes[@"grammars"]))
	{
		NSString* path  = AsString(contribution[@"path"]);
		NSString* scope = AsString(contribution[@"scopeName"]);
		if(!scope.length || [didWrite containsObject:scope])
			continue;

		NSDictionary* source = AsDictionary([self parseFile:path]);
		if(!source)
		{
			[conversion.mutableProblems addObject:[NSString stringWithFormat:@"The grammar for %@ could not be read.", scope]];
			continue;
		}
		[didWrite addObject:scope];

		NSString* languageId   = AsString(contribution[@"language"]);
		NSDictionary* language = languageId ? languages[languageId] : nil;
		NSArray* targets       = Strings(contribution[@"injectTo"]);

		NSMutableDictionary* plist = WithoutNull(source);

		// These come from the manifest, VS Code ignores what the grammar has
		NSString* selector = AsString(plist[@"injectionSelector"]);
		[plist removeObjectsForKeys:@[ @"fileTypes", @"firstLineMatch", @"injectionSelector", @"hideFromUser", @"isDelta", @"isDisabled", @"isOffByDefault", @"isDeleted", @"languageScope", @"keyEquivalent", @"scope" ]];

		plist[@"uuid"]           = [self uuidForItem:[@"grammar/" stringByAppendingString:scope]];
		plist[@"name"]           = [self localize:Strings(language[@"aliases"]).firstObject] ?: [self localize:source[@"name"]] ?: languageId ?: scope;
		plist[@"scopeName"]      = scope;
		plist[@"fileTypes"]      = FileTypes(language);
		plist[@"firstLineMatch"] = PatternFromConfiguration(language[@"firstLine"]);
		if(!languageId)
			plist[@"hideFromUser"] = @YES;
		if(selector.length && targets.count)
			plist[@"injectionSelector"] = InjectionSelector(selector, targets);

		// Several languages with one grammar are, as far as scopes go, one
		NSString* languageScope = languageId && [self languagesForScope:scope].count == 1 ? RootScopeForLanguage(languageId) : nil;
		if(languageScope && !plist[@"injectionSelector"])
			plist[@"languageScope"] = languageScope;

		NSMutableSet* otherProviders = [NSMutableSet set];
		for(NSString* name in [NSSet setWithObjects:scope, languageScope ?: scope, nil])
			[otherProviders unionSet:scopeProviders[to_ns(bundles::canonical_language_scope(to_s(name)))] ?: [NSSet set]];
		[otherProviders removeObject:_bundleIdentifier];
		if(otherProviders.count && !plist[@"injectionSelector"])
		{
			// Can be switched on in the settings, see bundles::languages_t
			plist[@"isDisabled"]     = @YES;
			plist[@"isOffByDefault"] = @YES;
			[conversion.mutableDisabledScopes addObject:scope];
		}
		else
		{
			[conversion.mutableScopes addObject:scope];
		}

		if(NSUInteger count = CountInvalidPatterns(plist))
			[conversion.mutableProblems addObject:[NSString stringWithFormat:@"The grammar for %@ has %lu pattern%s that TextMate can’t use.", scope, count, count == 1 ? "" : "s"]];

		if(![writer writeItem:plist folder:@"Syntaxes" extension:@"tmLanguage" error:error])
			return NO;
		conversion.grammarCount += 1;
	}
	return YES;
}

static NSDictionary* WithDefaultState (NSDictionary* plist, BOOL offByDefault)
{
	if(!offByDefault)
		return plist;
	NSMutableDictionary* res = [plist mutableCopy];
	res[@"isDisabled"]     = @YES;
	res[@"isOffByDefault"] = @YES;
	return res;
}

- (BOOL)writeSettingsWithWriter:(VSCodeBundleWriter*)writer conversion:(VSCodeConversion*)conversion error:(NSError**)error
{
	NSDictionary<NSString*, NSDictionary*>* languages = self.languages;
	for(NSString* languageId in [languages.allKeys sortedArrayUsingSelector:@selector(compare:)])
	{
		NSString* scope = [self scopeForLanguage:languageId];
		NSString* path  = languages[languageId][@"configuration"];
		if(!path || !scope)
			continue;

		// While another bundle’s grammar is used, the language is configured by that bundle
		BOOL offByDefault = [conversion.disabledScopes containsObject:scope];

		NSDictionary* config = AsDictionary([self parseFile:path]);
		if(!config)
		{
			[conversion.mutableProblems addObject:[NSString stringWithFormat:@"The language configuration for %@ could not be read.", languageId]];
			continue;
		}

		NSDictionary* settings = SettingsFromConfiguration(config);
		if(NSUInteger count = AsArray(config[@"onEnterRules"]).count - AsArray(settings[@"onEnterRules"]).count)
			[conversion.mutableProblems addObject:[NSString stringWithFormat:@"The language configuration for %@ has %lu “on enter” rule%s that TextMate can’t use.", languageId, count, count == 1 ? "" : "s"]];
		if(!settings.count)
			continue;

		NSString* name = [NSString stringWithFormat:@"Language Configuration (%@)", languageId];
		if(![writer writeItem:WithDefaultState(@{ @"name": name, @"uuid": [self uuidForItem:[@"settings/" stringByAppendingString:languageId]], @"scope": scope, @"settings": settings }, offByDefault) folder:@"Preferences" extension:@"tmPreferences" error:error])
			return NO;
		conversion.settingsCount += 1;

		// Pairs with ‘notIn’
		for(NSString* context in @[ @"string", @"comment" ])
		{
			NSArray* pairs = Pairs(config[@"autoClosingPairs"], context);
			if([pairs isEqual:Pairs(config[@"autoClosingPairs"], nil)])
				continue;

			NSDictionary* plist = @{
				@"name":     [NSString stringWithFormat:@"Typing Pairs in %@ (%@)", context, languageId],
				@"uuid":     [self uuidForItem:[NSString stringWithFormat:@"pairs/%@/%@", context, languageId]],
				@"scope":    [NSString stringWithFormat:@"%@ %@", scope, context],
				@"settings": @{ @"smartTypingPairs": pairs },
			};
			if(![writer writeItem:WithDefaultState(plist, offByDefault) folder:@"Preferences" extension:@"tmPreferences" error:error])
				return NO;
		}
	}
	return YES;
}

// Used for documents whose settings have nothing about it, see editor_defaults_t.
- (BOOL)writeEditorDefaultsWithWriter:(VSCodeBundleWriter*)writer conversion:(VSCodeConversion*)conversion error:(NSError**)error
{
	NSDictionary* overrides = AsDictionary(_contributes[@"configurationDefaults"]);
	NSDictionary* languages = self.languages;

	NSMutableDictionary<NSString*, NSMutableDictionary*>* defaults = [NSMutableDictionary dictionary];
	for(NSString* key in [overrides.allKeys sortedArrayUsingSelector:@selector(compare:)])
	{
		NSDictionary* settings = EditorDefaults(AsDictionary(overrides[key]));
		if(!settings.count)
			continue;
		for(NSString* languageId in LanguagesFromOverrideKey(key))
		{
			defaults[languageId] = defaults[languageId] ?: [NSMutableDictionary dictionary];
			[defaults[languageId] addEntriesFromDictionary:settings];
		}
	}

	for(NSString* languageId in [defaults.allKeys sortedArrayUsingSelector:@selector(compare:)])
	{
		// One of the extension’s own without a grammar, e.g. for its output, is not used in TextMate
		NSString* ownScope = [self scopeForLanguage:languageId];
		if(!ownScope && languages[languageId] && !ListedLanguageScopes()[languageId])
			continue;
		NSString* scope = ownScope ?: ScopeForKnownLanguage(languageId);
		if(!scope)
			continue;

		NSDictionary* plist = @{
			@"name":     [NSString stringWithFormat:@"Editor Defaults (%@)", languageId],
			@"uuid":     [self uuidForItem:[@"editor-defaults/" stringByAppendingString:languageId]],
			@"scope":    scope,
			@"settings": @{ @"editorDefaults": defaults[languageId] },
		};
		if(![writer writeItem:WithDefaultState(plist, [conversion.disabledScopes containsObject:scope]) folder:@"Preferences" extension:@"tmPreferences" error:error])
			return NO;
		conversion.editorDefaultsCount += 1;
	}
	return YES;
}

- (NSString*)selectorForLanguages:(NSArray<NSString*>*)languageIds
{
	NSMutableOrderedSet* scopes = [NSMutableOrderedSet orderedSet];
	for(NSString* languageId in languageIds)
	{
		if(NSString* scope = [self scopeForLanguage:languageId] ?: ScopeForKnownLanguage(languageId))
			[scopes addObject:scope];
	}
	return [scopes.array componentsJoinedByString:@", "];
}

- (void)enumerateSnippets:(NSDictionary*)snippets depth:(NSUInteger)depth usingBlock:(void(^)(NSString* name, NSDictionary* snippet))block
{
	for(NSString* name in [snippets.allKeys sortedArrayUsingSelector:@selector(localizedStandardCompare:)])
	{
		NSDictionary* snippet = AsDictionary(snippets[name]);
		if(AsString(snippet[@"body"]) || AsArray(snippet[@"body"]))
			block(name, snippet);
		else if(snippet && depth < kMaxNesting) // a group
			[self enumerateSnippets:snippet depth:depth+1 usingBlock:block];
	}
}

- (BOOL)writeSnippetsWithWriter:(VSCodeBundleWriter*)writer menuItems:(NSMutableArray<NSString*>*)menuItems conversion:(VSCodeConversion*)conversion error:(NSError**)error
{
	// The same file is often listed for several languages
	NSMutableOrderedSet<NSString*>* paths = [NSMutableOrderedSet orderedSet];
	NSMutableDictionary<NSString*, NSMutableArray<NSString*>*>* languagesForPath = [NSMutableDictionary dictionary];
	for(NSDictionary* contribution in Dictionaries(_contributes[@"snippets"]))
	{
		NSString* path = AsString(contribution[@"path"]);
		if(!path.length)
			continue;
		[paths addObject:path];
		languagesForPath[path] = languagesForPath[path] ?: [NSMutableArray array];
		[languagesForPath[path] addObjectsFromArray:Strings(contribution[@"language"])];
	}

	NSMutableDictionary<NSString*, NSMutableOrderedSet<NSString*>*>* derivedVariables = [NSMutableDictionary dictionary];
	for(NSString* path in paths)
	{
		NSDictionary* snippets = AsDictionary([self parseFile:path]);
		if(!snippets)
		{
			[conversion.mutableProblems addObject:[NSString stringWithFormat:@"The snippets in %@ could not be read.", path.lastPathComponent]];
			continue;
		}

		__block BOOL success = YES;
		__block NSError* writeError;
		[self enumerateSnippets:snippets depth:0 usingBlock:^(NSString* name, NSDictionary* snippet){
			if(!success)
				return;

			NSMutableArray* languageIds = [NSMutableArray array];
			for(NSString* languageId in [AsString(snippet[@"scope"]) componentsSeparatedByString:@","])
			{
				NSString* trimmed = [languageId stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
				if(trimmed.length)
					[languageIds addObject:trimmed];
			}

			NSString* selector = [self selectorForLanguages:languageIds.count ? languageIds : languagesForPath[path]];
			std::set<std::string> variables;
			std::string const content = vscode::convert_snippet(to_s([Strings(snippet[@"body"]) componentsJoinedByString:@"\n"]), &variables);
			for(auto const& variable : variables)
			{
				NSMutableOrderedSet* selectors = derivedVariables[to_ns(variable)] ?: (derivedVariables[to_ns(variable)] = [NSMutableOrderedSet orderedSet]);
				[selectors addObject:selector];
			}

			// An item has a single tab trigger
			NSArray* triggers = Strings(snippet[@"prefix"]);
			for(NSString* trigger in triggers.count ? triggers : @[ @"" ])
			{
				NSMutableDictionary* plist = [NSMutableDictionary dictionaryWithDictionary:@{
					@"name":    name.length ? name : @"untitled",
					@"uuid":    [self uuidForItem:[NSString stringWithFormat:@"snippet/%@/%@/%@", path, name, trigger]],
					@"content": to_ns(content),
				}];
				if(trigger.length)
					plist[@"tabTrigger"] = trigger;
				if(selector.length)
					plist[@"scope"] = selector;

				NSError* itemError;
				if(![writer writeItem:plist folder:@"Snippets" extension:@"tmSnippet" error:&itemError])
				{
					writeError = itemError;
					success    = NO;
					return;
				}
				if(trigger == triggers.firstObject || !triggers.count)
					[menuItems addObject:plist[@"uuid"]];
			}
			conversion.snippetCount += 1;
		}];

		if(!success)
		{
			if(error)
				*error = writeError;
			return NO;
		}
	}

	for(NSString* variable in derivedVariables)
	{
		NSMutableDictionary* plist = [NSMutableDictionary dictionaryWithDictionary:@{
			@"name":     [@"Snippet Variable: " stringByAppendingString:variable],
			@"hideFromUser": @YES, // belongs to the snippets
			@"uuid":     [self uuidForItem:[@"variable/" stringByAppendingString:variable]],
			@"settings": @{ @"shellVariables": @[ @{ @"name": variable, @"value": to_ns(vscode::derived_variable(to_s(variable))) } ] },
		}];
		if(![derivedVariables[variable] containsObject:@""])
			plist[@"scope"] = [derivedVariables[variable].array componentsJoinedByString:@", "];
		if(![writer writeItem:plist folder:@"Preferences" extension:@"tmPreferences" error:error])
			return NO;
	}
	return YES;
}

// Collects colors and rules, those of included themes first.
- (BOOL)loadTheme:(NSString*)path intoColors:(NSMutableDictionary*)colors rules:(NSMutableArray<NSDictionary*>*)rules depth:(NSUInteger)depth
{
	NSDictionary* theme = depth < kMaxNesting ? AsDictionary([self parseFile:path]) : nil;
	if(!theme)
		return NO;

	NSString* folder = path.stringByDeletingLastPathComponent;
	BOOL res = YES;
	if(NSString* include = AsString(theme[@"include"]))
		res = [self loadTheme:[folder stringByAppendingPathComponent:include] intoColors:colors rules:rules depth:depth+1];

	if(AsArray(theme[@"settings"])) // a tmTheme
	{
		for(NSDictionary* rule in Dictionaries(theme[@"settings"]))
		{
			NSDictionary* settings = AsDictionary(rule[@"settings"]);
			if(!rule[@"scope"])
			{
				NSDictionary* const names = @{ @"background": @"editor.background", @"foreground": @"editor.foreground", @"caret": @"editorCursor.foreground", @"selection": @"editor.selectionBackground", @"invisibles": @"editorWhitespace.foreground", @"lineHighlight": @"editor.lineHighlightBackground" };
				for(NSString* key in names)
					colors[names[key]] = IsColor(AsString(settings[key])) ? settings[key] : colors[names[key]];
			}
			[rules addObject:rule];
		}
	}

	NSDictionary* themeColors = AsDictionary(theme[@"colors"]);
	for(NSString* key in themeColors)
	{
		if(IsColor(AsString(themeColors[key])))
			colors[key] = themeColors[key];
	}

	if(NSString* tokenColors = AsString(theme[@"tokenColors"]))
		return [self loadTheme:[folder stringByAppendingPathComponent:tokenColors] intoColors:colors rules:rules depth:depth+1] && res;
	[rules addObjectsFromArray:Dictionaries(theme[@"tokenColors"])];
	return res;
}

- (BOOL)writeThemesWithWriter:(VSCodeBundleWriter*)writer conversion:(VSCodeConversion*)conversion error:(NSError**)error
{
	for(NSDictionary* contribution in Dictionaries(_contributes[@"themes"]))
	{
		NSString* path = AsString(contribution[@"path"]);
		NSString* name = [self localize:contribution[@"label"]] ?: [self localize:contribution[@"id"]] ?: path.lastPathComponent.stringByDeletingPathExtension;

		NSString* base = AsString(contribution[@"uiTheme"]);
		BOOL isDark    = !([base isEqualToString:@"vs"] || [base isEqualToString:@"hc-light"]);
		BOOL isHighContrast = [base hasPrefix:@"hc-"];

		// VS Code’s own defaults
		NSMutableDictionary* colors = [NSMutableDictionary dictionaryWithDictionary:@{
			@"editor.background":           isHighContrast ? (isDark ? @"#000000" : @"#FFFFFF") : (isDark ? @"#1E1E1E" : @"#FFFFFF"),
			@"editor.foreground":           isHighContrast ? (isDark ? @"#FFFFFF" : @"#292929") : (isDark ? @"#BBBBBB" : @"#333333"),
			@"editorCursor.foreground":     isDark ? @"#AEAFAD" : @"#000000",
			@"editor.selectionBackground":  isDark ? @"#264F78" : @"#ADD6FF",
			@"editorWhitespace.foreground": isDark ? @"#E3E4E229" : @"#33333333",
			@"editorLineNumber.foreground": isDark ? @"#858585" : @"#237893",
		}];

		NSMutableArray<NSDictionary*>* rules = [NSMutableArray array];
		if(!name || ![self loadTheme:path intoColors:colors rules:rules depth:0])
		{
			[conversion.mutableProblems addObject:[NSString stringWithFormat:@"The theme %@ could not be read.", name ?: @"without a name"]];
			continue;
		}

		NSMutableDictionary* root = [NSMutableDictionary dictionaryWithDictionary:@{
			@"background": colors[@"editor.background"],
			@"foreground": colors[@"editor.foreground"],
			@"caret":      colors[@"editorCursor.foreground"],
			@"selection":  colors[@"editor.selectionBackground"],
			@"invisibles": colors[@"editorWhitespace.foreground"],
		}];
		root[@"lineHighlight"] = colors[@"editor.lineHighlightBackground"];

		NSMutableArray* settings = [NSMutableArray arrayWithObject:@{ @"settings": root }];
		for(NSDictionary* rule in rules)
		{
			NSMutableArray* scopes = [NSMutableArray array];
			for(NSString* scope in Strings(rule[@"scope"]))
			{
				NSString* trimmed = [scope stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" \t\r\n,"]];
				if(trimmed.length)
					[scopes addObject:trimmed];
			}

			NSDictionary* style = StyleFromTokenSettings(AsDictionary(rule[@"settings"]));
			if(!scopes.count || !style.count)
				continue;

			NSMutableDictionary* item = [NSMutableDictionary dictionaryWithDictionary:@{ @"scope": [scopes componentsJoinedByString:@", "], @"settings": style }];
			item[@"name"] = AsString(rule[@"name"]);
			[settings addObject:item];
		}

		NSMutableDictionary* gutter = [NSMutableDictionary dictionaryWithDictionary:@{
			@"background":          colors[@"editorGutter.background"] ?: colors[@"editor.background"],
			@"foreground":          colors[@"editorLineNumber.foreground"],
			@"selectionForeground": colors[@"editorLineNumber.activeForeground"] ?: colors[@"editor.foreground"],
			@"selectionBackground": colors[@"editorGutter.background"] ?: colors[@"editor.background"],
		}];

		NSString* themeId = [NSString stringWithFormat:@"%@/%@", path, AsString(contribution[@"id"]) ?: AsString(contribution[@"label"]) ?: @""];
		NSDictionary* plist = @{
			@"name":           name,
			@"uuid":           [self uuidForItem:[@"theme/" stringByAppendingString:themeId]],
			@"semanticClass":  isDark ? @"theme.dark.vscode" : @"theme.light.vscode",
			@"colorSpaceName": @"sRGB",
			@"settings":       settings,
			@"gutterSettings": gutter,
		};
		if(![writer writeItem:plist folder:@"Themes" extension:@"tmTheme" error:error])
			return NO;
		conversion.themeCount += 1;
	}
	return YES;
}

// ===============
// = Icon Themes =
// ===============

// The scopes of the extension’s own grammars, also used to find icons for its file types
- (NSDictionary<NSString*, NSString*>*)languageScopes
{
	NSMutableDictionary* res = [NSMutableDictionary dictionary];
	for(NSString* languageId in self.languages)
		res[languageId] = [self scopeForLanguage:languageId];
	return res;
}

- (BOOL)writeIconThemesToFolder:(NSString*)folder conversion:(VSCodeConversion*)conversion error:(NSError**)error
{
	NSMutableSet<NSString*>* didWrite = [NSMutableSet set];
	for(NSDictionary* contribution in Dictionaries(_contributes[@"iconThemes"]))
	{
		NSString* path = AsString(contribution[@"path"]) ?: @"";
		NSString* name = [self localize:contribution[@"label"]] ?: [self localize:contribution[@"id"]] ?: path.lastPathComponent.stringByDeletingPathExtension;
		NSString* uuid = [self uuidForItem:[@"iconTheme/" stringByAppendingString:AsString(contribution[@"id"]) ?: path]];
		if([didWrite containsObject:uuid])
			continue;

		VSCodeIconTheme* theme = [[VSCodeIconTheme alloc] initWithDocument:[self parseFile:path] path:path dataForFile:^NSData*(NSString* file){ return [self dataForFile:file]; }];
		if(theme.isEmpty)
		{
			[conversion.mutableProblems addObject:[NSString stringWithFormat:@"The icon theme %@ has no icons that could be read.", name.length ? name : @"without a name"]];
			continue;
		}

		NSMutableDictionary* scopes = [NSMutableDictionary dictionary];
		for(NSString* languageId in theme.languageIds)
			scopes[languageId] = [[self scopeForLanguage:languageId] ?: ScopeForKnownLanguage(languageId) componentsSeparatedByString:@", "];

		if(![theme writeToFolder:[folder stringByAppendingPathComponent:[uuid stringByAppendingPathExtension:@"tmIconTheme"]] name:name identifier:uuid languageScopes:scopes error:error])
			return NO;
		[didWrite addObject:uuid];
		conversion.iconThemeCount += 1;

		if(NSUInteger count = theme.unusableCount)
			[conversion.mutableProblems addObject:[NSString stringWithFormat:@"The icon theme %@ has %lu icon%s that TextMate can’t use.", name, count, count == 1 ? "" : "s"]];
	}
	return YES;
}
@end
