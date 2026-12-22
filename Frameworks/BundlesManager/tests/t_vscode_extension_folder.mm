#import "../src/InstallVSCodeExtensions.h"
#import "../src/VSCodeDebugAdapter.h"
#import "../src/VSCodeExtensionFolder.h"
#import "../src/VSCodeLanguageServer.h"
#import <io/path.h>
#import <ns/ns.h>
#import <test/jail.h>

static BOOL Exists (NSString* path)
{
	return [NSFileManager.defaultManager fileExistsAtPath:path];
}

static NSString* Archive (test::jail_t& jail, std::string const& folder)
{
	NSString* res = to_ns(jail.path(folder + ".vsix"));
	NSTask* task = [NSTask launchedTaskWithLaunchPath:@"/usr/bin/tar" arguments:@[ @"-c", @"-f", res, @"--format", @"zip", @"-C", to_ns(jail.path(folder)), @"extension" ]];
	[task waitUntilExit];
	return res;
}

static void SetExecutable (test::jail_t& jail, std::string const& path)
{
	OAK_ASSERT([NSFileManager.defaultManager setAttributes:@{ NSFilePosixPermissions: @0755 } ofItemAtPath:to_ns(jail.path(path)) error:nil]);
}

void test_vscode_stored_folder_name ()
{
	OAK_ASSERT([VSCodeStoredFolderName(@"a.b", @"1.2.3") isEqualToString:@"a.b-1.2.3"]);
	OAK_ASSERT([VSCodeStoredFolderName(@"a.b", @"1.2.3-beta.1+5") isEqualToString:@"a.b-1.2.3-beta.1+5"]);
	OAK_ASSERT(VSCodeIsVersionFolderName(VSCodeStoredFolderName(@"a.b", @"1.2.3"), @"a.b"));
	for(NSString* version in @[ @"", @"x", @"..", @"1/../../x", @"1.0-/x", @"1.0 ", @"1.0\n" ])
		OAK_ASSERT(VSCodeStoredFolderName(@"a.b", version) == nil);
	OAK_ASSERT(VSCodeStoredFolderName(@"a.b", nil) == nil);
}

void test_vscode_can_run_file ()
{
	test::jail_t jail;
	jail.set_content("script", "#!/bin/sh\n");
	jail.set_content("elf", "\x7f" "ELF and more");
	jail.set_content("exe", "MZ and more");
	jail.set_content("short", "#!");
	OAK_ASSERT(VSCodeCanRunFile(@"/bin/ls"));
	OAK_ASSERT(VSCodeCanRunFile(to_ns(jail.path("script"))));
	for(std::string const& name : { "elf", "exe", "short", "missing" })
		OAK_ASSERT(!VSCodeCanRunFile(to_ns(jail.path(name))));
}

void test_vscode_unpack_programs ()
{
	test::jail_t jail;
	NSString* staging = to_ns(jail.path("staging"));

	jail.set_content("rust/extension/package.json", "{ }");
	jail.set_content("rust/extension/server/rust-analyzer", "#!/bin/sh\n");
	jail.set_content("rust/extension/out/main.js", "x");
	jail.set_content("rust/extension.vsixmanifest", "x");
	SetExecutable(jail, "rust/extension/server/rust-analyzer");
	NSString* folder = UnpackVSCodePrograms(Archive(jail, "rust"), @"rust-lang.rust-analyzer", staging);
	OAK_ASSERT([folder isEqualToString:[staging stringByAppendingPathComponent:@"extension"]]);
	OAK_ASSERT(Exists([folder stringByAppendingPathComponent:@"out/main.js"]));
	OAK_ASSERT([NSFileManager.defaultManager isExecutableFileAtPath:[folder stringByAppendingPathComponent:@"server/rust-analyzer"]]);
	OAK_ASSERT(!Exists([staging stringByAppendingPathComponent:@"extension.vsixmanifest"]));
	[NSFileManager.defaultManager removeItemAtPath:staging error:nil];

	// Not known to have a program
	OAK_ASSERT(UnpackVSCodePrograms(to_ns(jail.path("rust.vsix")), @"test.foo", staging) == nil);
	OAK_ASSERT(!Exists(staging));

	// For another platform, without the server, and with a link to something outside
	jail.set_content("linux/extension/server/rust-analyzer", "\x7f" "ELF and more");
	SetExecutable(jail, "linux/extension/server/rust-analyzer");
	jail.set_content("universal/extension/package.json", "{ }");
	jail.set_content("link/extension/server/x", "");
	[NSFileManager.defaultManager createSymbolicLinkAtPath:to_ns(jail.path("link/extension/server/rust-analyzer")) withDestinationPath:@"/bin/ls" error:nil];
	for(std::string const& name : { "linux", "universal", "link" })
	{
		OAK_ASSERT(UnpackVSCodePrograms(Archive(jail, name), @"rust-lang.rust-analyzer", staging) == nil);
		OAK_ASSERT(!Exists(staging));
	}

	// Only a debug adapter
	jail.set_content("debugpy/extension/bundled/libs/debugpy/adapter/__main__.py", "");
	OAK_ASSERT(UnpackVSCodePrograms(Archive(jail, "debugpy"), @"ms-python.debugpy", staging) != nil);
}

