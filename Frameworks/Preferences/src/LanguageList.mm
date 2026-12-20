#import "LanguageList.h"
#import "LanguageChoices.h"
#import "LSPLanguageIds.h"
#import "LSPLanguageRegistry.h"
#import "LanguageServersPreferences.h"
#import "PluginCatalog.h"
#import <BundlesManager/VSCodeLanguageServer.h>
#import <ns/ns.h>

@interface LanguageNode ()
{
	NSArray<LanguageNode*>* _children;
	@public
	std::string _language;                      // language_t::identifier
	bundles::item_ptr _bundle;                  // plugins and their parts
	bundles::item_ptr _parser;                  // parsers
	bundles::part_t _part;                      // injections, snippets, commands and settings
	NSString* _searchText;                      // languages
	NSArray<LanguageNode*>*(^_createChildren)(); // when first needed, as there are many languages
}
@property (nonatomic, readwrite) NSString* identifier;
@property (nonatomic, readwrite) LanguageNodeKind kind;
@property (nonatomic, readwrite) PluginKind pluginKind;
@property (nonatomic, readwrite) NSString* title;
@property (nonatomic, readwrite) NSString* detail;
@property (nonatomic, readwrite) NSString* note;
@property (nonatomic, readwrite) NSString* fullTitle;
@property (nonatomic, readwrite) SettingsLink* link;
@property (nonatomic, readwrite) NSControlStateValue state;
@property (nonatomic, readwrite, getter = isSwitchable) BOOL switchable;
@property (nonatomic, readwrite) NSString* serverLanguageIdentifier;
@property (nonatomic, readwrite) VSCodeLanguageServer* serverToApprove;
@property (nonatomic) VSCodeLanguageServer* server; // nil for the default one
@end

@implementation LanguageNode
- (BOOL)isExclusive
{
	return _kind == LanguageNodeKindParser || _kind == LanguageNodeKindServer;
}

- (NSArray<LanguageNode*>*)children
{
	if(!_children)
	{
		_children       = _createChildren ? _createChildren() : @[ ];
		_createChildren = nil;
	}
	return _children;
}

- (void)setChildren:(NSArray<LanguageNode*>*)children
{
	_children = children;
}

- (NSString*)description
{
	return [NSString stringWithFormat:@"<%@: %@, state %ld>", self.class, _identifier, _state];
}
@end

static NSArray<NSString*>* NamesWithLimit (NSArray<NSString*>* names, NSUInteger limit)
{
	if(names.count <= limit)
		return names;
	return [[names subarrayWithRange:NSMakeRange(0, limit)] arrayByAddingObject:[NSString stringWithFormat:@"%lu more", names.count - limit]];
}

static LanguageNodeKind KindForPart (bundles::part_t part)
{
	switch(part)
	{
		case bundles::part_t::injections: return LanguageNodeKindInjections;
		case bundles::part_t::snippets:   return LanguageNodeKindSnippets;
		case bundles::part_t::commands:   return LanguageNodeKindCommands;
		case bundles::part_t::settings:   return LanguageNodeKindSettings;
	}
}

static NSString* TitleForPart (bundles::part_t part)
{
	switch(part)
	{
		case bundles::part_t::injections: return @"Grammar additions";
		case bundles::part_t::snippets:   return @"Snippets";
		case bundles::part_t::commands:   return @"Commands and macros";
		case bundles::part_t::settings:   return @"Language settings";
	}
}

static NSString* const kDisabledDetail = @"disabled in the Bundle Editor";
static NSString* const kDisabledNote   = @"This was disabled in the Bundle Editor, and can only be enabled there.";

@interface LanguageList ()
{
	LanguageChoices* _choices;
	LSPLanguageRegistry* _registry;
	PluginCatalog* _catalog;
	bundles::languages_ptr _index;
	NSDictionary<NSString*, LSPLanguage*>* _serverLanguages; // language → the one whose server it uses
}
@property (nonatomic, readwrite) NSArray<LanguageNode*>* languages;
@end

@implementation LanguageList
- (instancetype)initWithChoices:(LanguageChoices*)choices serverRegistry:(LSPLanguageRegistry*)registry catalog:(PluginCatalog*)catalog
{
	if(self = [super init])
	{
		_choices  = choices;
		_registry = registry;
		_catalog  = catalog;
		[self reload];
	}
	return self;
}

