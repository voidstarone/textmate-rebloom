#include <bundles/bundles.h>
#include <plist/ascii.h>

using namespace bundles;

// Several bundles, whose items have names for UUIDs
struct fixture_t
{
	~fixture_t () { set_language_choices({ }); set_parsers_used({ }); }

	item_ptr bundle (std::string const& name)
	{
		_bundle = item_ptr();
		return _bundle = add(kItemTypeBundle, "{ name = '" + name + "'; }");
	}

	item_ptr add (kind_t kind, std::string const& plist)
	{
		auto item = std::make_shared<item_t>(oak::uuid_t().generate(), _bundle, kind);
		item->set_plist(plist::get<plist::dictionary_t>(plist::parse_ascii(plist)));
		items.push_back(item);
		return item;
	}

	item_ptr grammar (std::string const& name, std::string const& scope, std::string const& extra = "")
	{
		return add(kItemTypeGrammar, "{ name = '" + name + "'; scopeName = '" + scope + "'; " + extra + " }");
	}

	item_ptr snippet (std::string const& trigger, std::string const& selector, std::string const& extra = "")
	{
		return add(kItemTypeSnippet, "{ name = '" + trigger + "'; tabTrigger = '" + trigger + "'; scope = '" + selector + "'; " + extra + " }");
	}

	void commit () { set_index(items); }

	std::vector<item_ptr> items;
	item_ptr _bundle;
};

static std::string const kOffByDefault = "isDisabled = 1; isOffByDefault = 1;";

static item_ptr parser (std::string const& scope)
{
	auto const res = query(kFieldGrammarScope, scope, scope::wildcard, kItemTypeGrammar);
	return res.empty() ? item_ptr() : res.front();
}

static bool has (std::string const& trigger, std::string const& scope)
{
	return !query(kFieldTabTrigger, trigger, scope).empty();
}

static std::string language (std::string const& scope)
{
	auto const languages = bundles::languages();
	language_t const* res = languages->at(scope);
	return res ? res->identifier : "none";
}

void test_same_language ()
{
	fixture_t f;
	f.bundle("SCSS");
	f.grammar("SCSS", "source.css.scss");
	f.bundle("SCSS for VS Code");
	f.grammar("SCSS", "source.scss");
	f.bundle("PHP");
	f.grammar("PHP", "source.php");
	f.grammar("PHP (HTML)", "text.html.php");
	f.bundle("CSS");
	f.grammar("CSS", "source.css");
	f.bundle("Foo 1");
	f.grammar("Foo", "source.foo");
	f.bundle("Foo 2");
	f.grammar("Foo", "source.foo2", "languageScope = 'source.foo';");
	f.bundle("HTML");
	f.grammar("HTML", "text.html.basic");
	f.bundle("ERB");
	f.grammar("ERB", "text.html.erb");
	f.commit();

	auto const languages = bundles::languages();
	OAK_ASSERT_EQ(languages->all().size(), 7);
	OAK_ASSERT_EQ(languages->with_identifier("source.css.scss")->parsers.size(), 2);
	OAK_ASSERT_EQ(languages->with_scope("source.foo2")->identifier, "source.foo");

	OAK_ASSERT_EQ(language("source.css.scss string"), "source.css.scss");
	OAK_ASSERT_EQ(language("source.scss"), "source.css.scss");
	OAK_ASSERT_EQ(language("text.html.erb source.css.embedded.html"), "source.css");
	OAK_ASSERT_EQ(language("text.html.php meta.embedded source.php"), "source.php");
	OAK_ASSERT_EQ(language("text.html.unknown"), "none");
}

void test_scopes_one_bundle_has_for_a_language_are_separate ()
{
	fixture_t f;
	f.bundle("Both");
	auto a = f.grammar("A", "source.css.scss");
	auto b = f.grammar("B", "source.scss");
	f.commit();
	OAK_ASSERT_EQ(bundles::languages()->all().size(), 2);
	OAK_ASSERT(parser("source.css.scss") == a);
	OAK_ASSERT(parser("source.scss") == b);
}

void test_only_one_parser ()
{
	fixture_t f;
	f.bundle("1");
	auto a = f.grammar("A", "source.css.scss");
	f.bundle("2");
	auto b = f.grammar("B", "source.scss", kOffByDefault);
	f.bundle("3");
	auto c = f.grammar("C", "source.css.scss", "isDisabled = 1;"); // in the Bundle Editor
	f.commit();

	auto enabled = [](){ return query(kFieldAny, NULL_STR, scope::wildcard, kItemTypeGrammar, oak::uuid_t(), false); };
	OAK_ASSERT(enabled() == std::vector<item_ptr>{ a });

	set_language_choices({ { "source.css.scss", { b->uuid() } } });
	OAK_ASSERT(enabled() == std::vector<item_ptr>{ b });
	OAK_ASSERT(parser("source.css.scss") == b); // what another grammar includes
	OAK_ASSERT(parser("source.scss") == b);

	set_language_choices({ { "source.css.scss", { c->uuid() } } }); // not switchable
	OAK_ASSERT(enabled() == std::vector<item_ptr>{ a });

	set_language_choices({ { "source.css.scss", { oak::uuid_t() } } });
	OAK_ASSERT(enabled().empty());
	OAK_ASSERT(!parser("source.css.scss"));
}

