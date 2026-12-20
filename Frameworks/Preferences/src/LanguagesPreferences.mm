#import "LanguagesPreferences.h"
#import "LanguageChoices.h"
#import "LanguageList.h"
#import "LanguageServersPreferences.h"
#import "PluginCatalog.h"
#import "LSPLanguageRegistry.h"
#import "LSPServerApproval.h"
#import <BundlesManager/BundlesManager.h>
#import <OakAppKit/OakUIConstructionFunctions.h>

static NSUserInterfaceItemIdentifier const kColumnName   = @"name";
static NSUserInterfaceItemIdentifier const kColumnDetail = @"detail";
static NSUserInterfaceItemIdentifier const kColumnLink   = @"link";
static NSUserInterfaceItemIdentifier const kSwitchCell   = @"switch";
static NSUserInterfaceItemIdentifier const kRadioCell    = @"radio";
static NSUserInterfaceItemIdentifier const kPluginCell   = @"plugin";

static NSString* const kHint = @"Space switches the selected row, Return opens where it is managed. A language has one parser and one language server: turning one on turns off the others, and clicking the one in use turns it off.";

// Space switches the selected row, and Return follows its link.
@interface LanguagesOutlineView : NSOutlineView
@property (nonatomic, weak) id switchTarget;
@property (nonatomic) SEL switchAction;
@property (nonatomic) SEL linkAction;
@end

@implementation LanguagesOutlineView
- (void)keyDown:(NSEvent*)event
{
	if([event.charactersIgnoringModifiers isEqualToString:@" "] && self.selectedRow != -1)
			[NSApp sendAction:_switchAction to:_switchTarget from:self];
	else if([event.charactersIgnoringModifiers isEqualToString:@"\r"] && self.selectedRow != -1)
			[NSApp sendAction:_linkAction to:_switchTarget from:self];
	else	[super keyDown:event];
}
@end

@interface LanguagesPreferences () <NSOutlineViewDataSource, NSOutlineViewDelegate, NSSearchFieldDelegate, NSMenuDelegate>
{
	LanguageList* _list;
	NSArray<LanguageNode*>* _languages; // those shown
	NSTextField* _noteLabel;
	NSButton* _serverOptionsButton;
	BOOL _isSwitching;
}
@property (nonatomic, readwrite) NSOutlineView* outlineView;
@property (nonatomic, readwrite) NSSearchField* searchField;
@end

@implementation LanguagesPreferences
- (NSImage*)toolbarItemImage { return PreferencesToolbarImage(@"list.bullet.indent", @"Languages", nil); }

- (instancetype)init
{
	return [self initWithLanguageList:nil];
}

- (instancetype)initWithLanguageList:(LanguageList*)list
{
	if(self = [super initWithNibName:nil bundle:nil])
	{
		_list = list; // otherwise created when shown, as it has to look at all bundle items
		self.identifier = @"Languages";
		self.title      = @"Languages";
	}
	return self;
}

