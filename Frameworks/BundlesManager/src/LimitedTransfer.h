NS_ASSUME_NONNULL_BEGIN

// Where requests may go and how much they may get, for servers that are not trusted.
@interface TransferPolicy : NSObject
- (instancetype)initWithHosts:(NSSet<NSString*>*)hosts; // also for redirects, with https on its usual port
- (BOOL)allowsURL:(nullable NSURL*)url;
@end

// What a request got: either in memory, or written to a file with its checksum.
@interface TransferResult : NSObject
@property (nonatomic, readonly, nullable) NSData* data;
@property (nonatomic, readonly, nullable) NSString* sha256; // lowercase hexadecimal
@end

// Gets URLs without cookies, caches, credentials, or anything identifying the user.
// Errors are VSCodeExtensionRegistryErrors or NSUserCancelledError.
@interface LimitedTransferSession : NSObject
// Tests can have a configuration with their own protocol classes.
- (instancetype)initWithPolicy:(TransferPolicy*)policy configuration:(nullable NSURLSessionConfiguration*)configuration;
// The handler is called on the main thread. A file is removed if there was an error.
- (NSProgress*)getURL:(nullable NSURL*)url toFile:(nullable NSURL*)fileURL maxSize:(int64_t)maxSize completionHandler:(void(^)(TransferResult* _Nullable result, NSError* _Nullable error))handler;
@end

NS_ASSUME_NONNULL_END
