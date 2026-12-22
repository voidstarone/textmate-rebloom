NS_ASSUME_NONNULL_BEGIN

// What became of an extension’s contributions.
@interface VSCodeConversion : NSObject
@property (nonatomic, readonly) NSUInteger grammarCount;
@property (nonatomic, readonly) NSUInteger settingsCount;       // languages with comment markers, bracket pairs, etc.
@property (nonatomic, readonly) NSUInteger editorDefaultsCount; // languages with a tab size, soft tabs or soft wrap
@property (nonatomic, readonly) NSUInteger snippetCount;
@property (nonatomic, readonly) NSUInteger themeCount;
@property (nonatomic, readonly) NSUInteger iconThemeCount;
@property (nonatomic, readonly) NSArray<NSString*>* scopes;         // of the grammars that are on
@property (nonatomic, readonly) NSArray<NSString*>* disabledScopes; // of grammars that are off because another bundle has the language
@property (nonatomic, readonly) NSArray<NSString*>* problems;       // what should have been converted, but could not be
@property (nonatomic, readonly, getter = isEmpty) BOOL empty;
@end

// An unpacked VS Code extension, which can be written as a TextMate bundle. Only
// its declarative parts (grammars, language configurations, editor defaults, snippets,
// color themes and file icon themes) have a counterpart, its code is never run.
@interface VSCodeExtension : NSObject
@property (nonatomic, readonly) NSString* identifier;                       // ‘publisher.name’, safe to use as file name
@property (nonatomic, readonly) NSString* name;
@property (nonatomic, readonly, nullable) NSString* version;                // as in the manifest
@property (nonatomic, readonly) NSUUID* bundleIdentifier;                   // the same for all versions of the extension
@property (nonatomic, readonly) NSArray<NSString*>* unsupportedContributions; // E.g. ‘3 commands’

// Recorded in the bundle when set, as programs in the folder are used from there.
@property (nonatomic, copy, nullable) NSString* permanentFolder;

// The ‘identifier’ of an extension, which is in lowercase and of limited length.
+ (NSString*)identifierForExtensionNamed:(NSString*)name publisher:(NSString*)publisher;

+ (nullable instancetype)extensionWithFolder:(NSString*)folder error:(NSError**)error;

// ‘scopeProviders’ has the bundles with a grammar for a language, by the scope from
// bundles::canonical_language_scope(). When one is not this extension’s bundle, the
// extension’s grammar and settings for the language are written to be off by default
// (see bundles::languages_t), so that the bundle in use stays in use.
- (nullable VSCodeConversion*)writeBundleToPath:(NSString*)path scopeProviders:(NSDictionary<NSString*, NSSet<NSUUID*>*>*)scopeProviders error:(NSError**)error;
@end

NS_ASSUME_NONNULL_END
