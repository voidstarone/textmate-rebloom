#import "LSPLanguageRegistry.h"
#import "Keys.h"
#import "AsdfTools.h"
#import <BundlesManager/VSCodeLanguageServer.h>
#import <io/environment.h>
#import <io/path.h>
#import <ns/ns.h>

NSString* const LSPLanguageSettingsDidChangeNotification = @"LSPLanguageSettingsDidChange";

static NSString* const kEnabledKey     = @"enabled";
static NSString* const kCommandKey     = @"command";
static NSString* const kInitOptionsKey = @"initOptions";
static NSString* const kCustomKey      = @"custom";
static NSString* const kExtensionKey   = @"extension"; // { identifier, installation, command, folder } of the server as it was chosen
static NSString* const kExtensionIdentifierKey = @"identifier";
static NSString* const kExtensionInstallationKey = @"installation";
static NSString* const kExtensionCommandKey    = @"command";
static NSString* const kExtensionFolderKey     = @"folder"; // only if the server is part of the extension

@interface LSPLanguage ()
@property (nonatomic, readwrite) NSString* identifier;
@property (nonatomic, readwrite) NSString* name;
@property (nonatomic, readwrite) NSArray<NSString*>* languageIds;
@property (nonatomic, readwrite) NSString* defaultCommand;
@property (nonatomic, readwrite) BOOL custom;
@property (nonatomic, readwrite) BOOL enabled;
@property (nonatomic, readwrite) NSString* command;
@property (nonatomic, readwrite) BOOL hasOwnCommand;
@property (nonatomic, readwrite) NSArray<VSCodeLanguageServer*>* extensionServers;
@property (nonatomic, readwrite) VSCodeLanguageServer* chosenExtensionServer;
@property (nonatomic, readwrite) VSCodeLanguageServer* changedExtensionServer;
@property (nonatomic, readwrite) NSString* initializationOptions;
@end

@implementation LSPLanguage
- (BOOL)usesExtensionServer
{
	return _chosenExtensionServer && !_hasOwnCommand;
}

- (NSString*)missingFile
{
	NSString* file = self.usesExtensionServer ? _chosenExtensionServer.bundledFile : nil;
	return file && ![NSFileManager.defaultManager fileExistsAtPath:file] ? file : nil;
}

- (NSString*)executablePath
{
	return self.missingFile ? nil : LSPPathForCommand(_command);
}
@end