// The file type decides when the scope has no language of its own, as when a server is started.
static NSArray<NSString*>* LanguageIds (bundles::language_t const& language)
{
	NSMutableOrderedSet* res = [NSMutableOrderedSet orderedSet];
	[res addObject:LSPLanguageIdForScope(to_ns(language.parser ? language.parser->value_for_field(bundles::kFieldGrammarScope) : language.identifier))];
	for(auto const& parser : language.parsers)
	{
		auto const fileTypes = parser->values_for_field(bundles::kFieldGrammarExtension);
		if(!fileTypes.empty())
			[res addObject:LSPLanguageIdForExtension(to_ns(fileTypes.front()))];
	}
	[res removeObject:@"plaintext"];
	return res.array;
}

static BOOL IsListed (bundles::language_t const& language)
{
	return language.parsers.size() > 1 || std::any_of(language.parsers.begin(), language.parsers.end(), [](bundles::item_ptr const& parser){ return !parser->hidden_from_user(); });
}

// The name with what tells it apart from others having a parser for the language
- (NSString*)qualifiedNameOfBundle:(bundles::item_ptr const&)bundle inLanguage:(bundles::language_t const&)language
{
	PluginOrigin* origin = [_catalog originOfBundle:bundle];
	BOOL const isAmbiguous = std::any_of(language.parsers.begin(), language.parsers.end(), [&](bundles::item_ptr const& parser){
		bundles::item_ptr const other = parser->bundle();
		return other && other != bundle && other->name() == bundle->name() && [[_catalog originOfBundle:other].qualifier isEqualToString:origin.qualifier];
	});
	return [NSString stringWithFormat:@"%@ (%@)", to_ns(bundle->name()), isAmbiguous && origin.path ? origin.path : origin.qualifier];
}

- (void)reload
{
	[_catalog reload];
	_index = bundles::languages();

	NSMutableDictionary<NSString*, LSPLanguage*>* languageForId = [NSMutableDictionary dictionary];
	for(LSPLanguage* language in _registry.languages)
	{
		for(NSString* languageId in language.languageIds)
			languageForId[languageId] = language;
	}

	NSMutableDictionary* serverLanguages = [NSMutableDictionary dictionary];
	NSMutableArray<LanguageNode*>* languages = [NSMutableArray array];
	for(auto const& language : _index->all())
	{
		if(!IsListed(language))
			continue;

		NSString* identifier = to_ns(language.identifier);
		for(NSString* languageId in LanguageIds(language))
			serverLanguages[identifier] = serverLanguages[identifier] ?: languageForId[languageId];

		LanguageNode* node = [[LanguageNode alloc] init];
		node.identifier = identifier;
		node.kind       = LanguageNodeKindLanguage;
		node.title      = to_ns(language.name);
		node.fullTitle  = node.title;
		node.state      = language.parser ? NSControlStateValueOn : NSControlStateValueOff;
		node->_language = language.identifier;
		if(!language.parser)
			node.detail = @"No parser";
		else if(!language.parser->bundle())
			node.detail = @"";
		else if(language.parsers.size() > 1)
			node.detail = [NSString stringWithFormat:@"%lu parsers, using that of %@", language.parsers.size(), [self qualifiedNameOfBundle:language.parser->bundle() inLanguage:language]];
		else
			node.detail = [NSString stringWithFormat:@"Parser of %@", [self qualifiedNameOfBundle:language.parser->bundle() inLanguage:language]];

		NSMutableArray* words = [NSMutableArray arrayWithObject:to_ns(language.name)];
		for(auto const& scope : language.scopes)
			[words addObject:to_ns(scope)];
		for(auto const& parser : language.parsers)
		{
			if(parser->bundle())
				[words addObject:to_ns(parser->bundle()->name())];
			for(auto const& fileType : parser->values_for_field(bundles::kFieldGrammarExtension))
				[words addObject:to_ns(fileType)];
		}
		node->_searchText = [words componentsJoinedByString:@"\n"];
		node.serverLanguageIdentifier = serverLanguages[identifier] ? [serverLanguages[identifier] identifier] : nil;

		__weak LanguageList* weakSelf = self;
		bundles::languages_ptr index  = _index;
		std::string const name        = language.identifier;
		node->_createChildren = ^NSArray<LanguageNode*>*{
			bundles::language_t const* language = index->with_identifier(name);
			return language ? [weakSelf pluginsForLanguage:*language] : nil;
		};
		[languages addObject:node];
	}
	_serverLanguages = serverLanguages;
	[languages sortUsingComparator:^NSComparisonResult(LanguageNode* lhs, LanguageNode* rhs){
		NSComparisonResult res = [lhs.title localizedStandardCompare:rhs.title];
		return res != NSOrderedSame ? res : [lhs.identifier compare:rhs.identifier];
	}];

	// Those having the same name are told apart by their scope
	NSCountedSet* titles = [NSCountedSet setWithArray:[languages valueForKey:@"title"]];
	for(LanguageNode* node in languages)
	{
		if([titles countForObject:node.title] > 1)
			node.detail = [@[ node.identifier, node.detail ] componentsJoinedByString:node.detail.length ? @" — " : @""];
	}
	_languages = languages;
}

