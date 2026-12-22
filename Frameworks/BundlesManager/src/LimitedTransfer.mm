#import "LimitedTransfer.h"
#import "VSCodeExtensionRegistry.h"
#import <CommonCrypto/CommonDigest.h>

static NSError* MakeError (VSCodeExtensionRegistryError code, NSString* description, NSDictionary* userInfo = @{ })
{
	NSMutableDictionary* info = [NSMutableDictionary dictionaryWithDictionary:userInfo];
	info[NSLocalizedDescriptionKey] = description;
	return [NSError errorWithDomain:VSCodeExtensionRegistryErrorDomain code:code userInfo:info];
}

static NSError* UnexpectedAddress (NSURL* url)
{
	return MakeError(VSCodeExtensionRegistryErrorUnexpectedAddress, [NSString stringWithFormat:@"The server referred to an unexpected address (%@).", url.host ?: @"none"]);
}

static NSError* TooLarge (int64_t maxSize)
{
	return MakeError(VSCodeExtensionRegistryErrorTooLarge, [NSString stringWithFormat:@"The reply is larger than the limit of %@.", [NSByteCountFormatter stringFromByteCount:maxSize countStyle:NSByteCountFormatterCountStyleFile]]);
}

static NSError* ErrorForStatus (NSHTTPURLResponse* response)
{
	if(response.statusCode == 429)
	{
		NSInteger const seconds = [response valueForHTTPHeaderField:@"Retry-After"].integerValue;
		NSString* when = seconds > 0 ? [NSString stringWithFormat:@"Try again in %ld second%s.", seconds, seconds == 1 ? "" : "s"] : @"Try again later.";
		return MakeError(VSCodeExtensionRegistryErrorRateLimited, [@"Too many requests were made. " stringByAppendingString:when], seconds > 0 ? @{ VSCodeExtensionRegistryRetryAfterKey: @(seconds) } : @{ });
	}
	if(response.statusCode == 404)
		return MakeError(VSCodeExtensionRegistryErrorNotFound, @"The server does not have it.");
	return MakeError(VSCodeExtensionRegistryErrorServer, [NSString stringWithFormat:@"The server replied with an error (%ld).", response.statusCode]);
}

static NSError* ErrorForFailure (NSError* error)
{
	if([error.domain isEqualToString:NSURLErrorDomain])
	{
		switch(error.code)
		{
			case NSURLErrorCancelled:
				return [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil];
			case NSURLErrorNotConnectedToInternet:
			case NSURLErrorDataNotAllowed:
			case NSURLErrorInternationalRoamingOff:
				return MakeError(VSCodeExtensionRegistryErrorOffline, @"There is no internet connection.", @{ NSUnderlyingErrorKey: error });
		}
	}
	return MakeError(VSCodeExtensionRegistryErrorServer, error.localizedDescription, @{ NSUnderlyingErrorKey: error });
}

@implementation TransferPolicy
{
	NSSet<NSString*>* _hosts;
}

- (instancetype)initWithHosts:(NSSet<NSString*>*)hosts
{
	if(self = [super init])
		_hosts = hosts;
	return self;
}

- (BOOL)allowsURL:(NSURL*)url
{
	return [url.scheme.lowercaseString isEqualToString:@"https"] && url.host && [_hosts containsObject:url.host.lowercaseString] && (!url.port || url.port.intValue == 443) && !url.user && !url.password;
}
@end

@interface TransferResult ()
@property (nonatomic, readwrite) NSData* data;
@property (nonatomic, readwrite) NSString* sha256;
@end

@implementation TransferResult
@end

// One request. Only used on the session’s queue, after it was started.
@interface LimitedTransfer : NSObject
{
	@public
	NSURL* _fileURL;
	NSFileHandle* _file;
	NSMutableData* _data;
	CC_SHA256_CTX _checksum;
	int64_t _size;
	int64_t _maxSize;
	NSError* _error; // why we cancelled it
	NSProgress* _progress;
	void(^_handler)(TransferResult*, NSError*);
}
@end

