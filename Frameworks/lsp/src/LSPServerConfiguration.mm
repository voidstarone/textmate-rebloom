#import "LSPServerConfiguration.h"
#import "LSPClient.h"
#import <Preferences/AsdfTools.h>
#import <Preferences/LSPLanguageRegistry.h>
#import <BundlesManager/VSCodeLanguageServer.h>
#import <settings/settings.h>
#import <io/path.h>
#import <ns/ns.h>

static NSDictionary<NSString*, NSString*>* scopeToLanguageId ()
{
	static NSDictionary* map = @{
		@"source.php"           : @"php",
		@"source.c"             : @"c",
		@"source.c++"          : @"cpp",
		@"source.objc"          : @"objective-c",
		@"source.objc++"       : @"objective-cpp",
		@"source.js"            : @"javascript",
		@"source.ts"            : @"typescript",
		@"source.python"        : @"python",
		@"source.go"            : @"go",
		@"source.rust"          : @"rust",
		@"source.ruby"          : @"ruby",
		@"source.java"          : @"java",
		@"source.json"          : @"json",
		@"source.css"           : @"css",
		@"source.html"          : @"html",
		@"source.shell"         : @"shellscript",
		@"source.yaml"          : @"yaml",
		@"source.swift"         : @"swift",
		@"text.html.markdown"   : @"markdown",
	};
	return map;
}

static NSString* languageIdForScope (NSString* fileType)
{
	if(!fileType)
		return @"plaintext";

	NSDictionary* map = scopeToLanguageId();

	// Try progressively shorter scope prefixes for best match
	NSString* scope = fileType;
	while(scope.length > 0)
	{
		NSString* langId = map[scope];
		if(langId)
			return langId;

		NSRange lastDot = [scope rangeOfString:@"." options:NSBackwardsSearch];
		if(lastDot.location == NSNotFound)
			break;
		scope = [scope substringToIndex:lastDot.location];
	}

	// Fallback: strip "source." prefix and use remainder
	if([fileType hasPrefix:@"source."])
		return [fileType substringFromIndex:7];

	return @"plaintext";
}

static std::vector<std::string> const& workspaceMarkers ()
{
	static std::vector<std::string> const markers = {
		".git", "composer.json", "package.json", "tsconfig.json",
		"CMakeLists.txt", "compile_commands.json", "go.mod",
		"Cargo.toml", "pyproject.toml", "setup.py", ".clangd"
	};
	return markers;
}

static std::string detectWorkspaceRoot (std::string const& filePath)
{
	std::string dir = path::parent(filePath);
	std::string previousDir;

	while(dir != previousDir && dir != "/")
	{
		for(auto const& marker : workspaceMarkers())
		{
			if(path::exists(path::join(dir, marker)))
				return dir;
		}
		previousDir = dir;
		dir = path::parent(dir);
	}

	// No marker found — use file's directory
	return path::parent(filePath);
}

NSString* LSPLanguageIdForFile (NSString* path, NSString* fileType)
{
	NSString* languageId = languageIdForScope(fileType);
	if([languageId isEqualToString:@"plaintext"] && path)
		languageId = LSPLanguageIdForExtension(path.pathExtension);
	return languageId;
}

@interface LSPServerConfiguration ()
@property (nonatomic, readwrite) NSString* executable;
@property (nonatomic, readwrite) NSArray<NSString*>* arguments;
@property (nonatomic, readwrite) NSString* rootPath;
@property (nonatomic, readwrite) NSString* initializationOptions;
@property (nonatomic, readwrite) NSString* key;
@property (nonatomic, readwrite) NSDictionary<NSString*, NSString*>* environment;
@end

@implementation LSPServerConfiguration
+ (instancetype)configurationForPath:(NSString*)path fileType:(NSString*)fileType directory:(NSString*)directory
{
	return [self configurationForPath:path fileType:fileType directory:directory asdf:[AsdfTools installed]];
}

