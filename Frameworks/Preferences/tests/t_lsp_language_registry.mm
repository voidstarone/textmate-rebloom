#import "../src/LSPLanguageRegistry.h"
#import "../src/LanguageServersPreferences.h"
#import "../src/Keys.h"
#import <BundlesManager/VSCodeLanguageServer.h>
#import <io/path.h>
#import <ns/ns.h>

// On the main queue, with the stored settings put back: tests run in parallel.
static void WithCleanLanguages (void(^block)(LSPLanguageRegistry* registry))
{
	dispatch_sync(dispatch_get_main_queue(), ^{
		NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
		id previous = [defaults objectForKey:kUserDefaultsLSPLanguagesKey];
		[defaults removeObjectForKey:kUserDefaultsLSPLanguagesKey];
		block(LSPLanguageRegistry.sharedInstance);
		LSPLanguageRegistry.sharedInstance.extensionServers = nil;
		if(previous)
				[defaults setObject:previous forKey:kUserDefaultsLSPLanguagesKey];
		else	[defaults removeObjectForKey:kUserDefaultsLSPLanguagesKey];
	});
}

void test_lsp_language_settings ()
{
	WithCleanLanguages(^(LSPLanguageRegistry* registry){
		LSPLanguage* python = [registry languageForLanguageIds:@[ @"unknown", @"python" ]];
		OAK_ASSERT([python.name isEqualToString:@"Python"]);
		OAK_ASSERT(!python.enabled);
		OAK_ASSERT(python.command.length && [python.command isEqualToString:python.defaultCommand]);
		OAK_ASSERT([[registry languageForLanguageIds:@[ @"typescriptreact" ]].name isEqualToString:@"TypeScript"]);

		__block int changes = 0;
		id observer = [NSNotificationCenter.defaultCenter addObserverForName:LSPLanguageSettingsDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification*){ ++changes; }];
		[registry setEnabled:YES forLanguage:@"python"];
		[registry setEnabled:YES forLanguage:@"python"]; // no change
		[registry setCommand:@" pylsp -v " forLanguage:@"python"];
		OAK_ASSERT([registry setInitOptions:@"{ \"a\": 1 }" forLanguage:@"python"]);
		OAK_ASSERT(![registry setInitOptions:@"[ 1 ]" forLanguage:@"python"]);
		OAK_ASSERT(![registry setInitOptions:@"{ a" forLanguage:@"python"]);
		[NSNotificationCenter.defaultCenter removeObserver:observer];
		OAK_ASSERT_EQ(changes, 3);

		python = [registry languageWithIdentifier:@"python"];
		OAK_ASSERT(python.enabled);
		OAK_ASSERT([python.command isEqualToString:@"pylsp -v"]);
		OAK_ASSERT([python.initializationOptions isEqualToString:@"{ \"a\": 1 }"]);
		OAK_ASSERT(![registry languageWithIdentifier:@"ruby"].enabled);

		// Back to the defaults nothing is stored.
		[registry setEnabled:NO forLanguage:@"python"];
		[registry setCommand:@"" forLanguage:@"python"];
		[registry setInitOptions:@"" forLanguage:@"python"];
		OAK_ASSERT([NSUserDefaults.standardUserDefaults objectForKey:kUserDefaultsLSPLanguagesKey] == nil);
	});
}

void test_lsp_added_languages ()
{
	WithCleanLanguages(^(LSPLanguageRegistry* registry){
		OAK_ASSERT([registry addLanguageWithIdentifier:@"  "] == nil);
		OAK_ASSERT([registry addLanguageWithIdentifier:@"scss"] == nil); // CSS covers it
		OAK_ASSERT([registry addLanguageWithIdentifier:@" Zig "].custom);
		[registry setCommand:@"zls" forLanguage:@"zig"];
		OAK_ASSERT([[registry languageForLanguageIds:@[ @"zig" ]].command isEqualToString:@"zls"]);

		[registry setCommand:@"" forLanguage:@"zig"]; // stays listed
		OAK_ASSERT([registry languageWithIdentifier:@"zig"].command.length == 0);
		[registry removeLanguage:@"python"]; // built-in
		OAK_ASSERT([registry languageWithIdentifier:@"python"] != nil);
		[registry removeLanguage:@"zig"];
		OAK_ASSERT([registry languageWithIdentifier:@"zig"] == nil);
	});
}

