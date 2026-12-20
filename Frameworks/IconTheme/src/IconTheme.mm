#import "IconTheme.h"
#import <CoreText/CoreText.h>

static CGFloat const kIconSize = 16; // what font sizes are for

static NSString* AsString (id obj)         { return [obj isKindOfClass:NSString.class] ? obj : nil; }
static NSDictionary* AsDictionary (id obj) { return [obj isKindOfClass:NSDictionary.class] ? obj : nil; }

static NSString* Normalize (NSString* name)
{
	return name.lowercaseString.precomposedStringWithCanonicalMapping;
}

static NSColor* ColorFromString (NSString* str)
{
	if(![str hasPrefix:@"#"])
		return nil;

	std::string hex = [str substringFromIndex:1].UTF8String;
	if(hex.find_first_not_of("0123456789abcdefABCDEF") != std::string::npos)
		return nil;
	if(hex.size() == 3 || hex.size() == 4)
	{
		std::string expanded;
		for(char ch : hex)
			expanded.append(2, ch);
		hex = expanded;
	}
	if(hex.size() == 6)
		hex += "ff";
	if(hex.size() != 8)
		return nil;

	unsigned long const rgba = strtoul(hex.c_str(), nullptr, 16);
	return [NSColor colorWithSRGBRed:((rgba >> 24) & 0xFF)/255.0 green:((rgba >> 16) & 0xFF)/255.0 blue:((rgba >> 8) & 0xFF)/255.0 alpha:(rgba & 0xFF)/255.0];
}

// ==============================
// = What draws a kind of icon  =
// ==============================

@protocol IconThemeDrawing <NSObject>
- (void)drawInRect:(NSRect)rect;
@end

@interface IconThemeImage : NSObject <IconThemeDrawing>
{
	NSImage* _image;
	NSImage* _mask; // drawn over the image, in the color of text
}
@end

@implementation IconThemeImage
- (instancetype)initWithImage:(NSImage*)image mask:(NSImage*)mask
{
	if(self = [super init])
	{
		_image = image;
		_mask  = mask;
	}
	return image || mask ? self : nil;
}

static void DrawImage (NSImage* image, NSRect rect)
{
	NSSize const size = image.size;
	if(size.width <= 0 || size.height <= 0)
		return;

	CGFloat const scale = MIN(NSWidth(rect)/size.width, NSHeight(rect)/size.height);
	NSSize const fitted = NSMakeSize(size.width*scale, size.height*scale);
	NSRect const dst    = NSMakeRect(NSMidX(rect) - fitted.width/2, NSMidY(rect) - fitted.height/2, fitted.width, fitted.height);
	[image drawInRect:dst fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:@{ NSImageHintInterpolation: @(NSImageInterpolationHigh) }];
}

- (void)drawInRect:(NSRect)rect
{
	if(_image)
		DrawImage(_image, rect);

	if(_mask)
	{
		CGContextRef context = NSGraphicsContext.currentContext.CGContext;
		CGContextSaveGState(context);
		CGContextBeginTransparencyLayerWithRect(context, rect, nullptr);
		DrawImage(_mask, rect);
		[NSColor.labelColor set];
		NSRectFillUsingOperation(rect, NSCompositingOperationSourceIn);
		CGContextEndTransparencyLayer(context);
		CGContextRestoreGState(context);
	}
}
@end

@interface IconThemeCharacters : NSObject <IconThemeDrawing>
{
	NSString* _characters;
	id _font;
	NSColor* _color;
}
@end

@implementation IconThemeCharacters
- (instancetype)initWithCharacters:(NSString*)characters descriptor:(id)descriptor size:(CGFloat)size color:(NSColor*)color
{
	if(!characters.length || !descriptor || !(0 < size && size <= 256))
		return nil;
	if(self = [super init])
	{
		_characters = characters;
		_font       = CFBridgingRelease(CTFontCreateWithFontDescriptor((__bridge CTFontDescriptorRef)descriptor, size, nullptr));
		_color      = color;
	}
	return self;
}

