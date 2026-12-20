#import "VSCodeIconTheme.h"
#import <AppKit/AppKit.h>
#import <CoreText/CoreText.h>
#import <ImageIO/ImageIO.h>

static NSUInteger const kMaxImageBytes = 1024*1024;
static NSUInteger const kMaxFontBytes  = 16*1024*1024;
static NSUInteger const kMaxTotalBytes = 64*1024*1024;
static NSUInteger const kMaxImageSide  = 4096;
static NSUInteger const kMaxSVGDepth   = 64;
static NSUInteger const kMaxSVGUses    = 2000;

static NSString* AsString (id obj)         { return [obj isKindOfClass:NSString.class] ? obj : nil; }
static NSArray* AsArray (id obj)           { return [obj isKindOfClass:NSArray.class] ? obj : nil; }
static NSDictionary* AsDictionary (id obj) { return [obj isKindOfClass:NSDictionary.class] ? obj : nil; }

static BOOL Matches (NSString* str, NSString* pattern)
{
	return str && [str rangeOfString:pattern options:NSRegularExpressionSearch|NSCaseInsensitiveSearch].location != NSNotFound;
}

// =======
// = SVG =
// =======

// The system’s SVG renderer does not load external resources. This makes sure that there
// are none, regardless of what renders the image, and that drawing it can’t take forever.
@interface VSCodeSVGValidator : NSObject <NSXMLParserDelegate>
{
	NSMutableArray<NSString*>* _ids; // of the open elements, an empty string for those without
	NSMutableDictionary<NSString*, NSMutableArray<NSString*>*>* _uses; // id of an element → targets of the <use> elements in it
	NSMutableString* _style;
}
@property (nonatomic, readonly, getter = isValid) BOOL valid;
@end

@implementation VSCodeSVGValidator
- (BOOL)validateData:(NSData*)data
{
	_ids   = [NSMutableArray array];
	_uses  = [NSMutableDictionary dictionary];
	_style = [NSMutableString string];
	_valid = YES;

	NSXMLParser* parser = [[NSXMLParser alloc] initWithData:data];
	parser.delegate                      = self;
	parser.shouldResolveExternalEntities = NO;
	parser.externalEntityResolvingPolicy = NSXMLParserResolveExternalEntitiesNever;
	return [parser parse] && _valid && [self isSafeStyle:_style] && [self countUsesIn:@"" visiting:[NSMutableSet set] counts:[NSMutableDictionary dictionary]] <= kMaxSVGUses;
}

- (BOOL)isSafeStyle:(NSString*)style
{
	return !Matches(style, @"\\\\|@import|image-set|url\\((?!\\s*[\"']?#)");
}

// Nested <use> elements can multiply to any number
- (NSUInteger)countUsesIn:(NSString*)elementId visiting:(NSMutableSet<NSString*>*)visiting counts:(NSMutableDictionary<NSString*, NSNumber*>*)counts
{
	if(NSNumber* count = counts[elementId])
		return count.unsignedIntegerValue;
	if([visiting containsObject:elementId])
		return kMaxSVGUses + 1;

	[visiting addObject:elementId];
	NSUInteger res = 0;
	for(NSString* target in _uses[elementId])
	{
		res += 1 + [self countUsesIn:target visiting:visiting counts:counts];
		if(res > kMaxSVGUses)
			break;
	}
	[visiting removeObject:elementId];
	counts[elementId] = @(res);
	return res;
}

