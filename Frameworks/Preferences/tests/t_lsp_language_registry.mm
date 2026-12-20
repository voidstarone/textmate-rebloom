#import "../src/LSPLanguageRegistry.h"
#import "../src/LanguageServersPreferences.h"
#import "../src/Keys.h"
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
