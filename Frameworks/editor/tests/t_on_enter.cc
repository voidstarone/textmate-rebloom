#include <editor/editor.h>
#include <editor/on_enter.h>
#include <test/bundle_index.h>
#include <undo/undo.h>

// The bundle index is global and tests run in parallel, so it is the same for all of them.
static bundles::item_ptr GrammarItem (std::string const& name)
{
	static std::map<std::string, bundles::item_ptr> const grammars = []{
		test::bundle_index_t index;
		std::map<std::string, bundles::item_ptr> res;
		res["foo"]   = index.add(bundles::kItemTypeGrammar, "{ name = 'Foo'; scopeName = 'source.foo'; patterns = ( { begin = '<%'; end = '%>'; name = 'source.plain'; } ); }");
		res["plain"] = index.add(bundles::kItemTypeGrammar, "{ name = 'Plain'; scopeName = 'source.plain'; patterns = ( ); }");
		index.add(bundles::kItemTypeSettings, "{ name = 'Indent'; scope = 'source'; settings = { increaseIndentPattern = '\\{$'; decreaseIndentPattern = '^\\s*\\}'; }; }");
		index.add(bundles::kItemTypeSettings, "{ name = 'Disabled'; scope = 'source.plain'; settings = { onEnterRules = ( ); }; }");
		index.add(bundles::kItemTypeSettings, "{ name = 'Rules'; scope = 'source.foo'; settings = { onEnterRules = ("
			"{ beforeText = '^\\s*///';              action = { indent = none; appendText = '/// '; }; },"
			"{ beforeText = '^\\s*//\\s*\\S';        afterText = '^(?!\\s*$)'; action = { indent = none; appendText = '// '; }; },"
			"{ beforeText = '^\\s*/\\*\\*(?!.*\\*/)'; afterText = '^\\s*\\*/$'; action = { indent = indentOutdent; appendText = ' * '; }; },"
			"{ beforeText = '^\\s*\\*/$';            action = { indent = none; removeText = 1; }; },"
			"{ beforeText = ':$';                    action = { indent = indent; }; },"
			"{ beforeText = '^\\s+\\w';              previousLineText = '^\\s*if\\b.*\\)$'; action = { indent = outdent; }; },"
			"{ beforeText = '\\($';                  afterText = '^\\)'; action = { indent = indentOutdent; }; },"
		"); }; }");
		index.commit();
		return res;
	}();
	return grammars.at(name);
}

struct fixture_t
{
	// Carets are given as ‘|’
	fixture_t (std::string str, std::string const& grammar = "foo", text::indent_t const& indent = text::indent_t(3)) : editor(buffer), undo_manager(buffer)
	{
		ng::ranges_t carets;
		for(size_t i; (i = str.find('|')) != std::string::npos; )
		{
			str.erase(i, 1);
			carets.push_back(ng::index_t(i));
		}
		buffer.set_grammar(GrammarItem(grammar));
		buffer.indent() = indent;
		buffer.insert(0, str);
		buffer.wait_for_repair();
		editor.set_selections(carets.empty() ? ng::ranges_t(0) : carets);
	}

	std::string str ()
	{
		std::string res = editor.as_string();
		ng::ranges_t const ranges = editor.ranges().sorted();
		for(size_t i = ranges.size(); i-- > 0; )
			res.insert((ranges.begin() + i)->max().index, "|");
		return res;
	}

	fixture_t& enter ()
	{
		undo_manager.begin_undo_group(editor.ranges());
		editor.perform(ng::kInsertNewline);
		undo_manager.end_undo_group(editor.ranges());
		buffer.wait_for_repair();
		return *this;
	}

	ng::buffer_t buffer;
	ng::editor_t editor;
	ng::undo_manager_t undo_manager;
};

static std::string Enter (std::string const& str, std::string const& grammar = "foo", text::indent_t const& indent = text::indent_t(3))
{
	return fixture_t(str, grammar, indent).enter().str();
}