- (void)drawInRect:(NSRect)rect
{
	NSAttributedString* str = [[NSAttributedString alloc] initWithString:_characters attributes:@{
		(__bridge NSString*)kCTFontAttributeName:            _font,
		(__bridge NSString*)kCTForegroundColorAttributeName: (__bridge id)(_color ?: NSColor.labelColor).CGColor,
	}];

	CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)str);
	// Icon fonts differ in where they place the glyph, so center what is visible
	CGRect const bounds = CTLineGetBoundsWithOptions(line, kCTLineBoundsUseGlyphPathBounds);
	if(!CGRectIsEmpty(bounds))
	{
		CGFloat const side  = MIN(NSWidth(rect), NSHeight(rect));
		CGFloat const scale = MIN(side/kIconSize, side/MAX(CGRectGetWidth(bounds), CGRectGetHeight(bounds)));

		NSGraphicsContext* graphicsContext = NSGraphicsContext.currentContext;
		CGContextRef context = graphicsContext.CGContext;
		CGContextSaveGState(context);
		CGContextTranslateCTM(context, NSMidX(rect), NSMidY(rect));
		CGContextScaleCTM(context, scale, graphicsContext.isFlipped ? -scale : scale);
		CGContextSetTextMatrix(context, CGAffineTransformIdentity);
		CGContextSetTextPosition(context, -CGRectGetMidX(bounds), -CGRectGetMidY(bounds));
		CTLineDraw(line, context);
		CGContextRestoreGState(context);
	}
	CFRelease(line);
}
@end

// =============
// = IconTheme =
// =============

@interface IconTheme ()
{
	NSString* _folder;
	NSDictionary<NSString*, NSDictionary*>* _definitions;
	NSArray<NSDictionary<NSString*, id>*>* _associations; // by variant

	NSLock* _lock; // for the following
	NSMutableDictionary<NSString*, id>* _drawings;        // NSNull when it can’t be drawn
	NSMutableDictionary<NSString*, id>* _fontDescriptors;
}
@end

@implementation IconTheme
+ (instancetype)themeWithContentsOfFolder:(NSString*)folder
{
	return [[self alloc] initWithFolder:folder];
}

- (instancetype)initWithFolder:(NSString*)folder
{
	if(self = [super init])
	{
		NSData* data        = [NSData dataWithContentsOfFile:[folder stringByAppendingPathComponent:@"info.plist"]];
		NSDictionary* plist = data ? AsDictionary([NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:nil error:nil]) : nil;

		_folder     = folder;
		_name       = AsString(plist[@"name"]);
		_identifier = AsString(plist[@"uuid"]);
		if(!_name.length || !_identifier.length)
			return nil;

		_lock            = [[NSLock alloc] init];
		_drawings        = [NSMutableDictionary dictionary];
		_fontDescriptors = [NSMutableDictionary dictionary];
		_definitions     = [self validDictionary:plist[@"definitions"] valueClass:NSDictionary.class];

		NSDictionary* associations = AsDictionary(plist[@"associations"]);
		_associations = @[
			[self validAssociations:associations[@"default"]],
			[self validAssociations:associations[@"light"]],
			[self validAssociations:associations[@"highContrast"]],
		];

		NSDictionary* languageScopes = [self validDictionary:plist[@"languageScopes"] valueClass:NSArray.class];
		NSMutableDictionary* scopes = [NSMutableDictionary dictionary];
		for(NSDictionary* dict in _associations)
		{
			for(NSString* languageId in dict[@"languageIds"])
				scopes[languageId] = [languageScopes[languageId] filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id obj, NSDictionary*){ return AsString(obj) != nil; }]] ?: @[ ];
		}
		_scopesForLanguages = scopes;
	}
	return self;
}

- (NSDictionary*)validDictionary:(id)obj valueClass:(Class)klass
{
	NSMutableDictionary* res = [NSMutableDictionary dictionary];
	NSDictionary* dict = AsDictionary(obj);
	for(NSString* key in dict)
	{
		if([dict[key] isKindOfClass:klass])
			res[key] = dict[key];
	}
	return res;
}

// Values are the name of an icon, or a dictionary with such
- (NSDictionary*)validAssociations:(id)obj
{
	NSMutableDictionary* res = [[self validDictionary:obj valueClass:NSString.class] mutableCopy];
	NSDictionary* dictionaries = [self validDictionary:obj valueClass:NSDictionary.class];
	for(NSString* key in dictionaries)
		res[key] = [self validDictionary:dictionaries[key] valueClass:NSString.class];
	return res;
}

// ==========
// = Lookup =
// ==========

// Each step of the precedence looks at the variant first, then at the default
- (NSArray<NSDictionary*>*)associationsForVariant:(IconThemeVariant)variant
{
	return variant == IconThemeVariantDark ? @[ _associations[0] ] : @[ _associations[variant], _associations[0] ];
}

static NSString* Lookup (NSArray<NSDictionary*>* sections, NSString* kind, NSString* name, NSString* parentName)
{
	for(NSString* key in parentName.length ? @[ [NSString stringWithFormat:@"%@/%@", parentName, name], name ] : @[ name ])
	{
		for(NSDictionary* section in sections)
		{
			if(NSString* res = AsString(AsDictionary(section[kind])[key]))
				return res;
		}
	}
	return nil;
}

