#import <scm/status.h>

NS_ASSUME_NONNULL_BEGIN

extern NSNotificationName const TMURLWillCloseNotification;
extern NSNotificationName const TMFileIconsDidChangeNotification; // there is another icon provider

typedef NS_OPTIONS(NSUInteger, TMFileTraits) {
	TMFileTraitDirectory    = 1 << 0, // or a link to one
	TMFileTraitExpanded     = 1 << 1,
	TMFileTraitRoot         = 1 << 2, // the folder shown by a file browser
	TMFileTraitPackage      = 1 << 3,
	TMFileTraitSymbolicLink = 1 << 4,
};

// Replaces the standard icons. Called on the main thread for each file shown, so must not
// access the disk. Badges are added to the image, which is drawn when needed, on any thread.
@protocol TMFileIconProvider <NSObject>
- (nullable NSImage*)imageForURL:(NSURL*)url traits:(TMFileTraits)traits; // nil for the standard icon
@property (nonatomic, readonly, nullable) NSImage* genericFileImage;
@end

@interface TMFileReference : NSObject
+ (instancetype)fileReferenceWithURL:(nullable NSURL*)url;
+ (instancetype)fileReferenceWithImage:(NSImage*)image;
+ (NSImage*)imageForURL:(NSURL*)url size:(NSSize)size;

@property (class, nonatomic, nullable) id<TMFileIconProvider> iconProvider; // setting it updates all icons, also when it is the same
@property (class, nonatomic, readonly) NSImage* genericFileImage;           // for a file not on disk

// For those who know more about the file than its URL tells. The images are cached.
- (NSImage*)imageWithTraits:(TMFileTraits)traits;
- (NSImage*)iconWithTraits:(TMFileTraits)traits; // image with alpha = 0.4 when isModified == YES

@property (nonatomic, readonly)                      NSImage* image;
@property (nonatomic, readonly)                      NSImage* icon;     // image with alpha = 0.4 when isModified == YES
@property (nonatomic, readonly, getter = isClosable) BOOL     closable;
@property (nonatomic, readonly, getter = isModified) BOOL     modified;

- (void)performClose:(id)sender;

// ==================================================================
// = These methods are for “owners”, e.g. TMDocument and SCMManager =
// ==================================================================

@property (nonatomic) scm::status::type SCMStatus;

- (void)increaseOpenCount;
- (void)decreaseOpenCount;

- (void)increaseModifiedCount;
- (void)decreaseModifiedCount;
@end

NS_ASSUME_NONNULL_END
