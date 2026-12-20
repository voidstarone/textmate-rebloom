#import "support.h"

static NSArray<NSString*>* const kStoredKeys = @[ kUserDefaultsLanguageChoicesKey, kUserDefaultsLSPLanguagesKey ];

static void WithCleanSettings (void(^block)())
{
	dispatch_sync(dispatch_get_main_queue(), ^{
		auto clean = [](){
			for(NSString* key in kStoredKeys)
				[NSUserDefaults.standardUserDefaults removeObjectForKey:key];
			LSPLanguageRegistry.sharedInstance.extensionServers = nil;
			bundles::set_index({ });
			[LanguageChoices.sharedInstance activate];
			[LanguageChoices.sharedInstance keepParsersInUse]; // forget those of the last test
		};
		clean();
		block();
		clean();
	});
}

static LanguageList* List ()
{
	return [[LanguageList alloc] initWithChoices:LanguageChoices.sharedInstance serverRegistry:LSPLanguageRegistry.sharedInstance];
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
		OAK_ASSERT([Find(list, @[ @"Foo", @"Extension" ]).detail isEqualToString:@"VS Code extension"]);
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

		bundles::set_language_choices({ });
		bundles::set_index({ });
		[LanguageChoices.sharedInstance activate];
		f.commit();
		[list reload];
		OAK_ASSERT_EQ(States(list, @"Foo"), "Extension+:+++ Native~:--+");

		// Uninstalled, and installed again
		auto const items = f.items;
		std::erase_if(f.items, [](bundles::item_ptr const& item){ return item->name() == "Extension" || item->bundle() && item->bundle()->name() == "Extension"; });
		f.commit();
		[LanguageChoices.sharedInstance keepParsersInUse];
		[list reload];
		OAK_ASSERT_EQ(States(list, @"Foo"), "Native~:+-+");
		bundles::set_index(items);
		[LanguageChoices.sharedInstance keepParsersInUse];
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
		[LanguageChoices.sharedInstance keepParsersInUse];
		OAK_ASSERT([NSUserDefaults.standardUserDefaults objectForKey:kUserDefaultsLanguageChoicesKey] == nil);

		f.bundle("Second");
		f.grammar("Foo", "source.foo");
		f.commit();
		[LanguageChoices.sharedInstance keepParsersInUse];
		OAK_ASSERT_EQ(States(List(), @"Foo"), "First+:+ Second-:-");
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
		OAK_ASSERT(Find(list, @[ @"Python", @"Language server", @"pylsp" ]).state == NSControlStateValueOn);

		// One setting for two languages, and the row says so
		LanguageNode* shared = Find(list, @[ @"JavaScript", @"Language server" ]).children.firstObject;
		OAK_ASSERT([shared.detail isEqualToString:@"also for JavaScript (JSX)"]);
	});
}

static NSButton* ButtonInRow (NSOutlineView* outlineView, NSString* title)
{
	for(NSInteger row = 0; row < outlineView.numberOfRows; ++row)
	{
		NSButton* button = [outlineView viewAtColumn:0 row:row makeIfNecessary:YES].subviews.firstObject;
		if([button isKindOfClass:NSButton.class] && [button.title hasPrefix:title])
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

		LanguagesPreferences* page = [[LanguagesPreferences alloc] init];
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
		[page selectLanguage:@"python"];
		OAK_ASSERT_EQ(page.tableView.numberOfSelectedRows, 1);
		OAK_ASSERT(page.optionsTextView.editable);
	});
}
