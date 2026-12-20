#import "../src/VSCodeLanguageServer.h"
#import "../src/VSCodeExtension.h"
#import "../src/InstallVSCodeExtensions.h"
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

	VSCodeInstalledExtensions* extensions = [VSCodeInstalledExtensions extensionsInDirectory:bundles];
	NSArray<VSCodeLanguageServer*>* servers = extensions.servers;
	OAK_ASSERT(extensions.isComplete);
	OAK_ASSERT([extensions hasExtension:@"ziglang.vscode-zig" installation:nil]);
	OAK_ASSERT(![extensions hasExtension:@"ziglang.vscode-zig" installation:@"other"]);
	OAK_ASSERT(![extensions hasExtension:@"test.foo" installation:nil]);
	OAK_ASSERT([[servers valueForKey:@"extensionIdentifier"] isEqualToArray:(@[ @"rust-lang.rust-analyzer", @"ziglang.vscode-zig" ])]);
	OAK_ASSERT([servers[0].bundledFile isEqualToString:to_ns(jail.path("rust/server/rust-analyzer"))]);
	OAK_ASSERT([servers isEqualToArray:[VSCodeInstalledExtensions extensionsInDirectory:bundles].servers]);

	[NSFileManager.defaultManager removeItemAtPath:[bundles stringByAppendingPathComponent:@"ziglang.vscode-zig.tmbundle"] error:nil];
	OAK_ASSERT_EQ([VSCodeInstalledExtensions extensionsInDirectory:bundles].servers.count, 1);

	// Not certain what is installed.
	jail.set_content("Bundles/Partial.tmbundle/info.plist", "{ name = ");
	OAK_ASSERT(![VSCodeInstalledExtensions extensionsInDirectory:bundles].isComplete);
	OAK_ASSERT_EQ([VSCodeInstalledExtensions extensionsInDirectory:bundles].servers.count, 1);
	OAK_ASSERT(![VSCodeInstalledExtensions extensionsInDirectory:@"/no/such/folder"].isComplete);
}

static NSString* Installation (NSString* bundle)
{
	return [NSDictionary dictionaryWithContentsOfFile:[bundle stringByAppendingPathComponent:@"info.plist"]][kBundleInfoVSCodeExtensionKey][kVSCodeExtensionInstallationKey];
}

void test_vscode_installation_identifier ()
{
	test::jail_t jail;
	jail.set_content("zig/package.json", R"JSON({ "name": "vscode-zig", "publisher": "ziglang", "engines": { "vscode": "*" } })JSON");
	jail.set_content("Bundles/.keep", "");
	NSString* source = to_ns(jail.path("new.tmbundle"));
	NSString* dest   = to_ns(jail.path("Bundles/ziglang.vscode-zig.tmbundle"));
	auto install = [&]{
		VSCodeExtension* extension = [VSCodeExtension extensionWithFolder:to_ns(jail.path("zig")) error:nil];
		OAK_ASSERT([extension writeBundleToPath:source scopeProviders:@{ } error:nil] != nil);
		OAK_ASSERT(InstallVSCodeBundle(source, dest, nil));
		return Installation(dest);
	};

	NSString* first = install();
	OAK_ASSERT(first.length);
	OAK_ASSERT([install() isEqualToString:first]); // replaced
	[NSFileManager.defaultManager removeItemAtPath:dest error:nil];
	OAK_ASSERT(![install() isEqualToString:first]);

	// One made before there were identifiers stays the same installation too.
	jail.set_content("Bundles/ziglang.vscode-zig.tmbundle/info.plist", "{ vscodeExtension = { identifier = 'ziglang.vscode-zig'; }; }");
	OAK_ASSERT(install() == nil);
}

static void CreateVersion (test::jail_t& jail, std::string const& folder, std::string const& version, std::string const& publisher = "rust-lang")
{
	jail.set_content(folder + "/package.json", "{ \"name\": \"rust-analyzer\", \"publisher\": \"" + publisher + "\", \"version\": \"" + version + "\" }");
	jail.set_content(folder + "/server/rust-analyzer", "");
}

