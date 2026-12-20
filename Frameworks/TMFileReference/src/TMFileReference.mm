#import "TMFileReference.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

NSNotificationName const TMURLWillCloseNotification = @"TMURLWillCloseNotification";
NSNotificationName const TMFileIconsDidChangeNotification = @"TMFileIconsDidChangeNotification";

static id<TMFileIconProvider> IconProvider;

@interface TMFileReference ()
{
	NSUInteger _openCount;
	NSUInteger _modifiedCount;
	NSImage* _fixedImage;
	NSImage* _image;
	NSImage* _standardImage; // without icon provider
	NSMutableDictionary<NSNumber*, NSImage*>* _imagesForTraits;
}
@property (nonatomic, readonly) NSURL* URL;
@end

@implementation TMFileReference
+ (NSSet*)keyPathsForValuesAffectingIcon { return [NSSet setWithObjects:@"image", @"modified", nil]; }

+ (NSMapTable<NSURL*, TMFileReference*>*)mapTable
{
	static NSMapTable<NSURL*, TMFileReference*>* mapTable = [NSMapTable strongToWeakObjectsMapTable];
	return mapTable;
}

+ (id<TMFileIconProvider>)iconProvider
{
	return IconProvider;
}

+ (void)setIconProvider:(id<TMFileIconProvider>)newIconProvider
{
	NSAssert(NSThread.isMainThread, @"This method must be called on main thread");

	IconProvider = newIconProvider;
	for(TMFileReference* fileReference in [self mapTable].objectEnumerator.allObjects)
		[fileReference discardImages];
	[NSNotificationCenter.defaultCenter postNotificationName:TMFileIconsDidChangeNotification object:self];
}

+ (NSImage*)genericFileImage
{
	return IconProvider.genericFileImage ?: [NSWorkspace.sharedWorkspace iconForContentType:UTTypeData];
}

+ (TMFileReference*)fileReferenceWithURL:(NSURL*)url
{
	NSAssert(NSThread.isMainThread, @"This method must be called on main thread");

	if(!url)
		return nil;

	NSMapTable<NSURL*, TMFileReference*>* _mapTable = [self mapTable];
	TMFileReference* bindingProxy = [_mapTable objectForKey:url.absoluteURL];
	if(!bindingProxy)
	{
		bindingProxy = [[TMFileReference alloc] initWithURL:url.absoluteURL];
		[_mapTable setObject:bindingProxy forKey:url.absoluteURL];
	}
	return bindingProxy;
}

+ (TMFileReference*)fileReferenceWithImage:(NSImage*)image
{
	return [[TMFileReference alloc] initWithImage:image];
}

+ (NSImage*)imageForURL:(NSURL*)url size:(NSSize)size
{
	NSImage* image = [[TMFileReference fileReferenceWithURL:url].image copy];
	image.size = size;
	return image;
}

- (instancetype)initWithURL:(NSURL*)url
{
	if(self = [super init])
		_URL = url;
	return self;
}

- (instancetype)initWithImage:(NSImage*)image
{
	if(self = [super init])
		_fixedImage = image;
	return self;
}

#ifndef NDEBUG
- (void)dealloc
{
	NSAssert(_openCount == 0, @"-[TMFileReference dealloc] Open count is not zero: %lu", _openCount);
}
#endif

- (NSUInteger)hash                    { return [_URL hash]; }
- (BOOL)isEqual:(TMFileReference*)rhs { return [rhs isKindOfClass:[self class]] && [_URL isEqual:rhs.URL]; }

- (BOOL)isClosable
{
	return _openCount != 0;
}

- (BOOL)isModified
{
	return _modifiedCount != 0;
}

- (NSImage*)icon
{
	return [self iconForImage:self.image];
}

- (NSImage*)iconWithTraits:(TMFileTraits)traits
{
	return [self iconForImage:[self imageWithTraits:traits]];
}

- (NSImage*)iconForImage:(NSImage*)res
{
	return self.isModified ? [NSImage imageWithSize:res.size flipped:NO drawingHandler:^BOOL(NSRect dstRect){
		[res drawInRect:dstRect fromRect:NSZeroRect operation:NSCompositingOperationCopy fraction:0.4];
		return YES;
	}] : res;
}

- (void)performClose:(id)sender
{
	[NSNotificationCenter.defaultCenter postNotificationName:TMURLWillCloseNotification object:self userInfo:@{ @"URL": _URL }];
}

