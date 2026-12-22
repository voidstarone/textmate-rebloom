#import "OpenVSXRegistry.h"
#import "LimitedTransfer.h"

static NSString* const kHost         = @"open-vsx.org";
static NSString* const kDownloadHost = @"openvsx.eclipsecontent.org"; // files are redirected there

static NSUInteger const kPageSize        = 30;
static int64_t const kMaxReplySize       = 4*1024*1024;
static int64_t const kMaxChecksumSize    = 1024;
static int64_t const kMaxDownloadSize    = 250*1024*1024;

template <typename T> static T* As (id value)
{
	return [value isKindOfClass:[T class]] ? value : nil;
}

static NSError* MakeError (VSCodeExtensionRegistryError code, NSString* description)
{
	return [NSError errorWithDomain:VSCodeExtensionRegistryErrorDomain code:code userInfo:@{ NSLocalizedDescriptionKey: description }];
}

@interface OpenVSXRegistry ()
{
	TransferPolicy* _policy;
	LimitedTransferSession* _session;
}
@end

@implementation OpenVSXRegistry
- (instancetype)init
{
	return [self initWithConfiguration:nil];
}

- (instancetype)initWithConfiguration:(NSURLSessionConfiguration*)configuration
{
	if(self = [super init])
	{
		_policy          = [[TransferPolicy alloc] initWithHosts:[NSSet setWithObjects:kHost, kDownloadHost, nil]];
		_session         = [[LimitedTransferSession alloc] initWithPolicy:_policy configuration:configuration];
		_maxDownloadSize = kMaxDownloadSize;
	}
	return self;
}

- (NSString*)name { return @"Open VSX"; }
- (NSString*)host { return kHost; }

// ==========
// = Search =
// ==========

static NSURL* SearchURL (NSString* text, NSUInteger offset)
{
	NSURLComponents* components = [NSURLComponents componentsWithString:[NSString stringWithFormat:@"https://%@/api/-/search", kHost]];
	components.queryItems = @[
		[NSURLQueryItem queryItemWithName:@"query" value:text],
		[NSURLQueryItem queryItemWithName:@"offset" value:@(offset).stringValue],
		[NSURLQueryItem queryItemWithName:@"size" value:@(kPageSize).stringValue],
	];
	components.percentEncodedQuery = [components.percentEncodedQuery stringByReplacingOccurrencesOfString:@"+" withString:@"%2B"]; // otherwise read as a space
	return components.URL;
}

- (NSURL*)allowedURL:(id)value
{
	NSURL* url = As<NSString>(value) ? [NSURL URLWithString:value] : nil;
	return [_policy allowsURL:url] ? url : nil;
}

- (VSCodeRegistryExtension*)extensionFromJSON:(NSDictionary*)json
{
	NSString* publisher = As<NSString>(json[@"namespace"]);
	NSString* name      = As<NSString>(json[@"name"]);
	NSString* version   = As<NSString>(json[@"version"]);
	if(!publisher || !name || !version)
		return nil;

	VSCodeRegistryExtension* res = [[VSCodeRegistryExtension alloc] initWithNamespace:publisher name:name version:version];
	res.displayName   = As<NSString>(json[@"displayName"]) ?: name;
	res.summary       = As<NSString>(json[@"description"]) ?: @"";
	res.downloadCount = MAX(As<NSNumber>(json[@"downloadCount"]).longLongValue, 0);
	res.verified      = As<NSNumber>(json[@"verified"]).boolValue;
	res.deprecated    = As<NSNumber>(json[@"deprecated"]).boolValue;
	res.webURL        = [NSURL URLWithString:[NSString stringWithFormat:@"https://%@/extension/%@/%@", kHost, publisher, name]];

	NSDictionary* files = As<NSDictionary>(json[@"files"]);
	res.downloadURL   = [self allowedURL:files[@"download"]];
	res.checksumURL   = [self allowedURL:files[@"sha256"]];
	return res;
}

- (VSCodeRegistryPage*)pageFromData:(NSData*)data offset:(NSUInteger)offset
{
	NSDictionary* json = As<NSDictionary>([NSJSONSerialization JSONObjectWithData:data options:0 error:nil]);
	NSArray* entries   = As<NSArray>(json[@"extensions"]);
	if(!entries)
		return nil;

	NSMutableArray* extensions = [NSMutableArray array];
	for(id entry in entries)
	{
		if(VSCodeRegistryExtension* extension = As<NSDictionary>(entry) ? [self extensionFromJSON:entry] : nil)
			[extensions addObject:extension];
	}

	// The reply’s offset is not that of the request, and its size can be ignored by the server
	NSUInteger const next = offset + entries.count;
	BOOL const hasMore    = entries.count && (long long)next < As<NSNumber>(json[@"totalSize"]).longLongValue;
	return [[VSCodeRegistryPage alloc] initWithExtensions:extensions nextOffset:hasMore ? next : NSNotFound];
}

