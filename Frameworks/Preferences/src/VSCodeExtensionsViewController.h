#import "BundleListViewController.h"
#import "ExtensionInstaller.h"

@class ExtensionResultsViewController;
@class ExtensionSearch;

// The bundles made from VS Code extensions, which are added and removed by the user.
// A search finds those that are available, or only those installed.
@interface VSCodeExtensionsViewController : BundleListViewController
- (instancetype)initWithBundlesSource:(NSObject*)source registry:(id <VSCodeExtensionRegistry>)registry installHandler:(ExtensionInstallHandler)handler;

@property (nonatomic) BOOL onlySearchesInstalled; // is remembered
@property (nonatomic, readonly) NSButton* onlyInstalledCheckbox;
@property (nonatomic, readonly) ExtensionSearch* search;
@property (nonatomic, readonly) ExtensionResultsViewController* resultsViewController; // its view is hidden unless searching for available ones
@property (nonatomic, readonly) NSString* emptyMessage; // shown in place of installed extensions, nil if there are some
@end