void test_vscode_remove_unused_folders ()
{
	test::jail_t jail;
	auto store = [&](std::string const& name){ jail.set_content("Storage/" + name + "/package.json", "{ }"); };
	auto stored = [&](std::string const& name){ return Exists(to_ns(jail.path("Storage/" + name))); };
	auto bundle = [&](std::string const& name, std::string const& folder){
		jail.set_content("Bundles/" + name + ".tmbundle/info.plist", "{ vscodeExtension = { identifier = '" + name + "'; folder = '" + jail.path(folder) + "'; }; }");
	};
	store("a.a-1.0"); store("a.a-2.0"); store("b.b-1.0");
	jail.set_content("Storage/Notes/todo.txt", "x");
	jail.set_content("elsewhere/c.c-1.0/package.json", "{ }");
	[NSFileManager.defaultManager createSymbolicLinkAtPath:to_ns(jail.path("Storage/d.d-1.0")) withDestinationPath:to_ns(jail.path("elsewhere/c.c-1.0")) error:nil];
	NSString* storage = to_ns(jail.path("Storage"));
	NSString* bundles = to_ns(jail.path("Bundles"));

	RemoveUnusedVSCodeExtensionFolders(storage, bundles); // there are no bundles to look at
	OAK_ASSERT(stored("a.a-1.0"));

	bundle("a.a", "Storage/a.a-2.0");
	bundle("c.c", "elsewhere/c.c-1.0");
	jail.set_content("Bundles/Partial.tmbundle/info.plist", "{ name = ");
	RemoveUnusedVSCodeExtensionFolders(storage, bundles);
	OAK_ASSERT(stored("a.a-1.0") && stored("b.b-1.0"));

	[NSFileManager.defaultManager removeItemAtPath:to_ns(jail.path("Bundles/Partial.tmbundle")) error:nil];
	RemoveUnusedVSCodeExtensionFolders(storage, bundles);
	OAK_ASSERT(!stored("a.a-1.0") && !stored("b.b-1.0"));
	OAK_ASSERT(stored("a.a-2.0") && stored("Notes") && stored("d.d-1.0"));
	OAK_ASSERT(Exists(to_ns(jail.path("elsewhere/c.c-1.0/package.json"))));
}

void test_vscode_debug_adapters ()
{
	test::jail_t jail;
	OAK_ASSERT([VSCodeDebugAdapter adapterForExtension:@"test.foo" folder:@"/ext"] == nil);
	OAK_ASSERT([VSCodeDebugAdapter adapterForExtension:@"ms-python.debugpy" folder:nil] == nil);
	OAK_ASSERT([VSCodeDebugAdapter isAdapterBundledWithExtension:@"ms-python.debugpy"]);
	OAK_ASSERT([[VSCodeDebugAdapter adapterForExtension:@"Dart-Code.dart-code" folder:nil].command isEqual:(@[ @"dart", @"debug_adapter" ])]);

	std::string const file = "/out/phpDebug.js";
	auto add = [&](std::string const& version){
		std::string const folder = "xdebug.php-debug-" + version;
		jail.set_content(folder + "/package.json", "{ \"name\": \"php-debug\", \"publisher\": \"xdebug\", \"version\": \"" + version + "\" }");
		return folder;
	};
	std::string const older = add("1.9.0"), newer = add("1.10.0");
	VSCodeDebugAdapter* adapter = [VSCodeDebugAdapter adapterForExtension:@"xdebug.php-debug" folder:to_ns(jail.path(older))];
	OAK_ASSERT([adapter.types isEqual:@[ @"php" ]]);
	OAK_ASSERT(adapter.command == nil);
	jail.set_content(older + file, "");
	OAK_ASSERT([adapter.command isEqual:(@[ @"node", to_ns(jail.path(older + file)) ])]);
	jail.set_content(newer + file, "");
	OAK_ASSERT([adapter.command isEqual:(@[ @"node", to_ns(jail.path(newer + file)) ])]);

	jail.set_content("Bundles/xdebug.php-debug.tmbundle/info.plist", "{ vscodeExtension = { identifier = 'xdebug.php-debug'; folder = '" + jail.path(older) + "'; }; }");
	VSCodeInstalledExtensions* extensions = [VSCodeInstalledExtensions extensionsInDirectory:to_ns(jail.path("Bundles"))];
	OAK_ASSERT([extensions.debugAdapterCommands isEqual:(@{ @"php": @[ @"node", to_ns(jail.path(newer + file)) ] })]);
}
