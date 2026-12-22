#import "../src/VSCodeExtension.h"
#import <bundles/bundles.h>
#import <bundles/load.h>
#import <plist/ascii.h>
#import <parse/grammar.h>
#import <parse/parse.h>
#import <theme/theme.h>
#import <regexp/regexp.h>
#import <ns/ns.h>
#import <test/jail.h>

// Tests run in parallel, and the bundle index is global.
static void WithBundles (std::vector<std::string> const& paths, void(^block)())
{
	dispatch_sync(dispatch_get_main_queue(), ^{
		plist::cache_t cache;
		auto index = create_bundle_index(paths, cache);
		bundles::set_index(index.first, index.second);
		block();
		bundles::set_index({ });
	});
}

static std::string ScopeAt (std::string const& fileType, std::string const& line, size_t column)
{
	auto const items = bundles::query(bundles::kFieldGrammarScope, fileType, scope::wildcard, bundles::kItemTypeGrammar);
	if(items.empty())
		return "no grammar";
	auto const grammar = parse::parse_grammar(items.front());
	std::map<size_t, scope::scope_t> scopes;
	parse::parse(line.data(), line.data() + line.size(), grammar->seed(), scopes, true);
	auto it = scopes.upper_bound(column);
	return it == scopes.begin() ? "no scope" : to_s((--it)->second);
}

