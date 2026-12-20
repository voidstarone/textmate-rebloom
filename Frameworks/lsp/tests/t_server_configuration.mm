#import "../src/LSPServerConfiguration.h"
#import "../src/LSPManager.h"
#import <Preferences/LSPLanguageRegistry.h>
#import <BundlesManager/VSCodeLanguageServer.h>
#import <Preferences/Keys.h>
#import <Preferences/AsdfTools.h>
#import <document/OakDocument.h>

// Runs on the main queue in an empty project, with no language set up.
static void WithProject (void(^block)(NSString* folder, LSPLanguageRegistry* registry))
{
	dispatch_sync(dispatch_get_main_queue(), ^{
		char pattern[] = "/tmp/textmate-lsp-config-XXXXXX";
		OAK_ASSERT(mkdtemp(pattern) != nullptr);
		NSString* folder = [@(pattern) stringByResolvingSymlinksInPath];
		[NSFileManager.defaultManager createDirectoryAtPath:[folder stringByAppendingPathComponent:@".git"] withIntermediateDirectories:YES attributes:nil error:nil];

		NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
		id previous = [defaults objectForKey:kUserDefaultsLSPLanguagesKey];
		[defaults removeObjectForKey:kUserDefaultsLSPLanguagesKey];
		block(folder, LSPLanguageRegistry.sharedInstance);
		LSPLanguageRegistry.sharedInstance.extensionServers = nil;
		if(previous)
				[defaults setObject:previous forKey:kUserDefaultsLSPLanguagesKey];
		else	[defaults removeObjectForKey:kUserDefaultsLSPLanguagesKey];
		[NSFileManager.defaultManager removeItemAtPath:folder error:nil];
	});
}