void test_parser_choice_does_not_depend_on_order ()
{
	fixture_t f;
	f.bundle("1");
	auto a = f.grammar("A", "source.foo");
	f.bundle("2");
	auto b = f.grammar("B", "source.foo");
	f.commit();
	OAK_ASSERT(parser("source.foo") == b); // as without choices

	set_language_choices({ { "source.foo", { a->uuid() } } });
	OAK_ASSERT(parser("source.foo") == a);

	f.bundle("3"); // installed later
	auto c = f.grammar("C", "source.foo");
	f.commit();
	OAK_ASSERT(parser("source.foo") == a);

	std::erase(f.items, a); // uninstalled
	f.commit();
	OAK_ASSERT(parser("source.foo") == c);
}

void test_parser_in_use_stays_in_use ()
{
	fixture_t f;
	f.bundle("1");
	auto a = f.grammar("A", "source.foo");
	f.commit();
	auto record = [](){ set_parsers_used(parsers_used_from_plist(to_plist(languages()->parsers_used()))); };
	record();

	f.bundle("2");
	auto b = f.grammar("B", "source.foo");
	f.commit();
	OAK_ASSERT(parser("source.foo") == a);
	record();
	OAK_ASSERT_EQ(languages()->parsers_used()["source.foo"].size(), 1);

	auto const all = f.items;
	std::erase(f.items, a);
	f.commit();
	OAK_ASSERT(parser("source.foo") == b);
	record();
	f.bundle("3");
	f.grammar("C", "source.foo");
	f.commit();
	OAK_ASSERT(parser("source.foo") == b);

	f.items = all; // installed again
	f.commit();
	OAK_ASSERT(parser("source.foo") == a);

	set_language_choices({ { "source.foo", { b->uuid() } } });
	OAK_ASSERT(parser("source.foo") == b);
	set_language_choices({ { "source.foo", { oak::uuid_t() } } });
	OAK_ASSERT(!parser("source.foo"));
}

void test_parser_off_by_default_is_used_when_alone ()
{
	fixture_t f;
	f.bundle("1");
	auto a = f.grammar("A", "source.foo", kOffByDefault);
	f.commit();
	OAK_ASSERT(parser("source.foo") == a);
}

void test_injections_are_no_parsers ()
{
	fixture_t f;
	f.bundle("1");
	auto a = f.grammar("A", "source.foo");
	f.bundle("2");
	auto b = f.grammar("B", "source.foo.injection", "injectionSelector = 'L:(string & (source.foo, source.bar))';");
	f.bundle("3");
	f.grammar("C", "source.bar");
	f.commit();

	auto const languages = bundles::languages();
	OAK_ASSERT_EQ(languages->all().size(), 2);
	OAK_ASSERT_EQ(languages->plugins(*languages->with_scope("source.foo")).size(), 2);
	OAK_ASSERT(is_on(b, "source.foo"));

	language_choice_t choice;
	choice.parser = a->uuid();
	choice.parts[b->bundle_uuid()][part_t::injections] = false;
	set_language_choices({ { "source.foo", choice } });
	OAK_ASSERT(parser("source.foo") == a);
	OAK_ASSERT(!is_on(b, "source.foo"));
	OAK_ASSERT(is_on(b, "source.bar"));
}

void test_parts_are_switched_for_one_language ()
{
	fixture_t f;
	f.bundle("JavaScript");
	f.grammar("JavaScript", "source.js");
	f.bundle("HTML");
	f.grammar("HTML", "text.html.basic");
	auto bundle = f.bundle("Snippets");
	f.snippet("both", "source.js, text.html");
	f.snippet("js", "source.js - string");
	f.snippet("any", "");
	f.add(kItemTypeCommand, "{ name = 'Run'; tabTrigger = 'run'; scope = 'source.js'; }");
	f.commit();
	OAK_ASSERT(has("both", "source.js"));

	language_choice_t choice;
	choice.parts[bundle->uuid()][part_t::snippets] = false;
	set_language_choices({ { "source.js", choice } });

	OAK_ASSERT(!has("both", "source.js"));
	OAK_ASSERT(!has("js", "source.js"));
	OAK_ASSERT(!has("both", "text.html.basic source.js.embedded.html"));
	OAK_ASSERT(has("both", "text.html.basic"));
	OAK_ASSERT(has("any", "source.js"));
	OAK_ASSERT(has("run", "source.js"));

	// In menus, as it is on for another language
	OAK_ASSERT_EQ(query(kFieldTabTrigger, "both").size(), 1);
	OAK_ASSERT_EQ(query(kFieldTabTrigger, "js").size(), 0);
	OAK_ASSERT_EQ(query(kFieldTabTrigger, "js", scope::wildcard, kItemTypeMost, oak::uuid_t(), true, true).size(), 1);
}