void test_on_enter_actions ()
{
	OAK_ASSERT_EQ(Enter("\t/// foo|"),             "\t/// foo\n\t/// |");
	OAK_ASSERT_EQ(Enter("/// a {|"),               "/// a {\n/// |");        // not changed by the indent patterns
	OAK_ASSERT_EQ(Enter("\tfoo:|"),                "\tfoo:\n\t\t|");
	OAK_ASSERT_EQ(Enter("\tif (x)\n\t\tfoo;|"),    "\tif (x)\n\t\tfoo;\n\t|");
	OAK_ASSERT_EQ(Enter("\t/** foo\n\t */|"),      "\t/** foo\n\t */\n\t|");
	OAK_ASSERT_EQ(Enter("\tfoo(|)\nbar"),          "\tfoo(\n\t\t|\n\t)\nbar");
	OAK_ASSERT_EQ(Enter("\t/**|*/\n"),             "\t/**\n\t * |\n\t*/\n");
}

void test_on_enter_conditions ()
{
	OAK_ASSERT_EQ(Enter("\t// foo|"),              "\t// foo\n\t|");         // ‘afterText’ does not match
	OAK_ASSERT_EQ(Enter("\t// foo|bar\nx"),        "\t// foo\n\t// |bar\nx");
	OAK_ASSERT_EQ(Enter("x\n\t\tfoo;|"),           "x\n\t\tfoo;\n\t\t|");    // ‘previousLineText’ does not match
	OAK_ASSERT_EQ(Enter("\t\tfoo;|"),              "\t\tfoo;\n\t\t|");       // no previous line
}

void test_on_enter_without_matching_rule ()
{
	OAK_ASSERT_EQ(Enter("\tfoo {|"),               "\tfoo {\n\t\t|");
	OAK_ASSERT_EQ(Enter("\tfoo {|", "plain"),      "\tfoo {\n\t\t|");
	OAK_ASSERT_EQ(Enter("/// foo|", "plain"),      "/// foo\n|");
	OAK_ASSERT_EQ(Enter("|/// foo"),               "\n|/// foo");
}

void test_on_enter_in_embedded_language ()
{
	OAK_ASSERT_EQ(Enter("<%\n/// foo|\n%>"),       "<%\n/// foo\n|\n%>");
	OAK_ASSERT_EQ(Enter("<%\n%>\n/// foo|"),       "<%\n%>\n/// foo\n/// |");
}

void test_on_enter_soft_tabs_and_indent_size ()
{
	OAK_ASSERT_EQ(Enter("  foo(|)", "foo", text::indent_t(2, SIZE_T_MAX, true)),  "  foo(\n    |\n  )");
	OAK_ASSERT_EQ(Enter("    foo:|", "foo", text::indent_t(8, 4, false, false)),  "    foo:\n\t|");
	OAK_ASSERT_EQ(Enter("\tfoo:|", "foo", text::indent_t(8, 4, false, false)),    "\tfoo:\n\t    |");
}

void test_on_enter_multiple_carets ()
{
	OAK_ASSERT_EQ(Enter("/// a|\nfoo(|)\nb|\n"),   "/// a\n/// |\nfoo(\n\t|\n)\nb\n|\n");
}

void test_on_enter_selection ()
{
	fixture_t f("/// foo bar\n/// fud");
	f.editor.set_selections(ng::range_t(16, 7)); // reversed, and spans lines
	OAK_ASSERT_EQ(f.enter().str(), "/// foo\n/// |fud");
}

void test_on_enter_column_selection ()
{
	fixture_t f("/// foo\n/// bar\n");
	f.editor.set_selections(ng::range_t(4, 13, true));
	OAK_ASSERT_EQ(f.enter().str(), "/// \n/// |oo\n/// \n/// |ar\n");
}

