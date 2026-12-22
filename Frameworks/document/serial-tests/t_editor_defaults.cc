#include "../src/editor_defaults.h"
#include <bundles/bundles.h>
#include <plist/ascii.h>

// The bundle index is global, so these can’t run with other tests.
static void add_settings (std::vector<bundles::item_ptr>& items, std::string const& plist)
{
	auto item = std::make_shared<bundles::item_t>(oak::uuid_t().generate(), bundles::item_ptr(), bundles::kItemTypeSettings);
	item->set_plist(plist::get<plist::dictionary_t>(plist::parse_ascii(plist)));
	items.push_back(item);
}

void test_editor_defaults ()
{
	std::vector<bundles::item_ptr> items;
	add_settings(items, "{ name = 'a'; scope = 'source.a'; settings = { editorDefaults = { tabSize = 2; softTabs = :true; }; }; }");
	add_settings(items, "{ name = 'b'; scope = 'source.b'; settings = { editorDefaults = { tabSize = 0; softWrap = :true; }; }; }");
	add_settings(items, "{ name = 'c'; scope = 'source.c'; settings = { editorDefaults = 'x'; }; }");
	bundles::set_index(items);

	editor_defaults_t const a = editor_defaults("source.a");
	OAK_ASSERT_EQ(a.tab_size, 2);
	OAK_ASSERT_EQ(a.soft_tabs, true);
	OAK_ASSERT_EQ(a.soft_wrap, false);

	editor_defaults_t const b = editor_defaults("source.b");
	OAK_ASSERT_EQ(b.tab_size, 4); // not valid
	OAK_ASSERT_EQ(b.soft_wrap, true);

	for(std::string const& fileType : { std::string("source.c"), std::string("source.none"), std::string(), std::string(NULL_STR) })
	{
		editor_defaults_t const none = editor_defaults(fileType);
		OAK_ASSERT_EQ(none.tab_size, 4);
		OAK_ASSERT_EQ(none.soft_tabs, false);
		OAK_ASSERT_EQ(none.soft_wrap, false);
	}
	bundles::set_index({ });
}
