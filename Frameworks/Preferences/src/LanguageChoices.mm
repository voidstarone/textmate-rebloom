#import "LanguageChoices.h"
#import "Keys.h"
#import <ns/ns.h>

NSString* const LanguageChoicesDidChangeNotification = @"LanguageChoicesDidChange";

@interface LanguageChoices ()
{
	std::map<std::string, oak::uuid_t> _parsersInUse; // language → parser
	BOOL _isApplying;
}
- (void)bundlesDidChange;
@end

namespace
{
	struct bundles_callback_t : bundles::callback_t
	{
		void bundles_did_change () { [LanguageChoices.sharedInstance bundlesDidChange]; }
	};
}

@implementation LanguageChoices
+ (instancetype)sharedInstance
{
	static LanguageChoices* instance = [self new];
	return instance;
}

- (void)activate
{
	static bundles_callback_t* const callback = [](){
		auto res = new bundles_callback_t;
		bundles::add_callback(res);
		return res;
	}();
	(void)callback;

	NSDictionary* stored = [NSUserDefaults.standardUserDefaults dictionaryForKey:kUserDefaultsLanguageChoicesKey];
	[self apply:(stored ? bundles::language_choices_from_plist(plist::convert((__bridge CFPropertyListRef)stored)) : bundles::language_choices_t())];
}

- (void)apply:(bundles::language_choices_t const&)choices
{
	_isApplying = YES;
	bundles::set_language_choices(choices);
	_isApplying = NO;
}

- (void)update:(std::string const&)identifier with:(void(^)(bundles::language_choice_t& choice))block
{
	bundles::language_choices_t choices = bundles::language_choices();
	block(choices[identifier]);
	if(choices[identifier].empty())
		choices.erase(identifier);

	if(choices.empty())
			[NSUserDefaults.standardUserDefaults removeObjectForKey:kUserDefaultsLanguageChoicesKey];
	else	[NSUserDefaults.standardUserDefaults setObject:(__bridge_transfer NSDictionary*)plist::create_cf_property_list(bundles::to_plist(choices)) forKey:kUserDefaultsLanguageChoicesKey];
	[self apply:choices];
}

- (void)setParser:(bundles::item_ptr const&)parser forLanguage:(std::string const&)identifier
{
	oak::uuid_t const uuid = parser ? parser->uuid() : oak::uuid_t();
	[self update:identifier with:^(bundles::language_choice_t& choice){ choice.parser = uuid; }];
}

- (void)setParts:(std::set<bundles::part_t> const&)parts ofBundle:(bundles::item_ptr const&)bundle on:(BOOL)flag forLanguage:(std::string const&)identifier
{
	oak::uuid_t const uuid = bundle->uuid();
	std::set<bundles::part_t> const changed = parts;
	[self update:identifier with:^(bundles::language_choice_t& choice){
		for(auto const& part : changed)
			choice.parts[uuid][part] = flag;
	}];
}

- (void)bundlesDidChange
{
	if(_isApplying)
	{
		[self rememberParsersInUse];
	}
	else
	{
		// Not from here, as the other callbacks are still being called for this change
		dispatch_async(dispatch_get_main_queue(), ^{ [self keepParsersInUse]; });
	}
	[NSNotificationCenter.defaultCenter postNotificationName:LanguageChoicesDidChangeNotification object:self];
}

- (void)rememberParsersInUse
{
	_parsersInUse.clear();
	bundles::languages_ptr const languages = bundles::languages();
	for(auto const& language : languages->all())
	{
		if(language.parser)
			_parsersInUse.emplace(language.identifier, language.parser->uuid());
	}
}

- (void)keepParsersInUse
{
	std::map<std::string, bundles::item_ptr> replaced;
	bundles::languages_ptr const languages = bundles::languages();
	bundles::language_choices_t const& choices = bundles::language_choices();
	for(auto const& language : languages->all())
	{
		auto previous = _parsersInUse.find(language.identifier);
		auto choice   = choices.find(language.identifier);
		if(previous == _parsersInUse.end() || !language.parser || language.parser->uuid() == previous->second || choice != choices.end() && choice->second.parser)
			continue;

		for(auto const& parser : language.parsers)
		{
			if(parser->uuid() == previous->second && !parser->disabled() && bundles::is_switchable(parser))
				replaced.emplace(language.identifier, parser);
		}
	}

	for(auto const& [identifier, parser] : replaced)
		[self setParser:parser forLanguage:identifier];
	[self rememberParsersInUse];
}
@end
