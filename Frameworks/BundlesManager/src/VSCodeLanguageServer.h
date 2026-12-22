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
@property (nonatomic, readonly, nullable) NSString* extensionFolder; // set when the above is
// The server when it is installed by itself, such as with asdf. The same as
// ‘command’ if it is not a part of the extension.
@property (nonatomic, readonly) NSString* standaloneCommand;
// The bundled file links to something outside of the extension’s folder.
@property (nonatomic, readonly) BOOL linksOutsideExtension;
// See VSCodeInstalledExtensions.
@property (nonatomic, nullable) NSString* installationIdentifier;

// Nil if the extension is not known to have a server. One that is a part of the
// extension needs the extension’s unpacked folder. It is not checked to exist.
+ (nullable instancetype)serverForExtension:(NSString*)identifier name:(NSString*)name folder:(nullable NSString*)folder;
// Whether the extension’s server is in its folder, i.e. unusable without one.
+ (BOOL)isServerBundledWithExtension:(NSString*)identifier;
// Whether the folder has the extension’s server, and macOS could run it.
+ (BOOL)hasServerInFolder:(NSString*)folder ofExtension:(NSString*)identifier;

// VS Code removes the folders of old versions. This is the server in the newest one, see
// VSCodeNewestVersionFolder(). Returns the receiver if that is where it is.
- (VSCodeLanguageServer*)serverInNewestVersion;
// Whether the server’s extension is in a folder for a version, next to the given one for a version.
- (BOOL)isVersionOfServerInFolder:(nullable NSString*)folder;
@end

// The extensions that were made into bundles.
@interface VSCodeInstalledExtensions : NSObject
@property (nonatomic, readonly) NSArray<VSCodeLanguageServer*>* servers;
// No if something could not be read. Extensions may then be installed that are not known here.
@property (nonatomic, readonly, getter = isComplete) BOOL complete;

// The programs of debug adapters with their arguments, by the type in launch.json. Those
// missing on disk are left out, which is checked with each call.
- (NSDictionary<NSString*, NSArray<NSString*>*>*)debugAdapterCommands;

+ (instancetype)extensionsInDirectory:(NSString*)directory;
// The installation is nil for bundles made before these had an identifier.
- (BOOL)hasExtension:(NSString*)identifier installation:(nullable NSString*)installationIdentifier;
@end

NS_ASSUME_NONNULL_END