- (NSArray<LanguageNode*>*)languagesMatching:(NSString*)text
{
	text = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
	if(!text.length)
		return _languages;
	return [_languages filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(LanguageNode* node, NSDictionary* bindings){
		return [node->_searchText localizedStandardContainsString:text];
	}]];
}

// ===========================
// = Plugins and Their Parts =
// ===========================

- (LanguageNode*)nodeOfKind:(LanguageNodeKind)kind identifier:(NSString*)identifier title:(NSString*)title language:(bundles::language_t const&)language bundle:(bundles::item_ptr const&)bundle
{
	LanguageNode* node = [[LanguageNode alloc] init];
	node.identifier = identifier;
	node.kind       = kind;
	node.title      = title;
	node.detail     = @"";
	node.switchable = YES;
	node.serverLanguageIdentifier = _serverLanguages[to_ns(language.identifier)].identifier;
	node->_language = language.identifier;
	node->_bundle   = bundle;
	return node;
}

- (NSArray<LanguageNode*>*)pluginsForLanguage:(bundles::language_t const&)language
{
	NSString* prefix = [to_ns(language.identifier) stringByAppendingString:@"/"];
	NSMutableArray<LanguageNode*>* res = [NSMutableArray array];
	NSMutableDictionary<NSString*, LanguageNode*>* nodeForExtension = [NSMutableDictionary dictionary];
	for(auto const& plugin : _index->plugins(language))
	{
		LanguageNode* node = [self nodeOfKind:LanguageNodeKindPlugin identifier:[prefix stringByAppendingString:to_ns(to_s(plugin.bundle->uuid()))] title:to_ns(plugin.bundle->name()) language:language bundle:plugin.bundle];
		PluginOrigin* origin = [_catalog originOfBundle:plugin.bundle];
		[self setOrigin:origin ofPlugin:node];
		if(origin.extensionIdentifier)
			nodeForExtension[origin.extensionIdentifier] = node;

		NSMutableArray<LanguageNode*>* parts = [NSMutableArray array];
		for(auto const& parser : plugin.parsers)
			[parts addObject:[self nodeForParser:parser language:language plugin:node]];
		for(auto const& [part, items] : plugin.parts)
			[parts addObject:[self nodeForPart:part items:items language:language plugin:node]];
		[node setChildren:parts];
		[res addObject:node];
	}

	// Those with a parser go first
	[res sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(LanguageNode* lhs, LanguageNode* rhs){
		BOOL const lhsHasParser = lhs.children.firstObject.kind == LanguageNodeKindParser, rhsHasParser = rhs.children.firstObject.kind == LanguageNodeKindParser;
		return lhsHasParser != rhsHasParser ? (lhsHasParser ? NSOrderedAscending : NSOrderedDescending) : [lhs.title localizedStandardCompare:rhs.title];
	}];
	[self addServersToPlugins:res extensions:nodeForExtension language:language];

	for(LanguageNode* node in res)
	{
		[self updateStateOfPlugin:node];
		[self describePartsOfPlugin:node language:language];
	}
	return res;
}

