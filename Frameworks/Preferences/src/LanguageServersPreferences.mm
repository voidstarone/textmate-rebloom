#import "LanguageServersPreferences.h"
#import "LSPLanguageRegistry.h"
#import "AsdfTools.h"
#import <BundlesManager/VSCodeLanguageServer.h>
#import <OakAppKit/OakUIConstructionFunctions.h>
#import <io/path.h>
#import <ns/ns.h>

NSString* const kLanguageServersPreferencesIdentifier = @"Language Servers";

static NSString* const kColumnLanguage = @"language";
static NSString* const kColumnEnabled  = @"enabled";
static NSString* const kColumnCommand  = @"command";
static NSString* const kColumnSource   = @"source";
static NSString* const kColumnStatus   = @"status";

@interface LanguageServersPreferences () <NSTableViewDelegate, NSTableViewDataSource, NSTextViewDelegate>
{
	NSArray<LSPLanguage*>* _languages;
	NSMutableDictionary<NSString*, NSNumber*>* _foundCommands; // so that drawing does not search PATH
	NSString* _editedLanguage; // whose options the text view shows
	NSTextField* _serverLabel;
	NSTextField* _serverHint;
	NSTextField* _initOptionsLabel;
	NSTextField* _initOptionsError;
	NSButton* _removeButton;
	NSButton* _chooseButton;
}
@property (nonatomic, readwrite) NSTableView* tableView;
@property (nonatomic, readwrite) NSTextView* optionsTextView;
@property (nonatomic, readwrite) NSPopUpButton* serverPopUpButton;
@property (nonatomic, readwrite) NSButton* askAgainCheckBox;
@end

@implementation LanguageServersPreferences
- (NSImage*)toolbarItemImage { return PreferencesToolbarImage(@"chevron.left.forwardslash.chevron.right", @"Language Servers", nil); }

- (id)init
{
	if(self = [self initWithNibName:nil bundle:nil])
	{
		self.identifier = kLanguageServersPreferencesIdentifier;
		self.title      = @"Language Servers";
	}
	return self;
}

- (void)addColumn:(NSString*)identifier title:(NSString*)title width:(CGFloat)width editable:(BOOL)editable cell:(NSCell*)cell
{
	NSTableColumn* column = [[NSTableColumn alloc] initWithIdentifier:identifier];
	column.title    = title;
	column.width    = width;
	column.editable = editable;
	if(cell)
		column.dataCell = cell;
	if([identifier isEqualToString:kColumnCommand])
	{
		column.resizingMask = NSTableColumnAutoresizingMask|NSTableColumnUserResizingMask;
	}
	else
	{
		column.resizingMask = NSTableColumnNoResizing;
		column.minWidth = column.maxWidth = width;
	}
	[_tableView addTableColumn:column];
}

