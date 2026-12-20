#import "support.h"
#import "fake_registry.h"

static NSArray<NSString*>* const kStoredKeys = @[ kUserDefaultsLanguageChoicesKey, kUserDefaultsLSPLanguagesKey, kUserDefaultsLanguageParsersUsedKey, kUserDefaultsBundlesPreferencesTabKey, kUserDefaultsOnlySearchInstalledExtensionsKey ];

static void WithCleanSettings (void(^block)())
{
	dispatch_sync(dispatch_get_main_queue(), ^{
		auto clean = [](){
			bundles::set_index({ });
			for(NSString* key in kStoredKeys)
				[NSUserDefaults.standardUserDefaults removeObjectForKey:key];
			LSPLanguageRegistry.sharedInstance.extensionServers = nil;
			[BundlesSource() setValue:@[ ] forKey:@"bundles"];
			[LanguageChoices.sharedInstance activate];
		};
		clean();
		block();
		clean();
	});
}

// Until the bundles are loaded again
static void Relaunch ()
{
	NSMutableDictionary* stored = [NSMutableDictionary dictionary];
	for(NSString* key in kStoredKeys)
		stored[key] = [NSUserDefaults.standardUserDefaults objectForKey:key];
	bundles::set_language_choices({ });
	bundles::set_parsers_used({ });
	bundles::set_index({ });
	for(NSString* key in kStoredKeys)
		[NSUserDefaults.standardUserDefaults setObject:stored[key] forKey:key];
	[LanguageChoices.sharedInstance activate];
}

static BundlesPreferences* BundlesPage ()
{
	return [[BundlesPreferences alloc] initWithBundlesSource:BundlesSource() extensionRegistry:[[FakeRegistry alloc] init] installHandler:nil];
}

static LanguageList* List ()
{
	return [[LanguageList alloc] initWithChoices:LanguageChoices.sharedInstance serverRegistry:LSPLanguageRegistry.sharedInstance catalog:[[PluginCatalog alloc] initWithBundlesSource:BundlesSource()]];
}

// E.g. ‘JavaScript’, ‘Other Bundle’, ‘Snippets’. Parts are found by how their title starts.
static LanguageNode* Find (LanguageList* list, NSArray<NSString*>* path)
{
	NSArray<LanguageNode*>* nodes = list.languages;
	LanguageNode* res;
	for(NSString* title in path)
	{
		res = nil;
		for(LanguageNode* node in nodes)
		{
			if(!res && [node.title hasPrefix:title])
				res = node;
		}
		nodes = res.children;
	}
	return res;
}

static std::string Titles (NSArray<LanguageNode*>* nodes)
{
	return to_s([[nodes valueForKey:@"title"] componentsJoinedByString:@", "]);
}

static std::string States (LanguageList* list, NSString* language)
{
	std::string res;
	for(LanguageNode* plugin in Find(list, @[ language ]).children)
	{
		auto state = [](LanguageNode* node){ return node.state == NSControlStateValueMixed ? "~" : (node.state == NSControlStateValueOn ? "+" : "-"); };
		res += (res.empty() ? "" : " ") + to_s(plugin.title) + state(plugin) + ":";
		for(LanguageNode* part in plugin.children)
			res += state(part);
	}
	return res;
}

static void AddFooBundles (fixture_t& f)
{
	f.bundle("Native");
	f.grammar("Foo", "source.foo", "fileTypes = ( 'foo' );");
	f.snippets(3, "source.foo");
	f.settings("source.foo");
	f.bundle("Extension", "test.foo");
	f.grammar("Foo", "source.foo", kOffByDefault);
	f.snippets(2, "source.foo, source.bar");
	f.settings("source.foo", kOffByDefault);
	f.bundle("Bar");
	f.grammar("Bar", "source.bar");
	f.command("Run", "source.bar");
}

