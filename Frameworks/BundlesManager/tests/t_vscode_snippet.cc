#include "../src/VSCodeSnippet.h"
#include <regexp/snippet.h>
#include <regexp/format_string.h>
#include <oak/oak.h>
#include <vector>

namespace
{
	struct recorder_t : snippet::run_command_callback_t
	{
		std::vector<std::string> commands;
		std::string run_command (std::string const& cmd) { commands.push_back(cmd); return "result"; }
	};

	static std::string expand (std::string const& body, std::vector<std::string>* commands = nullptr, std::map<std::string, std::string> const& variables = { })
	{
		recorder_t recorder;
		auto res = snippet::parse(vscode::convert_snippet(body), variables, "", text::indent_t(), &recorder).text;
		if(commands)
			*commands = recorder.commands;
		return res;
	}
}

void test_vscode_snippet_syntax ()
{
	OAK_ASSERT_EQ(vscode::convert_snippet("for $1 in ${2:list}:\n\t$0"), "for ${1} in ${2:list}:\n\t${0}");
	OAK_ASSERT_EQ(expand("${1:a ${2:b\\}} c} d"), "a b} c d");
	OAK_ASSERT_EQ(expand("{\\$x \\} \\\\ \\n $"), "{$x } \\ \\n $");
	OAK_ASSERT_EQ(expand("${1|one,two\\,three|}!"), "one!");
	OAK_ASSERT_EQ(expand("${1:abc}${1/(b)/${1:/upcase}/}"), "abcaBc");
	OAK_ASSERT_EQ(expand("${1:a.b}${1/\\./\\//g}"), "a.ba/b");
	OAK_ASSERT_EQ(expand("${1:abc}${1/(z)?abc/${1:?yes:no}/}"), "abcno");
	OAK_ASSERT_EQ(expand("${TM_FILENAME/(.*)\\..+$/$1/}", nullptr, { { "TM_FILENAME", "foo.txt" } }), "foo");
	OAK_ASSERT_EQ(expand("${WORKSPACE_FOLDER}", nullptr, { { "TM_PROJECT_DIRECTORY", "/foo" } }), "/foo");
	OAK_ASSERT_EQ(expand("${FOO:?bar}"), "?bar");
}

void test_vscode_snippet_never_runs_source_text ()
{
	for(std::string const& body : {
		"`touch /tmp/x`",
		"\\`touch /tmp/x\\`",
		"\\\\`touch /tmp/x`",
		"${1:`touch /tmp/x`}",
		"${1:\\`touch /tmp/x\\`}",
		"${FOO:`touch /tmp/x`}",
		"${1|`a`,\\`b\\`|}",
		"${1/`a`/`b`/}",
		"${1/(a/`b`/}",
		"${TM_FILENAME/`a`/\\`b\\`/}",
		"${TM_FILENAME/[/${1:+`a`}/}",
		"${1:${2:`a`",
		"${`a`}",
		"$`a`",
	})
	{
		std::vector<std::string> commands;
		expand(body, &commands);
		OAK_MASSERT(body, commands.empty());
	}

	OAK_ASSERT_EQ(expand("a `b` c"), "a `b` c");
	OAK_ASSERT_EQ(expand("${1|`a`,b|}"), "`a`");

	std::vector<std::string> commands;
	OAK_ASSERT_EQ(expand("$CURRENT_YEAR ${CLIPBOARD:`x`}", &commands), "result result");
	OAK_ASSERT_EQ(commands.size(), 2);
	OAK_ASSERT_EQ(commands.front(), "date +%Y");
	OAK_ASSERT_EQ(commands.back(), "pbpaste");
}

void test_vscode_derived_variables ()
{
	std::set<std::string> variables;
	vscode::convert_snippet("${TM_FILENAME_BASE/(.*)/${1:/pascalcase}/} $TM_FILENAME $1", &variables);
	OAK_ASSERT_EQ(variables.size(), 1);
	OAK_ASSERT_EQ(*variables.begin(), "TM_FILENAME_BASE");

	std::map<std::string, std::string> const env{ { "TM_FILENAME", "a.b.txt" }, { "TM_PROJECT_DIRECTORY", "/foo/bar" } };
	OAK_ASSERT_EQ(format_string::expand(vscode::derived_variable("TM_FILENAME_BASE"), env), "a.b");
	OAK_ASSERT_EQ(format_string::expand(vscode::derived_variable("WORKSPACE_NAME"), env), "bar");
}
