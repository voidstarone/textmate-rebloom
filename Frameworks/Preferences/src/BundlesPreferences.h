#import "Preferences.h"
#import "SettingsLink.h"
#import "BundleListViewController.h"
#import "ExtensionInstaller.h"

// The pane's identifier. Its items are identified by the UUID of the bundle.
extern NSString* const kBundlesPreferencesIdentifier;

// Has a tab for each kind of bundle.
@interface BundlesPreferences : NSViewController <PreferencesPaneProtocol, SettingsItemRevealing>
// Shows the Bundle objects for the source's key ‘bundles’, by default those of BundlesManager,
// and the extensions of a registry, by default Open VSX.
- (instancetype)initWithBundlesSource:(NSObject*)source extensionRegistry:(id <VSCodeExtensionRegistry>)registry installHandler:(ExtensionInstallHandler)handler;
@property (nonatomic, readonly) NSImage* toolbarItemImage;
@property (nonatomic, readonly) NSArray<BundleListViewController*>* tabs;
@property (nonatomic) BundleListViewController* selectedTab; // is remembered
@property (nonatomic, readonly) NSSegmentedControl* tabControl;
@end
