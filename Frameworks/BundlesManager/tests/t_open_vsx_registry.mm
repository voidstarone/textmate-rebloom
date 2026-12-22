#import "../src/OpenVSXRegistry.h"
#import "url_stub.h"
#import <CommonCrypto/CommonDigest.h>
#import <ns/ns.h>
#import <test/jail.h>

// Each test has its own part of the URL space, as they run at the same time, except
// for searches that all use the same address.

static OpenVSXRegistry* Registry ()
{
	NSURLSessionConfiguration* configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
	configuration.protocolClasses = @[ URLStub.class ];
	return [[OpenVSXRegistry alloc] initWithConfiguration:configuration];
}

static NSData* Data (std::string const& str)
{
	return [NSData dataWithBytes:str.data() length:str.size()];
}

static std::string SHA256 (NSData* data)
{
	unsigned char digest[CC_SHA256_DIGEST_LENGTH];
	CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
	std::string res;
	for(unsigned char byte : digest)
	{
		char hex[3];
		snprintf(hex, sizeof(hex), "%02x", byte);
		res += hex;
	}
	return res;
}

struct search_result_t { VSCodeRegistryPage* page; NSError* error; };

static std::mutex SearchMutex;

static search_result_t Search (url_reply_t const* reply, NSString* text = @"zig", NSUInteger offset = 0)
{
	std::lock_guard<std::mutex> lock(SearchMutex);
	std::string const url = "https://open-vsx.org/api/-/search";
	@synchronized(StubRequests) { StubReplies.erase(url); }
	if(reply)
		StubReply(url, *reply);

	__block search_result_t res;
	__block BOOL onMainThread = NO;
	OpenVSXRegistry* registry = Registry();
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	dispatch_async(dispatch_get_main_queue(), ^{
		[registry searchFor:text offset:offset completionHandler:^(VSCodeRegistryPage* page, NSError* error){
			res.page     = page;
			res.error    = error;
			onMainThread = NSThread.isMainThread;
			dispatch_semaphore_signal(done);
		}];
	});
	OAK_ASSERT(dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 10*NSEC_PER_SEC)) == 0);
	OAK_ASSERT(onMainThread);
	return res;
}

static search_result_t Search (std::string const& json, NSUInteger offset = 0)
{
	url_reply_t reply;
	reply.data = Data(json);
	return Search(&reply, @"zig", offset);
}

#if defined(__arm64__)
static std::string const Platform = "darwin-arm64";
#else
static std::string const Platform = "darwin-x64";
#endif

// A nil file means that it should not have been kept
static NSError* Download (std::string const& name, NSURL* file, NSString* checksum, url_reply_t const& package, int64_t maxSize = 1000, BOOL cancel = NO, NSString* address = nil, url_reply_t const& platform = { .status = 404 })
{
	std::string const base = "https://open-vsx.org/api/" + name + "/file";
	url_reply_t sum;
	sum.data = Data(to_s(checksum));
	StubReply(base + ".sha256", sum);
	StubReply(base + ".vsix", package);
	StubReply("https://open-vsx.org/api/test/" + name + "/" + Platform + "/1.0", platform);

	VSCodeRegistryExtension* extension = [[VSCodeRegistryExtension alloc] initWithNamespace:@"test" name:to_ns(name) version:@"1.0"];
	extension.downloadURL = [NSURL URLWithString:address ?: to_ns(base + ".vsix")];
	extension.checksumURL = [NSURL URLWithString:to_ns(base + ".sha256")];

	OpenVSXRegistry* registry = Registry();
	registry.maxDownloadSize  = maxSize;
	__block NSError* res;
	__block int calls = 0;
	__block NSProgress* progress;
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	dispatch_async(dispatch_get_main_queue(), ^{
		progress = [registry downloadExtension:extension toURL:file completionHandler:^(NSError* error){
			res = error;
			++calls;
			dispatch_semaphore_signal(done);
		}];
	});
	if(cancel)
	{
		for(int i = 0; i < 500 && ![NSFileManager.defaultManager fileExistsAtPath:file.path]; ++i)
			usleep(10000);
		[progress cancel];
	}
	OAK_ASSERT(dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 10*NSEC_PER_SEC)) == 0);
	OAK_ASSERT_EQ(calls, 1);
	OAK_ASSERT_EQ([NSFileManager.defaultManager fileExistsAtPath:file.path], res == nil);
	return res;
}

