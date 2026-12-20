#import <Foundation/Foundation.h>

// Replies to requests in place of any server, by URL without its query. What has no
// reply fails as when offline.
@interface URLStub : NSURLProtocol
@end

struct url_reply_t
{
	NSInteger status = 200;
	NSData* data     = nil;
	NSDictionary* headers = @{ };
	NSString* redirect = nil;
	bool hangs = false; // after the data
};

static NSMutableArray<NSURLRequest*>* const StubRequests = [NSMutableArray array];
static std::map<std::string, url_reply_t> StubReplies;

static void StubReply (std::string const& url, url_reply_t const& reply)
{
	@synchronized(StubRequests) { StubReplies[url] = reply; }
}

static NSArray<NSURLRequest*>* RequestsTo (NSString* prefix)
{
	@synchronized(StubRequests) {
		return [StubRequests filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"URL.absoluteString BEGINSWITH %@", prefix]];
	}
}

@implementation URLStub
+ (BOOL)canInitWithRequest:(NSURLRequest*)request                   { return YES; }
+ (NSURLRequest*)canonicalRequestForRequest:(NSURLRequest*)request { return request; }
- (void)stopLoading { }

- (void)startLoading
{
	NSURL* url = self.request.URL;
	std::string key([url.absoluteString componentsSeparatedByString:@"?"].firstObject.UTF8String);
	url_reply_t reply;
	bool found;
	@synchronized(StubRequests) {
		[StubRequests addObject:self.request];
		found = StubReplies.find(key) != StubReplies.end();
		if(found)
			reply = StubReplies[key];
	}
	if(!found)
		return [self.client URLProtocol:self didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNotConnectedToInternet userInfo:nil]];

	NSHTTPURLResponse* response = [[NSHTTPURLResponse alloc] initWithURL:url statusCode:reply.redirect ? 302 : reply.status HTTPVersion:@"HTTP/1.1" headerFields:reply.headers];
	if(reply.redirect)
		return [self.client URLProtocol:self wasRedirectedToRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:reply.redirect]] redirectResponse:response];
	[self.client URLProtocol:self didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
	if(reply.data)
		[self.client URLProtocol:self didLoadData:reply.data];
	if(!reply.hangs)
		[self.client URLProtocolDidFinishLoading:self];
}
@end