void test_language_list_tree ()
{
	WithCleanSettings(^{
		fixture_t f;
		AddFooBundles(f);
		f.grammar("Helper", "source.helper", "hideFromUser = 1;");
		f.commit();

		LanguageList* list = List();
		OAK_ASSERT_EQ(Titles(list.languages), "Bar, Foo");
		OAK_ASSERT_EQ(Titles(Find(list, @[ @"Foo" ]).children), "Extension, Native");
		OAK_ASSERT_EQ(Titles(Find(list, @[ @"Foo", @"Native" ]).children), "Parser: Foo, Snippets (3), Language settings (1)");
		OAK_ASSERT([Find(list, @[ @"Foo", @"Extension" ]).detail isEqualToString:@"VS Code extension test.foo 1.2"]);
		OAK_ASSERT_EQ(Titles(Find(list, @[ @"Bar" ]).children), "Bar, Extension");

		// As before there was a page: the extension’s snippets only
		OAK_ASSERT_EQ(States(list, @"Foo"), "Extension~:-+- Native+:+++");
		OAK_ASSERT([NSUserDefaults.standardUserDefaults objectForKey:kUserDefaultsLanguageChoicesKey] == nil);

		OAK_ASSERT_EQ([list languagesMatching:@"fo"].count, 1);
		OAK_ASSERT_EQ([list languagesMatching:@"source."].count, 2);
		OAK_ASSERT_EQ([list languagesMatching:@"extension"].count, 1); // not where it only has snippets
		OAK_ASSERT_EQ([list languagesMatching:@" "].count, 2);
		OAK_ASSERT_EQ([list languagesMatching:@"no such"].count, 0);
	});
}

void test_language_list_one_parser ()
{
	WithCleanSettings(^{
		fixture_t f;
		AddFooBundles(f);
		f.commit();

		LanguageList* list = List();
		OAK_ASSERT([list setOn:YES forNode:Find(list, @[ @"Foo", @"Extension", @"Parser" ])]);
		OAK_ASSERT_EQ(States(list, @"Foo"), "Extension+:+++ Native~:-++"); // its settings come along
		OAK_ASSERT_EQ(States(list, @"Bar"), "Bar+:++ Extension+:+");

		OAK_ASSERT([list setOn:NO forNode:Find(list, @[ @"Foo", @"Extension", @"Parser" ])]);
		OAK_ASSERT_EQ(States(list, @"Foo"), "Extension~:-+- Native~:-++");
		OAK_ASSERT([Find(list, @[ @"Foo" ]).detail isEqualToString:@"No parser"]);

		OAK_ASSERT([list setOn:YES forNode:Find(list, @[ @"Foo", @"Native", @"Parser" ])]);
		OAK_ASSERT_EQ(States(list, @"Foo"), "Extension~:-+- Native+:+++");
	});
}

void test_language_list_plugin_for_one_language ()
{
	WithCleanSettings(^{
		fixture_t f;
		AddFooBundles(f);
		f.commit();

		LanguageList* list = List();
		OAK_ASSERT([list setOn:YES forNode:Find(list, @[ @"Foo", @"Extension" ])]);
		OAK_ASSERT_EQ(States(list, @"Foo"), "Extension+:+++ Native~:-++");
		OAK_ASSERT([list setOn:NO forNode:Find(list, @[ @"Foo", @"Extension" ])]);
		OAK_ASSERT_EQ(States(list, @"Foo"), "Extension-:--- Native+:+++"); // has the parser again
		OAK_ASSERT_EQ(States(list, @"Bar"), "Bar+:++ Extension+:+");
		OAK_ASSERT_EQ(bundles::query(bundles::kFieldTabTrigger, "x0", "source.bar").size(), 1);
		OAK_ASSERT_EQ(bundles::query(bundles::kFieldTabTrigger, "x0", "source.foo").size(), 1); // of the other bundle
	});
}

void test_language_list_disabled_in_bundle_editor ()
{
	WithCleanSettings(^{
		fixture_t f;
		f.bundle("A");
		f.grammar("Foo", "source.foo");
		f.bundle("B");
		f.grammar("Foo", "source.foo", "isDisabled = 1;");
		f.settings("source.foo", "isDisabled = 1;");
		f.settings("source.foo");
		f.commit();

		LanguageList* list = List();
		LanguageNode* parser = Find(list, @[ @"Foo", @"B", @"Parser" ]);
		OAK_ASSERT(!parser.isSwitchable);
		OAK_ASSERT(![list setOn:YES forNode:parser]);
		OAK_ASSERT_EQ(States(list, @"Foo"), "A+:+ B+:-+");
		OAK_ASSERT([Find(list, @[ @"Foo", @"B", @"Language settings" ]).title hasSuffix:@"(1)"]);
		OAK_ASSERT([list setOn:NO forNode:Find(list, @[ @"Foo", @"B" ])]);
		OAK_ASSERT_EQ(States(list, @"Foo"), "A+:+ B-:--");
	});
}