void test_on_enter_undo_is_one_step ()
{
	fixture_t f("/// a|\nfoo(|)");
	f.enter();
	OAK_ASSERT_EQ(f.str(), "/// a\n/// |\nfoo(\n\t|\n)");
	f.editor.set_selections(f.undo_manager.undo());
	OAK_ASSERT_EQ(f.str(), "/// a|\nfoo(|)");
	OAK_ASSERT_EQ(f.editor.as_string(), "/// a\nfoo()");
	f.editor.set_selections(f.undo_manager.redo());
	OAK_ASSERT_EQ(f.str(), "/// a\n/// |\nfoo(\n\t|\n)");
}

void test_on_enter_in_macro ()
{
	fixture_t f("/// a|");
	auto const macro = plist::get<plist::dictionary_t>(plist::parse("{ commands = ( { command = 'insertNewline:'; }, { command = 'insertText:'; argument = 'b'; } ); }"));
	f.editor.macro_dispatch(macro, { }, [](bundle_command_t const&, ng::buffer_api_t const&, ng::ranges_t const&, std::map<std::string, std::string> const&){ });
	OAK_ASSERT_EQ(f.str(), "/// a\n/// b|");
}

void test_on_enter_in_snippet ()
{
	fixture_t f("|");
	f.editor.snippet_dispatch(plist::get<plist::dictionary_t>(plist::parse("{ content = \"/// ${1:a}\\n$0\"; }")), { });
	f.buffer.wait_for_repair();
	f.editor.insert("b");
	OAK_ASSERT_EQ(f.enter().str(), "/// b\n/// |\n");
}

static std::string Type (std::string const& str, size_t returns, std::string const& text, std::string const& grammar = "foo")
{
	fixture_t f(str, grammar);
	while(returns--)
		f.enter();
	f.editor.insert_with_pairing(text, ng::kIndentCorrectAlways, true);
	return f.str();
}

void test_on_enter_typing_keeps_indent_of_rule ()
{
	OAK_ASSERT_EQ(Type("\tfoo:|", 1, "x"),         "\tfoo:\n\t\tx|");
	OAK_ASSERT_EQ(Type("\tfoo:|", 2, "x"),         "\tfoo:\n\t\t\n\t\tx|");
	OAK_ASSERT_EQ(Type("\tfoo(|)", 1, "x"),        "\tfoo(\n\t\tx|\n\t)");
}

void test_on_enter_typing_corrects_indent_without_rule ()
{
	OAK_ASSERT_EQ(Type("{\n|", 0, "x"),            "{\n\tx|");
	OAK_ASSERT_EQ(Type("\t{|", 1, "}"),            "\t{\n\t}|");
	OAK_ASSERT_EQ(Type("\tfoo:\n\t\t\t|", 0, "x"), "\tfoo:\n\tx|");    // not the indent of the rule
	OAK_ASSERT_EQ(Type("\tfoo:\n\t\t|", 0, "x", "plain"), "\tfoo:\n\tx|");
}

void test_on_enter_malformed_rules ()
{
	auto apply = [](std::string const& rules) {
		return on_enter::insertion_for_rules(plist::parse(rules), { "", "foo", "" }, text::indent_t(3));
	};
	OAK_ASSERT(!apply("foo"));
	OAK_ASSERT(!apply("( foo, { }, ( ) )"));
	OAK_ASSERT(!apply("( { action = { indent = none; }; } )"));
	OAK_ASSERT(!apply("( { beforeText = foo; } )"));
	OAK_ASSERT(!apply("( { beforeText = foo; action = { indent = other; }; } )"));
	OAK_ASSERT(!apply("( { beforeText = '(foo'; action = { indent = none; }; } )"));
	OAK_ASSERT(!apply("( { beforeText = foo; afterText = '('; action = { indent = none; }; } )"));
	OAK_ASSERT(!apply("( { beforeText = foo; afterText = ( ); action = { indent = none; }; } )"));
	// A string, as numbers are in hand-written property lists, and more than there is
	OAK_ASSERT_EQ(apply("( { beforeText = foo; action = { indent = outdent; removeText = '9'; appendText = x; }; } )")->text, "\nx");
	OAK_ASSERT_EQ(apply("( { beforeText = foo; action = { indent = none; removeText = '-1'; }; } )")->text, "\n");
}