void test_plugins ()
{
	fixture_t f;
	f.bundle("CSS");
	f.grammar("CSS", "source.css");
	f.bundle("HTML");
	f.grammar("HTML", "text.html.basic");
	f.snippet("a", "text.html");
	f.snippet("b", "text.html - text.html.erb");
	f.snippet("c", "source.css - (text.html source)");
	f.snippet("d", "meta.tag - text.html");
	f.bundle("ERB");
	f.grammar("ERB", "text.html.erb");
	f.snippet("e", "source.erb"); // only used inside its language
	f.snippet("f", "text.html.erb.rails");
	f.add(kItemTypeSettings, "{ name = 'Comments'; scope = 'text.html.erb'; settings = { foldingStartMarker = 'x'; }; }");
	f.add(kItemTypeSettings, "{ name = 'Variable'; scope = 'text.html.erb'; hideFromUser = 1; settings = { foldingStartMarker = 'x'; }; }");
	f.commit();

	auto const languages = bundles::languages();
	auto const html = languages->plugins(*languages->with_scope("text.html.basic"));
	OAK_ASSERT_EQ(html.size(), 1);
	OAK_ASSERT_EQ(html[0].parts.at(part_t::snippets).size(), 2);

	auto const erb = languages->plugins(*languages->with_scope("text.html.erb"));
	OAK_ASSERT_EQ(erb.size(), 2);
	OAK_ASSERT_EQ(erb[0].bundle->name(), "ERB");
	OAK_ASSERT_EQ(erb[0].parts.at(part_t::snippets).size(), 2);
	OAK_ASSERT_EQ(erb[0].parts.at(part_t::settings).size(), 1);
	OAK_ASSERT_EQ(erb[1].bundle->name(), "HTML");
	OAK_ASSERT(erb[1].parsers.empty());
}

void test_settings_off_by_default_follow_the_parser ()
{
	fixture_t f;
	f.bundle("1");
	f.grammar("A", "source.foo");
	f.add(kItemTypeSettings, "{ name = 'Own'; scope = 'source.foo'; settings = { foldingStartMarker = 'own'; }; }");
	auto bundle = f.bundle("2");
	auto b = f.grammar("B", "source.foo", kOffByDefault);
	f.add(kItemTypeSettings, "{ name = 'Other'; scope = 'source.foo'; " + kOffByDefault + " settings = { foldingStartMarker = 'other'; }; }");
	f.bundle("3"); // last, so that without a choice it wins
	f.add(kItemTypeSettings, "{ name = 'Last'; scope = 'source.foo'; settings = { foldingStartMarker = 'last'; }; }");
	f.commit();

	auto value = [](){ return plist::get<std::string>(value_for_setting("foldingStartMarker", scope::scope_t("source.foo"))); };
	OAK_ASSERT_EQ(query(kFieldSettingName, "foldingStartMarker", "source.foo", kItemTypeSettings).size(), 2);
	OAK_ASSERT_EQ(value(), "last");

	set_language_choices({ { "source.foo", { b->uuid() } } });
	OAK_ASSERT_EQ(query(kFieldSettingName, "foldingStartMarker", "source.foo", kItemTypeSettings).size(), 3);
	OAK_ASSERT_EQ(value(), "other");

	language_choice_t choice;
	choice.parts[bundle->uuid()][part_t::settings] = true; // without the parser
	set_language_choices({ { "source.foo", choice } });
	OAK_ASSERT_EQ(query(kFieldSettingName, "foldingStartMarker", "source.foo", kItemTypeSettings).size(), 3);
}

void test_choices_are_stored ()
{
	oak::uuid_t const uuid = oak::uuid_t().generate();
	language_choice_t some, none;
	some.parser = uuid;
	some.parts[uuid] = { { part_t::snippets, false }, { part_t::settings, true } };
	none.parser = oak::uuid_t();
	language_choices_t const choices = { { "source.a", some }, { "source.b", none } };
	OAK_ASSERT(language_choices_from_plist(to_plist(choices)) == choices);

	auto junk = plist::get<plist::dictionary_t>(plist::parse_ascii("{ a = 'x'; b = { parser = 'x'; parts = 'x'; }; c = { parts = { x = { snippets = 0; }; }; }; }"));
	OAK_ASSERT(language_choices_from_plist(junk).empty());
}