static NSArray<LSPLanguage*>* BuiltInLanguages ()
{
	struct { NSString* name; NSString* command; NSArray<NSString*>* ids; } const table[] = {
		{ @"C",             @"clangd",                                    @[ @"c" ]                                   },
		{ @"C++",           @"clangd",                                    @[ @"cpp" ]                                 },
		{ @"CSS",           @"vscode-css-language-server --stdio",        @[ @"css", @"scss", @"less" ]               },
		{ @"Dart",          @"dart language-server",                      @[ @"dart" ]                                },
		{ @"Elixir",        @"elixir-ls",                                 @[ @"elixir" ]                              },
		{ @"Go",            @"gopls",                                     @[ @"go" ]                                  },
		{ @"Haskell",       @"haskell-language-server-wrapper --lsp",     @[ @"haskell" ]                             },
		{ @"HTML",          @"vscode-html-language-server --stdio",       @[ @"html" ]                                },
		{ @"Java",          @"jdtls",                                     @[ @"java" ]                                },
		{ @"JavaScript",    @"typescript-language-server --stdio",        @[ @"javascript", @"javascriptreact" ]      },
		{ @"JSON",          @"vscode-json-language-server --stdio",       @[ @"json" ]                                },
		{ @"Kotlin",        @"kotlin-language-server",                    @[ @"kotlin" ]                              },
		{ @"Lua",           @"lua-language-server",                       @[ @"lua" ]                                 },
		{ @"Markdown",      @"marksman server",                           @[ @"markdown" ]                            },
		{ @"Objective-C",   @"clangd",                                    @[ @"objective-c" ]                         },
		{ @"Objective-C++", @"clangd",                                    @[ @"objective-cpp" ]                       },
		{ @"PHP",           @"intelephense --stdio",                      @[ @"php" ]                                 },
		{ @"Python",        @"pyright-langserver --stdio",                @[ @"python" ]                              },
		{ @"Ruby",          @"ruby-lsp",                                  @[ @"ruby" ]                                },
		{ @"Rust",          @"rust-analyzer",                             @[ @"rust" ]                                },
		{ @"Shell Script",  @"bash-language-server start",                @[ @"shellscript" ]                         },
		{ @"Svelte",        @"svelteserver --stdio",                      @[ @"svelte" ]                              },
		{ @"Swift",         @"sourcekit-lsp",                             @[ @"swift" ]                               },
		{ @"Terraform",     @"terraform-ls serve",                        @[ @"terraform" ]                           },
		{ @"TOML",          @"taplo lsp stdio",                           @[ @"toml" ]                                },
		{ @"TypeScript",    @"typescript-language-server --stdio",        @[ @"typescript", @"typescriptreact" ]      },
		{ @"Vue",           @"vue-language-server --stdio",               @[ @"vue" ]                                 },
		{ @"YAML",          @"yaml-language-server --stdio",              @[ @"yaml" ]                                },
	};

	NSMutableArray* res = [NSMutableArray array];
	for(auto const& row : table)
	{
		LSPLanguage* language = [[LSPLanguage alloc] init];
		language.identifier     = row.ids.firstObject;
		language.name           = row.name;
		language.languageIds    = row.ids;
		language.defaultCommand = row.command;
		[res addObject:language];
	}
	return res;
}

static NSString* StringValue (id value)
{
	return [value isKindOfClass:NSString.class] ? value : @"";
}

static NSString* AsString (id value)
{
	return [value isKindOfClass:NSString.class] ? value : nil;
}

static BOOL IsChoiceOfInstallation (NSDictionary* chosen, VSCodeLanguageServer* server)
{
	return [server.extensionIdentifier isEqual:chosen[kExtensionIdentifierKey]]
		&& [server.installationIdentifier ?: @"" isEqual:chosen[kExtensionInstallationKey] ?: @""];
}