- (void)setOrigin:(PluginOrigin*)origin ofPlugin:(LanguageNode*)node
{
	node.pluginKind = origin.kind;
	node.detail    = origin.text;
	node.link      = origin.link;
	node.fullTitle = [NSString stringWithFormat:@"%@ (%@)", node.title, origin.qualifier];
	node.note      = origin.path ? [NSString stringWithFormat:@"%@\n%@", origin.text, origin.path] : origin.text;
}

// So that they can be told apart without seeing the plugin's row
- (void)describePartsOfPlugin:(LanguageNode*)plugin language:(bundles::language_t const&)language
{
	NSString* languageName = to_ns(language.name);
	for(LanguageNode* part in plugin.children)
	{
		NSString* context = [NSString stringWithFormat:@"%@, for %@", plugin.fullTitle, languageName];
		part.fullTitle = [NSString stringWithFormat:@"%@ — %@", part.title, context];
		part.note      = part.note ? [NSString stringWithFormat:@"%@\n%@", context, part.note] : context;
	}
	plugin.fullTitle = [NSString stringWithFormat:@"%@, for %@", plugin.fullTitle, languageName];
}

- (LanguageNode*)nodeForParser:(bundles::item_ptr const&)parser language:(bundles::language_t const&)language plugin:(LanguageNode*)plugin
{
	NSString* scope = to_ns(parser->value_for_field(bundles::kFieldGrammarScope));
	LanguageNode* node = [self nodeOfKind:LanguageNodeKindParser identifier:[NSString stringWithFormat:@"%@/%@", plugin.identifier, to_ns(to_s(parser->uuid()))] title:[@"Parser: " stringByAppendingString:to_ns(parser->name())] language:language bundle:plugin->_bundle];
	node->_parser   = parser;
	node.detail     = scope;
	node.state      = language.parser == parser ? NSControlStateValueOn : NSControlStateValueOff;
	node.switchable = bundles::is_switchable(parser);

	BOOL const otherScopes = std::any_of(language.parsers.begin(), language.parsers.end(), [&](bundles::item_ptr const& other){ return other->value_for_field(bundles::kFieldGrammarScope) != parser->value_for_field(bundles::kFieldGrammarScope); });
	if(!node.switchable)
	{
		node.detail = kDisabledDetail;
		node.note   = kDisabledNote;
	}
	else if(otherScopes)
		node.note = [NSString stringWithFormat:@"Gives files the scope %@. Other plugins’ items for another scope of this language are then not used.", scope];
	return node;
}

- (LanguageNode*)nodeForPart:(bundles::part_t)part items:(std::vector<bundles::item_ptr> const&)items language:(bundles::language_t const&)language plugin:(LanguageNode*)plugin
{
	LanguageNode* node = [self nodeOfKind:KindForPart(part) identifier:[NSString stringWithFormat:@"%@/%lu", plugin.identifier, (NSUInteger)part] title:nil language:language bundle:plugin->_bundle];
	node->_part = part;

	// Counted and switched without those disabled in the Bundle Editor
	std::vector<bundles::item_ptr> available;
	std::copy_if(items.begin(), items.end(), back_inserter(available), &bundles::is_switchable);
	node.title      = [NSString stringWithFormat:@"%@ (%lu)", TitleForPart(part), available.empty() ? items.size() : available.size()];
	node.switchable = !available.empty();

	size_t const count = std::count_if(available.begin(), available.end(), [&](bundles::item_ptr const& item){ return _index->is_on(item, language); });
	node.state = count ? NSControlStateValueOn : NSControlStateValueOff;
	if(available.empty())
	{
		node.detail = kDisabledDetail;
		node.note   = kDisabledNote;
	}
	else if(available.size() < items.size())
		node.note = [NSString stringWithFormat:@"%lu more disabled in the Bundle Editor.", items.size() - available.size()];
	return node;
}

