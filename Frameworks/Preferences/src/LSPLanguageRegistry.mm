#import "LSPLanguageRegistry.h"
#import "Keys.h"
#import "AsdfTools.h"
#import <io/environment.h>
#import <io/path.h>
#import <ns/ns.h>

NSString* const LSPLanguageSettingsDidChangeNotification = @"LSPLanguageSettingsDidChange";

static NSString* const kEnabledKey     = @"enabled";
static NSString* const kCommandKey     = @"command";
static NSString* const kInitOptionsKey = @"initOptions";
static NSString* const kCustomKey      = @"custom";

@interface LSPLanguage ()
@property (nonatomic, readwrite) NSString* identifier;
@property (nonatomic, readwrite) NSString* name;
@property (nonatomic, readwrite) NSArray<NSString*>* languageIds;
@property (nonatomic, readwrite) NSString* defaultCommand;
@property (nonatomic, readwrite) BOOL custom;
@property (nonatomic, readwrite) BOOL enabled;
@property (nonatomic, readwrite) NSString* command;
@property (nonatomic, readwrite) NSString* initializationOptions;
@end

@implementation LSPLanguage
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
// improve a default command: { language: { enabled, command, initOptions, custom } }.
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

	for(NSString* identifier in stored)
	{
		// One added by the user may have become built-in since: its settings carry over.
		if(![stored[identifier][kCustomKey] isEqual:@YES] || [covered containsObject:identifier])
			continue;
		LSPLanguage* language = [[LSPLanguage alloc] init];
		language.identifier     = identifier;
		language.name           = identifier;
		language.languageIds    = @[ identifier ];
		language.defaultCommand = @"";
		language.custom         = YES;
		[res addObject:language];
	}

	for(LSPLanguage* language in res)
	{
		NSDictionary* settings = stored[language.identifier];
		language.enabled     = [settings[kEnabledKey] isEqual:@YES];
		language.command     = StringValue(settings[kCommandKey]).length ? settings[kCommandKey] : language.defaultCommand;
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
	command = Trim(command);
	if([command isEqualToString:[self languageWithIdentifier:identifier].defaultCommand])
		command = nil;
	[self setValue:(command.length ? command : nil) forSetting:kCommandKey ofLanguage:identifier];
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
