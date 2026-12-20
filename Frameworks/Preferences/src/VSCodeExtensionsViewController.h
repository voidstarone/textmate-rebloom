#import "BundleListViewController.h"

// The bundles made from VS Code extensions, which are added and removed by the user.
@interface VSCodeExtensionsViewController : BundleListViewController
@property (nonatomic, readonly) NSString* emptyMessage; // shown in place of extensions, nil if there are some
@end