@implementation LimitedTransfer
@end

// Not the LimitedTransferSession, as sessions retain their delegate
@interface LimitedTransferDelegate : NSObject <NSURLSessionDataDelegate>
@property (nonatomic) TransferPolicy* policy;
@property (nonatomic, readonly) NSMapTable<NSURLSessionTask*, LimitedTransfer*>* transfers;
@end

@implementation LimitedTransferDelegate
- (instancetype)init
{
	if(self = [super init])
		_transfers = [NSMapTable strongToStrongObjectsMapTable];
	return self;
}

- (LimitedTransfer*)transferForTask:(NSURLSessionTask*)task
{
	@synchronized(self) {
		return [_transfers objectForKey:task];
	}
}

- (void)cancelTask:(NSURLSessionTask*)task error:(NSError*)error
{
	LimitedTransfer* transfer = [self transferForTask:task];
	transfer->_error = transfer->_error ?: error;
	[task cancel];
}

- (void)URLSession:(NSURLSession*)session task:(NSURLSessionTask*)task willPerformHTTPRedirection:(NSHTTPURLResponse*)response newRequest:(NSURLRequest*)request completionHandler:(void(^)(NSURLRequest*))handler
{
	if([_policy allowsURL:request.URL])
		return handler(request);
	[self cancelTask:task error:UnexpectedAddress(request.URL)];
	handler(nil);
}

- (void)URLSession:(NSURLSession*)session dataTask:(NSURLSessionDataTask*)task didReceiveResponse:(NSURLResponse*)response completionHandler:(void(^)(NSURLSessionResponseDisposition))handler
{
	LimitedTransfer* transfer   = [self transferForTask:task];
	NSHTTPURLResponse* httpResponse = [response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse*)response : nil;
	if(httpResponse.statusCode != 200)
		transfer->_error = transfer->_error ?: ErrorForStatus(httpResponse);
	else if(response.expectedContentLength > transfer->_maxSize)
		transfer->_error = transfer->_error ?: TooLarge(transfer->_maxSize);
	else if(response.expectedContentLength > 0)
		transfer->_progress.totalUnitCount = response.expectedContentLength;
	handler(transfer->_error ? NSURLSessionResponseCancel : NSURLSessionResponseAllow);
}

- (void)URLSession:(NSURLSession*)session dataTask:(NSURLSessionDataTask*)task didReceiveData:(NSData*)data
{
	LimitedTransfer* transfer = [self transferForTask:task];
	if(transfer->_error)
		return;

	transfer->_size += data.length;
	if(transfer->_size > transfer->_maxSize)
		return [self cancelTask:task error:TooLarge(transfer->_maxSize)];

	if(transfer->_file)
	{
		NSError* error;
		if(![transfer->_file writeData:data error:&error])
			return [self cancelTask:task error:MakeError(VSCodeExtensionRegistryErrorWriting, error.localizedDescription)];
		[data enumerateByteRangesUsingBlock:^(void const* bytes, NSRange range, BOOL* stop){
			CC_SHA256_Update(&transfer->_checksum, bytes, (CC_LONG)range.length);
		}];
	}
	else
	{
		[transfer->_data appendData:data];
	}
	transfer->_progress.completedUnitCount = transfer->_size;
}