+ (instancetype)configurationForPath:(NSString*)path fileType:(NSString*)fileType directory:(NSString*)directory asdf:(AsdfTools*)asdf
{
	if(!path)
		return nil;

	// Never a server for plain text: an unscoped lspCommand would otherwise
	// launch one for every file type.
	NSString* languageId = LSPLanguageIdForFile(path, fileType);
	if([languageId isEqualToString:@"plaintext"])
		return nil;

	// The extension decides for scopes no language is listed under, e.g. source.tsx.
	LSPLanguage* language = [LSPLanguageRegistry.sharedInstance languageForLanguageIds:@[ languageId, LSPLanguageIdForExtension(path.pathExtension) ]];

	std::string const filePath = to_s(path);
	settings_t const settings = settings_for_path(filePath, to_s(fileType), to_s(directory ?: path.stringByDeletingLastPathComponent));
	std::string command     = settings.get("lspCommand", "");
	std::string initOptions = settings.get("lspInitOptions", "");
	bool const isDefault    = command.empty();

	// The language's setting is the default: .tm_properties can turn the server on
	// or off with lspEnabled, and turns it on by setting lspCommand.
	if(!settings.get("lspEnabled", !isDefault || language.enabled))
		return nil;

	if(isDefault && language)
	{
		command = to_s(language.command);
		if(initOptions.empty()) // the language's are for its own command only
			initOptions = to_s(language.initializationOptions);
	}
	if(command.empty())
		return nil;

	std::vector<std::string> const parts = path::unescape(command);
	if(parts.empty() || parts[0].empty())
		return nil;

	std::string rootPath = settings.get("lspRootPath", "");
	if(rootPath.empty())
		rootPath = detectWorkspaceRoot(filePath);

	NSMutableArray<NSString*>* arguments = [NSMutableArray array];
	for(size_t i = 1; i < parts.size(); ++i)
		[arguments addObject:to_ns(parts[i])];

	NSString* executable = to_ns(parts[0]).stringByExpandingTildeInPath;

	// Run the missing file itself: launching fails naming it, while node would
	// start and then look like a server that crashed.
	if(NSString* missingFile = isDefault ? language.missingFile : nil)
	{
		executable = missingFile;
		arguments  = [NSMutableArray array];
	}

	// A bare name or a shim runs the asdf version selected for the file. A location
	// chosen in Settings is the default only: a project's own version replaces it.
	// One in .tm_properties was set for the project, so it stays.
	NSString* name         = executable.lastPathComponent;
	BOOL const isShim      = [executable.stringByDeletingLastPathComponent isEqualToString:asdf.shimsDirectory];
	BOOL const anyVersion  = isShim || ![executable containsString:@"/"];
	AsdfVersion* version   = anyVersion || isDefault ? [asdf versionOfCommand:name inDirectory:path.stringByDeletingLastPathComponent projectOnly:!anyVersion] : nil;
	if(version)
		executable = [asdf shimForCommand:name];

	// The same goes for a server that is part of an extension. Its file can have
	// another name, e.g. server.js run by node, so look for the server proper.
	VSCodeLanguageServer* server = isDefault && language.usesExtensionServer ? language.chosenExtensionServer : nil;
	if(server.bundledFile)
	{
		std::vector<std::string> const words = path::unescape(to_s(server.standaloneCommand));
		NSString* standalone = to_ns(words.front());
		if(AsdfVersion* projectVersion = [asdf versionOfCommand:standalone inDirectory:path.stringByDeletingLastPathComponent projectOnly:YES])
		{
			version    = projectVersion;
			executable = [asdf shimForCommand:standalone];
			arguments  = [NSMutableArray array];
			for(size_t i = 1; i < words.size(); ++i)
				[arguments addObject:to_ns(words[i])];
		}
	}

	LSPServerConfiguration* res = [[self alloc] init];
	res.executable  = executable;
	res.environment = version.environment ?: @{ };
	res.arguments   = arguments;
	res.rootPath    = to_ns(rootPath);
	res.initializationOptions = initOptions.empty() ? nil : to_ns(initOptions);
	res.key         = [@[ res.rootPath, to_ns(command), res.executable, version.version ?: @"", res.initializationOptions ?: @"" ] componentsJoinedByString:@"\n"];
	return res;
}
@end
