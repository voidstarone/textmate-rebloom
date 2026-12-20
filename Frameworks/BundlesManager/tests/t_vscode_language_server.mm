#import "../src/VSCodeLanguageServer.h"
#import "../src/VSCodeExtension.h"
#import <io/path.h>
#import <ns/ns.h>
#import <test/jail.h>

void test_vscode_server_in_the_extension ()
{
	OAK_ASSERT([VSCodeLanguageServer serverForExtension:@"test.foo" name:@"Foo" folder:@"/ext"] == nil);
	OAK_ASSERT([VSCodeLanguageServer serverForExtension:@"rust-lang.rust-analyzer" name:@"Rust" folder:nil] == nil); // from an archive
	OAK_ASSERT([VSCodeLanguageServer serverForExtension:@"rust-lang.rust-analyzer" name:@"Rust" folder:@"relative"] == nil);
	OAK_ASSERT([VSCodeLanguageServer isServerBundledWithExtension:@"rust-lang.rust-analyzer"]);

	VSCodeLanguageServer* rust = [VSCodeLanguageServer serverForExtension:@"Rust-Lang.rust-analyzer" name:@"Rust" folder:@"/ext"];
	OAK_ASSERT([rust.command isEqualToString:@"/ext/server/rust-analyzer"]);
	OAK_ASSERT([rust.bundledFile isEqualToString:@"/ext/server/rust-analyzer"]);
	OAK_ASSERT([rust.languageIds isEqualToArray:@[ @"rust" ]]);

	VSCodeLanguageServer* python = [VSCodeLanguageServer serverForExtension:@"ms-pyright.pyright" name:@"Pyright" folder:@"/My $(touch x)/it's"];
	std::vector<std::string> const words = path::unescape(to_s(python.command));
	OAK_ASSERT_EQ(words.size(), 3);
	OAK_ASSERT_EQ(words[0], "node");
	OAK_ASSERT_EQ(words[1], "/My $(touch x)/it's/dist/server.js");
	OAK_ASSERT_EQ(words[2], "--stdio");
}

void test_vscode_server_on_path ()
{
	VSCodeLanguageServer* zig = [VSCodeLanguageServer serverForExtension:@"ziglang.vscode-zig" name:@"Zig" folder:nil];
	OAK_ASSERT([zig.command isEqualToString:@"zls"]);
	OAK_ASSERT(zig.bundledFile == nil);
	OAK_ASSERT(![VSCodeLanguageServer isServerBundledWithExtension:@"ziglang.vscode-zig"]);

	// Pylance's own server may only be used with Microsoft's products.
	VSCodeLanguageServer* pylance = [VSCodeLanguageServer serverForExtension:@"ms-python.vscode-pylance" name:@"Pylance" folder:@"/ext"];
	OAK_ASSERT([pylance.command isEqualToString:@"basedpyright-langserver --stdio"]);
	OAK_ASSERT([VSCodeLanguageServer serverForExtension:@"ms-vscode.cpptools" name:@"C/C++" folder:@"/ext"] == nil);
}

// The folder is remembered through the bundle made from the extension.
void test_vscode_servers_of_bundles ()
{
	test::jail_t jail;
	jail.set_content("rust/package.json", R"JSON({ "name": "rust-analyzer", "publisher": "rust-lang", "engines": { "vscode": "*" } })JSON");
	jail.set_content("zig/package.json",  R"JSON({ "name": "vscode-zig", "publisher": "ziglang", "engines": { "vscode": "*" } })JSON");
	jail.set_content("Bundles/Other.tmbundle/info.plist", "{ name = 'Other'; uuid = '9B6D9F5C-5B77-4A3C-9B5A-0E6F2D4C1A11'; }");
	jail.set_content("Bundles/Odd.tmbundle/info.plist", "{ vscodeExtension = { identifier = ( ); }; }");

	NSString* bundles = to_ns(jail.path("Bundles"));
	for(NSString* name in @[ @"rust", @"zig" ])
	{
		NSString* folder = to_ns(jail.path(to_s(name)));
		VSCodeExtension* extension = [VSCodeExtension extensionWithFolder:folder error:nil];
		extension.permanentFolder = folder;
		OAK_ASSERT([extension writeBundleToPath:[bundles stringByAppendingPathComponent:[extension.identifier stringByAppendingPathExtension:@"tmbundle"]] scopeProviders:@{ } error:nil].isEmpty);
	}

	NSArray<VSCodeLanguageServer*>* servers = [VSCodeLanguageServer serversOfBundlesInDirectory:bundles];
	OAK_ASSERT([[servers valueForKey:@"extensionIdentifier"] isEqualToArray:(@[ @"rust-lang.rust-analyzer", @"ziglang.vscode-zig" ])]);
	OAK_ASSERT([servers[0].bundledFile isEqualToString:to_ns(jail.path("rust/server/rust-analyzer"))]);
	OAK_ASSERT([servers isEqualToArray:[VSCodeLanguageServer serversOfBundlesInDirectory:bundles]]);

	[NSFileManager.defaultManager removeItemAtPath:[bundles stringByAppendingPathComponent:@"ziglang.vscode-zig.tmbundle"] error:nil];
	OAK_ASSERT_EQ([VSCodeLanguageServer serversOfBundlesInDirectory:bundles].count, 1);
	OAK_ASSERT_EQ([VSCodeLanguageServer serversOfBundlesInDirectory:@"/no/such/folder"].count, 0);
}
