#import <TMFileReference/TMFileReference.h>

@class IconTheme, FileLanguages;

NS_ASSUME_NONNULL_BEGIN

// Has the images of an icon theme. Files with the same icon share the image.
@interface IconThemeProvider : NSObject <TMFileIconProvider>
- (instancetype)initWithTheme:(IconTheme*)theme languages:(FileLanguages*)languages;
@end

NS_ASSUME_NONNULL_END