void test_search_reply ()
{
	search_result_t const res = Search(R"({"offset":0,"totalSize":9,"extensions":[{"namespace":"ziglang","name":"vscode-zig","displayName":"Zig\n\u202eLanguage","description":"  Two\nlines <b>x</b> ","version":"0.7.1","downloadCount":113312,"verified":true,"deprecated":false,"files":{"download":"https://open-vsx.org/api/z.vsix","sha256":"https://open-vsx.org/api/z.sha256","icon":"https://open-vsx.org/i.png"}}]})", 3);
	OAK_ASSERT_EQ(res.page.extensions.count, 1);
	OAK_ASSERT_EQ(res.page.nextOffset, 4);
	VSCodeRegistryExtension* extension = res.page.extensions[0];
	OAK_ASSERT_EQ(to_s(extension.identifier), "ziglang.vscode-zig");
	OAK_ASSERT_EQ(to_s(extension.displayName), "Zig Language");
	OAK_ASSERT_EQ(to_s(extension.summary), "Two lines <b>x</b>");
	OAK_ASSERT_EQ(to_s(extension.version), "0.7.1");
	OAK_ASSERT_EQ(extension.downloadCount, 113312);
	OAK_ASSERT(extension.isVerified && !extension.isDeprecated);
	OAK_ASSERT_EQ(to_s(extension.webURL.absoluteString), "https://open-vsx.org/extension/ziglang/vscode-zig");
	OAK_ASSERT_EQ(to_s(extension.downloadURL.absoluteString), "https://open-vsx.org/api/z.vsix");
}

void test_search_ignores_malformed_entries ()
{
	search_result_t const res = Search(R"({"totalSize":8,"extensions":[7,null,{},{"namespace":"a","name":"../../x","version":"1"},{"namespace":"a","name":"b","version":"1/2"},{"namespace":"a","name":"b","version":"99999999999999999999999"},{"namespace":["a"],"name":"b","version":"1"},{"namespace":"ok","name":"one","version":"1","displayName":5,"description":[],"downloadCount":"many","verified":"yes","files":{"download":"http://open-vsx.org/x","sha256":"https://example.com/x"}}]})");
	OAK_ASSERT_EQ(res.page.extensions.count, 1);
	OAK_ASSERT_EQ(res.page.nextOffset, NSNotFound); // all were seen, also those ignored
	VSCodeRegistryExtension* extension = res.page.extensions[0];
	OAK_ASSERT_EQ(to_s(extension.displayName), "one");
	OAK_ASSERT_EQ(extension.summary.length, 0);
	OAK_ASSERT_EQ(extension.downloadCount, 0);
	OAK_ASSERT(!extension.isVerified);
	OAK_ASSERT(extension.downloadURL == nil && extension.checksumURL == nil);
}

void test_search_malformed_replies ()
{
	for(std::string const& json : { "", "<html>", "[]", "{}", "{\"extensions\":{}}", "{\"extensions\":[" })
	{
		search_result_t const res = Search(json);
		OAK_ASSERT(!res.page);
		OAK_ASSERT_EQ(res.error.code, (NSInteger)VSCodeExtensionRegistryErrorBadReply);
	}
	// Past the end, the server says that there are none at all
	search_result_t const res = Search("{\"extensions\":[],\"totalSize\":0}", 60);
	OAK_ASSERT(res.page && res.page.nextOffset == NSNotFound);
}

void test_search_errors ()
{
	OAK_ASSERT_EQ(Search(nullptr).error.code, (NSInteger)VSCodeExtensionRegistryErrorOffline);

	url_reply_t reply;
	reply.status  = 429;
	reply.headers = @{ @"Retry-After": @"42" };
	NSError* error = Search(&reply).error;
	OAK_ASSERT_EQ(error.code, (NSInteger)VSCodeExtensionRegistryErrorRateLimited);
	OAK_ASSERT([error.userInfo[VSCodeExtensionRegistryRetryAfterKey] isEqual:@42]);
	OAK_ASSERT([error.localizedDescription containsString:@"42 seconds"]);

	reply.status = 503;
	OAK_ASSERT_EQ(Search(&reply).error.code, (NSInteger)VSCodeExtensionRegistryErrorServer);

	reply = { };
	reply.redirect = @"https://example.com/search";
	OAK_ASSERT_EQ(Search(&reply).error.code, (NSInteger)VSCodeExtensionRegistryErrorUnexpectedAddress);
	OAK_ASSERT_EQ(RequestsTo(@"https://example.com/search").count, 0);

	reply = { };
	reply.data = [NSMutableData dataWithLength:5*1024*1024];
	OAK_ASSERT_EQ(Search(&reply).error.code, (NSInteger)VSCodeExtensionRegistryErrorTooLarge);
}

void test_search_request ()
{
	url_reply_t reply;
	reply.data    = Data("{\"extensions\":[]}");
	reply.headers = @{ @"Set-Cookie": @"id=1; path=/" };
	Search(&reply, @"c++ & \u00fc", 30);
	Search(&reply, @"c++ & \u00fc", 60);

	NSArray<NSURLRequest*>* requests = RequestsTo(@"https://open-vsx.org/api/-/search?query=c%2B%2B%20%26%20%C3%BC&offset=");
	OAK_ASSERT_EQ(requests.count, 2);
	OAK_ASSERT([requests[0].URL.query containsString:@"offset=30&size="]);
	for(NSURLRequest* request in requests)
	{
		OAK_ASSERT_EQ(to_s(request.allHTTPHeaderFields[@"User-Agent"]), "TextMate");
		OAK_ASSERT_EQ(to_s(request.allHTTPHeaderFields[@"Accept-Language"]), "en");
		OAK_ASSERT(request.allHTTPHeaderFields[@"Cookie"] == nil);
	}
}

void test_download ()
{
	test::jail_t jail;
	NSURL* file = [NSURL fileURLWithPath:to_ns(jail.path("x.vsix"))];
	url_reply_t package, content;
	package.redirect = @"https://openvsx.eclipsecontent.org/ok/file.vsix";
	content.data     = Data("content");
	content.headers  = @{ @"Content-Disposition": @"attachment; filename=\"../evil\"" };
	StubReply("https://openvsx.eclipsecontent.org/ok/file.vsix", content);

	OAK_ASSERT(Download("ok", file, to_ns(SHA256(content.data) + "  file.vsix\n"), package) == nil);
	OAK_ASSERT([[NSData dataWithContentsOfURL:file] isEqual:content.data]);
	OAK_ASSERT_EQ([NSFileManager.defaultManager contentsOfDirectoryAtPath:file.path.stringByDeletingLastPathComponent error:nil].count, 1);
}

void test_download_damaged ()
{
	test::jail_t jail;
	NSURL* file = [NSURL fileURLWithPath:to_ns(jail.path("x.vsix"))];
	url_reply_t package;
	package.data = Data("content");
	OAK_ASSERT_EQ(Download("damaged", file, to_ns(SHA256(Data("other"))), package).code, (NSInteger)VSCodeExtensionRegistryErrorDamaged);

	// Nothing is downloaded without a checksum
	OAK_ASSERT_EQ(Download("nosum", file, @"not found", package).code, (NSInteger)VSCodeExtensionRegistryErrorBadReply);
	OAK_ASSERT_EQ(RequestsTo(@"https://open-vsx.org/api/nosum/file.vsix").count, 0);
}

void test_download_too_large ()
{
	test::jail_t jail;
	NSURL* file = [NSURL fileURLWithPath:to_ns(jail.path("x.vsix"))];
	url_reply_t package;
	package.data = [NSMutableData dataWithLength:2000];
	NSString* checksum = to_ns(SHA256(package.data));
	OAK_ASSERT_EQ(Download("large", file, checksum, package).code, (NSInteger)VSCodeExtensionRegistryErrorTooLarge);
	package.headers = @{ @"Content-Length": @"2000" };
	OAK_ASSERT_EQ(Download("large", file, checksum, package).code, (NSInteger)VSCodeExtensionRegistryErrorTooLarge);
	OAK_ASSERT(Download("large", file, checksum, package, 2000) == nil);
}

void test_download_from_other_hosts ()
{
	test::jail_t jail;
	NSURL* file = [NSURL fileURLWithPath:to_ns(jail.path("x.vsix"))];
	url_reply_t package;
	NSString* checksum = to_ns(SHA256(Data("content")));
	for(NSString* address in @[ @"https://example.com/a.vsix", @"http://openvsx.eclipsecontent.org/a.vsix", @"https://open-vsx.org.example.com/a.vsix", @"https://open-vsx.org:8443/a.vsix", @"https://user:pass@open-vsx.org/a.vsix", @"file:///etc/hosts" ])
	{
		package.redirect = address;
		OAK_ASSERT_EQ(Download("redirected", file, checksum, package).code, (NSInteger)VSCodeExtensionRegistryErrorUnexpectedAddress);
		OAK_ASSERT_EQ(Download("direct", file, checksum, package, 1000, NO, address).code, (NSInteger)VSCodeExtensionRegistryErrorUnexpectedAddress);
		OAK_ASSERT_EQ(RequestsTo(address).count, 0);
	}
}

void test_download_cancelled ()
{
	test::jail_t jail;
	NSURL* file = [NSURL fileURLWithPath:to_ns(jail.path("x.vsix"))];
	url_reply_t package;
	package.data  = Data("begin");
	package.hangs = true;
	NSError* error = Download("cancelled", file, to_ns(SHA256(package.data)), package, 1000, YES);
	OAK_ASSERT([error.domain isEqualToString:NSCocoaErrorDomain]);
	OAK_ASSERT_EQ(error.code, (NSInteger)NSUserCancelledError);
}

void test_newer_versions ()
{
	VSCodeRegistryExtension* extension = [[VSCodeRegistryExtension alloc] initWithNamespace:@"Test" name:@"Foo" version:@"1.10.0"];
	OAK_ASSERT_EQ(to_s(extension.installedIdentifier), "test.foo");
	OAK_ASSERT([extension isNewerThanVersion:@"1.9.2"]);
	OAK_ASSERT(![extension isNewerThanVersion:@"1.10.0"]);
	OAK_ASSERT(![extension isNewerThanVersion:@"1.11"]);
	OAK_ASSERT([extension isNewerThanVersion:@"99999999999999999999999999"]); // can’t be compared
}

void test_download_for_platform ()
{
	test::jail_t jail;
	NSURL* file = [NSURL fileURLWithPath:to_ns(jail.path("x.vsix"))];
	url_reply_t other, package, checksum, reply;
	other.data    = Data("for another platform");
	package.data  = Data("for this Mac");
	checksum.data = Data(SHA256(package.data));
	StubReply("https://open-vsx.org/api/mac/file.vsix", package);
	StubReply("https://open-vsx.org/api/mac/file.sha256", checksum);

	auto json = [](std::string const& name, std::string const& version){
		return Data("{\"namespace\":\"test\",\"name\":\"" + name + "\",\"version\":\"" + version + "\",\"files\":{\"download\":\"https://open-vsx.org/api/mac/file.vsix\",\"sha256\":\"https://open-vsx.org/api/mac/file.sha256\"}}");
	};
	NSString* const otherChecksum = to_ns(SHA256(other.data));

	reply.data = json("native", "1.0");
	OAK_ASSERT(Download("native", file, otherChecksum, other, 1000, NO, nil, reply) == nil);
	OAK_ASSERT([[NSData dataWithContentsOfURL:file] isEqual:package.data]);
	OAK_ASSERT_EQ(RequestsTo(@"https://open-vsx.org/api/native/file").count, 0);
	[NSFileManager.defaultManager removeItemAtURL:file error:nil];

	// Not what was asked for
	for(NSData* data in @[ json("other", "1.0"), json("mismatch", "2.0"), Data("[]"), Data("") ])
	{
		reply.data = data;
		OAK_ASSERT_EQ(Download("mismatch", file, otherChecksum, other, 1000, NO, nil, reply).code, (NSInteger)VSCodeExtensionRegistryErrorBadReply);
	}

	// The package may be for another platform, so it is not used when the server can’t tell
	reply = { };
	reply.status = 503;
	OAK_ASSERT_EQ(Download("unavailable", file, otherChecksum, other, 1000, NO, nil, reply).code, (NSInteger)VSCodeExtensionRegistryErrorServer);
}
