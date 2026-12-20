#import "Preferences.h"
#import "SettingsLink.h"
#import "BundleListViewController.h"

// The pane's identifier. Its items are identified by the UUID of the bundle.
extern NSString* const kBundlesPreferencesIdentifier;

// Has a tab for each kind of bundle.
@interface BundlesPreferences : NSViewController <PreferencesPaneProtocol, SettingsItemRevealing>
// Shows the Bundle objects for the source's key ‘bundles’, BundlesManager by default.
- (instancetype)initWithBundlesSource:(NSObject*)source;
@property (nonatomic, readonly) NSImage* toolbarItemImage;
@property (nonatomic, readonly) NSArray<BundleListViewController*>* tabs;
@property (nonatomic) BundleListViewController* selectedTab; // is remembered
@property (nonatomic, readonly) NSSegmentedControl* tabControl;
@end
