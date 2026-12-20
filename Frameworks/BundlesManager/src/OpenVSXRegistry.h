#import "VSCodeExtensionRegistry.h"

NS_ASSUME_NONNULL_BEGIN

// https://open-vsx.org, run by the Eclipse Foundation. Microsoft’s marketplace is only
// for use with Microsoft’s own products.
@interface OpenVSXRegistry : NSObject <VSCodeExtensionRegistry>
// Tests can have a configuration with their own protocol classes, nil for the default.
- (instancetype)initWithConfiguration:(nullable NSURLSessionConfiguration*)configuration;
@property (nonatomic) int64_t maxDownloadSize;
@end

NS_ASSUME_NONNULL_END