static NSString* Write (NSString* folder, NSString* name, NSString* content)
{
	NSString* path = [folder stringByAppendingPathComponent:name];
	[NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
	OAK_ASSERT([content writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil]);
	return path;
}

static LSPServerConfiguration* Configuration (NSString* path, NSString* fileType)
{
	return [LSPServerConfiguration configurationForPath:path fileType:fileType directory:nil];
}

void test_project_overrides_the_languages_setting ()
{
	WithProject(^(NSString* folder, LSPLanguageRegistry* registry){
		NSString* plain   = Write(folder, @"a.py", @"");
		NSString* project = Write(folder, @"sub/b.py", @"");
		Write(folder, @"sub/.tm_properties", @"lspCommand = \"project-server --flag\"\n");
		NSString* disabled = Write(folder, @"off/c.py", @"");
		Write(folder, @"off/.tm_properties", @"lspEnabled = false\n");

		NSString* enabled = Write(folder, @"on/d.py", @"");
		Write(folder, @"on/.tm_properties", @"lspEnabled = true\n");

		// Off, the default.
		OAK_ASSERT(Configuration(plain, @"source.python") == nil);
		OAK_ASSERT([Configuration(project, @"source.python").executable isEqualToString:@"project-server"]);

		[registry setCommand:@"my-server --stdio" forLanguage:@"python"];
		[registry setInitOptions:@"{\"a\":1}" forLanguage:@"python"];
		[registry setEnabled:YES forLanguage:@"python"];
		LSPServerConfiguration* configuration = Configuration(plain, @"source.python.django");
		OAK_ASSERT([configuration.executable isEqualToString:@"my-server"]);
		OAK_ASSERT([configuration.arguments isEqual:@[ @"--stdio" ]]);
		OAK_ASSERT([configuration.initializationOptions isEqualToString:@"{\"a\":1}"]);
		OAK_ASSERT([configuration.rootPath isEqualToString:folder]);
		OAK_ASSERT(Configuration(plain, @"source.ruby") == nil); // only that language
		OAK_ASSERT(Configuration(disabled, @"source.python") == nil);

		// The project's server does not get the options of the language's.
		configuration = Configuration(project, @"source.python");
		OAK_ASSERT([configuration.executable isEqualToString:@"project-server"]);
		OAK_ASSERT(configuration.initializationOptions == nil);

		// Off again: only projects turning a server on have one.
		[registry setEnabled:NO forLanguage:@"python"];
		OAK_ASSERT(Configuration(plain, @"source.python") == nil);
		OAK_ASSERT([Configuration(project, @"source.python").executable isEqualToString:@"project-server"]);
		configuration = Configuration(enabled, @"source.python");
		OAK_ASSERT([configuration.executable isEqualToString:@"my-server"]);
		OAK_ASSERT([configuration.initializationOptions isEqualToString:@"{\"a\":1}"]);
	});
}

void test_language_is_found_by_scope_then_extension ()
{
	WithProject(^(NSString* folder, LSPLanguageRegistry* registry){
		[registry setEnabled:YES forLanguage:@"typescript"];
		[registry setEnabled:YES forLanguage:@"html"];
		OAK_ASSERT(Configuration(Write(folder, @"a.tsx", @""), @"source.tsx") != nil);
		OAK_ASSERT(Configuration(Write(folder, @"a.html", @""), @"text.html.basic") != nil);
		OAK_ASSERT(Configuration(Write(folder, @"a.js", @""), @"source.js") == nil);
		OAK_ASSERT(Configuration(Write(folder, @"README", @""), @"text.plain") == nil);
	});
}

// Two languages of one project have a server each, and changing a language's
// settings starts and stops only its own.
void test_settings_apply_to_open_documents ()
{
	WithProject(^(NSString* folder, LSPLanguageRegistry* registry){
		LSPManager* manager = LSPManager.sharedManager;
		NSMutableArray<OakDocument*>* documents = [NSMutableArray array];
		for(NSString* name in @[ @"a.py", @"b.rb" ])
		{
			OakDocument* document = [OakDocument documentWithPath:Write(folder, name, @"x\n")];
			document.fileType = [name hasSuffix:@"py"] ? @"source.python" : @"source.ruby";
			__block BOOL done = NO;
			[document loadModalForWindow:nil completionHandler:^(OakDocumentIOResult result, NSString* errorMessage, oak::uuid_t const& filterUUID){ done = YES; }];
			NSDate* limit = [NSDate dateWithTimeIntervalSinceNow:10];
			while(!done && limit.timeIntervalSinceNow > 0)
				[NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
			OAK_ASSERT(document.isLoaded);
			[manager documentDidOpen:document];
			[documents addObject:document];
		}
		OakDocument* python = documents[0];
		OakDocument* ruby   = documents[1];
		OAK_ASSERT(![manager hasClientForDocument:python]);

		// Processes that never answer stand in for servers.
		[registry setCommand:@"/bin/sleep 20" forLanguage:@"python"];
		[registry setCommand:@"/bin/sleep 21" forLanguage:@"ruby"];
		[registry setEnabled:YES forLanguage:@"python"];
		OAK_ASSERT([[manager serverNameForDocument:python] isEqualToString:@"sleep"]);
		OAK_ASSERT(![manager hasClientForDocument:ruby]);

		[registry setEnabled:YES forLanguage:@"ruby"];
		NSDictionary* clients = [manager valueForKey:@"documentClients"];
		id pythonClient = clients[python.identifier], rubyClient = clients[ruby.identifier];
		OAK_ASSERT(pythonClient && rubyClient && pythonClient != rubyClient);

		[registry setCommand:@"/bin/sleep 22" forLanguage:@"python"];
		OAK_ASSERT(clients[python.identifier] && clients[python.identifier] != pythonClient);
		OAK_ASSERT(clients[ruby.identifier] == rubyClient);

		[registry setEnabled:NO forLanguage:@"python"];
		OAK_ASSERT(![manager hasClientForDocument:python]);
		OAK_ASSERT(clients[ruby.identifier] == rubyClient);
		OAK_ASSERT_EQ([[manager valueForKey:@"clients"] count], 1);

		// A closed document gets no server.
		for(OakDocument* document in documents)
			[manager documentWillClose:document];
		[registry setEnabled:YES forLanguage:@"python"];
		OAK_ASSERT(![manager hasClientForDocument:python]);

		[manager shutdownAll];
		for(OakDocument* document in documents)
			[document close];
	});
}

// .tool-versions selects the server's version per project and folder.
void test_asdf_versions_per_project ()
{
	WithProject(^(NSString* folder, LSPLanguageRegistry* registry){
		NSString* shim = Write(folder, @"asdf/shims/gopls", @"#!/usr/bin/env bash\n# asdf-plugin: golang 1.21.0\n# asdf-plugin: golang 1.22.0\nexec asdf exec \"gopls\" \"$@\"\n");
		[NSFileManager.defaultManager setAttributes:@{ NSFilePosixPermissions: @0755 } ofItemAtPath:shim error:nil];
		Write(folder, @"home/.tool-versions", @"golang 1.22.0\n");
		AsdfTools* asdf = [[AsdfTools alloc] initWithDataDirectory:[folder stringByAppendingPathComponent:@"asdf"] executable:@"/usr/bin/true" homeDirectory:[folder stringByAppendingPathComponent:@"home"]];

		Write(folder, @"home/old/.tool-versions", @"# tools\nnodejs 20.0.0\ngolang 1.21.0 # pinned\n");
		Write(folder, @"home/old/sub/.tool-versions", @"golang 1.22.0\n");
		Write(folder, @"home/lacks/.tool-versions", @"golang 1.19.0\n"); // has no gopls
		Write(folder, @"home/list/.tool-versions", @"golang 1.19.0 1.21.0\n");
		Write(folder, @"home/set/.tool-versions", @"golang 1.21.0\n");
		Write(folder, @"home/set/.tm_properties", @"lspCommand = \"/bin/sleep 1\"\n");

		LSPServerConfiguration*(^at)(NSString*) = ^(NSString* name){
			return [LSPServerConfiguration configurationForPath:Write(folder, [name stringByAppendingPathComponent:@"a.go"], @"") fileType:@"source.go" directory:nil asdf:asdf];
		};
		NSDictionary* const v21 = @{ @"ASDF_GOLANG_VERSION": @"1.21.0" };
		NSDictionary* const v22 = @{ @"ASDF_GOLANG_VERSION": @"1.22.0" };

		// The default command, a bare name.
		[registry setEnabled:YES forLanguage:@"go"];
		OAK_ASSERT([at(@"home/old").executable isEqualToString:shim]);
		OAK_ASSERT([at(@"home/old").environment isEqual:v21]);
		OAK_ASSERT([at(@"home/old/deep/er").environment isEqual:v21]);
		OAK_ASSERT([at(@"home/old/sub").environment isEqual:v22]);
		OAK_ASSERT([at(@"home/list").environment isEqual:v21]);
		OAK_ASSERT([at(@"home/other").environment isEqual:v22]); // from the home folder
		OAK_ASSERT([at(@"home/lacks").executable isEqualToString:@"gopls"]);
		OAK_ASSERT(![at(@"home/old").key isEqualToString:at(@"home/old/sub").key]);
		OAK_ASSERT([at(@"home/old").key isEqualToString:at(@"home/old/deep/er").key]);
		OAK_ASSERT([at(@"home/set").executable isEqualToString:@"/bin/sleep"]);

		// The shim itself, chosen in Settings.
		[registry setCommand:shim forLanguage:@"go"];
		OAK_ASSERT([at(@"home/other").environment isEqual:v22]);
		OAK_ASSERT([at(@"home/old").environment isEqual:v21]);

		// Another location: the default, except in projects selecting a version.
		[registry setCommand:@"/opt/tools/gopls -v" forLanguage:@"go"];
		OAK_ASSERT([at(@"home/other").executable isEqualToString:@"/opt/tools/gopls"]);
		OAK_ASSERT_EQ(at(@"home/other").environment.count, 0);
		OAK_ASSERT([at(@"home/lacks").executable isEqualToString:@"/opt/tools/gopls"]);
		OAK_ASSERT([at(@"home/old").executable isEqualToString:shim]);
		OAK_ASSERT([at(@"home/old").arguments isEqual:@[ @"-v" ]]);
	});
}

// .tm_properties, the user's command, the chosen extension's, the default.
void test_extension_server_precedence ()
{
	WithProject(^(NSString* folder, LSPLanguageRegistry* registry){
		NSString* plain   = Write(folder, @"a.py", @"");
		NSString* project = Write(folder, @"sub/b.py", @"");
		Write(folder, @"sub/.tm_properties", @"lspCommand = \"project-server\"\n");
		NSString*(^executable)(NSString*) = ^(NSString* path){ return [LSPServerConfiguration configurationForPath:path fileType:@"source.python" directory:nil asdf:nil].executable; };

		VSCodeLanguageServer* server = [VSCodeLanguageServer serverForExtension:@"ms-python.vscode-pylance" name:@"Pylance" folder:nil];
		registry.extensionServers = @[ server ];
		[registry setEnabled:YES forLanguage:@"python"];
		OAK_ASSERT([executable(plain) isEqualToString:@"pyright-langserver"]);
		[registry setExtensionServer:server forLanguage:@"python"];
		OAK_ASSERT([executable(plain) isEqualToString:@"basedpyright-langserver"]);
		OAK_ASSERT([executable(project) isEqualToString:@"project-server"]);
		[registry setCommand:@"my-server" forLanguage:@"python"];
		OAK_ASSERT([executable(plain) isEqualToString:@"my-server"]);
		[registry setCommand:@"" forLanguage:@"python"];
		registry.extensionServers = @[ ];
		OAK_ASSERT([executable(plain) isEqualToString:@"pyright-langserver"]);
		[registry setEnabled:NO forLanguage:@"python"];
		registry.extensionServers = @[ server ];
		OAK_ASSERT(executable(plain) == nil); // choosing a server does not turn it on
	});
}

void test_extension_server_in_a_script ()
{
	WithProject(^(NSString* folder, LSPLanguageRegistry* registry){
		NSString* script = Write(folder, @"my ext/dist/server.js", @"");
		VSCodeLanguageServer* server = [VSCodeLanguageServer serverForExtension:@"ms-pyright.pyright" name:@"Pyright" folder:[folder stringByAppendingPathComponent:@"my ext"]];
		registry.extensionServers = @[ server ];
		[registry setExtensionServer:server forLanguage:@"python"];
		[registry setEnabled:YES forLanguage:@"python"];

		NSString* path = Write(folder, @"a.py", @"");
		LSPServerConfiguration* configuration = [LSPServerConfiguration configurationForPath:path fileType:@"source.python" directory:nil asdf:nil];
		OAK_ASSERT([configuration.executable isEqualToString:@"node"]);
		OAK_ASSERT([configuration.arguments isEqual:(@[ script, @"--stdio" ])]);

		// Without the script the launch fails for it, as for any missing server.
		[NSFileManager.defaultManager removeItemAtPath:script error:nil];
		configuration = [LSPServerConfiguration configurationForPath:path fileType:@"source.python" directory:nil asdf:nil];
		OAK_ASSERT([configuration.executable isEqualToString:script]);
		OAK_ASSERT_EQ(configuration.arguments.count, 0);
	});
}

// .tool-versions of a project has priority over a chosen extension's server, that
// in the home folder only selects the version of one that has no location.
void test_asdf_version_replaces_an_extension_server ()
{
	WithProject(^(NSString* folder, LSPLanguageRegistry* registry){
		NSString*(^shim)(NSString*, NSString*) = ^(NSString* name, NSString* plugin){
			NSString* path = Write(folder, [@"asdf/shims" stringByAppendingPathComponent:name], [NSString stringWithFormat:@"#!/bin/sh\n# asdf-plugin: %@ 1.0\n# asdf-plugin: %@ 2.0\n", plugin, plugin]);
			[NSFileManager.defaultManager setAttributes:@{ NSFilePosixPermissions: @0755 } ofItemAtPath:path error:nil];
			return path;
		};
		NSString* rust    = shim(@"rust-analyzer", @"rust");
		NSString* node    = shim(@"node", @"nodejs");
		NSString* pyright = shim(@"pyright-langserver", @"nodejs");
		NSString* zls     = shim(@"zls", @"zls");
		AsdfTools* asdf = [[AsdfTools alloc] initWithDataDirectory:[folder stringByAppendingPathComponent:@"asdf"] executable:@"/usr/bin/true" homeDirectory:[folder stringByAppendingPathComponent:@"home"]];
		Write(folder, @"home/.tool-versions", @"rust 2.0\nnodejs 2.0\nzls 2.0\n");
		Write(folder, @"home/project/.tool-versions", @"rust 1.0\nnodejs 1.0\nzls 1.0\n");

		NSString* extensions = [folder stringByAppendingPathComponent:@"extensions"];
		Write(extensions, @"server/rust-analyzer", @"");
		NSString* script = Write(extensions, @"dist/server.js", @"");
		registry.extensionServers = @[
			[VSCodeLanguageServer serverForExtension:@"rust-lang.rust-analyzer" name:@"Rust" folder:extensions],
			[VSCodeLanguageServer serverForExtension:@"ms-pyright.pyright" name:@"Pyright" folder:extensions],
			[VSCodeLanguageServer serverForExtension:@"ziglang.vscode-zig" name:@"Zig" folder:nil],
		];
		for(NSString* identifier in @[ @"rust", @"python", @"zig" ])
		{
			[registry setExtensionServer:[registry languageWithIdentifier:identifier].extensionServers[0] forLanguage:identifier];
			[registry setEnabled:YES forLanguage:identifier];
		}
		LSPServerConfiguration*(^at)(NSString*, NSString*) = ^(NSString* name, NSString* fileType){
			return [LSPServerConfiguration configurationForPath:Write(folder, name, @"") fileType:fileType directory:nil asdf:asdf];
		};

		// A program of the extension.
		OAK_ASSERT([at(@"home/a.rs", @"source.rust").executable isEqualToString:[extensions stringByAppendingPathComponent:@"server/rust-analyzer"]]);
		OAK_ASSERT([at(@"home/project/a.rs", @"source.rust").executable isEqualToString:rust]);
		OAK_ASSERT([at(@"home/project/a.rs", @"source.rust").environment isEqual:@{ @"ASDF_RUST_VERSION": @"1.0" }]);

		// A script of the extension: its node is a bare name, so that one has a version anywhere.
		LSPServerConfiguration* configuration = at(@"home/a.py", @"source.python");
		OAK_ASSERT([configuration.executable isEqualToString:node]);
		OAK_ASSERT([configuration.arguments isEqual:(@[ script, @"--stdio" ])]);
		OAK_ASSERT([configuration.environment isEqual:@{ @"ASDF_NODEJS_VERSION": @"2.0" }]);
		configuration = at(@"home/project/a.py", @"source.python");
		OAK_ASSERT([configuration.executable isEqualToString:pyright]);
		OAK_ASSERT([configuration.arguments isEqual:@[ @"--stdio" ]]);
		OAK_ASSERT([configuration.environment isEqual:@{ @"ASDF_NODEJS_VERSION": @"1.0" }]);

		// The project's node without the server runs the script.
		[NSFileManager.defaultManager removeItemAtPath:pyright error:nil];
		configuration = at(@"home/project/a.py", @"source.python");
		OAK_ASSERT([configuration.executable isEqualToString:node]);
		OAK_ASSERT([configuration.arguments isEqual:(@[ script, @"--stdio" ])]);
		OAK_ASSERT([configuration.environment isEqual:@{ @"ASDF_NODEJS_VERSION": @"1.0" }]);

		// On PATH.
		OAK_ASSERT([at(@"home/a.zig", @"source.zig").executable isEqualToString:zls]);
		OAK_ASSERT([at(@"home/a.zig", @"source.zig").environment isEqual:@{ @"ASDF_ZLS_VERSION": @"2.0" }]);
		OAK_ASSERT([at(@"home/project/a.zig", @"source.zig").environment isEqual:@{ @"ASDF_ZLS_VERSION": @"1.0" }]);

		// .tm_properties still comes first.
		Write(folder, @"home/project/set/.tm_properties", @"lspCommand = \"/opt/rust-analyzer\"\n");
		OAK_ASSERT([at(@"home/project/set/a.rs", @"source.rust").executable isEqualToString:@"/opt/rust-analyzer"]);
	});
}