- (void)increaseOpenCount
{
	[self willChangeValueForKey:@"closable"];
	++_openCount;
	[self didChangeValueForKey:@"closable"];
}

- (void)decreaseOpenCount
{
	NSAssert(_openCount != 0, @"-[TMFileReference decreaseOpenCount] Open count is zero");

	[self willChangeValueForKey:@"closable"];
	--_openCount;
	[self didChangeValueForKey:@"closable"];
}

- (void)increaseModifiedCount
{
	NSAssert(_openCount != 0, @"-[TMFileReference increaseModifiedCount] Open count is zero");

	[self willChangeValueForKey:@"modified"];
	++_modifiedCount;
	[self didChangeValueForKey:@"modified"];
}

- (void)decreaseModifiedCount
{
	NSAssert(_modifiedCount != 0, @"-[TMFileReference decreaseModifiedCount] Modified count is zero");

	[self willChangeValueForKey:@"modified"];
	--_modifiedCount;
	[self didChangeValueForKey:@"modified"];
}

// =========
// = Image =
// =========

- (void)setSCMStatus:(scm::status::type)newSCMStatus
{
	if(_SCMStatus == newSCMStatus)
		return;
	_SCMStatus = newSCMStatus;

	[self discardImages];
}

- (void)discardImages
{
	if(_image || _standardImage || _imagesForTraits)
	{
		[self willChangeValueForKey:@"image"];
		_image           = nil;
		_standardImage   = nil;
		_imagesForTraits = nil;
		[self didChangeValueForKey:@"image"];
	}
}

static NSImage* ImageNamed (NSString* imageName)
{
	if(!imageName)
		return nil;

	static NSMutableDictionary* imageCache = [NSMutableDictionary dictionary];

	@synchronized(imageCache) {
		if(!imageCache[imageName])
		{
			if(NSURL* imageURL = [NSBundle.mainBundle URLForResource:imageName withExtension:@"icns" subdirectory:@"DocumentTypes"])
				imageCache[imageName] = [[NSImage alloc] initWithContentsOfURL:imageURL];
		}
		return imageCache[imageName];
	}
}

static NSImage* AliasBadge ()
{
	static NSImage* const badge = []() -> NSImage* {
		NSImage* res;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
		IconRef iconRef;
		if(GetIconRef(kOnSystemDisk, kSystemIconsCreator, kAliasBadgeIcon, &iconRef) == noErr)
		{
			res = [[NSImage alloc] initWithIconRef:iconRef];
			ReleaseIconRef(iconRef);
		}
#pragma clang diagnostic pop
		return res;
	}();
	return badge;
}

static NSImage* SCMBadge (scm::status::type scmStatus)
{
	switch(scmStatus)
	{
		case scm::status::conflicted:   return ImageNamed(@"scm-badge-conflicted");
		case scm::status::modified:     return ImageNamed(@"scm-badge-modified");
		case scm::status::added:        return ImageNamed(@"scm-badge-added");
		case scm::status::deleted:      return ImageNamed(@"scm-badge-deleted");
		case scm::status::unversioned:  return ImageNamed(@"scm-badge-unversioned");
		case scm::status::mixed:        return ImageNamed(@"scm-badge-mixed");
		default:                        return nil;
	}
}

static BOOL IsSymbolicLink (NSURL* url)
{
	NSError* error;
	NSURLFileResourceType type;
	if([url getResourceValue:&type forKey:NSURLFileResourceTypeKey error:&error])
		return [type isEqual:NSURLFileResourceTypeSymbolicLink];
	os_log_error(OS_LOG_DEFAULT, "No NSURLFileResourceTypeKey for %{public}@: %{public}@", url.path.stringByAbbreviatingWithTildeInPath, error);
	return NO;
}

static NSImage* CustomImageForURL (NSURL* url)
{
	static NSDictionary* const customBindings = []{
		NSMutableDictionary* res = [NSMutableDictionary dictionary];
		NSDictionary* dict = [NSDictionary dictionaryWithContentsOfFile:[NSBundle.mainBundle pathForResource:@"DocumentTypes/bindings" ofType:@"plist"]];
		[dict enumerateKeysAndObjectsUsingBlock:^(NSString* file, NSArray<NSString*>* extensions, BOOL* stop){
			for(NSString* extension in extensions)
				res[extension.lowercaseString] = file;
		}];
		return [res copy];
	}();

	NSString* pathName  = url.lastPathComponent.lowercaseString;
	NSString* imageName = customBindings[pathName];

	NSRange range = [pathName rangeOfString:@"."];
	if(range.location != NSNotFound)
	{
		imageName = customBindings[[pathName substringFromIndex:NSMaxRange(range)]];
		imageName = imageName ?: customBindings[pathName.pathExtension];
	}
	return ImageNamed(imageName);
}

