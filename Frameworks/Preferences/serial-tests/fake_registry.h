#import <BundlesManager/VSCodeExtensionRegistry.h>

static NSError* RegistryError (VSCodeExtensionRegistryError code, NSString* description = @"Failed")
{
	return [NSError errorWithDomain:VSCodeExtensionRegistryErrorDomain code:code userInfo:@{ NSLocalizedDescriptionKey: description }];
}

// Remembers what is asked of it, and replies when told to.
@interface FakeRegistry : NSObject <VSCodeExtensionRegistry>
@property (nonatomic, readonly) NSMutableArray<NSString*>* requests; // E.g. ‘zig@0’
@property (nonatomic, readonly) NSMutableArray<NSProgress*>* progresses;
@property (nonatomic, readonly) NSMutableArray<void(^)(VSCodeRegistryPage*, NSError*)>* replies;
@property (nonatomic, readonly) NSMutableArray<NSURL*>* files;
@property (nonatomic, readonly) NSMutableArray<NSProgress*>* downloads;
@property (nonatomic, readonly) NSMutableArray<void(^)(NSError*)>* downloadReplies;
@end

@implementation FakeRegistry
- (instancetype)init
{
	if(self = [super init])
	{
		_requests        = [NSMutableArray array];
		_progresses      = [NSMutableArray array];
		_replies         = [NSMutableArray array];
		_files           = [NSMutableArray array];
		_downloads       = [NSMutableArray array];
		_downloadReplies = [NSMutableArray array];
	}
	return self;
}

- (NSString*)name { return @"Open VSX"; }
- (NSString*)host { return @"open-vsx.org"; }

- (NSProgress*)searchFor:(NSString*)text offset:(NSUInteger)offset completionHandler:(void(^)(VSCodeRegistryPage*, NSError*))handler
{
	[_requests addObject:[NSString stringWithFormat:@"%@@%lu", text, offset]];
	[_replies addObject:handler];
	[_progresses addObject:[NSProgress discreteProgressWithTotalUnitCount:-1]];
	return _progresses.lastObject;
}

- (NSProgress*)downloadExtension:(VSCodeRegistryExtension*)extension toURL:(NSURL*)fileURL completionHandler:(void(^)(NSError*))handler
{
	[@"package" writeToURL:fileURL atomically:NO encoding:NSUTF8StringEncoding error:nil];
	[_files addObject:fileURL];
	[_downloadReplies addObject:handler];
	[_downloads addObject:[NSProgress discreteProgressWithTotalUnitCount:100]];
	return _downloads.lastObject;
}
@end

static VSCodeRegistryExtension* Available (NSString* publisher, NSString* name, NSString* version = @"1.0", NSString* displayName = nil)
{
	VSCodeRegistryExtension* res = [[VSCodeRegistryExtension alloc] initWithNamespace:publisher name:name version:version];
	res.displayName = displayName ?: name;
	res.summary     = @"Summary";
	res.webURL      = [NSURL URLWithString:@"https://open-vsx.org/extension/x/y"];
	return res;
}

static VSCodeRegistryPage* Page (NSArray<VSCodeRegistryExtension*>* extensions, NSUInteger next = NSNotFound)
{
	return [[VSCodeRegistryPage alloc] initWithExtensions:extensions nextOffset:next];
}