void test_language_choices_survive_relaunch_and_updates ()
{
	WithCleanSettings(^{
		fixture_t f;
		AddFooBundles(f);
		f.commit();
		LanguageList* list = List();
		[list setOn:YES forNode:Find(list, @[ @"Foo", @"Extension", @"Parser" ])];
		[list setOn:NO forNode:Find(list, @[ @"Foo", @"Native", @"Snippets" ])];

		Relaunch();
		f.commit();
		[list reload];
		OAK_ASSERT_EQ(States(list, @"Foo"), "Extension+:+++ Native~:--+");

		// Uninstalled, and installed again
		auto const items = f.items;
		std::erase_if(f.items, [](bundles::item_ptr const& item){ return item->name() == "Extension" || item->bundle() && item->bundle()->name() == "Extension"; });
		f.commit();
		[list reload];
		OAK_ASSERT_EQ(States(list, @"Foo"), "Native~:+-+");
		bundles::set_index(items);
		[list reload];
		OAK_ASSERT_EQ(States(list, @"Foo"), "Extension+:+++ Native~:--+");
	});
}

void test_language_parser_installed_later_does_not_take_over ()
{
	WithCleanSettings(^{
		fixture_t f;
		f.bundle("First");
		f.grammar("Foo", "source.foo");
		f.commit();

		f.bundle("Second");
		f.grammar("Foo", "source.foo");
		f.commit();
		OAK_ASSERT_EQ(States(List(), @"Foo"), "First+:+ Second-:-");

		Relaunch();
		f.bundle("Third"); // while not running
		f.grammar("Foo", "source.foo");
		f.commit();
		OAK_ASSERT_EQ(States(List(), @"Foo"), "First+:+ Second-:- Third-:-");

		// Uninstalled while not running, and installed again
		Relaunch();
		auto const items = f.items;
		std::erase_if(f.items, [](bundles::item_ptr const& item){ return item->name() == "First" || item->bundle() && item->bundle()->name() == "First"; });
		f.commit();
		OAK_ASSERT_EQ(States(List(), @"Foo"), "Second-:- Third+:+");
		Relaunch();
		bundles::set_index(items);
		OAK_ASSERT_EQ(States(List(), @"Foo"), "First+:+ Second-:- Third-:-");

		// Not a choice of the user
		OAK_ASSERT([NSUserDefaults.standardUserDefaults objectForKey:kUserDefaultsLanguageChoicesKey] == nil);
	});
}

void test_language_list_servers ()
{
	WithCleanSettings(^{
		fixture_t f;
		f.bundle("Python");
		f.grammar("Python", "source.python");
		f.bundle("JavaScript");
		f.grammar("JavaScript", "source.js");
		f.bundle("JavaScript (JSX)");
		f.grammar("JavaScript (JSX)", "source.js.jsx");
		f.commit();

		LSPLanguageRegistry* registry = LSPLanguageRegistry.sharedInstance;
		registry.extensionServers = @[ [VSCodeLanguageServer serverForExtension:@"ms-python.vscode-pylance" name:@"Pylance" folder:nil] ];
		LanguageList* list = List();
		OAK_ASSERT_EQ(States(list, @"Python"), "Python+:+ Pylance-:- Language server-:-");

		LanguageNode* server = Find(list, @[ @"Python", @"Pylance", @"Language server" ]);
		OAK_ASSERT(server.serverToApprove != nil);
		OAK_ASSERT(![list setOn:YES forNode:server]);
		OAK_ASSERT(![list setOn:YES forNode:Find(list, @[ @"Python", @"Pylance" ])]);
		OAK_ASSERT(![registry languageWithIdentifier:@"python"].usesExtensionServer);

		[list approveServerOfNode:server];
		OAK_ASSERT_EQ(States(list, @"Python"), "Python+:+ Pylance+:+ Language server-:-");
		OAK_ASSERT([registry languageWithIdentifier:@"python"].enabled);
		OAK_ASSERT([registry languageWithIdentifier:@"python"].usesExtensionServer);

		OAK_ASSERT([list setOn:NO forNode:Find(list, @[ @"Python", @"Pylance", @"Language server" ])]);
		OAK_ASSERT_EQ(States(list, @"Python"), "Python+:+ Pylance-:- Language server-:-");
		OAK_ASSERT([list setOn:YES forNode:Find(list, @[ @"Python", @"Pylance", @"Language server" ])]); // still approved
		OAK_ASSERT([list setOn:YES forNode:Find(list, @[ @"Python", @"Language server" ])]);
		OAK_ASSERT_EQ(States(list, @"Python"), "Python+:+ Pylance-:- Language server+:+");
		OAK_ASSERT(![registry languageWithIdentifier:@"python"].usesExtensionServer);

		[registry setCommand:@"pylsp" forLanguage:@"python"];
		[list reload];
		OAK_ASSERT(!Find(list, @[ @"Python", @"Pylance", @"Language server" ]).isSwitchable);
		OAK_ASSERT(Find(list, @[ @"Python", @"Language server", @"Language server: pylsp" ]).state == NSControlStateValueOn);

		// One setting for two languages, and the row says so
		LanguageNode* shared = Find(list, @[ @"JavaScript", @"Language server" ]).children.firstObject;
		OAK_ASSERT([shared.detail isEqualToString:@"built-in default, also for JavaScript (JSX)"]);
	});
}

