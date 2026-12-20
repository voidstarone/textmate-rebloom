#import "Bundle.h"
#import <bundles/item.h>

@class VSCodeLanguageServer;

extern NSString* const kUserDefaultsDisableBundleUpdatesKey;
extern NSString* const kUserDefaultsLastBundleUpdateCheckKey;

@interface BundlesManager : NSObject
@property (class, readonly) BundlesManager* sharedInstance;

@property (nonatomic, readonly) NSArray<Bundle*>* bundles;
// Language servers of the installed VS Code extensions. Observable.
@property (nonatomic, readonly) NSArray<VSCodeLanguageServer*>* vscodeLanguageServers;

- (NSProgress*)installBundles:(NSArray<Bundle*>*)someBundles completionHandler:(void(^)(NSArray<Bundle*>*))callback;
- (void)uninstallBundle:(Bundle*)aBundle;
- (void)loadBundlesIndex;
- (void)installBundleItemsAtPaths:(NSArray*)somePaths;
// Converts VS Code extensions (vsix archives or folders) to bundles, asks the user, and installs them.
- (void)installVSCodeExtensionsAtPaths:(NSArray<NSString*>*)somePaths completionHandler:(void(^)(NSUInteger installedCount))callback;
- (BOOL)findBundleForInstall:(bundles::item_ptr*)res;
- (void)reloadPath:(NSString*)aPath;
@end