- (NSProgress*)searchFor:(NSString*)text offset:(NSUInteger)offset completionHandler:(void(^)(VSCodeRegistryPage*, NSError*))handler
{
	return [_session getURL:SearchURL(text, offset) toFile:nil maxSize:kMaxReplySize completionHandler:^(TransferResult* result, NSError* error){
		VSCodeRegistryPage* page = result ? [self pageFromData:result.data offset:offset] : nil;
		handler(page, page ? nil : error ?: MakeError(VSCodeExtensionRegistryErrorBadReply, @"The reply could not be understood."));
	}];
}

// ============
// = Download =
// ============

static NSString* ChecksumFromData (NSData* data)
{
	// Can be followed by the file name
	NSString* text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
	NSRange range  = text ? [text rangeOfString:@"\\A\\s*[0-9A-Fa-f]{64}(?![0-9A-Za-z])" options:NSRegularExpressionSearch] : NSMakeRange(NSNotFound, 0);
	return range.location == NSNotFound ? nil : [[text substringWithRange:range] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].lowercaseString;
}

// Search results have the package of any one platform when there are several.
- (NSURL*)URLForPackageOfExtension:(VSCodeRegistryExtension*)extension
{
#if defined(__arm64__)
	NSString* const platform = @"darwin-arm64";
#else
	NSString* const platform = @"darwin-x64";
#endif
	// All parts were checked to be safe in a path
	return [NSURL URLWithString:[NSString stringWithFormat:@"https://%@/api/%@/%@/%@/%@", kHost, extension.publisher, extension.name, platform, extension.version]];
}

- (NSProgress*)downloadExtension:(VSCodeRegistryExtension*)extension toURL:(NSURL*)fileURL completionHandler:(void(^)(NSError*))handler
{
	NSProgress* progress = [NSProgress discreteProgressWithTotalUnitCount:-1];
	__block NSProgress* current;
	progress.cancellationHandler = ^{ dispatch_async(dispatch_get_main_queue(), ^{ [current cancel]; }); };

	current = [_session getURL:[self URLForPackageOfExtension:extension] toFile:nil maxSize:kMaxReplySize completionHandler:^(TransferResult* result, NSError* error){
		VSCodeRegistryExtension* package = extension;
		if(progress.isCancelled)
			error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil];
		else if([error.domain isEqualToString:VSCodeExtensionRegistryErrorDomain] && error.code == VSCodeExtensionRegistryErrorNotFound)
			error = nil; // the same for all platforms, or there is none for this one
		else if(!error)
		{
			package = [self extensionFromJSON:As<NSDictionary>([NSJSONSerialization JSONObjectWithData:result.data options:0 error:nil])];
			if(![package.installedIdentifier isEqualToString:extension.installedIdentifier] || ![package.version isEqualToString:extension.version])
				error = MakeError(VSCodeExtensionRegistryErrorBadReply, @"The reply could not be understood.");
		}
		if(error)
			return handler(error);

		current = [self downloadPackage:package toURL:fileURL completionHandler:handler];
		[progress addChild:current withPendingUnitCount:1];
		progress.totalUnitCount = 1;
	}];
	return progress;
}

- (NSProgress*)downloadPackage:(VSCodeRegistryExtension*)extension toURL:(NSURL*)fileURL completionHandler:(void(^)(NSError*))handler
{
	// The checksum goes first, so that nothing is downloaded that can’t be checked
	NSProgress* progress = [NSProgress discreteProgressWithTotalUnitCount:-1];
	__block NSProgress* current;
	progress.cancellationHandler = ^{ dispatch_async(dispatch_get_main_queue(), ^{ [current cancel]; }); };

	current = [_session getURL:extension.checksumURL toFile:nil maxSize:kMaxChecksumSize completionHandler:^(TransferResult* result, NSError* error){
		if(progress.isCancelled)
			error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil];
		NSString* checksum = ChecksumFromData(result.data);
		if(error || !checksum)
			return handler(error ?: MakeError(VSCodeExtensionRegistryErrorBadReply, @"The checksum could not be understood."));

		NSProgress* download = [self->_session getURL:extension.downloadURL toFile:fileURL maxSize:self->_maxDownloadSize completionHandler:^(TransferResult* result, NSError* error){
			current = nil;
			if(!error && progress.isCancelled)
				error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil];
			if(!error && ![result.sha256 isEqualToString:checksum])
				error = MakeError(VSCodeExtensionRegistryErrorDamaged, @"The download is damaged: its checksum is not the published one.");
			if(result && error)
				[NSFileManager.defaultManager removeItemAtURL:fileURL error:nil];
			handler(error);
		}];
		current = download;
		[progress addChild:download withPendingUnitCount:1];
		progress.totalUnitCount = 1;
	}];
	return progress;
}
@end
