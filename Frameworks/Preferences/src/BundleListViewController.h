#import <Cocoa/Cocoa.h>
#import <BundlesManager/Bundle.h>
#import "PluginKind.h"

// The columns’ identifiers are the keys of the Bundle’s values shown in them.
extern NSUserInterfaceItemIdentifier const kBundleColumnInstalled; // with a checkbox to install and uninstall

// A searchable list of bundles of one kind, for a tab of the Bundles page.
@interface BundleListViewController : NSViewController <NSTableViewDelegate>
// Lists from the Bundle objects for the source’s key ‘bundles’.
- (instancetype)initWithBundlesSource:(NSObject*)source;

@property (nonatomic, readonly) NSTableView* tableView;
@property (nonatomic, readonly) NSSearchField* searchField;
@property (nonatomic, readonly) NSArray<Bundle*>* arrangedBundles;
@property (nonatomic, readonly) NSArray<Bundle*>* selectedBundles;

// Selects a bundle and makes it visible, also when a filter hides it.
- (void)revealBundle:(Bundle*)bundle;

// ==================
// = For Subclasses =
// ==================

// To be overridden, together with title
@property (nonatomic, readonly) PluginKind kind;
- (BOOL)listsBundle:(Bundle*)bundle;
- (NSArray<NSTableColumn*>*)makeColumns;

// Can be overridden
- (NSPredicate*)predicateForSearch:(NSString*)text;
- (NSArray<NSPredicate*>*)filterPredicates;           // calling super
- (void)clearFiltersHidingBundle:(Bundle*)bundle;     // calling super
- (NSView*)makeFilterView;                            // beside the search field, or nil
- (NSView*)makeControlsView;                          // below the list
- (void)listDidChange;                                // also for a new filter
@property (nonatomic, readonly) NSString* statusKey;  // of BundleInstallHelper

// To be used
@property (nonatomic, readonly) NSObject* source;
@property (nonatomic, readonly) NSScrollView* scrollView;
- (NSTableColumn*)columnWithIdentifier:(NSUserInterfaceItemIdentifier)identifier title:(NSString*)title width:(CGFloat)width resizingMask:(NSTableColumnResizingOptions)resizingMask;
- (NSTableColumn*)makeInstalledColumn;
- (void)updateFilter;
@end