static NSButton* ButtonInRow (NSOutlineView* outlineView, NSString* title)
{
	for(NSInteger row = 0; row < outlineView.numberOfRows; ++row)
	{
		NSButton* button = [outlineView viewAtColumn:0 row:row makeIfNecessary:YES].subviews.firstObject;
		if([button isKindOfClass:NSButton.class] && [button.accessibilityLabel hasPrefix:title])
			return button;
	}
	return nil;
}

void test_languages_page ()
{
	WithCleanSettings(^{
		fixture_t f;
		AddFooBundles(f);
		f.commit();

		LanguagesPreferences* page = [[LanguagesPreferences alloc] initWithLanguageList:List()];
		[page.view layoutSubtreeIfNeeded];
		NSOutlineView* outlineView = page.outlineView;
		OAK_ASSERT_EQ(outlineView.numberOfRows, 2);

		page.searchField.stringValue = @"foo";
		[page.searchField sendAction:page.searchField.action to:page.searchField.target];
		OAK_ASSERT_EQ(outlineView.numberOfRows, 3); // expanded, being the only one
		[outlineView expandItem:nil expandChildren:YES];
		OAK_ASSERT_EQ(outlineView.numberOfRows, 9);

		NSButton* parser = ButtonInRow(outlineView, @"Parser");
		OAK_ASSERT(parser.state == NSControlStateValueOff);
		[parser performClick:nil];
		OAK_ASSERT_EQ(outlineView.numberOfRows, 9); // stays expanded
		OAK_ASSERT_EQ(outlineView.selectedRow, 2);
		OAK_ASSERT(ButtonInRow(outlineView, @"Parser").state == NSControlStateValueOn);
		OAK_ASSERT(ButtonInRow(outlineView, @"Native").state == NSControlStateValueMixed);
		OAK_ASSERT_EQ(bundles::languages()->with_scope("source.foo")->parser->bundle()->name(), "Extension");

		NSEvent* space = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil characters:@" " charactersIgnoringModifiers:@" " isARepeat:NO keyCode:49];
		[outlineView keyDown:space];
		OAK_ASSERT(ButtonInRow(outlineView, @"Parser").state == NSControlStateValueOff);
		OAK_ASSERT(!bundles::languages()->with_scope("source.foo")->parser);
	});
}

void test_server_options_of_language ()
{
	WithCleanSettings(^{
		LanguageServersPreferences* page = [[LanguageServersPreferences alloc] init];
		OAK_ASSERT(![page revealItem:@"no such language"]);
		OAK_ASSERT([page revealItem:@"python"]);
		OAK_ASSERT_EQ(page.tableView.numberOfSelectedRows, 1);
		OAK_ASSERT(page.optionsTextView.editable);
	});
}

static std::string Target (SettingsLink* link)
{
	return to_s([NSString stringWithFormat:@"%@|%@|%@", link.title, link.paneIdentifier ?: @"editor", link.itemIdentifier]);
}

