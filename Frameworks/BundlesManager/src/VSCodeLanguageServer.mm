#import "VSCodeLanguageServer.h"
#import "InstallVSCodeExtensions.h"
#import <io/path.h>
#import <ns/ns.h>

struct known_server_t
{
	NSString* extension;            // in lowercase
	NSArray<NSString*>* languages;
	NSString* bundledFile;          // relative to the extension’s folder, nil if the server is expected on PATH
	NSString* interpreter;          // which runs the bundled file, nil if it is executable
	NSString* command;              // the arguments for a bundled file, otherwise the whole command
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
		{ @"charliermarsh.ruff",             @[ @"python" ],      @"bundled/libs/bin/ruff",                                   nil,     @"server"  },
		{ @"detachhead.basedpyright",        @[ @"python" ],      @"dist/server.js",                                          @"node", @"--stdio" },
		{ @"elixir-lsp.elixir-ls",           @[ @"elixir" ],      @"elixir-ls-release/language_server.sh",                    nil,     @""        }, // at Open VSX
		{ @"jakebecker.elixir-ls",           @[ @"elixir" ],      @"elixir-ls-release/language_server.sh",                    nil,     @""        },
		{ @"hashicorp.terraform",            @[ @"terraform" ],   @"bin/terraform-ls",                                        nil,     @"serve"   },
		{ @"mads-hartmann.bash-ide-vscode",  @[ @"shellscript" ], @"out/server.js",                                           @"node", @"--stdio" },
		{ @"ms-azuretools.vscode-containers", @[ @"dockerfile" ], @"dist/dockerfile-language-server-nodejs/lib/server.js",    @"node", @"--stdio" },
		{ @"ms-pyright.pyright",             @[ @"python" ],      @"dist/server.js",                                          @"node", @"--stdio" },
		{ @"myriad-dreamin.tinymist",        @[ @"typst" ],       @"out/tinymist",                                            nil,     @"lsp"     },
		{ @"redhat.vscode-yaml",             @[ @"yaml" ],        @"dist/languageserver.js",                                  @"node", @"--stdio" },
		{ @"rust-lang.rust-analyzer",        @[ @"rust" ],        @"server/rust-analyzer",                                    nil,     @""        },
		{ @"sumneko.lua",                    @[ @"lua" ],         @"server/bin/lua-language-server",                          nil,     @""        },
		{ @"svelte.svelte-vscode",           @[ @"svelte" ],      @"node_modules/svelte-language-server/bin/server.js",       @"node", @"--stdio" },

		{ @"denoland.vscode-deno",           @[ @"javascript", @"javascriptreact", @"typescript", @"typescriptreact" ],  nil, nil, @"deno lsp"      },
		{ @"jnoortheen.nix-ide",             @[ @"nix" ],                                                                nil, nil, @"nixd"          },
		{ @"ms-python.vscode-pylance",       @[ @"python" ],                                                             nil, nil, @"basedpyright-langserver --stdio" },
		{ @"ocamllabs.ocaml-platform",       @[ @"ocaml" ],                                                              nil, nil, @"ocamllsp"      },
		{ @"swiftlang.swift-vscode",         @[ @"swift", @"c", @"cpp", @"objective-c", @"objective-cpp" ],              nil, nil, @"sourcekit-lsp" },
		{ @"ziglang.vscode-zig",             @[ @"zig" ],                                                                nil, nil, @"zls"           },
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
	if(known->bundledFile)
	{
		res.bundledFile = [folder stringByAppendingPathComponent:known->bundledFile];
		NSMutableArray* words = [NSMutableArray array];
		if(known->interpreter)
			[words addObject:known->interpreter];
		[words addObject:to_ns(path::escape(to_s(res.bundledFile)))];
		if(known->command.length)
			[words addObject:known->command];
		res.command = [words componentsJoinedByString:@" "];
	}
	return res;
}

+ (BOOL)isServerBundledWithExtension:(NSString*)identifier
{
	known_server_t const* known = KnownServer(identifier);
	return known && known->bundledFile;
}

+ (NSArray<VSCodeLanguageServer*>*)serversOfBundlesInDirectory:(NSString*)directory
{
	NSMutableArray* res = [NSMutableArray array];
	NSArray<NSString*>* names = [NSFileManager.defaultManager contentsOfDirectoryAtPath:directory error:nil];
	for(NSString* name in [names sortedArrayUsingSelector:@selector(compare:)])
	{
		if(![name.pathExtension.lowercaseString isEqualToString:@"tmbundle"])
			continue;

		NSDictionary* info      = [NSDictionary dictionaryWithContentsOfFile:[NSString pathWithComponents:@[ directory, name, @"info.plist" ]]];
		NSDictionary* extension = info[kBundleInfoVSCodeExtensionKey];
		if(![extension isKindOfClass:NSDictionary.class])
			continue;

		NSString* identifier = AsString(extension[kVSCodeExtensionIdentifierKey]);
		if(VSCodeLanguageServer* server = identifier ? [self serverForExtension:identifier name:AsString(info[@"name"]) ?: identifier folder:AsString(extension[kVSCodeExtensionFolderKey])] : nil)
			[res addObject:server];
	}
	return res;
}

- (BOOL)isEqual:(id)object
{
	if(![object isKindOfClass:VSCodeLanguageServer.class])
		return NO;
	VSCodeLanguageServer* other = object;
	return [_extensionIdentifier isEqualToString:other.extensionIdentifier] && [_command isEqualToString:other.command] && [_extensionName isEqualToString:other.extensionName];
}

- (NSUInteger)hash
{
	return _extensionIdentifier.hash ^ _command.hash;
}
@end
