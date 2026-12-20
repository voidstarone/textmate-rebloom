NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSUInteger, IconThemeVariant) {
	IconThemeVariantDark = 0, // what a theme has by default
	IconThemeVariantLight,
	IconThemeVariantHighContrast,
};

// A file icon theme, as written by BundlesManager’s VSCodeIconTheme: which icon a file has,
// with the precedence of VS Code, and drawing it. Finding the icon does not access the disk.
// Can be used on any thread.
@interface IconTheme : NSObject
@property (nonatomic, readonly) NSString* name;
@property (nonatomic, readonly) NSString* identifier;
@property (nonatomic, readonly) NSDictionary<NSString*, NSArray<NSString*>*>* scopesForLanguages; // all languages that have an icon

+ (nullable instancetype)themeWithContentsOfFolder:(NSString*)folder;

// The names of icons, or nil when the theme has none. Names of files are without folder,
// ‘parentName’ is the name of the folder, as a theme can have icons for ‘parent/name’.
- (nullable NSString*)iconForFile:(nullable NSString*)name parentName:(nullable NSString*)parentName language:(nullable NSString*)languageId variant:(IconThemeVariant)variant;
- (nullable NSString*)iconForFolder:(NSString*)name parentName:(nullable NSString*)parentName expanded:(BOOL)isExpanded root:(BOOL)isRoot variant:(IconThemeVariant)variant;

// Colors follow the current drawing appearance, when the theme has none.
- (void)drawIcon:(NSString*)icon inRect:(NSRect)rect;
@end

NS_ASSUME_NONNULL_END