- (void)addServersToPlugins:(NSMutableArray<LanguageNode*>*)plugins extensions:(NSDictionary<NSString*, LanguageNode*>*)nodeForExtension language:(bundles::language_t const&)language
{
	NSString* identifier        = to_ns(language.identifier);
	LSPLanguage* serverLanguage = _serverLanguages[identifier];
	if(!serverLanguage)
		return;

	// The setting is one for all of these
	NSMutableArray<NSString*>* sharedWith = [NSMutableArray array];
	for(LanguageNode* other in _languages)
	{
		if(![other.identifier isEqualToString:identifier] && [_serverLanguages[other.identifier].identifier isEqualToString:serverLanguage.identifier])
			[sharedWith addObject:other.title];
	}
	NSString* shared = sharedWith.count ? [NSString stringWithFormat:@"also for %@", [NamesWithLimit(sharedWith, 3) componentsJoinedByString:@", "]] : nil;

	SettingsLink* serverLink = [SettingsLink linkToItem:serverLanguage.identifier inPane:kLanguageServersPreferencesIdentifier title:@"Server Options"];
	auto add = [&](LanguageNode* plugin, VSCodeLanguageServer* server, NSString* command){
		LanguageNode* node = [self nodeOfKind:LanguageNodeKindServer identifier:[plugin.identifier stringByAppendingString:@"/server"] title:[@"Language server: " stringByAppendingString:command] language:language bundle:plugin->_bundle];
		node.server = server;
		node.link   = serverLink;
		NSString* origin = server ? [@"from " stringByAppendingString:server.extensionIdentifier] : (serverLanguage.hasOwnCommand ? @"your own command" : @"built-in default");
		node.detail = shared ? [NSString stringWithFormat:@"%@, %@", origin, shared] : origin;
		node.state  = serverLanguage.enabled && (server ? serverLanguage.usesExtensionServer && [server isEqual:serverLanguage.chosenExtensionServer] : !serverLanguage.usesExtensionServer) ? NSControlStateValueOn : NSControlStateValueOff;

		NSMutableArray* notes = [NSMutableArray arrayWithObject:command];
		if(server && serverLanguage.hasOwnCommand)
		{
			node.switchable = NO;
			[notes addObject:@"Your own command is used instead. Clear it in the server options to use this one."];
		}
		else if(server && ![server isEqual:serverLanguage.chosenExtensionServer])
		{
			node.serverToApprove = server;
			[notes addObject:[server isEqual:serverLanguage.changedExtensionServer] ? @"It changed since you chose it, and is not run before you choose it again." : @"Turning it on asks first, as it runs a program."];
		}
		if(shared)
			[notes addObject:@"The server is one setting for all of these languages."];
		node.note = [notes componentsJoinedByString:@"\n"];
		[plugin setChildren:[plugin.children arrayByAddingObject:node]];
	};

	for(VSCodeLanguageServer* server in serverLanguage.extensionServers)
	{
		LanguageNode* plugin = nodeForExtension[server.extensionIdentifier];
		if(!plugin)
		{
			plugin = [self nodeOfKind:LanguageNodeKindPlugin identifier:[NSString stringWithFormat:@"%@/%@", identifier, server.extensionIdentifier] title:server.extensionName language:language bundle:bundles::item_ptr()];
			[self setOrigin:[_catalog originOfServer:server] ofPlugin:plugin];
			[plugins addObject:plugin];
		}
		add(plugin, server, server.command);
	}

	NSString* command = serverLanguage.hasOwnCommand ? serverLanguage.command : serverLanguage.defaultCommand;
	if(command.length)
	{
		LanguageNode* plugin = [self nodeOfKind:LanguageNodeKindPlugin identifier:[identifier stringByAppendingString:@"/default-server"] title:@"Language server" language:language bundle:bundles::item_ptr()];
		plugin.detail    = serverLanguage.hasOwnCommand ? @"Your own command" : @"Built-in default of TextMate";
		plugin.note      = plugin.detail;
		plugin.fullTitle = [NSString stringWithFormat:@"Language server (%@)", serverLanguage.hasOwnCommand ? @"your own command" : @"built-in default"];
		plugin.link      = serverLink;
		plugin.pluginKind = PluginKindLanguageServer;
		[plugins addObject:plugin];
		add(plugin, nil, command);
	}
}

