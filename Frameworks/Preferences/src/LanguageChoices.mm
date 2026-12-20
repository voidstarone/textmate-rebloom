#import "LanguageChoices.h"
#import "Keys.h"
#import <ns/ns.h>

NSString* const LanguageChoicesDidChangeNotification = @"LanguageChoicesDidChange";

@interface LanguageChoices ()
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

	NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
	NSDictionary* used    = [defaults dictionaryForKey:kUserDefaultsLanguageParsersUsedKey] ?: @{ };
	NSDictionary* choices = [defaults dictionaryForKey:kUserDefaultsLanguageChoicesKey] ?: @{ };
	bundles::set_parsers_used(bundles::parsers_used_from_plist(plist::convert((__bridge CFPropertyListRef)used)));
	bundles::set_language_choices(bundles::language_choices_from_plist(plist::convert((__bridge CFPropertyListRef)choices)));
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
	bundles::set_language_choices(choices);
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
	bundles::parsers_used_t const used = bundles::languages()->parsers_used();
	bundles::set_parsers_used(used);
	NSDictionary* plist = (__bridge_transfer NSDictionary*)plist::create_cf_property_list(bundles::to_plist(used));
	if(![[NSUserDefaults.standardUserDefaults dictionaryForKey:kUserDefaultsLanguageParsersUsedKey] ?: @{ } isEqualToDictionary:plist])
		[NSUserDefaults.standardUserDefaults setObject:plist forKey:kUserDefaultsLanguageParsersUsedKey];

	[NSNotificationCenter.defaultCenter postNotificationName:LanguageChoicesDidChangeNotification object:self];
}
@end
