NS_ASSUME_NONNULL_BEGIN

// Key in a bundle’s info.plist, present when it was made from a VS Code extension.
extern NSString* const kBundleInfoVSCodeExtensionKey;

// Keys in the dictionary that is its value
extern NSString* const kVSCodeExtensionIdentifierKey;
extern NSString* const kVSCodeExtensionVersionKey;
extern NSString* const kVSCodeExtensionFolderKey; // where it was converted from, absent if that was an archive

// Differs between installations of the same extension, unless one replaced the other.
// What the user allowed is for one of them, so that it ends with uninstalling, however
// that was done.
extern NSString* const kVSCodeExtensionInstallationKey;

// Moves a converted extension to its place, where it can replace an earlier version.
BOOL InstallVSCodeBundle (NSString* bundlePath, NSString* destinationPath, NSError** error);

// Converts extensions (vsix archives or unpacked folders) to bundles, and after asking
// the user, installs them in ‘bundlesDirectory’. Call on the main thread, which is also
// where the handler gets the paths of the installed bundles. An extension that should be
// a certain one, as it was downloaded for that, is not accepted if it isn’t.
void InstallVSCodeExtensions (NSArray<NSString*>* paths, NSString* _Nullable expectedIdentifier, NSString* bundlesDirectory, void(^completionHandler)(NSArray<NSString*>* installedPaths));

NS_ASSUME_NONNULL_END
