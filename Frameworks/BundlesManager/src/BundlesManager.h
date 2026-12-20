#import "Bundle.h"
#import <bundles/item.h>

@class VSCodeInstalledExtensions;

extern NSString* const kUserDefaultsDisableBundleUpdatesKey;
extern NSString* const kUserDefaultsLastBundleUpdateCheckKey;

@interface BundlesManager : NSObject
@property (class, readonly) BundlesManager* sharedInstance;

@property (nonatomic, readonly) NSArray<Bundle*>* bundles;
// Read from disk. Observers are notified when bundles were installed or uninstalled.
@property (nonatomic, readonly) VSCodeInstalledExtensions* installedVSCodeExtensions;

- (NSProgress*)installBundles:(NSArray<Bundle*>*)someBundles completionHandler:(void(^)(NSArray<Bundle*>*))callback;
- (void)uninstallBundle:(Bundle*)aBundle;
- (void)loadBundlesIndex;
- (void)installBundleItemsAtPaths:(NSArray*)somePaths;
// Converts VS Code extensions (vsix archives or folders) to bundles, asks the user, and installs them.
- (void)installVSCodeExtensionsAtPaths:(NSArray<NSString*>*)somePaths completionHandler:(void(^)(NSArray<Bundle*>* installed))callback;
// For one downloaded to be the extension with the identifier, which is checked.
- (void)installVSCodeExtensionAtPath:(NSString*)aPath withIdentifier:(NSString*)anIdentifier completionHandler:(void(^)(NSArray<Bundle*>* installed))callback;
- (BOOL)findBundleForInstall:(bundles::item_ptr*)res;
- (void)reloadPath:(NSString*)aPath;
@end