- (void)parser:(NSXMLParser*)parser didStartElement:(NSString*)element namespaceURI:(NSString*)namespaceURI qualifiedName:(NSString*)qualifiedName attributes:(NSDictionary<NSString*, NSString*>*)attributes
{
	NSString* tag = [element componentsSeparatedByString:@":"].lastObject.lowercaseString;
	if(_ids.count == 0 && ![tag isEqualToString:@"svg"] || _ids.count >= kMaxSVGDepth || [@[ @"script", @"foreignobject", @"iframe", @"audio", @"video" ] containsObject:tag])
		_valid = NO;

	[_ids addObject:attributes[@"id"] ?: @""];
	for(NSString* key in attributes)
	{
		NSString* name  = [key componentsSeparatedByString:@":"].lastObject.lowercaseString;
		NSString* value = [attributes[key] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
		if([name isEqualToString:@"href"])
		{
			BOOL isImageData = [tag isEqualToString:@"image"] && Matches(value, @"\\Adata:image/(png|jpe?g|gif);base64,");
			if(value.length && ![value hasPrefix:@"#"] && !isImageData)
				_valid = NO;
			if([tag isEqualToString:@"use"] && [value hasPrefix:@"#"])
			{
				for(NSString* container in [[NSSet setWithArray:_ids] setByAddingObject:@""])
				{
					_uses[container] = _uses[container] ?: [NSMutableArray array];
					[_uses[container] addObject:[value substringFromIndex:1]];
				}
			}
		}
		else if([key.lowercaseString isEqualToString:@"xml:base"] || [name isEqualToString:@"attributename"] && Matches(value, @"href"))
		{
			_valid = NO;
		}
		else if(Matches(value, @"url\\(|@import|image-set") && ![self isSafeStyle:value])
		{
			_valid = NO;
		}
	}

	if(!_valid)
		[parser abortParsing];
}

- (void)parser:(NSXMLParser*)parser didEndElement:(NSString*)element namespaceURI:(NSString*)namespaceURI qualifiedName:(NSString*)qualifiedName
{
	[_ids removeLastObject];
}

- (void)parser:(NSXMLParser*)parser foundCharacters:(NSString*)string
{
	[_style appendString:string]; // all text, as only that of <style> would have what we look for
}

- (void)parser:(NSXMLParser*)parser foundCDATA:(NSData*)data
{
	[_style appendString:[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"\\"];
}

- (void)parser:(NSXMLParser*)parser foundProcessingInstructionWithTarget:(NSString*)target data:(NSString*)data
{
	_valid = NO; // E.g. a stylesheet
}
@end

// The system misreads sizes such as ‘1em’, but uses the view box when there is no size.
static NSString* RootWithUsableSize (NSString* tag)
{
	if(!Matches(tag, @"\\sviewBox\\s*=") || !Matches(tag, @"\\s(width|height)\\s*=\\s*[\"'](?!\\s*[0-9.]+(px)?\\s*[\"'])"))
		return tag;
	return [tag stringByReplacingOccurrencesOfString:@"\\s(width|height)\\s*=\\s*(\"[^\"]*\"|'[^']*')" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, tag.length)];
}

NSData* SelfContainedSVG (NSData* data)
{
	NSMutableString* svg = [[NSMutableString alloc] initWithData:data encoding:NSUTF8StringEncoding];
	if(!svg || [svg rangeOfString:@"\0"].location != NSNotFound)
		return nil;

	// Without a declaration it is UTF-8 for any parser, and without a document type it has no entities
	for(NSString* pattern in @[ @"\\A\uFEFF?\\s*(<\\?xml\\s[^>]*\\?>)?\\s*", @"<!DOCTYPE[^>\\[]*>" ])
	{
		NSRange range = [svg rangeOfString:pattern options:NSRegularExpressionSearch|NSCaseInsensitiveSearch];
		if(range.location != NSNotFound)
			[svg deleteCharactersInRange:range];
	}
	if(Matches(svg, @"<!(DOCTYPE|ENTITY)"))
		return nil;

	NSRange const root = [svg rangeOfString:@"<svg\\b[^>]*>" options:NSRegularExpressionSearch];
	if(root.location != NSNotFound)
		[svg replaceCharactersInRange:root withString:RootWithUsableSize([svg substringWithRange:root])];

	NSData* res = [svg dataUsingEncoding:NSUTF8StringEncoding];
	return [[[VSCodeSVGValidator alloc] init] validateData:res] ? res : nil;
}

// =================
// = Other Content =
// =================

static NSString* ExtensionForBitmap (NSData* data)
{
	NSString* res;
	if(CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, nullptr))
	{
		NSDictionary* const extensions = @{ @"public.png": @"png", @"public.jpeg": @"jpg", @"com.compuserve.gif": @"gif", @"org.webmproject.webp": @"webp" };
		NSString* type           = (__bridge NSString*)CGImageSourceGetType(source);
		NSDictionary* properties = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, nullptr));
		NSUInteger width         = [properties[(__bridge NSString*)kCGImagePropertyPixelWidth] unsignedIntegerValue];
		NSUInteger height        = [properties[(__bridge NSString*)kCGImagePropertyPixelHeight] unsignedIntegerValue];
		if(type && 0 < width && width <= kMaxImageSide && 0 < height && height <= kMaxImageSide)
			res = extensions[type];
		CFRelease(source);
	}
	return res;
}

