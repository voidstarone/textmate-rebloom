NS_ASSUME_NONNULL_BEGIN

// VS Code has a folder per version of an extension, ‘publisher.name-1.2.3’, for some with
// the platform: ‘publisher.name-1.2.3-darwin-arm64’. TextMate’s own storage does the same.
BOOL VSCodeIsVersionFolderName (NSString* name, NSString* identifier);

// The folder with the newest version of the extension, according to the manifests, among
// those next to the given one. Only folders with the required file, which must not link to
// something outside. Returns the given folder if there is none, or it is not for a version.
NSString* VSCodeNewestVersionFolder (NSString* extensionFolder, NSString* identifier, NSString* requiredFile);

// No when the file is missing.
BOOL VSCodeFileLinksOutsideFolder (NSString* file, NSString* folder);

// ===========
// = Storage =
// ===========

// Extensions from an archive are unpacked for good if they have a program that TextMate
// can use. Nil if the version can’t be part of a folder’s name.
NSString* _Nullable VSCodeStoredFolderName (NSString* identifier, NSString* _Nullable version);

// Whether it is a script or a program for macOS, as archives can be for another platform.
BOOL VSCodeCanRunFile (NSString* path);

// Removes the stored extensions that no bundle was made from: those of bundles that were
// uninstalled, also in Finder, and of earlier versions. Does nothing when in doubt.
void RemoveUnusedVSCodeExtensionFolders (NSString* storageDirectory, NSString* bundlesDirectory);

NS_ASSUME_NONNULL_END
