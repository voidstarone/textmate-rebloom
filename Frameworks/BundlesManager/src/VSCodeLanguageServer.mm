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

// ============
// = Versions =
// ============

// The numbers of ‘1.2.3’ without leading zeros. Empty if it is something else.
static std::vector<std::string> ParseVersion (NSString* version, bool* isPreRelease)
{
	std::string str = to_s(version ?: @"");
	str = str.substr(0, str.find('+')); // build metadata
	size_t const dash = str.find('-');
	*isPreRelease = dash != std::string::npos;
	str = str.substr(0, dash);

	std::vector<std::string> res(1);
	for(char ch : str)
	{
		if(ch == '.' && !res.back().empty())
			res.emplace_back();
		else if('0' <= ch && ch <= '9')
			res.back() = res.back() == "0" ? std::string(1, ch) : res.back() + ch;
		else
			return { };
	}
	return res.back().empty() ? std::vector<std::string>() : res;
}

static bool IsOlderVersion (NSString* lhs, NSString* rhs)
{
	bool lhsPreRelease, rhsPreRelease;
	std::vector<std::string> lhsParts = ParseVersion(lhs, &lhsPreRelease), rhsParts = ParseVersion(rhs, &rhsPreRelease);
	size_t const size = std::max(lhsParts.size(), rhsParts.size());
	lhsParts.resize(size, "0");
	rhsParts.resize(size, "0");
	for(size_t i = 0; i < size; ++i)
	{
		// Compared as text: some have a date and time as a part, which can be any size
		if(lhsParts[i].size() != rhsParts[i].size())
			return lhsParts[i].size() < rhsParts[i].size();
		if(lhsParts[i] != rhsParts[i])
			return lhsParts[i] < rhsParts[i];
	}
	return lhsPreRelease && !rhsPreRelease;
}

// VS Code’s name for the folder of a version, for some with the platform: ‘publisher.name-1.2.3-darwin-arm64’.
static BOOL IsVersionFolderName (NSString* name, NSString* identifier)
{
	NSString* prefix = [identifier stringByAppendingString:@"-"];
	if(name.length <= prefix.length || ![name.lowercaseString hasPrefix:prefix])
		return NO;
	unichar const ch = [name characterAtIndex:prefix.length];
	return '0' <= ch && ch <= '9';
}

static NSDictionary* DictionaryFromJSON (NSString* path)
{
	NSData* data = [NSData dataWithContentsOfFile:path];
	id res = data ? [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingJSON5Allowed error:nil] : nil;
	return [res isKindOfClass:NSDictionary.class] ? res : nil;
}

// Nil if the folder is not of the extension.
static NSString* VersionOfExtensionInFolder (NSString* folder, NSString* identifier)
{
	NSDictionary* manifest = DictionaryFromJSON([folder stringByAppendingPathComponent:@"package.json"]);
	NSString* publisher = AsString(manifest[@"publisher"]);
	NSString* name      = AsString(manifest[@"name"]);
	NSString* version   = AsString(manifest[@"version"]);
	bool isPreRelease;
	if(!publisher || !name || ParseVersion(version, &isPreRelease).empty())
		return nil;
	return [[NSString stringWithFormat:@"%@.%@", publisher, name].lowercaseString isEqualToString:identifier] ? version : nil;
}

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

- (BOOL)linksOutsideExtension
{
	char folder[PATH_MAX], file[PATH_MAX];
	if(!_bundledFile || !realpath(_bundledFile.fileSystemRepresentation, file))
		return NO; // missing
	return !realpath(_extensionFolder.fileSystemRepresentation, folder) || !path::is_child(file, folder);
}

- (BOOL)isVersionOfServerInFolder:(NSString*)folder
{
	return _extensionFolder && folder
		&& IsVersionFolderName(_extensionFolder.lastPathComponent, _extensionIdentifier) && IsVersionFolderName(folder.lastPathComponent, _extensionIdentifier)
		&& [_extensionFolder.stringByDeletingLastPathComponent isEqualToString:folder.stringByDeletingLastPathComponent];
}

- (VSCodeLanguageServer*)serverInNewestVersion
{
	if(!_extensionFolder || !IsVersionFolderName(_extensionFolder.lastPathComponent, _extensionIdentifier))
		return self;

	NSFileManager* fileManager = NSFileManager.defaultManager;
	NSString* parent       = _extensionFolder.stringByDeletingLastPathComponent;
	NSDictionary* obsolete = DictionaryFromJSON([parent stringByAppendingPathComponent:@".obsolete"]); // not in use, but not removed yet

	VSCodeLanguageServer* res;
	NSString* newestVersion;
	for(NSString* name in [[fileManager contentsOfDirectoryAtPath:parent error:nil] sortedArrayUsingSelector:@selector(compare:)])
	{
		NSString* folder = [parent stringByAppendingPathComponent:name];
		if(!IsVersionFolderName(name, _extensionIdentifier) || [obsolete[name] isEqual:@YES])
			continue;
		if(![[fileManager attributesOfItemAtPath:folder error:nil].fileType isEqualToString:NSFileTypeDirectory]) // a link leads elsewhere
			continue;

		NSString* version = VersionOfExtensionInFolder(folder, _extensionIdentifier);
		if(!version || (newestVersion && !IsOlderVersion(newestVersion, version)))
			continue;

		VSCodeLanguageServer* server = [VSCodeLanguageServer serverForExtension:_extensionIdentifier name:_extensionName folder:folder];
		if(![fileManager fileExistsAtPath:server.bundledFile] || server.linksOutsideExtension)
			continue;
		server.installationIdentifier = _installationIdentifier;
		res           = server;
		newestVersion = version;
	}
	return res ?: self;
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
}

+ (instancetype)extensionsInDirectory:(NSString*)directory
{
	NSMutableArray<VSCodeLanguageServer*>* servers = [NSMutableArray array];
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
	}

	VSCodeInstalledExtensions* res = [[self alloc] init];
	res->_servers       = servers;
	res->_installations = installations;
	res->_complete      = complete;
	return res;
}

- (BOOL)hasExtension:(NSString*)identifier installation:(NSString*)installationIdentifier
{
	return [_installations[identifier] isEqualToString:installationIdentifier ?: @""];
}
@end