void test_language_list_origins_and_links ()
{
	WithCleanSettings(^{
		// Paths are never read, as the items have their content
		fixture_t f;
		auto native = f.bundle("Python");
		f.grammar("Python", "source.python");
		native->add_path("/tmp/Managed/Python.tmbundle/info.plist");
		auto converted = f.bundle("Python", "ms-python.python");
		f.grammar("Python", "source.python", kOffByDefault);
		f.snippets(2, "source.python");
		auto edited = f.bundle("Edited");
		f.snippets(1, "source.python");
		edited->add_path("/tmp/Bundles/Edited.tmbundle/info.plist");
		edited->add_path("/tmp/Managed/Edited.tmbundle/info.plist");
		auto unlisted = f.bundle("Unlisted");
		f.snippets(1, "source.python");
		auto own = std::make_shared<bundles::item_t>(oak::uuid_t().generate(), bundles::item_ptr(), bundles::kItemTypeBundle, true);
		own->set_plist(plist::get<plist::dictionary_t>(plist::parse_ascii("{ name = 'Own'; }")));
		f.items.push_back(f._bundle = own);
		f.snippets(1, "source.python");
		f.commit();

		ListBundle(native, @"Languages");
		ListBundle(converted, nil);
		ListBundle(edited, @"Languages");
		ListBundle(unlisted, @"Languages", NO); // can be installed, but the one in use is another copy
		ListBundle(own, @"Languages");

		LSPLanguageRegistry* registry = LSPLanguageRegistry.sharedInstance;
		registry.extensionServers = @[ [VSCodeLanguageServer serverForExtension:@"ms-python.vscode-pylance" name:@"Pylance" folder:nil] ];

		LanguageList* list = List();
		std::string origins;
		for(LanguageNode* plugin in Find(list, @[ @"Python" ]).children)
		{
			OAK_ASSERT(plugin.detail.length && plugin.note.length);
			origins += to_s([NSString stringWithFormat:@"%@: %@\n", plugin.title, plugin.detail]);
		}
		OAK_ASSERT_EQ(origins,
			"Python: TextMate bundle\n"
			"Python: VS Code extension ms-python.python 1.2\n"
			"Edited: TextMate bundle, edited by you\n"
			"Own: TextMate bundle, added by you\n"
			"Unlisted: TextMate bundle\n"
			"Pylance: VS Code extension ms-python.vscode-pylance\n"
			"Language server: Built-in default of TextMate\n");

		OAK_ASSERT_EQ(to_s(Find(list, @[ @"Python" ]).detail), "2 parsers, using that of Python (TextMate bundle)");
		NSArray<LanguageNode*>* plugins = Find(list, @[ @"Python" ]).children;
		OAK_ASSERT_EQ(to_s(plugins[1].children[1].fullTitle), "Snippets (2) — Python (ms-python.python), for Python");
		OAK_ASSERT([plugins[1].children[1].note hasPrefix:@"Python (ms-python.python)"]);

		OAK_ASSERT_EQ(Target(plugins[0].link), "Show in Bundles|Bundles|" + to_s(native->uuid()));
		OAK_ASSERT_EQ(Target(plugins[1].link), "Show in Extensions|Bundles|" + to_s(converted->uuid()));
		OAK_ASSERT_EQ(Target(plugins[2].link), "Show in Bundles|Bundles|" + to_s(edited->uuid()));
		OAK_ASSERT_EQ(Target(plugins[3].link), "Open in Bundle Editor|editor|" + to_s(own->uuid()));
		OAK_ASSERT_EQ(Target(plugins[4].link), "Open in Bundle Editor|editor|" + to_s(unlisted->uuid()));
		OAK_ASSERT_EQ(Target(plugins[5].children[0].link), "Server Options|Language Servers|python");
		OAK_ASSERT_EQ(Target(plugins[6].link), "Server Options|Language Servers|python");

		OAK_ASSERT_EQ(to_s(plugins[5].children[0].detail), "from ms-python.vscode-pylance");
		OAK_ASSERT_EQ(to_s(plugins[6].children[0].detail), "built-in default");
		[registry setCommand:@"pylsp" forLanguage:@"python"];
		[list reload];
		OAK_ASSERT_EQ(to_s(Find(list, @[ @"Python" ]).children.lastObject.detail), "Your own command");
		OAK_ASSERT_EQ(to_s(Find(list, @[ @"Python" ]).children.lastObject.children[0].detail), "your own command");
	});
}

void test_parsers_of_same_named_bundles_are_told_apart ()
{
	WithCleanSettings(^{
		fixture_t f;
		for(std::string const& path : { "/tmp/a/Foo.tmbundle", "/tmp/b/Foo.tmbundle" })
		{
			f.bundle("Foo")->add_path(path + "/info.plist");
			f.grammar("Foo", "source.foo");
		}
		f.commit();
		OAK_ASSERT_EQ(to_s(Find(List(), @[ @"Foo" ]).detail), "2 parsers, using that of Foo (/tmp/b/Foo.tmbundle)");
	});
}