- (void)dealloc
{
	[NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)loadView
{
	_list = _list ?: [[LanguageList alloc] initWithChoices:LanguageChoices.sharedInstance serverRegistry:LSPLanguageRegistry.sharedInstance catalog:[[PluginCatalog alloc] initWithBundlesSource:BundlesManager.sharedInstance]];

	_searchField = [[NSSearchField alloc] initWithFrame:NSZeroRect];
	_searchField.placeholderString     = @"Language, scope, file type or bundle";
	_searchField.sendsSearchStringImmediately = YES;
	_searchField.target                = self;
	_searchField.action                = @selector(search:);
	_searchField.accessibilityLabel    = @"Search languages";

	LanguagesOutlineView* outlineView = [[LanguagesOutlineView alloc] initWithFrame:NSZeroRect];
	outlineView.switchTarget = self;
	outlineView.switchAction = @selector(switchSelectedNode:);
	outlineView.linkAction   = @selector(openLinkOfSelectedNode:);
	_outlineView = outlineView;
	_outlineView.menu = [[NSMenu alloc] init];
	_outlineView.menu.delegate = self;

	NSTableColumn* nameColumn = [[NSTableColumn alloc] initWithIdentifier:kColumnName];
	nameColumn.title = @"Language";
	nameColumn.width = 250;
	NSTableColumn* detailColumn = [[NSTableColumn alloc] initWithIdentifier:kColumnDetail];
	detailColumn.title = @"Origin";
	detailColumn.width = 330;
	NSTableColumn* linkColumn = [[NSTableColumn alloc] initWithIdentifier:kColumnLink];
	linkColumn.title        = @"Managed in";
	linkColumn.width        = 136;
	linkColumn.minWidth     = 136;
	linkColumn.maxWidth     = 136;
	for(NSTableColumn* column in @[ nameColumn, detailColumn, linkColumn ])
	{
		column.editable = NO;
		[_outlineView addTableColumn:column];
	}
	_outlineView.outlineTableColumn              = nameColumn;
	_outlineView.autoresizesOutlineColumn        = NO; // would push the links out of view
	_outlineView.allowsColumnReordering          = NO;
	_outlineView.usesAlternatingRowBackgroundColors = YES;
	_outlineView.columnAutoresizingStyle         = NSTableViewUniformColumnAutoresizingStyle;
	_outlineView.rowSizeStyle                    = NSTableViewRowSizeStyleCustom;
	_outlineView.rowHeight                       = 20;
	_outlineView.accessibilityLabel              = @"Languages";
	_outlineView.delegate                        = self;
	_outlineView.dataSource                      = self;

	NSScrollView* scrollView = [[NSScrollView alloc] initWithFrame:NSZeroRect];
	scrollView.hasVerticalScroller = YES;
	scrollView.autohidesScrollers  = YES;
	scrollView.borderType          = NSBezelBorder;
	scrollView.documentView        = _outlineView;

	_noteLabel = [NSTextField wrappingLabelWithString:kHint];
	_noteLabel.font      = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
	_noteLabel.textColor = NSColor.secondaryLabelColor;
	[_noteLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

	_serverOptionsButton = OakCreateButton(@"Server Options…");
	_serverOptionsButton.target  = self;
	_serverOptionsButton.action  = @selector(showServerOptions:);
	_serverOptionsButton.toolTip = @"Show the command and options of the selected language’s server.";
	[_serverOptionsButton setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];

	NSDictionary* views = @{
		@"search":    _searchField,
		@"languages": scrollView,
		@"note":      _noteLabel,
		@"server":    _serverOptionsButton,
	};
	NSView* view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 860, 600)];
	OakAddAutoLayoutViewsToSuperview(views.allValues, view);
	[view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|-[search]-|" options:0 metrics:nil views:views]];
	[view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|-[languages(>=50)]-|" options:0 metrics:nil views:views]];
	[view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|-[note]-12-[server]-|" options:NSLayoutFormatAlignAllTop metrics:nil views:views]];
	[view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|-[search]-8-[languages(>=50)]-10-[note(==58)]-|" options:0 metrics:nil views:views]];
	self.view = view;

	_languages = _list.languages;
	[_outlineView reloadData];
	[self updateSelection];

	[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(settingsDidChange:) name:LanguageChoicesDidChangeNotification object:nil];
	[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(settingsDidChange:) name:LSPLanguageSettingsDidChangeNotification object:nil];
}

- (void)viewWillAppear
{
	[super viewWillAppear];
	[self reload]; // the installed bundles may be others than when the page was last shown
}

- (LanguageNode*)selectedNode
{
	NSInteger row = _outlineView.selectedRow;
	return row == -1 ? nil : [_outlineView itemAtRow:row];
}

// Several follow each other, and none matters while the page is being changed
- (void)settingsDidChange:(NSNotification*)notification
{
	if(_isSwitching)
		return;
	[NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(reload) object:nil];
	[self performSelector:@selector(reload) withObject:nil afterDelay:0];
}

- (void)reload
{
	[_list reload];
	[self showLanguages];
}

// The nodes are new ones, so find those expanded and selected again
- (void)showLanguages
{
	NSMutableSet<NSString*>* expanded = [NSMutableSet set];
	for(NSInteger row = 0; row < _outlineView.numberOfRows; ++row)
	{
		LanguageNode* node = [_outlineView itemAtRow:row];
		if([_outlineView isItemExpanded:node])
			[expanded addObject:node.identifier];
	}
	NSString* selected = self.selectedNode.identifier;

	_languages = [_list languagesMatching:_searchField.stringValue];
	[_outlineView reloadData];
	for(NSInteger row = 0; row < _outlineView.numberOfRows; ++row) // grows while expanding
	{
		LanguageNode* node = [_outlineView itemAtRow:row];
		if([expanded containsObject:node.identifier])
			[_outlineView expandItem:node];
	}

	NSInteger selectedRow = -1;
	for(NSInteger row = 0; selected && row < _outlineView.numberOfRows; ++row)
	{
		if([[[_outlineView itemAtRow:row] identifier] isEqualToString:selected])
			selectedRow = row;
	}
	[_outlineView selectRowIndexes:selectedRow == -1 ? [NSIndexSet indexSet] : [NSIndexSet indexSetWithIndex:selectedRow] byExtendingSelection:NO];
	[self updateSelection];
}

- (void)updateSelection
{
	LanguageNode* node = self.selectedNode;
	_noteLabel.stringValue       = node.note ?: kHint;
	_serverOptionsButton.enabled = node.serverLanguageIdentifier != nil;
}

// ===========
// = Actions =
// ===========

- (IBAction)search:(id)sender
{
	[self showLanguages];
	if(_searchField.stringValue.length && _languages.count == 1)
		[_outlineView expandItem:_languages.firstObject];
}

- (BOOL)control:(NSControl*)control textView:(NSTextView*)textView doCommandBySelector:(SEL)command
{
	if(command != @selector(moveDown:) || !_outlineView.numberOfRows)
		return NO;
	if(_outlineView.selectedRow == -1)
		[_outlineView selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
	return [self.view.window makeFirstResponder:_outlineView];
}

- (IBAction)showServerOptions:(id)sender
{
	if(NSString* identifier = self.selectedNode.serverLanguageIdentifier)
		[self openLink:[SettingsLink linkToItem:identifier inPane:kLanguageServersPreferencesIdentifier title:nil]];
}

- (void)openLink:(SettingsLink*)link
{
	if(link && ![_navigator openLink:link])
	{
		NSBeep();
		[self reload]; // what it led to is gone
	}
}

- (IBAction)openLinkOfSelectedNode:(id)sender
{
	LanguageNode* node = self.selectedNode;
	if(node.kind != LanguageNodeKindLanguage && !node.link) // a part is managed with its plugin
		node = [_outlineView parentForItem:node];
	if(node.link)
			[self openLink:node.link];
	else	NSBeep();
}

- (IBAction)takeLinkFrom:(id)sender
{
	NSInteger row = [_outlineView rowForView:sender];
	LanguageNode* node = row == -1 ? nil : [_outlineView itemAtRow:row];
	[self openLink:node.link];
}

- (IBAction)takeLinkFromMenuItem:(NSMenuItem*)sender
{
	[self openLink:sender.representedObject];
}

- (void)menuNeedsUpdate:(NSMenu*)menu
{
	[menu removeAllItems];
	NSInteger row = _outlineView.clickedRow != -1 ? _outlineView.clickedRow : _outlineView.selectedRow;
	LanguageNode* node = row == -1 ? nil : [_outlineView itemAtRow:row];
	NSMutableArray<SettingsLink*>* links = [NSMutableArray array];
	for(LanguageNode* ancestor = node; ancestor; ancestor = [_outlineView parentForItem:ancestor])
	{
		if(ancestor.link && ![[links valueForKey:@"title"] containsObject:ancestor.link.title])
			[links addObject:ancestor.link];
	}
	for(SettingsLink* link in links)
	{
		NSMenuItem* item = [menu addItemWithTitle:link.title action:@selector(takeLinkFromMenuItem:) keyEquivalent:@""];
		item.target            = self;
		item.representedObject = link;
	}
}

- (IBAction)switchSelectedNode:(id)sender
{
	LanguageNode* node = self.selectedNode;
	if(node.kind == LanguageNodeKindLanguage)
	{
		if([_outlineView isItemExpanded:node])
				[_outlineView collapseItem:node];
		else	[_outlineView expandItem:node];
	}
	else
	{
		[self switchNode:node];
	}
}

- (IBAction)takeStateFrom:(id)sender
{
	NSInteger row = [_outlineView rowForView:sender];
	if(row == -1)
		return;
	LanguageNode* node = [_outlineView itemAtRow:row];
	[_outlineView selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
	[self switchNode:node];
}

// What is partly on gets turned on
- (void)switchNode:(LanguageNode*)node
{
	if(!node.isSwitchable)
		return NSBeep();

	BOOL const flag = node.state != NSControlStateValueOn;
	if(flag && node.serverToApprove)
	{
		[self showLanguages]; // the button shows the new state already
		NSString* name = [LSPLanguageRegistry.sharedInstance languageWithIdentifier:node.serverLanguageIdentifier].name;
		LSPAskToUseServer(node.serverToApprove, name, self.view.window, ^(BOOL approved){
			if(!approved)
				return;
			[self change:^{ [self->_list approveServerOfNode:node]; }];
		});
		return;
	}
	[self change:^{ [self->_list setOn:flag forNode:node]; }];
}

- (void)change:(void(^)())block
{
	_isSwitching = YES;
	block();
	_isSwitching = NO;
	[self showLanguages];
}

// ================
// = Outline View =
// ================

- (NSArray<LanguageNode*>*)childrenOfItem:(LanguageNode*)node
{
	return node ? node.children : _languages;
}

- (NSInteger)outlineView:(NSOutlineView*)outlineView numberOfChildrenOfItem:(id)item
{
	return [self childrenOfItem:item].count;
}

- (id)outlineView:(NSOutlineView*)outlineView child:(NSInteger)index ofItem:(id)item
{
	return [self childrenOfItem:item][index];
}

- (BOOL)outlineView:(NSOutlineView*)outlineView isItemExpandable:(LanguageNode*)node
{
	// Without asking languages for their plugins, which is slow for all of them
	return node.kind == LanguageNodeKindLanguage || node.children.count;
}

- (NSString*)outlineView:(NSOutlineView*)outlineView typeSelectStringForTableColumn:(NSTableColumn*)column item:(LanguageNode*)node
{
	return [column.identifier isEqualToString:kColumnName] ? node.title : nil;
}

- (NSTableCellView*)textCellWithIdentifier:(NSUserInterfaceItemIdentifier)identifier
{
	NSTableCellView* cell = [_outlineView makeViewWithIdentifier:identifier owner:self];
	if(cell)
		return cell;

	cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
	cell.identifier = identifier;
	NSTextField* label = [NSTextField labelWithString:@""];
	label.lineBreakMode = NSLineBreakByTruncatingTail;
	cell.textField = label;
	OakAddAutoLayoutViewsToSuperview(@[ label ], cell);
	[NSLayoutConstraint activateConstraints:@[
		[label.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:2],
		[label.trailingAnchor constraintLessThanOrEqualToAnchor:cell.trailingAnchor constant:-2],
		[label.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
	]];
	return cell;
}

// A checkbox, the icon for where the plugin is from, and its name
- (NSTableCellView*)pluginCellForNode:(LanguageNode*)node
{
	NSTableCellView* cell = [_outlineView makeViewWithIdentifier:kPluginCell owner:self];
	if(!cell)
	{
		cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
		cell.identifier = kPluginCell;

		NSButton* button = [NSButton checkboxWithTitle:@"" target:self action:@selector(takeStateFrom:)];
		button.imagePosition         = NSImageOnly;
		button.refusesFirstResponder = YES; // the outline view has the keyboard focus

		NSImageView* imageView = [NSImageView imageViewWithImage:PluginKindImage(node.pluginKind)];
		imageView.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightMedium];
		cell.imageView = imageView;

		NSTextField* label = [NSTextField labelWithString:@""];
		label.lineBreakMode        = NSLineBreakByTruncatingTail;
		label.accessibilityElement = NO; // the checkbox has it
		// Switches, as clicking the title of other checkboxes does
		[label addGestureRecognizer:[[NSClickGestureRecognizer alloc] initWithTarget:self action:@selector(didClickPluginName:)]];
		cell.textField = label;

		OakAddAutoLayoutViewsToSuperview(@[ button, imageView, label ], cell);
		[NSLayoutConstraint activateConstraints:@[
			[button.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:2],
			[imageView.leadingAnchor constraintEqualToAnchor:button.trailingAnchor constant:5],
			[imageView.widthAnchor constraintEqualToConstant:18],
			[label.leadingAnchor constraintEqualToAnchor:imageView.trailingAnchor constant:3],
			[label.trailingAnchor constraintLessThanOrEqualToAnchor:cell.trailingAnchor constant:-2],
			[button.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
			[imageView.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
			[label.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
		]];
	}

	[self updateButton:cell.subviews.firstObject forNode:node];
	cell.imageView.image              = PluginKindImage(node.pluginKind);
	cell.imageView.toolTip            = PluginKindName(node.pluginKind);
	cell.imageView.accessibilityLabel = PluginKindName(node.pluginKind);
	cell.textField.stringValue        = node.title;
	return cell;
}

- (void)didClickPluginName:(NSGestureRecognizer*)recognizer
{
	[self takeStateFrom:recognizer.view];
}

- (void)updateButton:(NSButton*)button forNode:(LanguageNode*)node
{
	button.allowsMixedState   = node.state == NSControlStateValueMixed;
	button.state              = node.state;
	button.enabled            = node.isSwitchable;
	button.accessibilityLabel = node.fullTitle;
	button.accessibilityHelp  = node.note;
}

- (NSTableCellView*)buttonCellForNode:(LanguageNode*)node
{
	NSUserInterfaceItemIdentifier identifier = node.isExclusive ? kRadioCell : kSwitchCell;
	NSTableCellView* cell = [_outlineView makeViewWithIdentifier:identifier owner:self];
	if(!cell)
	{
		cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
		cell.identifier = identifier;
		NSButton* button = node.isExclusive ? [NSButton radioButtonWithTitle:@"" target:self action:@selector(takeStateFrom:)] : [NSButton checkboxWithTitle:@"" target:self action:@selector(takeStateFrom:)];
		button.lineBreakMode   = NSLineBreakByTruncatingTail;
		button.refusesFirstResponder = YES; // the outline view has the keyboard focus
		[button setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
		OakAddAutoLayoutViewsToSuperview(@[ button ], cell);
		[NSLayoutConstraint activateConstraints:@[
			[button.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:2],
			[button.trailingAnchor constraintLessThanOrEqualToAnchor:cell.trailingAnchor constant:-2],
			[button.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
		]];
	}

	NSButton* button = cell.subviews.firstObject;
	button.title = node.title;
	[self updateButton:button forNode:node];
	return cell;
}

- (NSTableCellView*)linkCellForNode:(LanguageNode*)node
{
	if(!node.link)
		return nil;

	NSTableCellView* cell = [_outlineView makeViewWithIdentifier:kColumnLink owner:self];
	if(!cell)
	{
		cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
		cell.identifier = kColumnLink;
		NSButton* button = [NSButton buttonWithTitle:@"" target:self action:@selector(takeLinkFrom:)];
		button.bordered          = NO;
		button.font              = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
		button.contentTintColor  = NSColor.linkColor;
		button.accessibilityRole = NSAccessibilityLinkRole;
		OakAddAutoLayoutViewsToSuperview(@[ button ], cell);
		[NSLayoutConstraint activateConstraints:@[
			[button.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:2],
			[button.trailingAnchor constraintLessThanOrEqualToAnchor:cell.trailingAnchor constant:-2],
			[button.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
		]];
	}
	NSButton* button = cell.subviews.firstObject;
	button.title              = node.link.title;
	button.accessibilityLabel = [NSString stringWithFormat:@"%@: %@", node.link.title, node.fullTitle];
	button.toolTip            = button.accessibilityLabel;
	return cell;
}

- (NSView*)outlineView:(NSOutlineView*)outlineView viewForTableColumn:(NSTableColumn*)column item:(LanguageNode*)node
{
	if([column.identifier isEqualToString:kColumnLink])
		return [self linkCellForNode:node];

	NSTableCellView* cell;
	if([column.identifier isEqualToString:kColumnDetail])
	{
		cell = [self textCellWithIdentifier:kColumnDetail];
		cell.textField.stringValue = node.detail ?: @"";
		cell.textField.textColor   = NSColor.secondaryLabelColor;
		cell.textField.font        = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
	}
	else if(node.kind == LanguageNodeKindLanguage)
	{
		cell = [self textCellWithIdentifier:kColumnName];
		cell.textField.stringValue = node.title;
	}
	else
	{
		cell = node.kind == LanguageNodeKindPlugin ? [self pluginCellForNode:node] : [self buttonCellForNode:node];
	}
	cell.toolTip = node.note ?: node.detail;
	return cell;
}

- (void)outlineViewSelectionDidChange:(NSNotification*)notification
{
	[self updateSelection];
}
@end
