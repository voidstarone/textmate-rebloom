NS_ASSUME_NONNULL_BEGIN

// Finds the VS Code language of a file, by name only: the grammar that has its file type
// gives the scope, and from the scope follows the language. Immutable.
@interface FileLanguages : NSObject
// Keys are file types as in a grammar: ‘py’, ‘html.erb’, or ‘Makefile’.
- (instancetype)initWithScopesForFileTypes:(NSDictionary<NSString*, NSString*>*)scopesForFileTypes scopesForLanguages:(NSDictionary<NSString*, NSArray<NSString*>*>*)scopesForLanguages;
- (nullable NSString*)languageForFileName:(NSString*)name;
@end

NS_ASSUME_NONNULL_END