// WOFF and WOFF2 are supported by the system
static id FontFromData (NSData* data)
{
	CTFontDescriptorRef descriptor = CTFontManagerCreateFontDescriptorFromData((__bridge CFDataRef)data);
	if(!descriptor)
		return nil;
	CTFontRef font = CTFontCreateWithFontDescriptor(descriptor, 16, nullptr);
	CFRelease(descriptor);
	return CFBridgingRelease(font);
}

static BOOL FontHasCharacters (id font, NSString* str)
{
	std::vector<unichar> characters(str.length);
	std::vector<CGGlyph> glyphs(str.length);
	[str getCharacters:characters.data() range:NSMakeRange(0, str.length)];
	return CTFontGetGlyphsForCharacters((__bridge CTFontRef)font, characters.data(), glyphs.data(), characters.size());
}

// The value of a CSS string, e.g. ‘\E001’
static NSString* UnescapeCSS (NSString* str)
{
	static NSRegularExpression* const escape = [NSRegularExpression regularExpressionWithPattern:@"\\\\(?:([0-9a-fA-F]{1,6})\\s?|(.))" options:0 error:nil];
	NSMutableString* res = [str mutableCopy];
	for(NSTextCheckingResult* match in [escape matchesInString:str options:0 range:NSMakeRange(0, str.length)].reverseObjectEnumerator)
	{
		NSString* replacement = @"";
		if([match rangeAtIndex:1].location != NSNotFound)
		{
			UTF32Char const ch = OSSwapHostToLittleInt32((uint32_t)strtoul([str substringWithRange:[match rangeAtIndex:1]].UTF8String, nullptr, 16));
			replacement = [[NSString alloc] initWithBytes:&ch length:sizeof(ch) encoding:NSUTF32LittleEndianStringEncoding] ?: @"";
		}
		else
		{
			replacement = [str substringWithRange:[match rangeAtIndex:2]];
		}
		[res replaceCharactersInRange:match.range withString:replacement];
	}
	return res;
}

// In points, for an icon of 16 × 16 points. VS Code’s file browser has text of 13 pixels.
static NSNumber* FontSize (NSString* str)
{
	if(!Matches(str, @"\\A[0-9]*\\.?[0-9]+(px|%|em)\\z"))
		return nil;
	double const value = str.doubleValue;
	double const size  = [str hasSuffix:@"%"] ? 13*value/100 : ([str hasSuffix:@"em"] ? 13*value : value);
	return @(MAX(4, MIN(size, 64)));
}

// ===================
// = VSCodeIconTheme =
// ===================

@interface VSCodeIconTheme ()
{
	NSString* _directory;
	NSData*(^_dataForFile)(NSString*);

	NSMutableDictionary<NSString*, NSData*>* _files;      // name in the written folder → content
	NSMutableDictionary<NSString*, NSString*>* _imageNames; // path in the extension → name in the written folder, or empty when unusable
	NSUInteger _totalBytes;

	NSDictionary* _sourceDefinitions;
	BOOL _usesCurrentColor;
	NSMutableDictionary<NSString*, NSDictionary*>* _fonts;  // id → { name, font, size }
	NSString* _defaultFontId;

	NSMutableDictionary<NSString*, NSDictionary*>* _definitions;
	NSMutableSet<NSString*>* _unusableDefinitions;
	NSMutableDictionary<NSString*, NSDictionary*>* _associations;
}
@end

