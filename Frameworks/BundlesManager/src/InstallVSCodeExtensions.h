NS_ASSUME_NONNULL_BEGIN

// Key in a bundle’s info.plist, present when it was made from a VS Code extension.
extern NSString* const kBundleInfoVSCodeExtensionKey;

// Keys in the dictionary that is its value
extern NSString* const kVSCodeExtensionIdentifierKey;
extern NSString* const kVSCodeExtensionFolderKey; // where it was converted from, absent if that was an archive

// Converts extensions (vsix archives or unpacked folders) to bundles, and after asking
// the user, installs them in ‘bundlesDirectory’. Call on the main thread, which is also
// where the handler gets the paths of the installed bundles.
void InstallVSCodeExtensions (NSArray<NSString*>* paths, NSString* bundlesDirectory, void(^completionHandler)(NSArray<NSString*>* installedPaths));

NS_ASSUME_NONNULL_END
