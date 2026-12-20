#import "Preferences.h"
#import "SettingsLink.h"

@class Bundle;

// The pane's identifier. Its items are identified by the UUID of the bundle.
extern NSString* const kBundlesPreferencesIdentifier;

@interface BundlesPreferences : NSViewController <PreferencesPaneProtocol, SettingsItemRevealing>
// Shows the Bundle objects for the source's key ‘bundles’, BundlesManager by default.
- (instancetype)initWithBundlesSource:(NSObject*)source;
@property (nonatomic, readonly) NSImage* toolbarItemImage;
@property (nonatomic, readonly) NSTableView* tableView;
@property (nonatomic, readonly) NSSearchField* searchField;
@property (nonatomic, readonly) NSArray<Bundle*>* selectedBundles;
@end