void test_lsp_damaged_settings_are_ignored ()
{
	WithCleanLanguages(^(LSPLanguageRegistry* registry){
		[NSUserDefaults.standardUserDefaults setObject:@{ @"python": @"junk", @"ruby": @{ @"enabled": @"junk", @"command": @[ ], @"initOptions": @1 } } forKey:kUserDefaultsLSPLanguagesKey];
		OAK_ASSERT(![registry languageWithIdentifier:@"python"].enabled);
		LSPLanguage* ruby = [registry languageWithIdentifier:@"ruby"];
		OAK_ASSERT(!ruby.enabled);
		OAK_ASSERT([ruby.command isEqualToString:ruby.defaultCommand]);
		OAK_ASSERT_EQ(ruby.initializationOptions.length, 0);
	});
}

void test_lsp_path_for_command ()
{
	OAK_ASSERT([LSPPathForCommand(@"/bin/sleep 30") isEqualToString:@"/bin/sleep"]);
	OAK_ASSERT([LSPPathForCommand(@"sleep 30") hasSuffix:@"/sleep"]);
	OAK_ASSERT(LSPPathForCommand(@"no-such-language-server --stdio") == nil);
	OAK_ASSERT(LSPPathForCommand(@"") == nil);
}

// The Settings page, as its table cells and text view drive it.
void test_lsp_language_servers_page ()
{
	WithCleanLanguages(^(LSPLanguageRegistry* registry){
		LanguageServersPreferences* page = [[LanguageServersPreferences alloc] init];
		[page.view layoutSubtreeIfNeeded];
		NSTableView* table = page.tableView;
		id <NSTableViewDataSource> source = table.dataSource;
		NSTableColumn* languageColumn = [table tableColumnWithIdentifier:@"language"];
		NSTableColumn* enabledColumn  = [table tableColumnWithIdentifier:@"enabled"];
		NSTableColumn* commandColumn  = [table tableColumnWithIdentifier:@"command"];

		NSInteger row = 0;
		while(row < table.numberOfRows && ![[source tableView:table objectValueForTableColumn:languageColumn row:row] isEqual:@"Python"])
			++row;
		OAK_ASSERT(row < table.numberOfRows);

		OAK_ASSERT([[source tableView:table objectValueForTableColumn:enabledColumn row:row] isEqual:@NO]);
		[source tableView:table setObjectValue:@YES forTableColumn:enabledColumn row:row];
		OAK_ASSERT([registry languageWithIdentifier:@"python"].enabled);
		OAK_ASSERT([[source tableView:table objectValueForTableColumn:enabledColumn row:row] isEqual:@YES]);
		[source tableView:table setObjectValue:@NO forTableColumn:enabledColumn row:row];
		OAK_ASSERT(![registry languageWithIdentifier:@"python"].enabled);
		[source tableView:table setObjectValue:@"pylsp" forTableColumn:commandColumn row:row];
		OAK_ASSERT([[source tableView:table objectValueForTableColumn:commandColumn row:row] isEqual:@"pylsp"]);

		// Options are saved for their language when another one is selected.
		OAK_ASSERT(!page.optionsTextView.editable);
		[table selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
		OAK_ASSERT(page.optionsTextView.editable);
		page.optionsTextView.string = @"{ \"a\": 1 }";
		[table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
		OAK_ASSERT([[registry languageWithIdentifier:@"python"].initializationOptions isEqualToString:@"{ \"a\": 1 }"]);
		OAK_ASSERT_EQ(page.optionsTextView.string.length, 0);
		[table selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
		OAK_ASSERT([page.optionsTextView.string isEqualToString:@"{ \"a\": 1 }"]);
	});
}

void test_lsp_replacing_a_commands_executable ()
{
	OAK_ASSERT([LSPCommandByReplacingExecutable(@"gopls", @"/opt/bin/gopls") isEqualToString:@"/opt/bin/gopls"]);
	OAK_ASSERT([LSPCommandByReplacingExecutable(@"", @"/opt/bin/zls") isEqualToString:@"/opt/bin/zls"]);
	NSString* command = LSPCommandByReplacingExecutable(@"old --stdio 'a b'", @"/My Tools/it's/new");
	std::vector<std::string> const parts = path::unescape(to_s(command));
	OAK_ASSERT_EQ(parts.size(), 3);
	OAK_ASSERT_EQ(parts[0], "/My Tools/it's/new");
	OAK_ASSERT_EQ(parts[1], "--stdio");
	OAK_ASSERT_EQ(parts[2], "a b");
}

void test_lsp_choosing_a_server ()
{
	WithCleanLanguages(^(LSPLanguageRegistry* registry){
		LanguageServersPreferences* page = [[LanguageServersPreferences alloc] init];
		[page.view layoutSubtreeIfNeeded];
		NSUInteger row = [[registry.languages valueForKey:@"identifier"] indexOfObject:@"python"];
		[page useServerAtPath:@"/bin/sleep"]; // nothing selected
		OAK_ASSERT([NSUserDefaults.standardUserDefaults objectForKey:kUserDefaultsLSPLanguagesKey] == nil);
		[page.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
		[page useServerAtPath:@"/bin/sleep"];
		OAK_ASSERT([[registry languageWithIdentifier:@"python"].command isEqualToString:@"/bin/sleep --stdio"]);
		OAK_ASSERT_EQ(page.tableView.selectedRow, (NSInteger)row);
	});
}

static VSCodeLanguageServer* Server (NSString* extension, NSString* folder = nil)
{
	return [VSCodeLanguageServer serverForExtension:extension name:extension folder:folder];
}

void test_lsp_extension_server_is_opt_in ()
{
	WithCleanLanguages(^(LSPLanguageRegistry* registry){
		VSCodeLanguageServer* server = Server(@"ms-python.vscode-pylance");
		NSString* const original = [registry languageWithIdentifier:@"python"].command;
		[registry setEnabled:YES forLanguage:@"python"];

		// Installed: offered, not used.
		__block int changes = 0;
		id observer = [NSNotificationCenter.defaultCenter addObserverForName:LSPLanguageSettingsDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification*){ ++changes; }];
		registry.extensionServers = @[ server ];
		registry.extensionServers = @[ Server(@"ms-python.vscode-pylance") ]; // the same
		OAK_ASSERT_EQ(changes, 1);
		LSPLanguage* python = [registry languageWithIdentifier:@"python"];
		OAK_ASSERT_EQ(python.extensionServers.count, 1);
		OAK_ASSERT(!python.usesExtensionServer && python.chosenExtensionServer == nil);
		OAK_ASSERT([python.command isEqualToString:original]);

		[registry setExtensionServer:server forLanguage:@"ruby"]; // not for this language
		OAK_ASSERT_EQ(changes, 1);
		[registry setExtensionServer:server forLanguage:@"python"];
		OAK_ASSERT_EQ(changes, 2);
		[NSNotificationCenter.defaultCenter removeObserver:observer];
		python = [registry languageWithIdentifier:@"python"];
		OAK_ASSERT(python.usesExtensionServer && python.enabled && !python.hasOwnCommand);
		OAK_ASSERT([python.command isEqualToString:server.command]);

		// Ending an edit without a change does not make it the user's command.
		[registry setCommand:server.command forLanguage:@"python"];
		OAK_ASSERT(![registry languageWithIdentifier:@"python"].hasOwnCommand);

		// The user's command wins, and clearing it returns to the choice.
		[registry setCommand:@"pylsp" forLanguage:@"python"];
		python = [registry languageWithIdentifier:@"python"];
		OAK_ASSERT([python.command isEqualToString:@"pylsp"] && !python.usesExtensionServer);
		[registry setCommand:@"" forLanguage:@"python"];
		OAK_ASSERT([registry languageWithIdentifier:@"python"].usesExtensionServer);

		// Uninstalled, then turned off.
		registry.extensionServers = @[ ];
		OAK_ASSERT([[registry languageWithIdentifier:@"python"].command isEqualToString:original]);
		registry.extensionServers = @[ server ];
		[registry setExtensionServer:nil forLanguage:@"python"];
		OAK_ASSERT([[registry languageWithIdentifier:@"python"].command isEqualToString:original]);

		// Typing the default command also turns it off.
		[registry setExtensionServer:server forLanguage:@"python"];
		[registry setCommand:original forLanguage:@"python"];
		OAK_ASSERT([registry languageWithIdentifier:@"python"].chosenExtensionServer == nil);
		[registry setEnabled:NO forLanguage:@"python"];
		OAK_ASSERT([NSUserDefaults.standardUserDefaults objectForKey:kUserDefaultsLSPLanguagesKey] == nil);
	});
}

// What the user agreed to run is a command, not whatever the extension has later.
void test_lsp_extension_server_is_chosen_again_after_it_changed ()
{
	WithCleanLanguages(^(LSPLanguageRegistry* registry){
		registry.extensionServers = @[ Server(@"rust-lang.rust-analyzer", @"/ext-1.0") ];
		[registry setExtensionServer:registry.extensionServers[0] forLanguage:@"rust"];
		LSPLanguage* rust = [registry languageWithIdentifier:@"rust"];
		OAK_ASSERT([rust.command isEqualToString:@"/ext-1.0/server/rust-analyzer"]);
		OAK_ASSERT([rust.missingFile isEqualToString:@"/ext-1.0/server/rust-analyzer"]);
		OAK_ASSERT(rust.executablePath == nil);

		registry.extensionServers = @[ Server(@"rust-lang.rust-analyzer", @"/ext-2.0") ];
		rust = [registry languageWithIdentifier:@"rust"];
		OAK_ASSERT([rust.command isEqualToString:rust.defaultCommand]);
		OAK_ASSERT_EQ(rust.extensionServers.count, 1);
	});
}

void test_lsp_extension_servers_of_several_languages ()
{
	WithCleanLanguages(^(LSPLanguageRegistry* registry){
		VSCodeLanguageServer* swift = Server(@"swiftlang.swift-vscode");
		VSCodeLanguageServer* zig   = Server(@"ziglang.vscode-zig");
		registry.extensionServers = @[ swift, zig ];
		OAK_ASSERT_EQ([registry languageWithIdentifier:@"swift"].extensionServers.count, 0); // is the default
		[registry setExtensionServer:swift forLanguage:@"c"];
		OAK_ASSERT([registry languageWithIdentifier:@"c"].usesExtensionServer);
		OAK_ASSERT(![registry languageWithIdentifier:@"cpp"].usesExtensionServer); // chosen per language

		// One that is not built in is listed with its extension, without a command.
		LSPLanguage* language = [registry languageWithIdentifier:@"zig"];
		OAK_ASSERT(language && !language.custom && !language.command.length);
		[registry setExtensionServer:zig forLanguage:@"zig"];
		OAK_ASSERT([[registry languageWithIdentifier:@"zig"].command isEqualToString:@"zls"]);
		registry.extensionServers = @[ ];
		OAK_ASSERT([registry languageWithIdentifier:@"zig"] == nil);

		// The user's own command for it stays.
		registry.extensionServers = @[ zig ];
		[registry setCommand:@"my-zls" forLanguage:@"zig"];
		registry.extensionServers = @[ ];
		language = [registry languageWithIdentifier:@"zig"];
		OAK_ASSERT(language.custom && [language.command isEqualToString:@"my-zls"]);

		// Damaged settings choose nothing.
		[NSUserDefaults.standardUserDefaults setObject:@{ @"c": @{ @"extension": @"junk" }, @"cpp": @{ @"extension": @{ @"identifier": @1 } } } forKey:kUserDefaultsLSPLanguagesKey];
		registry.extensionServers = @[ swift ];
		OAK_ASSERT(![registry languageWithIdentifier:@"c"].usesExtensionServer);
		OAK_ASSERT(![registry languageWithIdentifier:@"cpp"].usesExtensionServer);
	});
}

// As the application connects the registry to BundlesManager.
void test_lsp_extension_servers_binding ()
{
	WithCleanLanguages(^(LSPLanguageRegistry* registry){
		NSMutableDictionary* provider = [NSMutableDictionary dictionary];
		[provider setValue:@[ Server(@"ziglang.vscode-zig") ] forKey:@"servers"];
		[registry bind:@"extensionServers" toObject:provider withKeyPath:@"servers" options:nil];
		OAK_ASSERT([registry languageWithIdentifier:@"zig"] != nil);
		[provider setValue:@[ ] forKey:@"servers"];
		OAK_ASSERT([registry languageWithIdentifier:@"zig"] == nil);
		[registry unbind:@"extensionServers"];
	});
}

void test_lsp_extension_server_in_settings ()
{
	WithCleanLanguages(^(LSPLanguageRegistry* registry){
		VSCodeLanguageServer* server = Server(@"ms-python.vscode-pylance");
		registry.extensionServers = @[ server ];
		LanguageServersPreferences* page = [[LanguageServersPreferences alloc] init];
		[page.view layoutSubtreeIfNeeded];
		OAK_ASSERT(!page.serverPopUpButton.enabled);

		NSTableView* table = page.tableView;
		NSTableColumn* sourceColumn  = [table tableColumnWithIdentifier:@"source"];
		NSTableColumn* commandColumn = [table tableColumnWithIdentifier:@"command"];
		NSUInteger row = [[registry.languages valueForKey:@"identifier"] indexOfObject:@"python"];
		[table selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
		OAK_ASSERT(page.serverPopUpButton.enabled);
		OAK_ASSERT_EQ(page.serverPopUpButton.numberOfItems, 2);
		OAK_ASSERT_EQ(page.serverPopUpButton.indexOfSelectedItem, 0);
		OAK_ASSERT([[table.dataSource tableView:table objectValueForTableColumn:sourceColumn row:row] isEqual:@"Default"]);

		[page useExtensionServer:server];
		OAK_ASSERT_EQ(page.serverPopUpButton.indexOfSelectedItem, 1);
		OAK_ASSERT([[table.dataSource tableView:table objectValueForTableColumn:sourceColumn row:row] isEqual:@"Extension"]);
		OAK_ASSERT([[table.dataSource tableView:table objectValueForTableColumn:commandColumn row:row] isEqual:server.command]);

		[table.dataSource tableView:table setObjectValue:@"pylsp" forTableColumn:commandColumn row:row];
		OAK_ASSERT(!page.serverPopUpButton.enabled);
		OAK_ASSERT([[table.dataSource tableView:table objectValueForTableColumn:sourceColumn row:row] isEqual:@"Custom"]);
		[table.dataSource tableView:table setObjectValue:@"" forTableColumn:commandColumn row:row];
		[page useExtensionServer:nil];
		OAK_ASSERT([[table.dataSource tableView:table objectValueForTableColumn:sourceColumn row:row] isEqual:@"Default"]);

		// The extensions changed while the page is shown: the rows are others.
		registry.extensionServers = @[ Server(@"jnoortheen.nix-ide"), Server(@"ziglang.vscode-zig") ];
		[table.dataSource tableView:table setObjectValue:@"pylsp" forTableColumn:commandColumn row:row];
		OAK_ASSERT_EQ(table.numberOfRows, (NSInteger)registry.languages.count);
		OAK_ASSERT([[registry languageWithIdentifier:@"python"].command isEqualToString:@"pylsp"]);
	});
}