void test_bundles_page_tabs ()
{
	WithCleanSettings(^{
		fixture_t f;
		Bundle* native     = ListBundle(f.bundle("Python"), @"Languages");
		Bundle* available  = ListBundle(f.bundle("Ruby"), @"Other", NO);
		Bundle* microsoft  = ListBundle(f.bundle("Python", "ms-python.python"), nil);
		Bundle* example    = ListBundle(f.bundle("Python", "example.other"), nil);

		BundlesPreferences* page = BundlesPage();
		(void)page.view;
		OAK_ASSERT_EQ(page.tabs.count, 2);
		NativeBundlesViewController* bundles       = (id)page.tabs[0];
		VSCodeExtensionsViewController* extensions = (id)page.tabs[1];
		(void)extensions.view;

		OAK_ASSERT(page.selectedTab == bundles);
		OAK_ASSERT_EQ(to_s([page.tabControl labelForSegment:0]), "Bundles");
		OAK_ASSERT_EQ(to_s([page.tabControl labelForSegment:1]), "VS Code Extensions");
		OAK_ASSERT(([[NSSet setWithArray:bundles.arrangedBundles] isEqual:[NSSet setWithObjects:native, available, nil]]));
		OAK_ASSERT(([bundles.categories isEqual:@[ @"Languages", @"Other" ]]));
		OAK_ASSERT(([[NSSet setWithArray:extensions.arrangedBundles] isEqual:[NSSet setWithObjects:microsoft, example, nil]]));
		OAK_ASSERT(([[extensions.tableView.tableColumns valueForKey:@"identifier"] isEqual:@[ kBundleColumnInstalled, @"name", @"extensionIdentifier", @"extensionVersion", @"textSummary" ]]));

		// By name and identifier
		extensions.onlySearchesInstalled = YES;
		extensions.searchField.stringValue = @"MS-Py";
		[extensions.searchField sendAction:extensions.searchField.action to:extensions.searchField.target];
		OAK_ASSERT([extensions.arrangedBundles isEqual:@[ microsoft ]]);
		OAK_ASSERT(extensions.emptyMessage == nil);
		extensions.searchField.stringValue = @"nothing";
		[extensions.searchField sendAction:extensions.searchField.action to:extensions.searchField.target];
		OAK_ASSERT_EQ(to_s(extensions.emptyMessage), "No Installed Extensions Match “nothing”");
		extensions.searchField.stringValue = @"";
		[extensions.searchField sendAction:extensions.searchField.action to:extensions.searchField.target];

		// One added while the page is shown, and all removed
		Bundle* added = ListBundle(f.bundle("Zig", "ziglang.vscode-zig"), nil);
		OAK_ASSERT([extensions.arrangedBundles.lastObject isEqual:added]);
		OAK_ASSERT_EQ(bundles.arrangedBundles.count, 2);
		[BundlesSource() setValue:@[ native ] forKey:@"bundles"];
		OAK_ASSERT_EQ(to_s(extensions.emptyMessage), "No VS Code Extensions");
	});
}

void test_bundles_page_remembers_the_tab ()
{
	WithCleanSettings(^{
		BundlesPreferences* page = BundlesPage();
		(void)page.view;
		page.tabControl.selectedSegment = 1;
		[page.tabControl sendAction:page.tabControl.action to:page.tabControl.target];
		OAK_ASSERT(page.selectedTab == page.tabs[1]);
		OAK_ASSERT([page.selectedTab.view isDescendantOf:page.view]);

		page = BundlesPage();
		(void)page.view;
		OAK_ASSERT(page.selectedTab == page.tabs[1]);
		OAK_ASSERT_EQ(page.tabControl.selectedSegment, 1);
	});
}