static std::string NewestVersion (test::jail_t& jail, std::string const& folder)
{
	VSCodeLanguageServer* server = [VSCodeLanguageServer serverForExtension:@"rust-lang.rust-analyzer" name:@"Rust" folder:to_ns(jail.path(folder))];
	return to_s(server.serverInNewestVersion.extensionFolder.lastPathComponent);
}

void test_vscode_newest_version ()
{
	test::jail_t jail;
	CreateVersion(jail, "rust-lang.rust-analyzer-1.9.0-darwin-arm64", "1.9.0");
	OAK_ASSERT_EQ(NewestVersion(jail, "rust-lang.rust-analyzer-1.9.0-darwin-arm64"), "rust-lang.rust-analyzer-1.9.0-darwin-arm64");
	CreateVersion(jail, "rust-lang.rust-analyzer-1.10.0-darwin-arm64", "1.10.0");
	OAK_ASSERT_EQ(NewestVersion(jail, "rust-lang.rust-analyzer-1.9.0-darwin-arm64"), "rust-lang.rust-analyzer-1.10.0-darwin-arm64");
	OAK_ASSERT_EQ(NewestVersion(jail, "rust-lang.rust-analyzer-1.8.0"), "rust-lang.rust-analyzer-1.10.0-darwin-arm64"); // removed by VS Code

	CreateVersion(jail, "rust-lang.rust-analyzer-1.10.0", "1.10.0-beta");
	CreateVersion(jail, "rust-lang.rust-analyzer-2.0.0", "2.0.0", "other");       // says it is another extension
	CreateVersion(jail, "rust-lang.rust-analyzer-extra-3.0.0", "3.0.0");
	CreateVersion(jail, "other.rust-analyzer-4.0.0", "4.0.0");
	CreateVersion(jail, "rust-lang.rust-analyzer-5.0.0", "five");
	CreateVersion(jail, "rust-lang.rust-analyzer-6.0.0", "6.0.0");
	[NSFileManager.defaultManager removeItemAtPath:to_ns(jail.path("rust-lang.rust-analyzer-6.0.0/server")) error:nil];
	CreateVersion(jail, "elsewhere/7", "7.0.0");
	[NSFileManager.defaultManager createSymbolicLinkAtPath:to_ns(jail.path("rust-lang.rust-analyzer-7.0.0")) withDestinationPath:to_ns(jail.path("elsewhere/7")) error:nil];
	CreateVersion(jail, "rust-lang.rust-analyzer-8.0.0", "8.0.0");
	[NSFileManager.defaultManager removeItemAtPath:to_ns(jail.path("rust-lang.rust-analyzer-8.0.0/server/rust-analyzer")) error:nil];
	[NSFileManager.defaultManager createSymbolicLinkAtPath:to_ns(jail.path("rust-lang.rust-analyzer-8.0.0/server/rust-analyzer")) withDestinationPath:@"/bin/ls" error:nil];
	CreateVersion(jail, "rust-lang.rust-analyzer-9.0.0", "9.0.0");
	jail.set_content(".obsolete", R"JSON({ "rust-lang.rust-analyzer-9.0.0": true })JSON");
	OAK_ASSERT_EQ(NewestVersion(jail, "rust-lang.rust-analyzer-1.9.0-darwin-arm64"), "rust-lang.rust-analyzer-1.10.0-darwin-arm64");
	OAK_ASSERT_EQ(NewestVersion(jail, "elsewhere/7"), "7"); // not a folder of VS Code

	OAK_ASSERT([VSCodeLanguageServer serverForExtension:@"rust-lang.rust-analyzer" name:@"Rust" folder:to_ns(jail.path("rust-lang.rust-analyzer-8.0.0"))].linksOutsideExtension);
	OAK_ASSERT(![VSCodeLanguageServer serverForExtension:@"rust-lang.rust-analyzer" name:@"Rust" folder:to_ns(jail.path("elsewhere/7"))].linksOutsideExtension);

	CreateVersion(jail, "rust-lang.rust-analyzer-1.10.99999999999999999999", "1.10.99999999999999999999");
	OAK_ASSERT_EQ(NewestVersion(jail, "rust-lang.rust-analyzer-1.10.0-darwin-arm64"), "rust-lang.rust-analyzer-1.10.99999999999999999999");
}
