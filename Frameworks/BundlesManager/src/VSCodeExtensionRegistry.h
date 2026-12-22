NS_ASSUME_NONNULL_BEGIN

extern NSErrorDomain const VSCodeExtensionRegistryErrorDomain;
typedef NS_ERROR_ENUM(VSCodeExtensionRegistryErrorDomain, VSCodeExtensionRegistryError) {
	VSCodeExtensionRegistryErrorOffline,
	VSCodeExtensionRegistryErrorRateLimited, // see VSCodeExtensionRegistryRetryAfterKey
	VSCodeExtensionRegistryErrorServer,      // failed, or could not be reached
	VSCodeExtensionRegistryErrorBadReply,
	VSCodeExtensionRegistryErrorUnexpectedAddress,
	VSCodeExtensionRegistryErrorTooLarge,
	VSCodeExtensionRegistryErrorDamaged,     // the checksum is another
	VSCodeExtensionRegistryErrorWriting,
	VSCodeExtensionRegistryErrorNotFound,
};
extern NSErrorUserInfoKey const VSCodeExtensionRegistryRetryAfterKey; // seconds, absent if unknown

// The newest version of an extension that can be downloaded. All of it is what the
// registry says, but its form was checked: the identifier and version are safe to use
// in a file name, and texts are a single line without control characters.
@interface VSCodeRegistryExtension : NSObject
- (nullable instancetype)initWithNamespace:(NSString*)publisher name:(NSString*)name version:(NSString*)version;
@property (nonatomic, readonly) NSString* publisher;
@property (nonatomic, readonly) NSString* name;
@property (nonatomic, readonly) NSString* identifier;  // ‘publisher.name’
@property (nonatomic, readonly) NSString* installedIdentifier; // as Bundle’s extensionIdentifier, when installed
@property (nonatomic, readonly) NSString* version;
@property (nonatomic) NSString* displayName;
@property (nonatomic) NSString* summary;
@property (nonatomic) NSUInteger downloadCount;
@property (nonatomic, getter = isVerified) BOOL verified; // the registry knows who the publisher is
@property (nonatomic, getter = isDeprecated) BOOL deprecated;
@property (nonatomic, nullable) NSURL* webURL;       // page for people
@property (nonatomic, nullable) NSURL* downloadURL;
@property (nonatomic, nullable) NSURL* checksumURL;

// Whether it is newer than a version that is installed.
- (BOOL)isNewerThanVersion:(nullable NSString*)installedVersion;
@end

@interface VSCodeRegistryPage : NSObject
- (instancetype)initWithExtensions:(NSArray<VSCodeRegistryExtension*>*)extensions nextOffset:(NSUInteger)offset;
@property (nonatomic, readonly) NSArray<VSCodeRegistryExtension*>* extensions;
@property (nonatomic, readonly) NSUInteger nextOffset; // NSNotFound if there are no more
@end

// Where extensions can be searched and downloaded. Use on the main thread, where also
// the handlers are called: once, and never before the method returned. Cancelling the
// progress calls the handler with NSUserCancelledError (NSCocoaErrorDomain).
@protocol VSCodeExtensionRegistry
@property (nonatomic, readonly) NSString* name; // for display, e.g. ‘Open VSX’
@property (nonatomic, readonly) NSString* host; // which gets to know what is searched for
- (NSProgress*)searchFor:(NSString*)text offset:(NSUInteger)offset completionHandler:(void(^)(VSCodeRegistryPage* _Nullable page, NSError* _Nullable error))handler;
// Gets the package for this Mac if there are several. Checks for damage. There is no file
// when it fails.
- (NSProgress*)downloadExtension:(VSCodeRegistryExtension*)extension toURL:(NSURL*)fileURL completionHandler:(void(^)(NSError* _Nullable error))handler;
@end

NS_ASSUME_NONNULL_END