// Accesses the disk. The link badge is only needed when it isn’t part of the image.
static NSImage* StandardImageForURL (NSURL* url, scm::status::type scmStatus, BOOL* needsLinkBadge)
{
	if(scmStatus == scm::status::deleted)
		return [NSWorkspace.sharedWorkspace iconForContentType:UTTypeData];

	if(url.isFileURL)
	{
		NSImage* image = url.hasDirectoryPath ? nil : CustomImageForURL(url);
		if(image)
		{
			*needsLinkBadge = IsSymbolicLink(url);
			return image;
		}

		NSError* error;
		if(![url getResourceValue:&image forKey:NSURLEffectiveIconKey error:&error])
			os_log_error(OS_LOG_DEFAULT, "No NSURLEffectiveIconKey for %{public}@: %{public}@", url, error);
		return image;
	}

	if([url.scheme isEqualToString:@"computer"])
		return [NSImage imageNamed:NSImageNameComputer];
	return [NSWorkspace.sharedWorkspace iconForContentType:url.hasDirectoryPath ? UTTypeFolder : UTTypeData];
}

// The system’s badge fills small icons, and those of themes are often just thin lines
static NSRect RectForLinkBadge (NSRect rect, BOOL isSmall)
{
	return isSmall ? NSMakeRect(NSMinX(rect), NSMinY(rect), round(NSWidth(rect)*0.6), round(NSHeight(rect)*0.6)) : rect;
}

static NSImage* ImageWithBadges (scm::status::type scmStatus, BOOL hasSmallLinkBadge, NSImage*(^imageHandler)(BOOL* needsLinkBadge))
{
	return [NSImage imageWithSize:NSMakeSize(16, 16) flipped:NO drawingHandler:^BOOL(NSRect dstRect){
		BOOL needsLinkBadge = NO;
		NSImage* image = imageHandler(&needsLinkBadge);
		if(!image)
			return NO;

		[image drawInRect:dstRect fromRect:NSZeroRect operation:NSCompositingOperationCopy fraction:1];
		[SCMBadge(scmStatus) drawInRect:dstRect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];
		if(needsLinkBadge)
			[AliasBadge() drawInRect:RectForLinkBadge(dstRect, hasSmallLinkBadge) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];
		return YES;
	}];
}

- (NSImage*)standardImage
{
	if(!_standardImage)
	{
		NSURL* url                  = _URL;
		scm::status::type scmStatus = _SCMStatus;
		_standardImage = ImageWithBadges(scmStatus, NO, ^NSImage*(BOOL* needsLinkBadge){
			return StandardImageForURL(url, scmStatus, needsLinkBadge);
		});
	}
	return _standardImage;
}

- (NSImage*)image
{
	if(_fixedImage)
		return _fixedImage;

	if(!_image)
	{
		NSURL* url                  = _URL;
		scm::status::type scmStatus = _SCMStatus;
		if(NSImage* image = [IconProvider imageForURL:url traits:url.hasDirectoryPath ? TMFileTraitDirectory : 0])
		{
			BOOL mayBeLink = url.isFileURL && !url.hasDirectoryPath && scmStatus != scm::status::deleted;
			_image = ImageWithBadges(scmStatus, YES, ^NSImage*(BOOL* needsLinkBadge){
				*needsLinkBadge = mayBeLink && IsSymbolicLink(url);
				return image;
			});
		}
		else
		{
			_image = self.standardImage;
		}
	}
	return _image;
}

- (NSImage*)imageWithTraits:(TMFileTraits)traits
{
	if(_fixedImage || !IconProvider)
		return self.image;

	NSImage* res = _imagesForTraits[@(traits)];
	if(!res)
	{
		if(NSImage* image = [IconProvider imageForURL:_URL traits:traits])
		{
			res = ImageWithBadges(_SCMStatus, YES, ^NSImage*(BOOL* needsLinkBadge){
				*needsLinkBadge = traits & TMFileTraitSymbolicLink ? YES : NO;
				return image;
			});
		}
		else
		{
			res = self.standardImage; // not self.image, as the provider would be asked again without the traits
		}
		_imagesForTraits = _imagesForTraits ?: [NSMutableDictionary dictionary];
		_imagesForTraits[@(traits)] = res;
	}
	return res;
}
@end