static NSString* LookupDefault (NSArray<NSDictionary*>* sections, NSArray<NSString*>* kinds)
{
	for(NSDictionary* section in sections)
	{
		for(NSString* kind in kinds)
		{
			if(NSString* res = AsString(section[kind]))
				return res;
		}
	}
	return nil;
}

- (NSString*)iconForFile:(NSString*)name parentName:(NSString*)parentName language:(NSString*)languageId variant:(IconThemeVariant)variant
{
	NSArray<NSDictionary*>* sections = [self associationsForVariant:variant];
	if(name.length)
	{
		name       = Normalize(name);
		parentName = Normalize(parentName);
		if(NSString* res = Lookup(sections, @"fileNames", name, parentName))
			return res;

		// For ‘foo.test.js’ first ‘test.js’, then ‘js’
		for(NSRange dot = [name rangeOfString:@"."]; dot.location != NSNotFound; dot = [name rangeOfString:@"."])
		{
			name = [name substringFromIndex:NSMaxRange(dot)];
			if(NSString* res = Lookup(sections, @"fileExtensions", name, parentName))
				return res;
		}
	}

	if(languageId)
	{
		if(NSString* res = Lookup(sections, @"languageIds", languageId, nil))
			return res;
	}
	return LookupDefault(sections, @[ @"file" ]);
}

- (NSString*)iconForFolder:(NSString*)name parentName:(NSString*)parentName expanded:(BOOL)isExpanded root:(BOOL)isRoot variant:(IconThemeVariant)variant
{
	NSArray<NSDictionary*>* sections = [self associationsForVariant:variant];
	name       = Normalize(name);
	parentName = isRoot ? nil : Normalize(parentName);
	if(isExpanded)
	{
		if(NSString* res = Lookup(sections, isRoot ? @"rootFolderNamesExpanded" : @"folderNamesExpanded", name, parentName) ?: LookupDefault(sections, isRoot ? @[ @"rootFolderExpanded", @"folderExpanded" ] : @[ @"folderExpanded" ]))
			return res;
	}
	return Lookup(sections, isRoot ? @"rootFolderNames" : @"folderNames", name, parentName) ?: LookupDefault(sections, isRoot ? @[ @"rootFolder", @"folder" ] : @[ @"folder" ]);
}

// ===========
// = Drawing =
// ===========

// Only files in the theme’s folder
- (NSString*)pathForFile:(id)obj
{
	NSString* name = AsString(obj);
	return name.length && [name rangeOfString:@"/"].location == NSNotFound && ![name hasPrefix:@"."] ? [_folder stringByAppendingPathComponent:name] : nil;
}

- (NSImage*)imageNamed:(id)name
{
	NSString* path = [self pathForFile:name];
	return path ? [[NSImage alloc] initWithContentsOfFile:path] : nil;
}

- (id)fontDescriptorNamed:(id)name
{
	NSString* path = [self pathForFile:name];
	if(path && !_fontDescriptors[name])
	{
		NSData* data  = [NSData dataWithContentsOfFile:path];
		id descriptor = data ? CFBridgingRelease(CTFontManagerCreateFontDescriptorFromData((__bridge CFDataRef)data)) : nil;
		_fontDescriptors[name] = descriptor ?: NSNull.null;
	}
	return path && _fontDescriptors[name] != NSNull.null ? _fontDescriptors[name] : nil;
}

- (id<IconThemeDrawing>)drawingForIcon:(NSString*)icon
{
	if(!_drawings[icon])
	{
		id<IconThemeDrawing> drawing;
		if(NSDictionary* definition = _definitions[icon])
		{
			NSNumber* size = [definition[@"size"] isKindOfClass:NSNumber.class] ? definition[@"size"] : @(1.5*13);
			if(definition[@"font"])
					drawing = [[IconThemeCharacters alloc] initWithCharacters:AsString(definition[@"characters"]) descriptor:[self fontDescriptorNamed:definition[@"font"]] size:size.doubleValue color:ColorFromString(AsString(definition[@"color"]))];
			else	drawing = [[IconThemeImage alloc] initWithImage:[self imageNamed:definition[@"image"]] mask:[self imageNamed:definition[@"mask"]]];
		}
		if(!drawing)
			os_log_error(OS_LOG_DEFAULT, "Icon ‘%{public}@’ of theme ‘%{public}@’ can’t be drawn", icon, _name);
		_drawings[icon] = (id)drawing ?: NSNull.null;
	}
	id res = _drawings[icon];
	return res != NSNull.null ? res : nil;
}

- (void)drawIcon:(NSString*)icon inRect:(NSRect)rect
{
	[_lock lock];
	[[self drawingForIcon:icon] drawInRect:rect];
	[_lock unlock];
}
@end
