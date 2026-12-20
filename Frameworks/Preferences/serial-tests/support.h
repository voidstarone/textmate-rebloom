#import <bundles/bundles.h>
#import <plist/ascii.h>
#import <BundlesManager/Bundle.h>
#import <BundlesManager/VSCodeLanguageServer.h>
#import <ns/ns.h>
#import "../src/Keys.h"
#import "../src/LanguageChoices.h"
#import "../src/LanguageList.h"
#import "../src/LanguagesPreferences.h"
#import "../src/LanguageServersPreferences.h"
#import "../src/BundlesPreferences.h"
#import "../src/NativeBundlesViewController.h"
#import "../src/VSCodeExtensionsViewController.h"
#import "../src/PluginCatalog.h"
#import "../src/LSPLanguageRegistry.h"

// Bundles with made up items, as several plugins for some languages
struct fixture_t
{
	bundles::item_ptr add (bundles::kind_t kind, std::string const& plist)
	{
		if(kind == bundles::kItemTypeBundle)
			_bundle = bundles::item_ptr();
		auto item = std::make_shared<bundles::item_t>(oak::uuid_t().generate(), _bundle, kind);
		item->set_plist(plist::get<plist::dictionary_t>(plist::parse_ascii(plist)));
		items.push_back(item);
		return kind == bundles::kItemTypeBundle ? _bundle = item : item;
	}

	bundles::item_ptr bundle (std::string const& name, std::string const& extension = "")
	{
		return add(bundles::kItemTypeBundle, "{ name = '" + name + "'; " + (extension.empty() ? "" : "vscodeExtension = { identifier = '" + extension + "'; version = '1.2'; };") + " }");
	}

	bundles::item_ptr grammar (std::string const& name, std::string const& scope, std::string const& extra = "")
	{
		return add(bundles::kItemTypeGrammar, "{ name = '" + name + "'; scopeName = '" + scope + "'; " + extra + " }");
	}

	void snippets (size_t count, std::string const& selector)
	{
		for(size_t i = 0; i < count; ++i)
			add(bundles::kItemTypeSnippet, "{ name = 'Snippet'; tabTrigger = 'x" + std::to_string(i) + "'; scope = '" + selector + "'; }");
	}

	void settings (std::string const& selector, std::string const& extra = "")
	{
		add(bundles::kItemTypeSettings, "{ name = 'Comments'; scope = '" + selector + "'; settings = { foldingStartMarker = 'x'; }; " + extra + " }");
	}

	void command (std::string const& name, std::string const& selector)
	{
		add(bundles::kItemTypeCommand, "{ name = '" + name + "'; scope = '" + selector + "'; }");
	}

	void commit ()
	{
		bundles::set_index(items);
	}

	std::vector<bundles::item_ptr> items;
	bundles::item_ptr _bundle;
};

// What the Bundles page lists, in place of the user's own
static NSMutableDictionary* BundlesSource ()
{
	static NSMutableDictionary* const res = [NSMutableDictionary dictionaryWithObject:@[ ] forKey:@"bundles"];
	return res;
}

static Bundle* ListBundle (bundles::item_ptr const& item, NSString* category, BOOL installed = YES)
{
	Bundle* bundle = [[Bundle alloc] initWithIdentifier:[[NSUUID alloc] initWithUUIDString:to_ns(to_s(item->uuid()))]];
	bundle.name      = to_ns(item->name());
	bundle.category  = category;
	bundle.installed = installed;
	std::string extension, version;
	if(plist::get_key_path(item->plist(), "vscodeExtension.identifier", extension) && plist::get_key_path(item->plist(), "vscodeExtension.version", version))
	{
		bundle.extensionIdentifier = to_ns(extension);
		bundle.extensionVersion    = to_ns(version);
	}
	[BundlesSource() setValue:[[BundlesSource() valueForKey:@"bundles"] arrayByAddingObject:bundle] forKey:@"bundles"];
	return bundle;
}

static std::string const kOffByDefault = "isDisabled = 1; isOffByDefault = 1;";