void test_bundles_page_reveals_a_hidden_bundle ()
{
	WithCleanSettings(^{
		fixture_t f;
		Bundle* first  = ListBundle(f.bundle("Python"), @"Languages");
		Bundle* second = ListBundle(f.bundle("Python", "ms-python.python"), nil);
		ListBundle(f.bundle("Python", "example.other"), nil);
		for(int i = 0; i < 100; ++i)
			ListBundle(f.bundle("Bundle " + std::to_string(i)), @"Other");

		BundlesPreferences* page = BundlesPage();
		OAK_ASSERT([page revealItem:second.identifier.UUIDString]); // before it was shown
		OAK_ASSERT(page.selectedTab == page.tabs[1]);
		OAK_ASSERT([page.selectedTab.selectedBundles isEqual:@[ second ]]);

		NativeBundlesViewController* bundles = (id)page.tabs[0];
		(void)bundles.view;
		bundles.searchField.stringValue = @"bundle 9";
		bundles.selectedCategory = @"Other";
		OAK_ASSERT([page revealItem:first.identifier.UUIDString]);
		OAK_ASSERT(page.selectedTab == bundles);
		OAK_ASSERT_EQ(page.tabControl.selectedSegment, 0);
		OAK_ASSERT([bundles.selectedBundles isEqual:@[ first ]]);
		OAK_ASSERT_EQ(bundles.searchField.stringValue.length, 0);
		OAK_ASSERT_EQ(to_s(bundles.selectedCategory), "Languages");

		page.tabs[1].searchField.stringValue = @"example";
		OAK_ASSERT([page revealItem:second.identifier.UUIDString]);
		OAK_ASSERT([page.selectedTab.selectedBundles isEqual:@[ second ]]);
		OAK_ASSERT(![page revealItem:NSUUID.UUID.UUIDString]);
		OAK_ASSERT(page.selectedTab == page.tabs[1]);
	});
}

void test_language_list_icons ()
{
	WithCleanSettings(^{
		fixture_t f;
		f.bundle("Native");
		f.grammar("Python", "source.python");
		f.bundle("Converted", "test.python");
		f.snippets(1, "source.python");
		f.commit();
		LSPLanguageRegistry.sharedInstance.extensionServers = @[ [VSCodeLanguageServer serverForExtension:@"ms-python.vscode-pylance" name:@"Pylance" folder:nil] ];

		LanguagesPreferences* page = [[LanguagesPreferences alloc] initWithLanguageList:List()];
		[page.view layoutSubtreeIfNeeded];
		[page.outlineView expandItem:[page.outlineView itemAtRow:0]];

		NSMutableArray* icons = [NSMutableArray array];
		NSMutableSet* images  = [NSMutableSet set];
		for(NSInteger row = 1; row < page.outlineView.numberOfRows; ++row)
		{
			NSTableCellView* cell = [page.outlineView viewAtColumn:0 row:row makeIfNecessary:YES];
			OAK_ASSERT([cell.imageView.toolTip isEqualToString:cell.imageView.accessibilityLabel]);
			[icons addObject:[NSString stringWithFormat:@"%@: %@", cell.textField.stringValue, cell.imageView.toolTip]];
			[images addObject:cell.imageView.image.TIFFRepresentation];
		}
		OAK_ASSERT_EQ(to_s([icons componentsJoinedByString:@", "]), "Native: TextMate bundle, Converted: VS Code extension, Pylance: VS Code extension, Language server: Language server");
		OAK_ASSERT_EQ(images.count, 3);
	});
}

void test_languages_page_links ()
{
	WithCleanSettings(^{
		fixture_t f;
		auto own = f.bundle("Own");
		f.grammar("Foo", "source.foo");
		f.commit();

		LanguagesPreferences* page = [[LanguagesPreferences alloc] initWithLanguageList:List()];
		[page.view layoutSubtreeIfNeeded];
		[page.outlineView expandItem:nil expandChildren:YES];
		OAK_ASSERT_EQ(page.outlineView.numberOfRows, 3);

		NSButton* link = [page.outlineView viewAtColumn:2 row:1 makeIfNecessary:YES].subviews.firstObject;
		OAK_ASSERT_EQ(to_s(link.title), "Open in Bundle Editor");
		OAK_ASSERT_EQ(to_s(link.accessibilityLabel), "Open in Bundle Editor: Own (TextMate bundle), for Foo");
		OAK_ASSERT(link.acceptsFirstResponder);
		OAK_ASSERT([page.outlineView viewAtColumn:2 row:0 makeIfNecessary:YES] == nil);

		// Also for parts
		[page.outlineView selectRowIndexes:[NSIndexSet indexSetWithIndex:2] byExtendingSelection:NO];
		[page.outlineView.menu.delegate menuNeedsUpdate:page.outlineView.menu];
		OAK_ASSERT_EQ(page.outlineView.menu.numberOfItems, 1);
		OAK_ASSERT_EQ(Target(page.outlineView.menu.itemArray[0].representedObject), "Open in Bundle Editor|editor|" + to_s(own->uuid()));
	});
}
