#import <BundlesManager/Bundle.h>
#import <BundlesManager/VSCodeExtensionRegistry.h>

typedef NS_ENUM(NSUInteger, ExtensionInstallPhase) {
	ExtensionInstallPhaseDownloading,
	ExtensionInstallPhaseConverting, // and asking the user, can’t be cancelled
	ExtensionInstallPhaseFailed,
};

@interface ExtensionInstallation : NSObject
@property (nonatomic, readonly) ExtensionInstallPhase phase;
@property (nonatomic, readonly) NSProgress* progress; // of the download, indeterminate when the size is unknown
@property (nonatomic, readonly) NSError* error;       // when it failed
@end

// Installs a downloaded file, as the extension with the identifier.
typedef void(^ExtensionInstallHandler)(NSString* path, NSString* identifier, void(^done)(NSArray<Bundle*>* installed));

// Downloads extensions from a registry, passes them on to be installed, and removes
// the downloads.
@interface ExtensionInstaller : NSObject
- (instancetype)initWithRegistry:(id <VSCodeExtensionRegistry>)registry installHandler:(ExtensionInstallHandler)handler;
@property (nonatomic, copy) void(^didChange)(NSString* identifier); // not for the progress
@property (nonatomic) NSURL* temporaryDirectory;                    // where to make a folder for each download

- (void)install:(VSCodeRegistryExtension*)extension;
- (void)cancel:(VSCodeRegistryExtension*)extension;
- (ExtensionInstallation*)installationOf:(VSCodeRegistryExtension*)extension; // nil when done or cancelled
@end
