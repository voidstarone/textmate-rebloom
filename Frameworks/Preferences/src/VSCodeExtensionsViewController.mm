#import "VSCodeExtensionsViewController.h"
#import "BundleInstallHelper.h"
#import "ExtensionResultsViewController.h"
#import "ExtensionSearch.h"
#import "Keys.h"
#import "ListMessageView.h"
#import <OakAppKit/OakUIConstructionFunctions.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@interface VSCodeExtensionsViewController ()
{
	id <VSCodeExtensionRegistry> _registry;
	ListMessageView* _emptyView;
	NSTextField* _privacyLabel;
	NSTextField* _hintLabel;
}
@end

@implementation VSCodeExtensionsViewController
- (instancetype)initWithBundlesSource:(NSObject*)source registry:(id <VSCodeExtensionRegistry>)registry installHandler:(ExtensionInstallHandler)handler
{
	if(self = [super initWithBundlesSource:source])
	{
		self.title = @"VS Code Extensions";

		_registry = registry;
		_search   = [[ExtensionSearch alloc] initWithRegistry:registry];
		_resultsViewController = [[ExtensionResultsViewController alloc] initWithSearch:_search installer:[[ExtensionInstaller alloc] initWithRegistry:registry installHandler:handler] registry:registry];
		[self addChildViewController:_resultsViewController];
	}
	return self;
}

- (PluginKind)kind                  { return PluginKindVSCodeExtension; }
- (BOOL)listsBundle:(Bundle*)bundle { return bundle.extensionIdentifier != nil; }

- (NSPredicate*)predicateForSearch:(NSString*)text
{
	return [NSPredicate predicateWithFormat:@"name CONTAINS[cd] %@ OR extensionIdentifier CONTAINS[cd] %@", text, text];
}

- (NSArray<NSTableColumn*>*)makeColumns
{
	NSTableColumn* installedColumn = [self makeInstalledColumn];
	installedColumn.headerToolTip = @"Clear the checkbox to remove an extension";
	return @[
		installedColumn,
		[self columnWithIdentifier:@"name"                title:@"Extension"   width:130 resizingMask:NSTableColumnUserResizingMask],
		[self columnWithIdentifier:@"extensionIdentifier" title:@"Identifier"  width:190 resizingMask:NSTableColumnUserResizingMask],
		[self columnWithIdentifier:@"extensionVersion"    title:@"Version"     width:80  resizingMask:NSTableColumnUserResizingMask],
		[self columnWithIdentifier:@"textSummary"         title:@"Description" width:140 resizingMask:NSTableColumnAutoresizingMask],
	];
}

- (NSView*)makeFilterView
{
	_onlyInstalledCheckbox = [NSButton checkboxWithTitle:@"Only search installed" target:self action:@selector(takeOnlySearchesInstalledFrom:)];
	_onlyInstalledCheckbox.controlSize = NSControlSizeSmall;
	_onlyInstalledCheckbox.font        = [NSFont systemFontOfSize:[NSFont systemFontSizeForControlSize:NSControlSizeSmall]];
	_onlyInstalledCheckbox.state       = self.onlySearchesInstalled ? NSControlStateValueOn : NSControlStateValueOff;

	_privacyLabel = [NSTextField labelWithString:@""];
	_privacyLabel.font      = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
	_privacyLabel.textColor = NSColor.secondaryLabelColor;

	NSStackView* res = [NSStackView stackViewWithViews:@[ _onlyInstalledCheckbox, _privacyLabel ]];
	res.edgeInsets = NSEdgeInsetsMake(0, 12, 0, 0); // aligned with the list
	res.spacing    = 12;
	return res;
}

