#import "VSCodeLanguageServer.h"
#import "InstallVSCodeExtensions.h"
#import "VSCodeDebugAdapter.h"
#import "VSCodeExtensionFolder.h"
#import <io/path.h>
#import <ns/ns.h>

struct known_server_t
{
	NSString* extension;            // in lowercase
	NSArray<NSString*>* languages;
	NSString* bundledFile;          // relative to the extension’s folder, nil if the server is expected on PATH
	NSString* interpreter;          // which runs the bundled file, nil if it is executable
	NSString* arguments;            // for the bundled file
	NSString* command;              // the server when it is not a part of the extension
};

// Checked against the extensions’ packages or source. Not included are
// extensions whose server
//  - is the language’s default already, such as golang.go and vscode-clangd,
//  - may only be used with Microsoft’s products: Pylance has a free alternative
//    here, and for cpptools that is clangd, the default,
//  - needs more than a command, such as redhat.java, vue.volar and vscode-eslint.
static std::vector<known_server_t> const& KnownServers ()
{
	static std::vector<known_server_t> const servers = {
		{ @"charliermarsh.ruff",             @[ @"python" ],      @"bundled/libs/bin/ruff",                                   nil,     @"server",   @"ruff server" },
		{ @"detachhead.basedpyright",        @[ @"python" ],      @"dist/server.js",                                          @"node", @"--stdio",  @"basedpyright-langserver --stdio" },
		{ @"elixir-lsp.elixir-ls",           @[ @"elixir" ],      @"elixir-ls-release/language_server.sh",                    nil,     @"",         @"elixir-ls" }, // at Open VSX
		{ @"jakebecker.elixir-ls",           @[ @"elixir" ],      @"elixir-ls-release/language_server.sh",                    nil,     @"",         @"elixir-ls" },
		{ @"hashicorp.terraform",            @[ @"terraform" ],   @"bin/terraform-ls",                                        nil,     @"serve",    @"terraform-ls serve" },
		{ @"mads-hartmann.bash-ide-vscode",  @[ @"shellscript" ], @"out/server.js",                                           @"node", @"--stdio",  @"bash-language-server start" },
		{ @"ms-azuretools.vscode-containers", @[ @"dockerfile" ], @"dist/dockerfile-language-server-nodejs/lib/server.js",    @"node", @"--stdio",  @"docker-langserver --stdio" },
		{ @"ms-pyright.pyright",             @[ @"python" ],      @"dist/server.js",                                          @"node", @"--stdio",  @"pyright-langserver --stdio" },
		{ @"myriad-dreamin.tinymist",        @[ @"typst" ],       @"out/tinymist",                                            nil,     @"lsp",      @"tinymist lsp" },
		{ @"redhat.vscode-yaml",             @[ @"yaml" ],        @"dist/languageserver.js",                                  @"node", @"--stdio",  @"yaml-language-server --stdio" },
		{ @"rust-lang.rust-analyzer",        @[ @"rust" ],        @"server/rust-analyzer",                                    nil,     @"",         @"rust-analyzer" },
		{ @"sumneko.lua",                    @[ @"lua" ],         @"server/bin/lua-language-server",                          nil,     @"",         @"lua-language-server" },
		{ @"svelte.svelte-vscode",           @[ @"svelte" ],      @"node_modules/svelte-language-server/bin/server.js",       @"node", @"--stdio",  @"svelteserver --stdio" },

		{ @"denoland.vscode-deno",           @[ @"javascript", @"javascriptreact", @"typescript", @"typescriptreact" ],  nil, nil, nil, @"deno lsp" },
		{ @"jnoortheen.nix-ide",             @[ @"nix" ],                                                                nil, nil, nil, @"nixd" },
		{ @"ms-python.vscode-pylance",       @[ @"python" ],                                                             nil, nil, nil, @"basedpyright-langserver --stdio" },
		{ @"ocamllabs.ocaml-platform",       @[ @"ocaml" ],                                                              nil, nil, nil, @"ocamllsp" },
		{ @"swiftlang.swift-vscode",         @[ @"swift", @"c", @"cpp", @"objective-c", @"objective-cpp" ],              nil, nil, nil, @"sourcekit-lsp" },
		{ @"ziglang.vscode-zig",             @[ @"zig" ],                                                                nil, nil, nil, @"zls" },
	};
	return servers;
}

