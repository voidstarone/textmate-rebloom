#import "BundleListViewController.h"

// TextMate’s own bundles, which are installed and updated from an index.
@interface NativeBundlesViewController : BundleListViewController
@property (nonatomic, readonly) NSArray<NSString*>* categories;
@property (nonatomic) NSString* selectedCategory; // nil for all
@end
