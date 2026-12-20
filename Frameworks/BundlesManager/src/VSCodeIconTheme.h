NS_ASSUME_NONNULL_BEGIN

// A file icon theme of a VS Code extension, converted to the folder that IconTheme
// (in the framework of that name) reads. Everything is checked and kept in memory until
// it is written: images and fonts get names of our own, and only those in use are kept.
@interface VSCodeIconTheme : NSObject
@property (nonatomic, readonly, getter = isEmpty) BOOL empty; // no usable icons
@property (nonatomic, readonly) NSUInteger iconCount;
@property (nonatomic, readonly) NSUInteger unusableCount;      // icons left out, e.g. as the file is missing
@property (nonatomic, readonly) NSArray<NSString*>* languageIds;

// ‘document’ is the parsed theme, and ‘path’ where it is in the extension, which
// paths in the theme are relative to. ‘dataForFile’ must refuse files outside of it.
- (instancetype)initWithDocument:(nullable id)document path:(NSString*)path dataForFile:(NSData* _Nullable(^)(NSString* path))dataForFile;

// ‘languageScopes’ has the grammar scopes for the theme’s languages
- (BOOL)writeToFolder:(NSString*)folder name:(NSString*)name identifier:(NSString*)uuid languageScopes:(NSDictionary<NSString*, NSArray<NSString*>*>*)languageScopes error:(NSError**)error;
@end

// The SVG without document type and XML declaration, or nil when it is not valid or
// refers to anything outside of itself.
NSData* _Nullable SelfContainedSVG (NSData* data);

NS_ASSUME_NONNULL_END