- (NSView*)makeControlsView
{
	_hintLabel = [NSTextField wrappingLabelWithString:@""];
	_hintLabel.font       = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
	_hintLabel.textColor  = NSColor.secondaryLabelColor;
	_hintLabel.selectable = NO;

	NSButton* addButton = [NSButton buttonWithTitle:@"Add VS Code Extension…" target:self action:@selector(addVSCodeExtension:)];
	addButton.toolTip = @"Install the grammars, language configurations, snippets and themes of a VS Code extension that you have";
	[addButton setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];

	NSView* res = [[NSView alloc] initWithFrame:NSZeroRect];
	NSDictionary* views = @{ @"hint": _hintLabel, @"add": addButton };
	OakAddAutoLayoutViewsToSuperview(views.allValues, res);
	[res addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|[hint]-(>=12)-[add]|" options:NSLayoutFormatAlignAllCenterY metrics:nil views:views]];
	[res addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|-(>=0)-[add]-(>=0)-|" options:0 metrics:nil views:views]];
	[res.heightAnchor constraintEqualToConstant:30].active = YES; // of two lines, so that the list keeps its size
	[addButton.centerYAnchor constraintEqualToAnchor:res.centerYAnchor].active = YES;
	[_hintLabel.widthAnchor constraintLessThanOrEqualToConstant:470].active = YES;
	return res;
}

- (void)loadView
{
	[super loadView];

	_emptyView = [[ListMessageView alloc] initWithFrame:NSZeroRect];
	NSView* resultsView = _resultsViewController.view;
	OakAddAutoLayoutViewsToSuperview(@[ _emptyView, resultsView ], self.view);
	[NSLayoutConstraint activateConstraints:@[
		[_emptyView.centerXAnchor constraintEqualToAnchor:self.scrollView.centerXAnchor],
		[_emptyView.centerYAnchor constraintEqualToAnchor:self.scrollView.centerYAnchor],
		[resultsView.leadingAnchor constraintEqualToAnchor:self.scrollView.leadingAnchor],
		[resultsView.trailingAnchor constraintEqualToAnchor:self.scrollView.trailingAnchor],
		[resultsView.topAnchor constraintEqualToAnchor:self.scrollView.topAnchor],
		[resultsView.bottomAnchor constraintEqualToAnchor:self.scrollView.bottomAnchor],
	]];
	[self updateFilter];
}

// ==========
// = Search =
// ==========

- (BOOL)onlySearchesInstalled
{
	return [NSUserDefaults.standardUserDefaults boolForKey:kUserDefaultsOnlySearchInstalledExtensionsKey];
}

- (void)setOnlySearchesInstalled:(BOOL)flag
{
	[NSUserDefaults.standardUserDefaults setBool:flag forKey:kUserDefaultsOnlySearchInstalledExtensionsKey];
	_onlyInstalledCheckbox.state = flag ? NSControlStateValueOn : NSControlStateValueOff;
	if(self.isViewLoaded)
		[self updateFilter];
}

- (IBAction)takeOnlySearchesInstalledFrom:(NSButton*)sender
{
	self.onlySearchesInstalled = sender.state == NSControlStateValueOn;
}

- (void)updateFilter
{
	BOOL const onlyInstalled = self.onlySearchesInstalled;
	_search.text = onlyInstalled ? @"" : self.searchField.stringValue;
	BOOL const showsResults = _search.state != ExtensionSearchStateIdle;

	self.searchField.placeholderString = onlyInstalled ? @"Search Installed" : [@"Search " stringByAppendingString:_registry.name];
	_privacyLabel.stringValue = onlyInstalled ? @"" : [NSString stringWithFormat:@"What you type is sent to %@ (%@).", _registry.name, _registry.host];
	_hintLabel.stringValue    = showsResults
		? @"TextMate can’t use many of these extensions, as they only run code. This is known after downloading one: you see what it adds before it is installed."
		: @"To update an extension, add or search for its new version. Clear a checkbox to remove one.";

	self.scrollView.hidden             = showsResults;
	_resultsViewController.view.hidden = !showsResults;
	[super updateFilter];
	[self listDidChange];
}

- (void)clearFiltersHidingBundle:(Bundle*)bundle
{
	if(!self.onlySearchesInstalled)
			self.searchField.stringValue = @""; // also shows the installed ones
	else	[super clearFiltersHidingBundle:bundle];
}

- (NSString*)emptyMessage { return _emptyView.hidden ? nil : _emptyView.title; }

- (void)listDidChange
{
	_resultsViewController.installedExtensions = [[self.source valueForKey:@"bundles"] filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(Bundle* bundle, NSDictionary* bindings){
		return [self listsBundle:bundle];
	}]];

	_emptyView.hidden = self.arrangedBundles.count != 0 || _search.state != ExtensionSearchStateIdle;
	NSString* text = self.searchField.stringValue;
	if(text.length)
			[_emptyView setImage:PluginKindImage(self.kind) title:[NSString stringWithFormat:@"No Installed Extensions Match “%@”", text] detail:[NSString stringWithFormat:@"To search %@, clear “%@”.", _registry.name, _onlyInstalledCheckbox.title]];
	else	[_emptyView setImage:PluginKindImage(self.kind) title:@"No VS Code Extensions" detail:@"Search for an extension to use its grammars, language settings, snippets and themes in TextMate, or add one that you have: a .vsix file, or the folder of one installed in VS Code."];
}

- (void)addVSCodeExtension:(id)sender
{
	NSOpenPanel* panel = [NSOpenPanel openPanel];
	panel.message                 = @"Choose VS Code extensions: .vsix files or folders of installed extensions.";
	panel.prompt                  = @"Add";
	panel.canChooseDirectories    = YES;
	panel.allowsMultipleSelection = YES;
	panel.allowedContentTypes     = @[ [UTType typeWithFilenameExtension:@"vsix"], UTTypeFolder ];

	NSURL* extensionsURL = [NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:@".vscode/extensions"] isDirectory:YES];
	if([extensionsURL checkResourceIsReachableAndReturnError:nil])
		panel.directoryURL = extensionsURL;

	[panel beginSheetModalForWindow:self.view.window completionHandler:^(NSModalResponse response){
		if(response != NSModalResponseOK)
			return;

		[panel orderOut:self];
		[BundleInstallHelper.sharedInstance installVSCodeExtensionsAtPaths:[panel.URLs valueForKey:@"path"] completionHandler:^(NSArray<Bundle*>* installed){
			if(installed.count)
				[self revealBundle:installed.firstObject];
		}];
	}];
}
@end