static NSString* Trim (NSString* string)
{
	return [string stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
}

@implementation LSPLanguageRegistry
+ (instancetype)sharedInstance
{
	static LSPLanguageRegistry* instance = [self new];
	return instance;
}

// Only what differs from the defaults is stored, so that a later version can
// improve a default command: { language: { enabled, command, initOptions, custom, extension } }.
- (NSDictionary<NSString*, NSDictionary*>*)storedSettings
{
	NSMutableDictionary* res = [NSMutableDictionary dictionary];
	[[NSUserDefaults.standardUserDefaults dictionaryForKey:kUserDefaultsLSPLanguagesKey] enumerateKeysAndObjectsUsingBlock:^(NSString* key, id value, BOOL* stop){
		if([value isKindOfClass:NSDictionary.class])
			res[key] = value;
	}];
	return res;
}

- (NSArray<LSPLanguage*>*)languages
{
	NSDictionary<NSString*, NSDictionary*>* stored = self.storedSettings;
	NSMutableArray<LSPLanguage*>* res = [BuiltInLanguages() mutableCopy];
	NSMutableSet<NSString*>* covered = [NSMutableSet set];
	for(LSPLanguage* language in res)
		[covered addObjectsFromArray:language.languageIds];

	LSPLanguage*(^unlisted)(NSString*, BOOL) = ^(NSString* identifier, BOOL custom){
		LSPLanguage* language = [[LSPLanguage alloc] init];
		language.identifier     = identifier;
		language.name           = identifier;
		language.languageIds    = @[ identifier ];
		language.defaultCommand = @"";
		language.custom         = custom;
		return language;
	};

	for(NSString* identifier in stored)
	{
		// One added by the user may have become built-in since: its settings carry over.
		if(![stored[identifier][kCustomKey] isEqual:@YES] || [covered containsObject:identifier])
			continue;
		[res addObject:unlisted(identifier, YES)];
		[covered addObject:identifier];
	}

	for(VSCodeLanguageServer* server in _extensionServers)
	{
		for(NSString* identifier in server.languageIds)
		{
			if([covered containsObject:identifier])
				continue;
			[res addObject:unlisted(identifier, NO)];
			[covered addObject:identifier];
		}
	}

	for(LSPLanguage* language in res)
	{
		NSDictionary* settings = stored[language.identifier];
		language.enabled     = [settings[kEnabledKey] isEqual:@YES];

		NSDictionary* chosen = [settings[kExtensionKey] isKindOfClass:NSDictionary.class] ? settings[kExtensionKey] : nil;
		NSMutableArray<VSCodeLanguageServer*>* servers = [NSMutableArray array];
		for(VSCodeLanguageServer* installed in _extensionServers)
		{
			if(![[NSSet setWithArray:language.languageIds] isSubsetOfSet:[NSSet setWithArray:installed.languageIds]])
				continue;

			VSCodeLanguageServer* server = installed.serverInNewestVersion;
			if([server.command isEqualToString:language.defaultCommand] || server.linksOutsideExtension)
				continue;
			[servers addObject:server];

			if(!IsChoiceOfInstallation(chosen, server))
				continue;
			// The choice is stored as the user made it and never updated, so that
			// asking again applies to all changes since then.
			BOOL const isSame = [server.command isEqual:chosen[kExtensionCommandKey]];
			if(isSame || (!self.asksWhenExtensionServerChanges && [server isVersionOfServerInFolder:AsString(chosen[kExtensionFolderKey])]))
					language.chosenExtensionServer = server;
			else	language.changedExtensionServer = server;
		}
		language.extensionServers = servers;

		language.hasOwnCommand = StringValue(settings[kCommandKey]).length != 0;
		language.command       = language.hasOwnCommand ? settings[kCommandKey] : (language.chosenExtensionServer.command ?: language.defaultCommand);
		language.initializationOptions = StringValue(settings[kInitOptionsKey]);
	}

	[res sortUsingComparator:^NSComparisonResult(LSPLanguage* lhs, LSPLanguage* rhs){ return [lhs.name localizedCaseInsensitiveCompare:rhs.name]; }];
	return res;
}

- (LSPLanguage*)languageWithIdentifier:(NSString*)identifier
{
	for(LSPLanguage* language in self.languages)
	{
		if([language.identifier isEqualToString:identifier])
			return language;
	}
	return nil;
}

- (LSPLanguage*)languageForLanguageIds:(NSArray<NSString*>*)languageIds
{
	NSArray<LSPLanguage*>* languages = self.languages;
	for(NSString* languageId in languageIds)
	{
		for(LSPLanguage* language in languages)
		{
			if([language.languageIds containsObject:languageId])
				return language;
		}
	}
	return nil;
}

// ===========
// = Changes =
// ===========

- (void)setExtensionServers:(NSArray<VSCodeLanguageServer*>*)servers
{
	if([_extensionServers ?: @[ ] isEqualToArray:servers ?: @[ ]])
		return;
	_extensionServers = [servers copy];
	[NSNotificationCenter.defaultCenter postNotificationName:LSPLanguageSettingsDidChangeNotification object:self];
}

- (void)setInstalledExtensions:(VSCodeInstalledExtensions*)extensions
{
	_installedExtensions = extensions;
	self.extensionServers = extensions.servers;
	if(!extensions.isComplete)
		return;

	NSDictionary<NSString*, NSDictionary*>* stored = self.storedSettings;
	for(NSString* identifier in stored)
	{
		id choice = stored[identifier][kExtensionKey];
		if(!choice)
			continue;
		NSString* extension = [choice isKindOfClass:NSDictionary.class] ? AsString(choice[kExtensionIdentifierKey]) : nil;
		if(extension && [extensions hasExtension:extension installation:AsString(choice[kExtensionInstallationKey])])
			continue;

		NSMutableDictionary* settings = [stored[identifier] mutableCopy];
		settings[kExtensionKey] = nil;
		[self storeSettings:settings forLanguage:identifier]; // also for languages no longer listed
	}
}

- (BOOL)asksWhenExtensionServerChanges
{
	return ![NSUserDefaults.standardUserDefaults boolForKey:kUserDefaultsLSPFollowExtensionUpdatesKey];
}

- (void)setAsksWhenExtensionServerChanges:(BOOL)flag
{
	if(flag == self.asksWhenExtensionServerChanges)
		return;
	if(flag)
			[NSUserDefaults.standardUserDefaults removeObjectForKey:kUserDefaultsLSPFollowExtensionUpdatesKey];
	else	[NSUserDefaults.standardUserDefaults setBool:YES forKey:kUserDefaultsLSPFollowExtensionUpdatesKey];
	[NSNotificationCenter.defaultCenter postNotificationName:LSPLanguageSettingsDidChangeNotification object:self];
}

- (void)storeSettings:(NSDictionary*)settings forLanguage:(NSString*)identifier
{
	NSMutableDictionary* stored = [self.storedSettings mutableCopy];
	if([stored[identifier] ?: @{ } isEqualToDictionary:settings ?: @{ }])
		return;

	stored[identifier] = settings.count ? settings : nil;
	if(stored.count)
			[NSUserDefaults.standardUserDefaults setObject:stored forKey:kUserDefaultsLSPLanguagesKey];
	else	[NSUserDefaults.standardUserDefaults removeObjectForKey:kUserDefaultsLSPLanguagesKey];
	[NSNotificationCenter.defaultCenter postNotificationName:LSPLanguageSettingsDidChangeNotification object:self];
}

// Nil removes the setting.
- (void)setValue:(id)value forSetting:(NSString*)key ofLanguage:(NSString*)identifier
{
	if(![self languageWithIdentifier:identifier])
		return;
	NSMutableDictionary* settings = [self.storedSettings[identifier] mutableCopy] ?: [NSMutableDictionary dictionary];
	settings[key] = value;
	[self storeSettings:settings forLanguage:identifier];
}

- (void)setEnabled:(BOOL)enabled forLanguage:(NSString*)identifier
{
	[self setValue:(enabled ? @YES : nil) forSetting:kEnabledKey ofLanguage:identifier];
}

- (void)setCommand:(NSString*)command forLanguage:(NSString*)identifier
{
	LSPLanguage* language = [self languageWithIdentifier:identifier];
	command = Trim(command);
	if(!language || [command isEqualToString:language.command]) // must not make an extension's command the user's own
		return;

	NSMutableDictionary* settings = [self.storedSettings[identifier] mutableCopy] ?: [NSMutableDictionary dictionary];
	BOOL const isDefault = [command isEqualToString:language.defaultCommand];
	settings[kCommandKey] = command.length && !isDefault ? command : nil;
	if(command.length && isDefault)
		settings[kExtensionKey] = nil;
	// The user's command outlives the extension that had the language listed.
	if(settings[kCommandKey] && ![self isBuiltIn:language])
		settings[kCustomKey] = @YES;
	[self storeSettings:settings forLanguage:identifier];
}

- (BOOL)isBuiltIn:(LSPLanguage*)language
{
	return language.defaultCommand.length != 0;
}

- (void)setExtensionServer:(VSCodeLanguageServer*)server forLanguage:(NSString*)identifier
{
	if(server && ![[self languageWithIdentifier:identifier].extensionServers containsObject:server])
		return;

	NSMutableDictionary* choice = server ? [NSMutableDictionary dictionary] : nil;
	choice[kExtensionIdentifierKey]   = server.extensionIdentifier;
	choice[kExtensionInstallationKey] = server.installationIdentifier;
	choice[kExtensionCommandKey]      = server.command;
	choice[kExtensionFolderKey]       = server.extensionFolder;
	[self setValue:choice forSetting:kExtensionKey ofLanguage:identifier];
}

- (BOOL)setInitOptions:(NSString*)json forLanguage:(NSString*)identifier
{
	json = Trim(json);
	if(json.length)
	{
		id object = [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
		if(![object isKindOfClass:NSDictionary.class])
			return NO;
	}
	[self setValue:(json.length ? json : nil) forSetting:kInitOptionsKey ofLanguage:identifier];
	return YES;
}

- (LSPLanguage*)addLanguageWithIdentifier:(NSString*)identifier
{
	identifier = Trim(identifier).lowercaseString;
	if(!identifier.length || [self languageForLanguageIds:@[ identifier ]])
		return nil;
	[self storeSettings:@{ kCustomKey: @YES } forLanguage:identifier];
	return [self languageWithIdentifier:identifier];
}

- (void)removeLanguage:(NSString*)identifier
{
	if([self languageWithIdentifier:identifier].custom)
		[self storeSettings:nil forLanguage:identifier];
}
@end

NSString* LSPSearchPath ()
{
	auto const& environment = oak::basic_environment();
	auto it = environment.find("PATH");
	NSString* path = it != environment.end() ? to_ns(it->second) : (NSProcessInfo.processInfo.environment[@"PATH"] ?: @"/usr/bin:/bin:/usr/sbin:/sbin");

	NSMutableArray<NSString*>* directories = [[path componentsSeparatedByString:@":"] mutableCopy];
	if(AsdfTools* asdf = [AsdfTools installed])
	{
		// Shims come first, as in a shell set up for asdf, and need asdf itself.
		if(![directories containsObject:asdf.shimsDirectory])
			[directories insertObject:asdf.shimsDirectory atIndex:0];
		NSString* directory = asdf.executable.stringByDeletingLastPathComponent;
		if(![directories containsObject:directory])
			[directories addObject:directory];
	}
	return [directories componentsJoinedByString:@":"];
}

NSString* LSPPathForExecutable (NSString* executable)
{
	if(!executable.length)
		return nil;

	NSFileManager* fileManager = NSFileManager.defaultManager;
	executable = executable.stringByExpandingTildeInPath;
	if([executable hasPrefix:@"/"])
		return [fileManager isExecutableFileAtPath:executable] ? executable : nil;

	// A shim fails where no version is selected, so prefer anything else.
	AsdfTools* asdf = [AsdfTools installed];
	for(NSString* directory in [LSPSearchPath() componentsSeparatedByString:@":"])
	{
		NSString* candidate = [directory stringByAppendingPathComponent:executable];
		if(directory.length && ![directory isEqualToString:asdf.shimsDirectory] && [fileManager isExecutableFileAtPath:candidate])
			return candidate;
	}
	return [asdf shimForCommand:executable];
}

NSString* LSPPathForCommand (NSString* command)
{
	return command.length ? LSPPathForExecutable(to_ns(path::unescape(to_s(command)).front())) : nil;
}

NSString* LSPCommandByReplacingExecutable (NSString* command, NSString* executable)
{
	std::vector<std::string> parts = path::unescape(to_s(command ?: @""));
	parts[0] = to_s(executable);
	NSMutableArray<NSString*>* res = [NSMutableArray array];
	for(auto const& part : parts)
	{
		if(!part.empty())
			[res addObject:to_ns(path::escape(part))];
	}
	return [res componentsJoinedByString:@" "];
}
