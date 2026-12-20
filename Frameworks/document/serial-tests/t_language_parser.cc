#include <buffer/buffer.h>
#include <file/type.h>
#include <plist/ascii.h>

using namespace bundles;

// The word ‘foo’ in a document gets the scope of the grammar that matched it
struct fixture_t
{
	~fixture_t () { set_language_choices({ }); }

	item_ptr add (kind_t kind, std::string const& plist)
	{
		if(kind == kItemTypeBundle)
			_bundle = item_ptr();
		auto item = std::make_shared<item_t>(oak::uuid_t().generate(), _bundle, kind);
		item->set_plist(plist::get<plist::dictionary_t>(plist::parse_ascii(plist)));
		items.push_back(item);
		return kind == kItemTypeBundle ? _bundle = item : item;
	}

	item_ptr grammar (std::string const& name, std::string const& scope, std::string const& extra = "")
	{
		add(kItemTypeBundle, "{ name = '" + name + "'; }");
		return add(kItemTypeGrammar, "{ name = '" + name + "'; scopeName = '" + scope + "'; patterns = ( { match = 'foo'; name = 'by." + name + "'; } ); " + extra + " }");
	}

	std::vector<item_ptr> items;
	item_ptr _bundle;
};

static std::string scope_of (ng::buffer_t& buffer, size_t index)
{
	buffer.bump_revision();
	buffer.wait_for_repair();
	return to_s(buffer.scope(index).right);
}

static void choose (std::string const& language, oak::uuid_t const& parser)
{
	set_language_choices({ { language, { parser } } });
}

void test_open_documents_use_the_chosen_parser ()
{
	fixture_t f;
	auto a = f.grammar("a", "source.css.scss");
	auto b = f.grammar("b", "source.scss", "isDisabled = 1; isOffByDefault = 1;");
	set_index(f.items);

	ng::buffer_t buffer("foo\n");
	buffer.set_grammar(a);
	OAK_ASSERT_EQ(scope_of(buffer, 1), "source.css.scss by.a");

	choose("source.css.scss", b->uuid());
	OAK_ASSERT_EQ(scope_of(buffer, 1), "source.scss by.b");
	choose("source.css.scss", a->uuid());
	OAK_ASSERT_EQ(scope_of(buffer, 1), "source.css.scss by.a");

	choose("source.css.scss", oak::uuid_t()); // stays as it is
	OAK_ASSERT_EQ(scope_of(buffer, 1), "source.css.scss by.a");

	set_language_choices({ });
	std::erase(f.items, a); // uninstalled
	set_index(f.items);
	OAK_ASSERT_EQ(scope_of(buffer, 1), "source.scss by.b");
}

void test_includes_use_the_chosen_parser ()
{
	fixture_t f;
	auto a = f.grammar("a", "source.css.scss");
	auto b = f.grammar("b", "source.scss", "isDisabled = 1; isOffByDefault = 1;");
	f.add(kItemTypeBundle, "{ name = 'HTML'; }");
	auto html = f.add(kItemTypeGrammar, "{ name = 'HTML'; scopeName = 'text.html'; patterns = ( { begin = '<'; end = '>'; patterns = ( { include = 'source.css.scss'; } ); } ); }");
	set_index(f.items);

	ng::buffer_t buffer("<foo>\n");
	buffer.set_grammar(html);
	OAK_ASSERT_EQ(scope_of(buffer, 2), "text.html by.a");
	choose("source.css.scss", b->uuid());
	OAK_ASSERT_EQ(scope_of(buffer, 2), "text.html by.b");
	choose("source.css.scss", oak::uuid_t());
	OAK_ASSERT_EQ(scope_of(buffer, 2), "text.html");
}

void test_injections_are_switched_by_language ()
{
	fixture_t f;
	auto a = f.grammar("a", "source.a");
	auto c = f.grammar("c", "source.c");
	auto injection = f.grammar("injected", "injection", "injectionSelector = 'L:(source.a, source.c)';");
	set_index(f.items);

	ng::buffer_t first("foo\n"), second("foo\n");
	first.set_grammar(a);
	second.set_grammar(c);
	OAK_ASSERT_EQ(scope_of(first, 1), "source.a by.injected");

	language_choice_t choice;
	choice.parts[injection->bundle_uuid()][part_t::injections] = false;
	set_language_choices({ { "source.a", choice } });
	OAK_ASSERT_EQ(scope_of(first, 1), "source.a by.a");
	OAK_ASSERT_EQ(scope_of(second, 1), "source.c by.injected");
}

void test_files_are_recognized_with_any_parser ()
{
	fixture_t f;
	auto a = f.grammar("a", "source.css.scss", "fileTypes = ( 'scss' );");
	auto b = f.grammar("b", "source.scss", "fileTypes = ( 'scss', 'scss2' ); isDisabled = 1; isOffByDefault = 1;");
	set_index(f.items);

	OAK_ASSERT_EQ(file::type_from_path("/x.scss"), "source.css.scss");
	OAK_ASSERT_EQ(file::type_from_path("/x.scss2"), "source.css.scss");
	choose("source.css.scss", b->uuid());
	OAK_ASSERT_EQ(file::type_from_path("/x.scss"), "source.scss");
	choose("source.css.scss", oak::uuid_t());
	OAK_ASSERT_EQ(file::type_from_path("/x.scss"), NULL_STR);
}