// No raw strings with several lines: gen_test adds #line directives to them.
static void CreateExtension (test::jail_t& jail)
{
	jail.set_content("ext/package.json", 
		R"JSON({)JSON"
		R"JSON(// comments and trailing commas are allowed)JSON" "\n"
		R"JSON("name": "Foo", "publisher": "Test", "version": "1.0", "displayName": "%name%", "engines": { "vscode": "*" }, "main": "./main.js",)JSON"
		R"JSON("contributes": {)JSON"
		R"JSON("commands": [ { "command": "a" }, { "command": "b" } ],)JSON"
		R"JSON("languages": [)JSON"
		R"JSON({ "id": "foo", "aliases": [ "Foo Script" ], "extensions": [ ".foo" ], "filenames": [ "Foofile" ], "filenamePatterns": [ "*.foo.in", "a*b" ], "configuration": "./lang.json" },)JSON"
		R"JSON({ "id": "foo", "extensions": [ ".foo2" ], "firstLine": "^#!.*\\bfoo\\b" },)JSON"
		R"JSON(],)JSON"
		R"JSON("grammars": [)JSON"
		R"JSON({ "language": "foo", "scopeName": "source.foo", "path": "./foo.json" },)JSON"
		R"JSON({ "scopeName": "inject.foo", "path": "./inject.json", "injectTo": [ "source.foo" ] },)JSON"
		R"JSON({ "scopeName": "source.evil", "path": "../outside.json" },)JSON"
		R"JSON(],)JSON"
		R"JSON("snippets": [ { "language": "foo", "path": "./snippets.json" }, { "language": "cpp", "path": "./snippets.json" } ],)JSON"
		R"JSON("themes": [ { "label": "Foo Dark", "uiTheme": "vs-dark", "path": "./themes/dark.json" } ],)JSON"
		R"JSON(},)JSON"
		R"JSON(})JSON");
	jail.set_content("ext/package.nls.json", R"JSON({ "name": "Foo Language" })JSON");
	jail.set_content("outside.json", R"JSON({ "patterns": [] })JSON");
	jail.set_content("ext/foo.json", 
		R"JSON({)JSON"
		R"JSON("scopeName": "ignored", "name": "ignored", "fileTypes": [ "txt" ], "extra": null,)JSON"
		R"JSON("patterns": [ { "match": "#.*", "name": "comment.line.foo" }, { "match": "'[^']*'", "name": "string.foo" }, { "match": "(?<bad", "name": "invalid" }, { "match": "x[0-9]{2,0}", "name": "constant.foo" }, { "match": "(?<=\\blet\\s+)[a-z]+", "name": "variable.foo" } ])JSON"
		R"JSON(})JSON");
	jail.set_content("ext/inject.json", R"JSON({ "injectionSelector": "L:source - (comment, string)", "patterns": [ { "match": "TODO", "name": "keyword.todo" } ] })JSON");
	jail.set_content("ext/lang.json", 
		R"JSON({)JSON"
		R"JSON("comments": { "lineComment": "//", "blockComment": [ "(*", "*)" ] },)JSON"
		R"JSON("brackets": [ [ "{", "}" ], [ "(", ")" ] ],)JSON"
		R"JSON("autoClosingPairs": [ [ "{", "}" ], { "open": "'", "close": "'", "notIn": [ "string" ] } ],)JSON"
		R"JSON("indentationRules": { "increaseIndentPattern": "\\{$", "decreaseIndentPattern": { "pattern": "^\\s*end", "flags": "i" }, "indentNextLinePattern": "(" },)JSON"
		R"JSON("onEnterRules": [)JSON"
		R"JSON({ "beforeText": "^\\s*///", "action": { "indent": "none", "appendText": "/// " } },)JSON"
		R"JSON({ "beforeText": { "pattern": "^begin$", "flags": "i" }, "afterText": { "pattern": "^end[\\w-.]*" }, "previousLineText": null, "action": { "indent": "indentOutdent", "removeText": 1 } },)JSON"
		R"JSON({ "beforeText": "x", "afterText": "[a", "action": { "indent": "none" } },)JSON" // not valid, and without it the rule would always apply
		R"JSON({ "beforeText": "(", "action": { "indent": "none" } }, { "action": { "indent": "none" } }, { "beforeText": "x", "action": { "indent": "up" } }, { "beforeText": "x" }, 3)JSON"
		R"JSON(])JSON"
		R"JSON(})JSON");
	jail.set_content("ext/snippets.json", 
		R"JSON({)JSON"
		R"JSON("Loop": { "prefix": [ "for", "loop" ], "body": [ "for $1 {", "\t$0", "}" ] },)JSON"
		R"JSON("Group": { "Nested": { "prefix": "name", "body": "$TM_FILENAME_BASE `x`", "scope": "python" } },)JSON"
		R"JSON("Broken": 3)JSON"
		R"JSON(})JSON");
	jail.set_content("ext/themes/base.json", R"JSON({ "colors": { "editor.background": "#010203" }, "tokenColors": [ { "scope": "comment", "settings": { "foreground": "#111111", "fontStyle": "italic" } } ] })JSON");
	jail.set_content("ext/themes/dark.json", R"JSON({ "include": "./base.json", "colors": { "editor.foreground": "#FFEEDD", "editor.selectionBackground": null }, "tokenColors": [ { "scope": [ "string", "constant" ], "settings": { "foreground": "#222222", "fontStyle": "" } } ] })JSON");
}

static VSCodeExtension* Open (test::jail_t& jail)
{
	NSError* error;
	VSCodeExtension* extension = [VSCodeExtension extensionWithFolder:to_ns(jail.path("ext")) error:&error];
	OAK_MASSERT(to_s(error.localizedDescription), extension != nil);
	return extension;
}

static VSCodeConversion* Convert (test::jail_t& jail, NSDictionary* providers = @{ })
{
	NSError* error;
	VSCodeConversion* conversion = [Open(jail) writeBundleToPath:to_ns(jail.path("Bundles/foo.tmbundle")) scopeProviders:providers error:&error];
	OAK_MASSERT(to_s(error.localizedDescription), conversion != nil);
	return conversion;
}

void test_vscode_extension_summary ()
{
	test::jail_t jail;
	CreateExtension(jail);

	VSCodeExtension* extension = Open(jail);
	OAK_ASSERT([extension.identifier isEqualToString:@"test.foo"]);
	OAK_ASSERT([extension.name isEqualToString:@"Foo Language"]);
	OAK_ASSERT([extension.unsupportedContributions isEqualToArray:(@[ @"extension code", @"2 commands" ])]);

	VSCodeConversion* conversion = Convert(jail);
	OAK_ASSERT_EQ(conversion.grammarCount, 2);
	OAK_ASSERT_EQ(conversion.settingsCount, 1);
	OAK_ASSERT_EQ(conversion.snippetCount, 2);
	OAK_ASSERT_EQ(conversion.themeCount, 1);
	OAK_ASSERT_EQ(conversion.disabledScopes.count, 0);
	OAK_ASSERT_EQ(conversion.problems.count, 3); // the bad pattern, the “on enter” rules, and the file outside of the extension
}

void test_vscode_extension_is_rejected ()
{
	test::jail_t jail;
	NSError* error;
	OAK_ASSERT(![VSCodeExtension extensionWithFolder:to_ns(jail.path("missing")) error:&error]);
	OAK_ASSERT(error != nil);
	jail.set_content("npm/package.json", R"JSON({ "name": "foo" })JSON");
	OAK_ASSERT(![VSCodeExtension extensionWithFolder:to_ns(jail.path("npm")) error:nil]);
}

void test_vscode_extension_survives_wrong_types ()
{
	test::jail_t jail;
	jail.set_content("ext/package.json", 
		R"JSON({ "name": "foo", "publisher": 1, "version": [], "engines": { "vscode": 1 }, "contributes": {)JSON"
		R"JSON("languages": [ 1, { "id": 2 }, { "id": "a", "aliases": { }, "extensions": 3, "configuration": [] } ], "grammars": { "a": 1 }, "commands": "x",)JSON"
		R"JSON("snippets": [ null, { "path": 1 }, { "path": "package.json", "language": 4 } ], "themes": [ { }, { "label": 1, "path": "package.json", "uiTheme": 2 } ] } })JSON");
	OAK_ASSERT(Convert(jail) != nil);
}

void test_vscode_grammar ()
{
	test::jail_t jail;
	CreateExtension(jail);
	Convert(jail);
	std::string const path = jail.path("Bundles");
	WithBundles({ path }, ^{
		auto const grammar = bundles::query(bundles::kFieldGrammarScope, "source.foo", scope::wildcard, bundles::kItemTypeGrammar).front();
		OAK_ASSERT_EQ(grammar->name(), "Foo Script");
		OAK_ASSERT((grammar->values_for_field(bundles::kFieldGrammarExtension) == std::vector<std::string>{ "foo", "foo2", "Foofile", "foo.in" }));
		OAK_ASSERT_EQ(grammar->value_for_field(bundles::kFieldGrammarFirstLineMatch), "^#!.*\\bfoo\\b");

		OAK_ASSERT_EQ(ScopeAt("source.foo", "TODO 'TODO' # TODO\n", 0), "source.foo keyword.todo");
		OAK_ASSERT_EQ(ScopeAt("source.foo", "TODO 'TODO' # TODO\n", 7), "source.foo string.foo");
		OAK_ASSERT_EQ(ScopeAt("source.foo", "x123\n", 2), "source.foo constant.foo");
		OAK_ASSERT_EQ(ScopeAt("source.foo", "x123\n", 3), "source.foo");
		OAK_ASSERT_EQ(ScopeAt("source.foo", "let  abc\n", 5), "source.foo variable.foo"); // look-behind of variable length
		OAK_ASSERT_EQ(ScopeAt("source.foo", "set  abc\n", 5), "source.foo");
	});
}

void test_vscode_settings ()
{
	test::jail_t jail;
	CreateExtension(jail);
	Convert(jail);
	std::string const path = jail.path("Bundles");
	WithBundles({ path }, ^{
		auto variables = bundles::scope_variables({ }, "source.foo");
		OAK_ASSERT_EQ(variables["TM_COMMENT_START"], "// ");
		OAK_ASSERT_EQ(variables["TM_COMMENT_START_2"], "(* ");
		OAK_ASSERT_EQ(variables["TM_COMMENT_END_2"], " *)");
		OAK_ASSERT_EQ(plist::get<std::string>(bundles::value_for_setting("decreaseIndentPattern", "source.foo")), "(?i)^\\s*end");
		OAK_ASSERT(plist::equal(bundles::value_for_setting("indentNextLinePattern", "source.foo"), plist::any_t())); // not valid
		OAK_ASSERT_EQ(plist::get<plist::array_t>(bundles::value_for_setting("smartTypingPairs", "source.foo")).size(), 2);
		OAK_ASSERT_EQ(plist::get<plist::array_t>(bundles::value_for_setting("smartTypingPairs", "source.foo string.foo")).size(), 1);
		OAK_ASSERT_EQ(plist::get<plist::array_t>(bundles::value_for_setting("highlightPairs", "source.foo")).size(), 2);

		regexp::pattern_t const start = plist::get<std::string>(bundles::value_for_setting("foldingStartMarker", "source.foo"));
		regexp::pattern_t const stop  = plist::get<std::string>(bundles::value_for_setting("foldingStopMarker", "source.foo"));
		OAK_ASSERT(regexp::search(start, "if x { // comment"));
		OAK_ASSERT(!regexp::search(start, "if x { y }"));
		OAK_ASSERT(regexp::search(stop, "\t}"));
	});
}

void test_vscode_on_enter_rules ()
{
	test::jail_t jail;
	CreateExtension(jail);
	Convert(jail);
	std::string const path = jail.path("Bundles");
	WithBundles({ path }, ^{
		plist::any_t const expected = plist::parse_ascii("("
			"{ beforeText = '^\\s*///'; action = { indent = none; appendText = '/// '; }; },"
			"{ beforeText = '(?i)^begin$'; afterText = '^end[\\w\\-.]*'; action = { indent = indentOutdent; removeText = 1; }; },"
		")");
		OAK_ASSERT_EQ(to_s(bundles::value_for_setting("onEnterRules", "source.foo")), to_s(expected));
	});
}

void test_vscode_snippets ()
{
	test::jail_t jail;
	CreateExtension(jail);
	Convert(jail);
	std::string const path = jail.path("Bundles");
	WithBundles({ path }, ^{
		for(std::string const& trigger : { "for", "loop" })
		{
			OAK_ASSERT_EQ(bundles::query(bundles::kFieldTabTrigger, trigger, "source.foo").size(), 1);
			OAK_ASSERT_EQ(bundles::query(bundles::kFieldTabTrigger, trigger, "source.c++").size(), 1);
			OAK_ASSERT_EQ(bundles::query(bundles::kFieldTabTrigger, trigger, "source.python").size(), 0);
		}
		OAK_ASSERT_EQ(bundles::query(bundles::kFieldTabTrigger, "name", "source.python").size(), 1);
		OAK_ASSERT_EQ(bundles::scope_variables({ { "TM_FILENAME", "a.py" } }, "source.python")["TM_FILENAME_BASE"], "a");

		auto const bundle = bundles::query(bundles::kFieldName, "Foo Language", scope::wildcard, bundles::kItemTypeBundle).front();
		OAK_ASSERT_EQ(bundle->menu().size(), 3);
	});
}

void test_vscode_theme ()
{
	test::jail_t jail;
	CreateExtension(jail);
	Convert(jail);
	std::string const path = jail.path("Bundles");
	WithBundles({ path }, ^{
		auto const item = bundles::query(bundles::kFieldName, "Foo Dark", scope::wildcard, bundles::kItemTypeTheme).front();
		OAK_ASSERT_EQ(item->value_for_field(bundles::kFieldSemanticClass), "theme.dark.vscode");

		auto const theme = std::make_shared<theme_t>(item, "Menlo", 12, false);
		OAK_ASSERT(theme->is_dark());
		CGFloat const* background = CGColorGetComponents(theme->background());
		OAK_ASSERT_EQ(round(background[0]*255), 1);
		OAK_ASSERT_EQ(round(background[2]*255), 3);
		OAK_ASSERT_EQ(round(CGColorGetComponents(theme->foreground())[1]*255), 0xEE);
		OAK_ASSERT_EQ(round(CGColorGetComponents(theme->styles_for_scope("source.foo comment.line").foreground())[0]*255), 0x11);
		OAK_ASSERT_EQ(round(CGColorGetComponents(theme->styles_for_scope("source.foo constant.x").foreground())[0]*255), 0x22);
	});
}

void test_vscode_grammar_with_scope_in_use ()
{
	test::jail_t jail;
	CreateExtension(jail);

	VSCodeExtension* extension = Open(jail);
	OAK_ASSERT_EQ(Convert(jail, @{ @"source.foo": [NSSet setWithObject:extension.bundleIdentifier] }).disabledScopes.count, 0); // installed again

	test::jail_t other;
	CreateExtension(other);
	VSCodeConversion* conversion = Convert(other, @{ @"source.foo": [NSSet setWithObject:NSUUID.UUID] });
	OAK_ASSERT([conversion.disabledScopes isEqualToArray:@[ @"source.foo" ]]);
	OAK_ASSERT_EQ(conversion.settingsCount, 1);

	NSString* native = to_ns(other.path("Bundles/native.tmbundle"));
	[NSFileManager.defaultManager createDirectoryAtPath:[native stringByAppendingPathComponent:@"Syntaxes"] withIntermediateDirectories:YES attributes:nil error:nil];
	[@{ @"name": @"Native", @"uuid": NSUUID.UUID.UUIDString } writeToFile:[native stringByAppendingPathComponent:@"info.plist"] atomically:YES];
	[@{ @"name": @"Native", @"uuid": NSUUID.UUID.UUIDString, @"scopeName": @"source.foo", @"patterns": @[ ] } writeToFile:[native stringByAppendingPathComponent:@"Syntaxes/Foo.tmLanguage"] atomically:YES];

	std::string const path = other.path("Bundles");
	WithBundles({ path }, ^{
		auto const languages = bundles::languages();
		bundles::language_t const* language = languages->with_scope("source.foo");
		OAK_ASSERT_EQ(language->parsers.size(), 2);
		OAK_ASSERT_EQ(language->name, "Native");
		OAK_ASSERT_EQ(language->parser->name(), "Native");
		OAK_ASSERT(bundles::query(bundles::kFieldSettingName, "shellVariables", "source.foo", bundles::kItemTypeSettings).empty());

		auto extension = language->parsers[0]->name() == "Native" ? language->parsers[1] : language->parsers[0];
		bundles::set_language_choices({ { "source.foo", { extension->uuid() } } });
		OAK_ASSERT(bundles::query(bundles::kFieldGrammarScope, "source.foo", scope::wildcard, bundles::kItemTypeGrammar) == std::vector<bundles::item_ptr>{ extension });
		OAK_ASSERT(!bundles::query(bundles::kFieldSettingName, "shellVariables", "source.foo", bundles::kItemTypeSettings).empty());
		bundles::set_language_choices({ });
	});
}

void test_vscode_grammar_with_other_scope_for_the_language ()
{
	test::jail_t jail;
	jail.set_content("ext/package.json", "{ \"name\": \"Scss\", \"publisher\": \"Test\", \"engines\": { \"vscode\": \"*\" }, \"contributes\": { "
		"\"languages\": [ { \"id\": \"scss\", \"extensions\": [ \".scss\" ] }, { \"id\": \"bar\" }, { \"id\": \"baz\" } ], "
		"\"grammars\": [ { \"language\": \"scss\", \"scopeName\": \"source.my-scss\", \"path\": \"g.json\" }, "
		"{ \"language\": \"bar\", \"scopeName\": \"source.shared\", \"path\": \"g.json\" }, { \"language\": \"baz\", \"scopeName\": \"source.shared\", \"path\": \"g.json\" } ] } }");
	jail.set_content("ext/g.json", "{ \"scopeName\": \"x\", \"patterns\": [ ] }");

	VSCodeConversion* conversion = Convert(jail, @{ @"source.css.scss": [NSSet setWithObject:NSUUID.UUID], @"source.bar": [NSSet setWithObject:NSUUID.UUID] });
	OAK_ASSERT([conversion.disabledScopes isEqualToArray:@[ @"source.my-scss" ]]);
	OAK_ASSERT([conversion.scopes isEqualToArray:@[ @"source.shared" ]]); // neither of its languages

	std::string const path = jail.path("Bundles");
	WithBundles({ path }, ^{
		auto const languages = bundles::languages();
		OAK_ASSERT_EQ(languages->with_scope("source.my-scss")->identifier, "source.css.scss");
		OAK_ASSERT_EQ(languages->with_scope("source.shared")->identifier, "source.shared");
		OAK_ASSERT(languages->with_scope("source.my-scss")->parser != nullptr); // there is no other
	});
}

void test_vscode_editor_defaults ()
{
	test::jail_t jail;
	jail.set_content("ext/package.json", "{ \"name\": \"Defaults\", \"publisher\": \"Test\", \"engines\": { \"vscode\": \"*\" }, \"contributes\": { "
		"\"languages\": [ { \"id\": \"foo\" }, { \"id\": \"foo-output\" }, { \"id\": \"cpp\" } ], "
		"\"grammars\": [ { \"language\": \"foo\", \"scopeName\": \"source.foo\", \"path\": \"g.json\" } ], "
		"\"configurationDefaults\": { "
		"\"[foo]\": { \"editor.tabSize\": 2, \"editor.insertSpaces\": true, \"editor.formatOnSave\": true }, "
		"\"[cpp][python]\": { \"editor.wordWrap\": \"on\", \"editor.tabSize\": true }, "
		"\"[foo-output]\": { \"editor.wordWrap\": \"on\" }, " // no grammar
		"\"[go]\": { \"editor.formatOnSave\": true }, \"[rust]\": 1, \"[a, *]\": { \"editor.tabSize\": 2 }, \"[css\": { \"editor.tabSize\": 2 }, "
		"\"editor.tabSize\": 8 } } }"); // for all languages
	jail.set_content("ext/g.json", "{ \"scopeName\": \"x\", \"patterns\": [ ] }");

	VSCodeConversion* conversion = Convert(jail);
	OAK_ASSERT_EQ(conversion.editorDefaultsCount, 3);
	OAK_ASSERT_EQ(conversion.settingsCount, 0);

	std::string const path = jail.path("Bundles");
	WithBundles({ path }, ^{
		auto defaults = [](std::string const& scope){ return to_s(bundles::value_for_setting("editorDefaults", scope)); };
		OAK_ASSERT_EQ(defaults("source.foo"), to_s(plist::parse_ascii("{ tabSize = 2; softTabs = :true; }")));
		OAK_ASSERT_EQ(defaults("source.c++"), to_s(plist::parse_ascii("{ softWrap = :true; }")));
		OAK_ASSERT_EQ(defaults("source.python"), defaults("source.c++"));
		for(std::string const& scope : { "source.foo-output", "source.go", "source.rust", "source.css", "text.plain" })
			OAK_ASSERT(plist::equal(bundles::value_for_setting("editorDefaults", scope), plist::any_t()));
	});

	// Off with the grammar, when another bundle has the language
	test::jail_t other;
	other.set_content("ext/package.json", "{ \"name\": \"Defaults\", \"publisher\": \"Test\", \"engines\": { \"vscode\": \"*\" }, \"contributes\": { "
		"\"grammars\": [ { \"language\": \"foo\", \"scopeName\": \"source.foo\", \"path\": \"g.json\" } ], \"configurationDefaults\": { \"[foo]\": { \"editor.tabSize\": 2 } } } }");
	other.set_content("ext/g.json", "{ \"scopeName\": \"x\", \"patterns\": [ ] }");
	OAK_ASSERT_EQ(Convert(other, @{ @"source.foo": [NSSet setWithObject:NSUUID.UUID] }).disabledScopes.count, 1);
	std::string const otherPath = other.path("Bundles");
	WithBundles({ otherPath }, ^{
		auto const items = bundles::query(bundles::kFieldName, "Editor Defaults (foo)", scope::wildcard, bundles::kItemTypeSettings, oak::uuid_t(), false, true);
		OAK_ASSERT_EQ(items.size(), 1);
		OAK_ASSERT(items.front()->disabled());
	});
}