@implementation VSCodeIconTheme
- (instancetype)initWithDocument:(id)document path:(NSString*)path dataForFile:(NSData*(^)(NSString*))dataForFile
{
	if(self = [super init])
	{
		_directory           = path.stringByDeletingLastPathComponent;
		_dataForFile         = dataForFile;
		_files               = [NSMutableDictionary dictionary];
		_imageNames          = [NSMutableDictionary dictionary];
		_fonts               = [NSMutableDictionary dictionary];
		_definitions         = [NSMutableDictionary dictionary];
		_unusableDefinitions = [NSMutableSet set];
		_associations        = [NSMutableDictionary dictionary];

		NSDictionary* theme = AsDictionary(document);
		_sourceDefinitions = AsDictionary(theme[@"iconDefinitions"]);
		_usesCurrentColor  = [theme[@"usesCurrentColor"] isKindOfClass:NSNumber.class] && [theme[@"usesCurrentColor"] boolValue];
		[self loadFonts:AsArray(theme[@"fonts"])];

		_associations[@"default"]      = [self convertAssociations:theme];
		_associations[@"light"]        = [self convertAssociations:AsDictionary(theme[@"light"])];
		_associations[@"highContrast"] = [self convertAssociations:AsDictionary(theme[@"highContrast"])];
	}
	return self;
}

- (BOOL)isEmpty                { return _definitions.count == 0; }
- (NSUInteger)iconCount        { return _definitions.count; }
- (NSUInteger)unusableCount    { return _unusableDefinitions.count; }

- (NSArray<NSString*>*)languageIds
{
	NSMutableSet* res = [NSMutableSet set];
	for(NSDictionary* associations in _associations.allValues)
		[res addObjectsFromArray:[associations[@"languageIds"] allKeys] ?: @[ ]];
	return [res.allObjects sortedArrayUsingSelector:@selector(compare:)];
}

- (NSData*)dataForFile:(NSString*)path limit:(NSUInteger)limit
{
	NSData* res = path.length ? _dataForFile([_directory stringByAppendingPathComponent:path]) : nil;
	return 0 < res.length && res.length <= limit && _totalBytes + res.length <= kMaxTotalBytes ? res : nil;
}

- (void)addFile:(NSString*)name content:(NSData*)data
{
	_files[name] = data;
	_totalBytes += data.length;
}

- (void)loadFonts:(NSArray*)fonts
{
	for(id item in fonts)
	{
		NSDictionary* font = AsDictionary(item);
		NSString* fontId   = AsString(font[@"id"]);
		if(!fontId || _fonts[fontId] || _fonts.count == 16)
			continue;

		for(id source in AsArray(font[@"src"]))
		{
			NSData* data = [self dataForFile:AsString(AsDictionary(source)[@"path"]) limit:kMaxFontBytes];
			id ctFont    = data ? FontFromData(data) : nil;
			if(!ctFont)
				continue;

			NSString* name = [NSString stringWithFormat:@"font-%lu", _fonts.count + 1];
			[self addFile:name content:data];
			_fonts[fontId] = @{ @"name": name, @"font": ctFont, @"size": FontSize(AsString(font[@"size"])) ?: FontSize(@"150%") };
			_defaultFontId = _defaultFontId ?: fontId;
			break;
		}
	}
}

// Returns the name it is written as
- (NSString*)addImage:(NSString*)path
{
	if(!path.length)
		return nil;
	if(NSString* name = _imageNames[path])
		return name.length ? name : nil;

	_imageNames[path] = @"";
	if(NSData* data = [self dataForFile:path limit:kMaxImageBytes])
	{
		BOOL isSVG          = [path.pathExtension.lowercaseString isEqualToString:@"svg"];
		NSString* extension = isSVG ? @"svg" : ExtensionForBitmap(data);
		data = isSVG ? SelfContainedSVG(data) : data;
		if(data && extension && [[NSImage alloc] initWithData:data].isValid)
		{
			_imageNames[path] = [NSString stringWithFormat:@"icon-%lu.%@", _imageNames.count, extension];
			[self addFile:_imageNames[path] content:data];
			return _imageNames[path];
		}
	}
	return nil;
}