- (void)updateStateOfPlugin:(LanguageNode*)plugin
{
	// The server needs consent, so a plugin is on without it
	NSUInteger on = 0, off = 0, servers = 0;
	BOOL hasOtherParts = NO, switchable = NO;
	for(LanguageNode* part in plugin.children)
	{
		switchable = switchable || part.isSwitchable;
		if(part.kind == LanguageNodeKindServer)
			servers += part.state == NSControlStateValueOn ? 1 : 0;
		else if(part.isSwitchable)
			part.state == NSControlStateValueOn ? ++on : ++off;
		hasOtherParts = hasOtherParts || part.kind != LanguageNodeKindServer && part.isSwitchable;
	}

	plugin.switchable = switchable;
	if(!hasOtherParts)
	{
		plugin.state           = servers ? NSControlStateValueOn : NSControlStateValueOff;
		plugin.serverToApprove = plugin.children.lastObject.serverToApprove;
	}
	else
	{
		plugin.state = on + servers == 0 ? NSControlStateValueOff : (off == 0 ? NSControlStateValueOn : NSControlStateValueMixed);
	}
}

// ===========
// = Changes =
// ===========

- (BOOL)setOn:(BOOL)flag forNode:(LanguageNode*)node
{
	if(!node.isSwitchable || node.kind == LanguageNodeKindLanguage || flag && node.serverToApprove)
		return NO;

	if(node.kind == LanguageNodeKindPlugin)
			[self setOn:flag forPlugin:node];
	else	[self setOn:flag forPart:node];
	[self reload];
	return YES;
}

- (void)approveServerOfNode:(LanguageNode*)node
{
	if(!node.serverToApprove)
		return;
	[_registry setExtensionServer:node.serverToApprove forLanguage:node.serverLanguageIdentifier];
	[_registry setEnabled:YES forLanguage:node.serverLanguageIdentifier];
	[self reload];
}

- (void)setOn:(BOOL)flag forPart:(LanguageNode*)node
{
	switch(node.kind)
	{
		case LanguageNodeKindParser:
		{
			if(flag || node.state == NSControlStateValueOn)
				[_choices setParser:(flag ? node->_parser : bundles::item_ptr()) forLanguage:node->_language];
		}
		break;

		case LanguageNodeKindServer:
		{
			// The choice of an extension's server outlives having an own command
			if(flag && !node.server && ![_registry languageWithIdentifier:node.serverLanguageIdentifier].hasOwnCommand)
				[_registry setExtensionServer:nil forLanguage:node.serverLanguageIdentifier];
			if(flag || node.state == NSControlStateValueOn)
				[_registry setEnabled:flag forLanguage:node.serverLanguageIdentifier];
		}
		break;

		default:
			[_choices setParts:{ node->_part } ofBundle:node->_bundle on:flag forLanguage:node->_language];
		break;
	}
}

- (void)setOn:(BOOL)flag forPlugin:(LanguageNode*)plugin
{
	LanguageNode* parser;
	std::set<bundles::part_t> parts;
	BOOL hasOnlyServer = YES;
	for(LanguageNode* part in plugin.children)
	{
		if(part.kind == LanguageNodeKindServer || !part.isSwitchable)
			continue;
		hasOnlyServer = NO;
		if(part.kind != LanguageNodeKindParser)
			parts.insert(part->_part);
		else if(!parser || part.state == NSControlStateValueOn)
			parser = part;
	}

	for(LanguageNode* part in plugin.children)
	{
		if(part.kind == LanguageNodeKindServer && (!flag || hasOnlyServer))
			[self setOn:flag forPart:part];
	}

	if(!parts.empty())
		[_choices setParts:parts ofBundle:plugin->_bundle on:flag forLanguage:plugin->_language];

	if(flag && parser)
	{
		[self setOn:YES forPart:parser];
	}
	else if(parser.state == NSControlStateValueOn)
	{
		// Without the plugin its language falls to that of another one
		bundles::item_ptr other;
		for(auto const& candidate : _index->with_identifier(plugin->_language)->parsers)
		{
			if(candidate->bundle() != plugin->_bundle && bundles::is_switchable(candidate) && (!other || other->disabled()))
				other = candidate;
		}
		[_choices setParser:other forLanguage:plugin->_language];
	}
}
@end