static known_server_t const* KnownServer (NSString* identifier)
{
	for(auto const& server : KnownServers())
	{
		if([server.extension isEqualToString:identifier.lowercaseString])
			return &server;
	}
	return nullptr;
}

static NSString* AsString (id obj)
{
	return [obj isKindOfClass:NSString.class] ? obj : nil;
}

@interface VSCodeLanguageServer ()
@property (nonatomic, readwrite) NSString* extensionIdentifier;
@property (nonatomic, readwrite) NSString* extensionName;
@property (nonatomic, readwrite) NSArray<NSString*>* languageIds;
@property (nonatomic, readwrite) NSString* command;
@property (nonatomic, readwrite, nullable) NSString* bundledFile;
@property (nonatomic, readwrite, nullable) NSString* extensionFolder;
@property (nonatomic, readwrite) NSString* standaloneCommand;
@end

@implementation VSCodeLanguageServer
+ (instancetype)serverForExtension:(NSString*)identifier name:(NSString*)name folder:(NSString*)folder
{
	known_server_t const* known = KnownServer(identifier);
	if(!known || (known->bundledFile && !folder.isAbsolutePath))
		return nil;

	VSCodeLanguageServer* res = [[self alloc] init];
	res.extensionIdentifier = known->extension;
	res.extensionName       = name;
	res.languageIds         = known->languages;
	res.command             = known->command;
	res.standaloneCommand   = known->command;
	if(known->bundledFile)
	{
		res.extensionFolder = folder;
		res.bundledFile = [folder stringByAppendingPathComponent:known->bundledFile];
		NSMutableArray* words = [NSMutableArray array];
		if(known->interpreter)
			[words addObject:known->interpreter];
		[words addObject:to_ns(path::escape(to_s(res.bundledFile)))];
		if(known->arguments.length)
			[words addObject:known->arguments];
		res.command = [words componentsJoinedByString:@" "];
	}
	return res;
}

+ (BOOL)isServerBundledWithExtension:(NSString*)identifier
{
	known_server_t const* known = KnownServer(identifier);
	return known && known->bundledFile;
}

+ (BOOL)hasServerInFolder:(NSString*)folder ofExtension:(NSString*)identifier
{
	known_server_t const* known = KnownServer(identifier);
	NSString* file = known && known->bundledFile ? [folder stringByAppendingPathComponent:known->bundledFile] : nil;
	if(!file || ![NSFileManager.defaultManager fileExistsAtPath:file] || VSCodeFileLinksOutsideFolder(file, folder))
		return NO;
	return known->interpreter || (VSCodeCanRunFile(file) && [NSFileManager.defaultManager isExecutableFileAtPath:file]);
}

- (BOOL)linksOutsideExtension
{
	return _bundledFile && VSCodeFileLinksOutsideFolder(_bundledFile, _extensionFolder);
}

- (BOOL)isVersionOfServerInFolder:(NSString*)folder
{
	return _extensionFolder && folder
		&& VSCodeIsVersionFolderName(_extensionFolder.lastPathComponent, _extensionIdentifier) && VSCodeIsVersionFolderName(folder.lastPathComponent, _extensionIdentifier)
		&& [_extensionFolder.stringByDeletingLastPathComponent isEqualToString:folder.stringByDeletingLastPathComponent];
}