- (NSDictionary*)convertDefinition:(NSDictionary*)definition
{
	NSString* path     = AsString(definition[@"iconPath"]);
	NSString* maskPath = AsString(definition[@"iconMaskPath"]);
	if(path.length || maskPath.length)
	{
		// A mask is filled with the color of the text
		if(_usesCurrentColor)
		{
			maskPath = path.length ? path : maskPath;
			path     = nil;
		}
		NSMutableDictionary* res = [NSMutableDictionary dictionary];
		res[@"image"] = [self addImage:path];
		res[@"mask"]  = [self addImage:maskPath];
		return res.count ? res : nil;
	}

	NSDictionary* font   = _fonts[AsString(definition[@"fontId"]) ?: _defaultFontId ?: @""];
	NSString* characters = AsString(definition[@"fontCharacter"]);
	characters = characters.length <= 64 ? UnescapeCSS(characters ?: @"") : nil;
	if(!font || !characters.length || !FontHasCharacters(font[@"font"], characters))
		return nil;

	NSMutableDictionary* res = [NSMutableDictionary dictionaryWithDictionary:@{
		@"font":       font[@"name"],
		@"size":       FontSize(AsString(definition[@"fontSize"])) ?: font[@"size"],
		@"characters": characters,
	}];
	if(Matches(AsString(definition[@"fontColor"]), @"\\A#([0-9a-f]{3,4}|[0-9a-f]{6}|[0-9a-f]{8})\\z"))
		res[@"color"] = definition[@"fontColor"];
	return res;
}

// Returns nil when there is no such definition, or it can’t be used
- (NSString*)addDefinition:(id)obj
{
	NSString* key = AsString(obj);
	if(!key || _definitions[key])
		return key;
	NSDictionary* source = AsDictionary(_sourceDefinitions[key]);
	if(!source || [_unusableDefinitions containsObject:key])
		return nil;

	_definitions[key] = [self convertDefinition:source];
	if(_definitions[key])
		return key;
	if([AsString(source[@"iconPath"]) length] || [AsString(source[@"iconMaskPath"]) length] || [AsString(source[@"fontCharacter"]) length]) // else meant to have no icon
		[_unusableDefinitions addObject:key];
	return nil;
}

- (NSDictionary*)convertAssociations:(NSDictionary*)source
{
	NSMutableDictionary* res = [NSMutableDictionary dictionary];
	for(NSString* kind in @[ @"file", @"folder", @"folderExpanded", @"rootFolder", @"rootFolderExpanded" ])
		res[kind] = [self addDefinition:source[kind]];

	for(NSString* kind in @[ @"fileNames", @"fileExtensions", @"languageIds", @"folderNames", @"folderNamesExpanded", @"rootFolderNames", @"rootFolderNamesExpanded" ])
	{
		NSMutableDictionary* converted = [NSMutableDictionary dictionary];
		NSDictionary* associations = AsDictionary(source[kind]);
		for(NSString* key in [associations.allKeys sortedArrayUsingSelector:@selector(compare:)])
		{
			// VS Code ignores the case of names
			BOOL isLanguage = [kind isEqualToString:@"languageIds"];
			if(key.length)
				converted[isLanguage ? key : key.lowercaseString.precomposedStringWithCanonicalMapping] = [self addDefinition:associations[key]];
		}
		if([kind isEqualToString:@"languageIds"] && !associations[@"jsonc"])
			converted[@"jsonc"] = converted[@"json"];
		if(converted.count)
			res[kind] = converted;
	}
	return res;
}

- (BOOL)writeToFolder:(NSString*)folder name:(NSString*)name identifier:(NSString*)uuid languageScopes:(NSDictionary<NSString*, NSArray<NSString*>*>*)languageScopes error:(NSError**)error
{
	if(![NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:error])
		return NO;
	for(NSString* file in _files)
	{
		if(![_files[file] writeToFile:[folder stringByAppendingPathComponent:file] options:0 error:error])
			return NO;
	}

	NSDictionary* plist = @{
		@"name":           name,
		@"uuid":           uuid,
		@"definitions":    _definitions,
		@"associations":   _associations,
		@"languageScopes": languageScopes,
	};
	NSData* data = [NSPropertyListSerialization dataWithPropertyList:plist format:NSPropertyListBinaryFormat_v1_0 options:0 error:error];
	return data && [data writeToFile:[folder stringByAppendingPathComponent:@"info.plist"] options:0 error:error];
}
@end
