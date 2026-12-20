NS_ASSUME_NONNULL_BEGIN

// The language server of a VS Code extension. Manifests do not declare one, the
// extension’s code starts it, so this is from a list of known extensions.
@interface VSCodeLanguageServer : NSObject
@property (nonatomic, readonly) NSString* extensionIdentifier;      // ‘publisher.name’, in lowercase
@property (nonatomic, readonly) NSString* extensionName;
@property (nonatomic, readonly) NSArray<NSString*>* languageIds;    // LSP language identifiers
@property (nonatomic, readonly) NSString* command;                  // with arguments, escaped for a shell
// The executable or script when it is a part of the extension. Nil when the
// extension expects the server on PATH.
@property (nonatomic, readonly, nullable) NSString* bundledFile;

// Nil if the extension is not known to have a server. One that is a part of the
// extension needs the extension’s unpacked folder. It is not checked to exist.
+ (nullable instancetype)serverForExtension:(NSString*)identifier name:(NSString*)name folder:(nullable NSString*)folder;
// Whether the extension’s server is in its folder, i.e. unusable without one.
+ (BOOL)isServerBundledWithExtension:(NSString*)identifier;
// Those of the bundles in the directory that were made from an extension.
+ (NSArray<VSCodeLanguageServer*>*)serversOfBundlesInDirectory:(NSString*)directory;
@end

NS_ASSUME_NONNULL_END