static NSTextField* CreateHint (NSString* text)
{
	NSTextField* hint = [NSTextField wrappingLabelWithString:text];
	hint.font       = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
	hint.textColor  = NSColor.secondaryLabelColor;
	hint.selectable = NO;
	[hint setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
	return hint;
}

static NSScrollView* CreateScrollView (NSView* documentView)
{
	NSScrollView* scrollView = [[NSScrollView alloc] initWithFrame:NSZeroRect];
	scrollView.hasVerticalScroller = YES;
	scrollView.autohidesScrollers  = YES;
	scrollView.borderType          = NSBezelBorder;
	scrollView.documentView        = documentView;
	return scrollView;
}

- (void)loadView
{
	NSButtonCell* enabledCell = [[NSButtonCell alloc] init];
	enabledCell.buttonType  = NSButtonTypeSwitch;
	enabledCell.controlSize = NSControlSizeSmall;
	enabledCell.title       = @"";

	_tableView = [[NSTableView alloc] initWithFrame:NSZeroRect];
	_tableView.allowsColumnReordering  = NO;
	_tableView.usesAlternatingRowBackgroundColors = YES;
	_tableView.delegate   = self;
	_tableView.dataSource = self;
	[self addColumn:kColumnEnabled  title:@""         width:20  editable:YES cell:enabledCell];
	[self addColumn:kColumnLanguage title:@"Language" width:110 editable:NO  cell:nil];
	[self addColumn:kColumnCommand  title:@"Command"  width:275 editable:YES cell:nil];
	[self addColumn:kColumnSource   title:@"Source"   width:66  editable:NO  cell:nil];
	[self addColumn:kColumnStatus   title:@"Status"   width:70  editable:NO  cell:nil];
	_tableView.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle; // only Command resizes

	NSButton* addButton = [NSButton buttonWithImage:[NSImage imageNamed:NSImageNameAddTemplate] target:self action:@selector(addLanguage:)];
	addButton.toolTip = @"Add a language";
	_removeButton = [NSButton buttonWithImage:[NSImage imageNamed:NSImageNameRemoveTemplate] target:self action:@selector(removeLanguage:)];
	_removeButton.toolTip = @"Remove a language you added";
	for(NSButton* button in @[ addButton, _removeButton ])
		button.bezelStyle = NSBezelStyleSmallSquare;

	_chooseButton = OakCreateButton(@"Choose Server…");
	_chooseButton.target  = self;
	_chooseButton.action  = @selector(chooseServer:);
	_chooseButton.toolTip = @"Choose the server’s executable. Arguments are kept.";
	[_chooseButton setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];

	NSTextField* hint = CreateHint(@"Checked languages use their server in every project. A project’s .tm_properties can override this with lspEnabled and lspCommand, and its .tool-versions selects the asdf version.");

	_serverLabel = OakCreateLabel(@"Server:");
	_serverPopUpButton = OakCreatePopUpButton();
	_serverPopUpButton.target = self;
	_serverPopUpButton.action = @selector(takeServerFrom:);
	_serverHint = CreateHint(@"");
	_askAgainCheckBox = OakCreateCheckBox(@"Ask again when an extension’s server changes");
	_askAgainCheckBox.target  = self;
	_askAgainCheckBox.action  = @selector(takeAskAgainFrom:);
	_askAgainCheckBox.toolTip = @"For all languages. When off, updates of an extension whose server you chose are run without asking.";

	_initOptionsLabel = OakCreateLabel(@"");
	_initOptionsError = OakCreateLabel(@"Not a JSON object: not saved.");
	_initOptionsError.textColor = NSColor.systemRedColor;
	_initOptionsError.hidden    = YES;

	_optionsTextView = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 580, 80)];
	_optionsTextView.autoresizingMask = NSViewWidthSizable;
	_optionsTextView.font             = [NSFont userFixedPitchFontOfSize:NSFont.smallSystemFontSize];
	_optionsTextView.richText         = NO;
	_optionsTextView.allowsUndo       = YES;
	_optionsTextView.delegate         = self;
	// JSON needs its quotes and dashes as typed.
	_optionsTextView.automaticQuoteSubstitutionEnabled  = NO;
	_optionsTextView.automaticDashSubstitutionEnabled   = NO;
	_optionsTextView.automaticTextReplacementEnabled    = NO;
	_optionsTextView.automaticSpellingCorrectionEnabled = NO;

	NSDictionary* views = @{
		@"languages": CreateScrollView(_tableView),
		@"add":       addButton,
		@"remove":    _removeButton,
		@"hint":      hint,
		@"choose":    _chooseButton,
		@"server":    _serverLabel,
		@"servers":   _serverPopUpButton,
		@"source":    _serverHint,
		@"ask":       _askAgainCheckBox,
		@"label":     _initOptionsLabel,
		@"error":     _initOptionsError,
		@"options":   CreateScrollView(_optionsTextView),
	};

	NSView* view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 622, 600)];
	OakAddAutoLayoutViewsToSuperview(views.allValues, view);
	[view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|-[languages(>=50)]-|" options:0 metrics:nil views:views]];
	[view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|-[add(==20)]-(-1)-[remove(==add)]-12-[hint]-12-[choose]-|" options:NSLayoutFormatAlignAllTop metrics:nil views:views]];
	[view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|-[server]-[servers(==240)]-12-[source]-|" options:NSLayoutFormatAlignAllCenterY metrics:nil views:views]];
	[view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|-[label]-(>=8)-[error]-|" options:NSLayoutFormatAlignAllBaseline metrics:nil views:views]];
	[view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|-[options]-|" options:0 metrics:nil views:views]];
	[view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|-[languages(>=50)]-8-[hint]-16-[servers]-14-[ask]-16-[label]-6-[options(==90)]-|" options:0 metrics:nil views:views]];
	[_askAgainCheckBox.leadingAnchor constraintEqualToAnchor:_serverPopUpButton.leadingAnchor].active = YES;
	[view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:[add(==19)]" options:0 metrics:nil views:views]];
	[view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:[remove(==19)]" options:0 metrics:nil views:views]];
	self.view = view;

	[self reloadSelecting:nil];
}

- (void)viewWillAppear
{
	[super viewWillAppear];
	[self reloadSelecting:self.selectedLanguage.identifier]; // a server may have been installed meanwhile
}

- (void)viewWillDisappear
{
	[self saveInitOptions];
	[super viewWillDisappear];
}

- (LSPLanguage*)selectedLanguage
{
	NSInteger row = _tableView.selectedRow;
	return row >= 0 && row < (NSInteger)_languages.count ? _languages[row] : nil;
}

- (void)reloadSelecting:(NSString*)identifier
{
	_languages     = LSPLanguageRegistry.sharedInstance.languages;
	_foundCommands = [NSMutableDictionary dictionary];
	[_tableView reloadData];

	NSUInteger row = [_languages indexOfObjectPassingTest:^BOOL(LSPLanguage* language, NSUInteger index, BOOL* stop){ return [language.identifier isEqualToString:identifier]; }];
	[_tableView selectRowIndexes:row == NSNotFound ? [NSIndexSet indexSet] : [NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
	[self updateSelection];
}

- (void)updateSelection
{
	LSPLanguage* language = self.selectedLanguage;
	_removeButton.enabled         = language.custom;
	_chooseButton.enabled         = language != nil;
	_optionsTextView.editable = language != nil;
	_initOptionsLabel.stringValue = language ? [NSString stringWithFormat:@"Initialization options for %@ (JSON):", language.name] : @"Select a language to edit its initialization options.";

	[self updateServers];

	// Text that could not be saved stays while its language is selected.
	if(_editedLanguage != language.identifier && ![_editedLanguage isEqualToString:language.identifier])
	{
		_editedLanguage = language.identifier;
		_optionsTextView.string = language.initializationOptions ?: @"";
		_initOptionsError.hidden    = YES;
	}
}

- (IBAction)takeAskAgainFrom:(id)sender
{
	[_tableView abortEditing];
	LSPLanguageRegistry.sharedInstance.asksWhenExtensionServerChanges = _askAgainCheckBox.state == NSControlStateValueOn;
	[self reloadSelecting:self.selectedLanguage.identifier];
}

- (void)updateServers
{
	_askAgainCheckBox.state = LSPLanguageRegistry.sharedInstance.asksWhenExtensionServerChanges ? NSControlStateValueOn : NSControlStateValueOff;

	LSPLanguage* language = self.selectedLanguage;
	[_serverPopUpButton removeAllItems];
	[_serverPopUpButton.menu addItemWithTitle:(language.defaultCommand.length ? [NSString stringWithFormat:@"Default (%@)", language.defaultCommand] : @"None") action:nil keyEquivalent:@""];
	for(VSCodeLanguageServer* server in language.extensionServers)
	{
		NSMenuItem* item = [_serverPopUpButton.menu addItemWithTitle:[NSString stringWithFormat:@"VS Code: %@", server.extensionName] action:nil keyEquivalent:@""];
		item.representedObject = server;
		item.toolTip           = server.command;
	}
	NSInteger index = language.chosenExtensionServer ? [_serverPopUpButton indexOfItemWithRepresentedObject:language.chosenExtensionServer] : 0;
	[_serverPopUpButton selectItemAtIndex:index];
	_serverPopUpButton.enabled = language.extensionServers.count && !language.hasOwnCommand;

	if(!language)
		_serverHint.stringValue = @"";
	else if(!language.extensionServers.count)
		_serverHint.stringValue = @"No installed VS Code extension has another server for this language.";
	else if(language.hasOwnCommand)
		_serverHint.stringValue = @"Your own command is used. Clear it to choose.";
	else if(language.missingFile)
		_serverHint.stringValue = @"The extension’s folder is gone. Add the extension again in Bundles.";
	else if(language.changedExtensionServer)
		_serverHint.stringValue = [NSString stringWithFormat:@"“%@” has another version of its server than you chose. Choose it again to use it.", language.changedExtensionServer.extensionName];
	else if(language.usesExtensionServer)
		_serverHint.stringValue = language.chosenExtensionServer.bundledFile ? [NSString stringWithFormat:@"Runs a program of the extension in “%@”.", language.chosenExtensionServer.extensionFolder.lastPathComponent] : @"Runs the server this extension uses, which you install.";
	else
		_serverHint.stringValue = @"An installed VS Code extension has a server for this language.";
}

// The settings may have changed elsewhere too, such as the extensions installed.
- (void)refreshLanguages
{
	NSArray* previous = [_languages valueForKey:@"identifier"];
	NSString* selected = self.selectedLanguage.identifier;
	NSArray<LSPLanguage*>* languages = LSPLanguageRegistry.sharedInstance.languages;
	if([previous isEqualToArray:[languages valueForKey:@"identifier"]])
	{
		_languages = languages;
		[_tableView setNeedsDisplay:YES];
		[self updateServers];
	}
	else
	{
		[self reloadSelecting:selected];
	}
}

- (IBAction)takeServerFrom:(id)sender
{
	LSPLanguage* language        = self.selectedLanguage;
	VSCodeLanguageServer* server = _serverPopUpButton.selectedItem.representedObject;
	if(!language || server == language.chosenExtensionServer)
		return;
	if(!server)
		return [self useExtensionServer:nil];

	NSString* path = LSPPathForCommand(server.command);
	NSString* origin;
	if(server.bundledFile)
	{
		origin = @"The program is part of the extension and runs from the folder it was installed from. Only use extensions you trust.";
		if(!path)
			origin = [origin stringByAppendingFormat:@"\n\nIt can’t run yet: “%@” was not found.", to_ns(path::unescape(to_s(server.command)).front())];
	}
	else if(path)
		origin = [NSString stringWithFormat:@"This is %@, which is not part of the extension.", path];
	else
		origin = @"The program is not part of the extension and was not found. You need to install it.";

	NSAlert* alert = [[NSAlert alloc] init];
	alert.messageText     = [NSString stringWithFormat:@"Use the language server of “%@” for %@?", server.extensionName, language.name];
	alert.informativeText = [NSString stringWithFormat:@"When a file of this language is open and its checkbox is on, TextMate will run:\n\n%@\n\n%@", server.command, origin];
	[alert addButtonWithTitle:@"Use Server"];
	[alert addButtonWithTitle:@"Cancel"];
	[alert beginSheetModalForWindow:self.view.window completionHandler:^(NSModalResponse response){
		// The sheet blocks the window, so the language is still selected.
		if(response == NSAlertFirstButtonReturn)
				[self useExtensionServer:server];
		else	[self updateServers];
	}];
}

- (void)useExtensionServer:(VSCodeLanguageServer*)server
{
	LSPLanguage* language = self.selectedLanguage;
	if(!language)
		return;
	[_tableView abortEditing];
	[LSPLanguageRegistry.sharedInstance setExtensionServer:server forLanguage:language.identifier];
	[self reloadSelecting:language.identifier];
}

- (void)saveInitOptions
{
	if(_editedLanguage)
	{
		_initOptionsError.hidden = [LSPLanguageRegistry.sharedInstance setInitOptions:_optionsTextView.string forLanguage:_editedLanguage];
		NSArray<LSPLanguage*>* languages = LSPLanguageRegistry.sharedInstance.languages;
		if([[languages valueForKey:@"identifier"] isEqualToArray:[_languages valueForKey:@"identifier"]])
			_languages = languages; // otherwise the rows are replaced with the next reload
	}
}

- (void)textDidEndEditing:(NSNotification*)notification
{
	[self saveInitOptions];
}

- (IBAction)addLanguage:(id)sender
{
	NSTextField* field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 240, 22)];
	field.placeholderString = @"zig";

	NSAlert* alert = [[NSAlert alloc] init];
	alert.messageText     = @"Add a language";
	alert.informativeText = @"Enter its language server identifier. For languages not in the list this is the file extension, or the grammar’s scope without “source.”.";
	alert.accessoryView   = field;
	[alert addButtonWithTitle:@"Add"];
	[alert addButtonWithTitle:@"Cancel"];
	alert.window.initialFirstResponder = field;
	[alert beginSheetModalForWindow:self.view.window completionHandler:^(NSModalResponse response){
		if(response != NSAlertFirstButtonReturn)
			return;
		NSString* identifier = [field.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].lowercaseString;
		LSPLanguage* language = [LSPLanguageRegistry.sharedInstance addLanguageWithIdentifier:identifier];
		if(!language)
			NSBeep();
		// One that is already there is selected instead.
		[self reloadSelecting:(language ?: [LSPLanguageRegistry.sharedInstance languageForLanguageIds:@[ identifier ]]).identifier];
		[self.tableView scrollRowToVisible:self.tableView.selectedRow];
	}];
}

- (IBAction)removeLanguage:(id)sender
{
	LSPLanguage* language = self.selectedLanguage;
	if(!language.custom)
		return;
	[_tableView abortEditing];
	[LSPLanguageRegistry.sharedInstance removeLanguage:language.identifier];
	[self reloadSelecting:nil];
}

- (void)useServerAtPath:(NSString*)path
{
	LSPLanguage* language = self.selectedLanguage;
	if(!language || !path)
		return;
	[_tableView abortEditing];
	[LSPLanguageRegistry.sharedInstance setCommand:LSPCommandByReplacingExecutable(language.command, path) forLanguage:language.identifier];
	[self reloadSelecting:language.identifier];
}

- (IBAction)chooseServer:(id)sender
{
	LSPLanguage* language = self.selectedLanguage;
	if(!language)
		return;

	NSOpenPanel* panel = [NSOpenPanel openPanel];
	panel.message         = [NSString stringWithFormat:@"Choose the language server for %@.", language.name];
	panel.prompt          = @"Choose";
	panel.showsHiddenFiles = YES; // ~/.asdf, ~/.local
	panel.resolvesAliases = NO;   // a link such as Homebrew’s survives updates, its target does not
	if(NSString* current = LSPPathForCommand(language.command))
		panel.directoryURL = [NSURL fileURLWithPath:current.stringByDeletingLastPathComponent];
	[panel beginSheetModalForWindow:self.view.window completionHandler:^(NSModalResponse response){
		if(response != NSModalResponseOK)
			return;
		if([NSFileManager.defaultManager isExecutableFileAtPath:panel.URL.path])
				[self useServerAtPath:panel.URL.path];
		else	NSBeep();
	}];
}

// ========================
// = NSTableView Delegate =
// ========================

- (void)tableViewSelectionDidChange:(NSNotification*)notification
{
	[self saveInitOptions]; // the keyboard can change the selection without ending the edit
	[self updateSelection];
}

- (BOOL)isServerFound:(LSPLanguage*)language
{
	if(!_foundCommands[language.command])
		_foundCommands[language.command] = @(language.executablePath != nil);
	return _foundCommands[language.command].boolValue;
}

- (NSString*)tableView:(NSTableView*)tableView toolTipForCell:(NSCell*)cell rect:(NSRectPointer)rect tableColumn:(NSTableColumn*)column row:(NSInteger)row mouseLocation:(NSPoint)mouseLocation
{
	LSPLanguage* language = _languages[row];
	if([column.identifier isEqualToString:kColumnSource] && language.usesExtensionServer)
		return [NSString stringWithFormat:@"From the VS Code extension “%@”.", language.chosenExtensionServer.extensionName];
	if([column.identifier isEqualToString:kColumnSource] && language.changedExtensionServer)
		return [NSString stringWithFormat:@"The server of the VS Code extension “%@” changed since you chose it. Choose it again to use it.", language.changedExtensionServer.extensionName];
	if([column.identifier isEqualToString:kColumnCommand] && language.usesExtensionServer)
		return language.command;
	if(![column.identifier isEqualToString:kColumnStatus])
		return nil;
	if(NSString* missingFile = language.missingFile)
		return [NSString stringWithFormat:@"%@ is missing.", missingFile];
	NSString* path = language.executablePath;
	return [path.stringByDeletingLastPathComponent isEqualToString:[AsdfTools installed].shimsDirectory] ? [path stringByAppendingString:@"\nasdf picks the version from .tool-versions."] : path;
}

- (void)tableView:(NSTableView*)tableView willDisplayCell:(id)cell forTableColumn:(NSTableColumn*)column row:(NSInteger)row
{
	LSPLanguage* language = _languages[row];
	if([column.identifier isEqualToString:kColumnSource])
		[(NSTextFieldCell*)cell setTextColor:language.changedExtensionServer && !language.hasOwnCommand ? NSColor.systemOrangeColor : NSColor.controlTextColor];
	if(![column.identifier isEqualToString:kColumnStatus])
		return;
	NSColor* color = NSColor.secondaryLabelColor;
	if([self isServerFound:language])
		color = NSColor.systemGreenColor;
	else if(language.enabled)
		color = NSColor.systemRedColor;
	[(NSTextFieldCell*)cell setTextColor:color];
}

// ==========================
// = NSTableView DataSource =
// ==========================

- (NSInteger)numberOfRowsInTableView:(NSTableView*)tableView
{
	return _languages.count;
}

- (id)tableView:(NSTableView*)tableView objectValueForTableColumn:(NSTableColumn*)column row:(NSInteger)row
{
	LSPLanguage* language = _languages[row];
	if([column.identifier isEqualToString:kColumnLanguage])
		return language.name;
	else if([column.identifier isEqualToString:kColumnCommand])
		return language.command;
	else if([column.identifier isEqualToString:kColumnSource])
		return language.hasOwnCommand ? @"Custom" : (language.usesExtensionServer ? @"Extension" : (language.command.length ? @"Default" : @""));
	else if([column.identifier isEqualToString:kColumnStatus])
		return [self isServerFound:language] ? @"Found" : @"Not found";

	return @(language.enabled);
}

- (void)tableView:(NSTableView*)tableView setObjectValue:(id)value forTableColumn:(NSTableColumn*)column row:(NSInteger)row
{
	if(row >= (NSInteger)_languages.count)
		return;

	NSString* identifier = _languages[row].identifier;
	if([column.identifier isEqualToString:kColumnCommand])
	{
		[LSPLanguageRegistry.sharedInstance setCommand:value forLanguage:identifier];
	}
	else if([column.identifier isEqualToString:kColumnEnabled])
	{
		[LSPLanguageRegistry.sharedInstance setEnabled:[value boolValue] forLanguage:identifier];
	}
	[self refreshLanguages];
}
@end