- (VSCodeLanguageServer*)serverInNewestVersion
{
	if(!_extensionFolder)
		return self;

	NSString* folder = VSCodeNewestVersionFolder(_extensionFolder, _extensionIdentifier, KnownServer(_extensionIdentifier)->bundledFile);
	if([folder isEqualToString:_extensionFolder])
		return self;
	VSCodeLanguageServer* server = [VSCodeLanguageServer serverForExtension:_extensionIdentifier name:_extensionName folder:folder];
	server.installationIdentifier = _installationIdentifier;
	return server;
}

- (BOOL)isEqual:(id)object
{
	if(![object isKindOfClass:VSCodeLanguageServer.class])
		return NO;
	VSCodeLanguageServer* other = object;
	return [_extensionIdentifier isEqualToString:other.extensionIdentifier] && [_command isEqualToString:other.command] && [_extensionName isEqualToString:other.extensionName]
		&& (_installationIdentifier == other.installationIdentifier || [_installationIdentifier isEqualToString:other.installationIdentifier]);
}

- (NSUInteger)hash
{
	return _extensionIdentifier.hash ^ _command.hash;
}
@end

@implementation VSCodeInstalledExtensions
{
	NSDictionary<NSString*, NSString*>* _installations; // by extension, an empty string if it has no identifier
	NSArray<VSCodeDebugAdapter*>* _debugAdapters;
}

+ (instancetype)extensionsInDirectory:(NSString*)directory
{
	NSMutableArray<VSCodeLanguageServer*>* servers = [NSMutableArray array];
	NSMutableArray<VSCodeDebugAdapter*>* debugAdapters = [NSMutableArray array];
	NSMutableDictionary* installations = [NSMutableDictionary dictionary];

	NSArray<NSString*>* names = [NSFileManager.defaultManager contentsOfDirectoryAtPath:directory error:nil];
	BOOL complete = names != nil;
	for(NSString* name in [names sortedArrayUsingSelector:@selector(compare:)])
	{
		if(![name.pathExtension.lowercaseString isEqualToString:@"tmbundle"])
			continue;

		NSDictionary* info = [NSDictionary dictionaryWithContentsOfFile:[NSString pathWithComponents:@[ directory, name, @"info.plist" ]]];
		if(!info) // may be being copied
			complete = NO;

		NSDictionary* extension = info[kBundleInfoVSCodeExtensionKey];
		NSString* identifier    = [extension isKindOfClass:NSDictionary.class] ? AsString(extension[kVSCodeExtensionIdentifierKey]).lowercaseString : nil;
		if(!identifier)
			continue;

		NSString* installation = AsString(extension[kVSCodeExtensionInstallationKey]);
		installations[identifier] = installation ?: @"";
		if(VSCodeLanguageServer* server = [VSCodeLanguageServer serverForExtension:identifier name:AsString(info[@"name"]) ?: identifier folder:AsString(extension[kVSCodeExtensionFolderKey])])
		{
			server.installationIdentifier = installation;
			[servers addObject:server];
		}
		if(VSCodeDebugAdapter* adapter = [VSCodeDebugAdapter adapterForExtension:identifier folder:AsString(extension[kVSCodeExtensionFolderKey])])
			[debugAdapters addObject:adapter];
	}

	VSCodeInstalledExtensions* res = [[self alloc] init];
	res->_servers       = servers;
	res->_installations = installations;
	res->_debugAdapters = debugAdapters;
	res->_complete      = complete;
	return res;
}

- (NSDictionary<NSString*, NSArray<NSString*>*>*)debugAdapterCommands
{
	NSMutableDictionary* res = [NSMutableDictionary dictionary];
	for(VSCodeDebugAdapter* adapter in _debugAdapters)
	{
		NSArray<NSString*>* command = adapter.command;
		for(NSString* type in command ? adapter.types : @[ ])
			res[type] = res[type] ?: command;
	}
	return res;
}

- (BOOL)hasExtension:(NSString*)identifier installation:(NSString*)installationIdentifier
{
	return [_installations[identifier] isEqualToString:installationIdentifier ?: @""];
}
@end
