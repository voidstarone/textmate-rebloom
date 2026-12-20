#import <Foundation/Foundation.h>
#import <BundlesManager/Bundle.h>

// Installs and uninstalls bundles for the settings pages, and has what to show about it.
@interface BundleInstallHelper : NSObject
@property (class, readonly) BundleInstallHelper* sharedInstance;

@property (nonatomic, getter = isBusy, readonly) BOOL busy;
@property (nonatomic, readonly) NSString* installActivityText; // nil if nothing was done
@property (nonatomic, readonly) NSString* activityText;        // otherwise when bundles were last updated

- (void)clearInstallActivity; // unless busy
- (void)installVSCodeExtensionsAtPaths:(NSArray<NSString*>*)paths completionHandler:(void(^)(NSArray<Bundle*>* installed))callback;
// One downloaded to be the extension with the identifier.
- (void)installVSCodeExtensionAtPath:(NSString*)path withIdentifier:(NSString*)identifier completionHandler:(void(^)(NSArray<Bundle*>* installed))callback;
@end

@interface Bundle (BundleInstallHelper)
// For a checkbox: changing it installs or uninstalls the bundle, mixed while installing.
@property (nonatomic) NSControlStateValue installedCellState;
@end