- (void)URLSession:(NSURLSession*)session task:(NSURLSessionTask*)task didCompleteWithError:(NSError*)error
{
	LimitedTransfer* transfer = [self transferForTask:task];
	@synchronized(self) {
		[_transfers removeObjectForKey:task];
	}

	error = transfer->_error ?: (error ? ErrorForFailure(error) : nil);
	[transfer->_file closeFile];

	TransferResult* result;
	if(!error)
	{
		result = [[TransferResult alloc] init];
		result.data = transfer->_data;
		if(transfer->_file)
		{
			unsigned char digest[CC_SHA256_DIGEST_LENGTH];
			CC_SHA256_Final(digest, &transfer->_checksum);
			NSMutableString* hex = [NSMutableString string];
			for(unsigned char byte : digest)
				[hex appendFormat:@"%02x", byte];
			result.sha256 = hex;
		}
	}
	else if(transfer->_file)
	{
		[NSFileManager.defaultManager removeItemAtURL:transfer->_fileURL error:nil];
	}

	auto handler = transfer->_handler;
	dispatch_async(dispatch_get_main_queue(), ^{ handler(result, error); });
}
@end

@implementation LimitedTransferSession
{
	LimitedTransferDelegate* _delegate;
	NSURLSession* _session;
}

- (instancetype)initWithPolicy:(TransferPolicy*)policy configuration:(NSURLSessionConfiguration*)configuration
{
	if(self = [super init])
	{
		configuration = [configuration copy] ?: NSURLSessionConfiguration.ephemeralSessionConfiguration;
		configuration.HTTPCookieStorage           = nil;
		configuration.HTTPCookieAcceptPolicy      = NSHTTPCookieAcceptPolicyNever;
		configuration.HTTPShouldSetCookies        = NO;
		configuration.URLCredentialStorage        = nil;
		configuration.URLCache                    = nil;
		configuration.requestCachePolicy          = NSURLRequestReloadIgnoringLocalCacheData;
		configuration.TLSMinimumSupportedProtocolVersion = tls_protocol_version_TLSv12;
		configuration.timeoutIntervalForRequest   = 20;
		configuration.timeoutIntervalForResource  = 15*60;
		// The system’s defaults have the version of the application and the user’s languages
		configuration.HTTPAdditionalHeaders       = @{ @"User-Agent": @"TextMate", @"Accept-Language": @"en" };

		_delegate = [[LimitedTransferDelegate alloc] init];
		_delegate.policy = policy;

		NSOperationQueue* queue = [[NSOperationQueue alloc] init];
		queue.maxConcurrentOperationCount = 1;
		_session = [NSURLSession sessionWithConfiguration:configuration delegate:_delegate delegateQueue:queue];
	}
	return self;
}

- (void)dealloc
{
	[_session finishTasksAndInvalidate];
}

- (NSProgress*)getURL:(NSURL*)url toFile:(NSURL*)fileURL maxSize:(int64_t)maxSize completionHandler:(void(^)(TransferResult*, NSError*))handler
{
	NSProgress* progress = [NSProgress discreteProgressWithTotalUnitCount:-1];
	auto fail = ^(NSError* error){
		dispatch_async(dispatch_get_main_queue(), ^{ handler(nil, error); });
		return progress;
	};

	if(![_delegate.policy allowsURL:url])
		return fail(UnexpectedAddress(url));

	LimitedTransfer* transfer = [[LimitedTransfer alloc] init];
	transfer->_maxSize  = maxSize;
	transfer->_handler  = handler;
	transfer->_progress = progress;
	if(fileURL)
	{
		NSError* error;
		if(![NSData.data writeToURL:fileURL options:NSDataWritingWithoutOverwriting error:&error] || !(transfer->_file = [NSFileHandle fileHandleForWritingToURL:fileURL error:&error]))
			return fail(MakeError(VSCodeExtensionRegistryErrorWriting, error.localizedDescription));
		transfer->_fileURL = fileURL;
		CC_SHA256_Init(&transfer->_checksum);
	}
	else
	{
		transfer->_data = [NSMutableData data];
	}

	NSURLSessionDataTask* task = [_session dataTaskWithURL:url];
	@synchronized(_delegate) {
		[_delegate.transfers setObject:transfer forKey:task];
	}
	__weak NSURLSessionDataTask* weakTask = task;
	progress.cancellationHandler = ^{ [weakTask cancel]; };
	[task resume];
	return progress;
}
@end
