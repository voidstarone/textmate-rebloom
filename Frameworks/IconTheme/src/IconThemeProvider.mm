#import "IconThemeProvider.h"
#import "IconTheme.h"
#import "FileLanguages.h"

static IconThemeVariant CurrentVariant ()
{
	if(NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast)
		return IconThemeVariantHighContrast;
	NSAppearanceName name = [NSAppearance.currentDrawingAppearance bestMatchFromAppearancesWithNames:@[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]];
	return [name isEqualToString:NSAppearanceNameDarkAqua] ? IconThemeVariantDark : IconThemeVariantLight;
}

static BOOL IsVolume (NSURL* url)
{
	NSArray* components = url.pathComponents;
	return components.count == 1 || components.count == 3 && [components[1] isEqualToString:@"Volumes"];
}

@interface IconThemeProvider ()
{
	IconTheme* _theme;
	FileLanguages* _languages;
	NSMutableDictionary<NSArray<NSString*>*, NSImage*>* _images; // by icon for each variant
}
@end

@implementation IconThemeProvider
- (instancetype)initWithTheme:(IconTheme*)theme languages:(FileLanguages*)languages
{
	if(self = [super init])
	{
		_theme     = theme;
		_languages = languages;
		_images    = [NSMutableDictionary dictionary];
	}
	return self;
}

- (NSImage*)imageWithIconForVariant:(NSString*(^)(IconThemeVariant))iconForVariant
{
	NSString* dark = iconForVariant(IconThemeVariantDark);
	if(!dark) // the others can only override this
		return nil;

	NSArray<NSString*>* icons = @[ dark, iconForVariant(IconThemeVariantLight), iconForVariant(IconThemeVariantHighContrast) ];
	NSImage* res = _images[icons];
	if(!res)
	{
		// The result of the block is cached by the image, for each appearance and resolution
		IconTheme* theme = _theme;
		res = [NSImage imageWithSize:NSMakeSize(16, 16) flipped:NO drawingHandler:^BOOL(NSRect dstRect){
			[theme drawIcon:icons[CurrentVariant()] inRect:dstRect];
			return YES;
		}];
		_images[icons] = res;
	}
	return res;
}

- (NSImage*)imageForURL:(NSURL*)url traits:(TMFileTraits)traits
{
	// Applications and volumes have their own icons, which tell more
	if(!url.isFileURL || (traits & TMFileTraitPackage) || (traits & TMFileTraitDirectory) && IsVolume(url))
		return nil;

	NSString* name       = url.lastPathComponent;
	NSString* parentName = url.URLByDeletingLastPathComponent.lastPathComponent;
	if(traits & TMFileTraitDirectory)
	{
		return [self imageWithIconForVariant:^(IconThemeVariant variant){
			return [_theme iconForFolder:name parentName:parentName expanded:(traits & TMFileTraitExpanded) != 0 root:(traits & TMFileTraitRoot) != 0 variant:variant];
		}];
	}

	NSString* languageId = [_languages languageForFileName:name];
	return [self imageWithIconForVariant:^(IconThemeVariant variant){
		return [_theme iconForFile:name parentName:parentName language:languageId variant:variant];
	}];
}

- (NSImage*)genericFileImage
{
	return [self imageWithIconForVariant:^(IconThemeVariant variant){
		return [_theme iconForFile:nil parentName:nil language:nil variant:variant];
	}];
}
@end
