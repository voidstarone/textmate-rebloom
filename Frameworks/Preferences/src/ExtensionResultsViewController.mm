#import "ExtensionResultsViewController.h"
#import "ListMessageView.h"
#import "PluginKind.h"
#import <OakAppKit/OakUIConstructionFunctions.h>

static NSString* DownloadCount (NSUInteger count)
{
	return count == 1 ? @"1 download" : [[NSNumberFormatter localizedStringFromNumber:@(count) numberStyle:NSNumberFormatterDecimalStyle] stringByAppendingString:@" downloads"];
}

static NSTextField* Label (CGFloat size, NSFontWeight weight, NSColor* color)
{
	NSTextField* res = [NSTextField labelWithString:@""];
	res.font          = [NSFont systemFontOfSize:size weight:weight];
	res.textColor     = color;
	res.lineBreakMode = NSLineBreakByTruncatingTail;
	[res setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
	return res;
}

static NSButton* SmallButton (NSString* title)
{
	NSButton* res = [NSButton buttonWithTitle:title target:nil action:nil];
	res.controlSize = NSControlSizeSmall;
	res.font        = [NSFont systemFontOfSize:[NSFont systemFontSizeForControlSize:NSControlSizeSmall]];
	return res;
}

@implementation ExtensionResultCell
- (instancetype)initWithFrame:(NSRect)frame
{
	if(self = [super initWithFrame:frame])
	{
		_nameLabel    = Label(NSFont.systemFontSize, NSFontWeightSemibold, NSColor.labelColor);
		_infoLabel    = Label(NSFont.smallSystemFontSize, NSFontWeightRegular, NSColor.secondaryLabelColor);
		_summaryLabel = Label(NSFont.smallSystemFontSize, NSFontWeightRegular, NSColor.labelColor);
		_stateLabel   = Label(NSFont.smallSystemFontSize, NSFontWeightMedium, NSColor.secondaryLabelColor);

		_installButton = SmallButton(@"Install");
		_cancelButton  = SmallButton(@"Cancel");
		_pageButton    = [NSButton buttonWithTitle:@"" target:nil action:nil];
		_pageButton.bordered          = NO;
		_pageButton.font              = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
		_pageButton.contentTintColor  = NSColor.linkColor;
		_pageButton.accessibilityRole = NSAccessibilityLinkRole;

		_progressIndicator = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
		_progressIndicator.style       = NSProgressIndicatorStyleBar;
		_progressIndicator.controlSize = NSControlSizeSmall;

		NSStackView* text = [NSStackView stackViewWithViews:@[ _nameLabel, _infoLabel, _summaryLabel ]];
		text.orientation = NSUserInterfaceLayoutOrientationVertical;
		text.alignment   = NSLayoutAttributeLeading;
		text.spacing     = 2;

		NSStackView* actions = [NSStackView stackViewWithViews:@[ _progressIndicator, _stateLabel, _installButton, _cancelButton ]];
		actions.spacing = 8;
		[actions setHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
		for(NSView* view in @[ _stateLabel, _installButton, _cancelButton, _pageButton ])
			[view setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];

		OakAddAutoLayoutViewsToSuperview(@[ text, actions, _pageButton ], self);
		[NSLayoutConstraint activateConstraints:@[
			[_progressIndicator.widthAnchor constraintEqualToConstant:90],
			[text.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:4],
			[text.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
			[actions.leadingAnchor constraintGreaterThanOrEqualToAnchor:text.trailingAnchor constant:12],
			[actions.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-4],
			[actions.centerYAnchor constraintEqualToAnchor:self.centerYAnchor constant:-11],
			[actions.heightAnchor constraintEqualToConstant:20],
			[_pageButton.leadingAnchor constraintGreaterThanOrEqualToAnchor:text.trailingAnchor constant:12],
			[_pageButton.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-4],
			[_pageButton.centerYAnchor constraintEqualToAnchor:self.centerYAnchor constant:12],
		]];
	}
	return self;
}
@end

// Follows the results while more are loaded, or when that failed
@interface ExtensionMoreCell : NSTableCellView
@property (nonatomic, readonly) NSTextField* label;
@property (nonatomic, readonly) NSButton* retryButton;
@end

@implementation ExtensionMoreCell
- (instancetype)initWithFrame:(NSRect)frame
{
	if(self = [super initWithFrame:frame])
	{
		_label       = Label(NSFont.smallSystemFontSize, NSFontWeightRegular, NSColor.secondaryLabelColor);
		_retryButton = SmallButton(@"Try Again");
		NSStackView* stackView = [NSStackView stackViewWithViews:@[ _label, _retryButton ]];
		OakAddAutoLayoutViewsToSuperview(@[ stackView ], self);
		[NSLayoutConstraint activateConstraints:@[
			[stackView.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
			[stackView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
			[stackView.widthAnchor constraintLessThanOrEqualToAnchor:self.widthAnchor constant:-16],
		]];
	}
	return self;
}
@end

@interface ExtensionResultsViewController () <NSTableViewDataSource, NSTableViewDelegate>
{
	ExtensionSearch* _search;
	ExtensionInstaller* _installer;
	id <VSCodeExtensionRegistry> _registry;
	NSScrollView* _scrollView;
	NSDictionary<NSString*, Bundle*>* _installed; // by extensionIdentifier
	NSArray<VSCodeRegistryExtension*>* _results;  // those in the table
	BOOL _showsMoreRow;
}
@end

@implementation ExtensionResultsViewController
- (instancetype)initWithSearch:(ExtensionSearch*)search installer:(ExtensionInstaller*)installer registry:(id <VSCodeExtensionRegistry>)registry
{
	if(self = [super initWithNibName:nil bundle:nil])
	{
		_search    = search;
		_installer = installer;
		_registry  = registry;
		_results   = @[ ];

		__weak ExtensionResultsViewController* weakSelf = self;
		_search.didChange    = ^{ [weakSelf searchDidChange]; };
		_installer.didChange = ^(NSString* identifier){ [weakSelf updateRowsForIdentifier:identifier]; };
	}
	return self;
}

- (void)dealloc
{
	[NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)loadView
{
	_tableView = [[NSTableView alloc] initWithFrame:NSZeroRect];
	[_tableView addTableColumn:[[NSTableColumn alloc] initWithIdentifier:@"extension"]];
	_tableView.headerView              = nil;
	_tableView.rowHeight               = 62;
	_tableView.selectionHighlightStyle = NSTableViewSelectionHighlightStyleNone;
	_tableView.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
	_tableView.accessibilityLabel      = [NSString stringWithFormat:@"Extensions on %@", _registry.name];
	_tableView.dataSource              = self;
	_tableView.delegate                = self;

	_scrollView = [[NSScrollView alloc] initWithFrame:NSZeroRect];
	_scrollView.hasVerticalScroller = YES;
	_scrollView.autohidesScrollers  = YES;
	_scrollView.borderType          = NSBezelBorder;
	_scrollView.documentView        = _tableView;

	_messageView = [[ListMessageView alloc] initWithFrame:NSZeroRect];
	_messageView.button.title  = @"Try Again";
	_messageView.button.target = self;
	_messageView.button.action = @selector(retry:);

	NSView* view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 600, 300)];
	OakAddAutoLayoutViewsToSuperview(@[ _scrollView, _messageView ], view);
	NSDictionary* views = @{ @"list": _scrollView };
	[view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|[list]|" options:0 metrics:nil views:views]];
	[view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|[list]|" options:0 metrics:nil views:views]];
	[_messageView.centerXAnchor constraintEqualToAnchor:view.centerXAnchor].active = YES;
	[_messageView.centerYAnchor constraintEqualToAnchor:view.centerYAnchor].active = YES;
	self.view = view;

	_scrollView.contentView.postsBoundsChangedNotifications = YES;
	[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(loadMoreIfNeeded) name:NSViewBoundsDidChangeNotification object:_scrollView.contentView];
	[self searchDidChange];
}

- (void)setInstalledExtensions:(NSArray<Bundle*>*)bundles
{
	_installedExtensions = [bundles copy];
	NSMutableDictionary* installed = [NSMutableDictionary dictionary];
	for(Bundle* bundle in bundles)
	{
		if(bundle.isInstalled && bundle.extensionIdentifier)
			installed[bundle.extensionIdentifier] = bundle;
	}
	_installed = installed;
	for(NSInteger row = 0; row < _results.count; ++row)
		[self updateRow:row];
}

// ===========
// = Results =
// ===========

- (void)searchDidChange
{
	if(!self.isViewLoaded)
		return;

	BOOL const isSame = _results.count && _search.results.count >= _results.count && [_search.results.firstObject isEqual:_results.firstObject];
	_results      = _search.results;
	_showsMoreRow = _results.count && (_search.isLoadingMore || _search.error);
	_tableView.gridStyleMask = _results.count ? NSTableViewSolidHorizontalGridLineMask : NSTableViewGridNone; // otherwise behind the message
	[_tableView reloadData];
	if(!isSame && _tableView.numberOfRows)
		[_tableView scrollRowToVisible:0];

	_messageView.hidden        = _search.state == ExtensionSearchStateIdle || _results.count != 0;
	_messageView.button.hidden = _search.state != ExtensionSearchStateFailed;
	switch(_search.state)
	{
		case ExtensionSearchStateIdle:
		break;

		case ExtensionSearchStateSearching:
			[_messageView setBusyWithTitle:[NSString stringWithFormat:@"Searching %@…", _registry.name]];
		break;

		case ExtensionSearchStateResults:
			[_messageView setImage:PluginKindImage(PluginKindVSCodeExtension) title:[NSString stringWithFormat:@"No Extensions Match “%@”", _search.text] detail:[NSString stringWithFormat:@"%@ doesn’t have all extensions of Microsoft’s marketplace.", _registry.name]];
		break;

		case ExtensionSearchStateFailed:
			[self showError:_search.error];
		break;
	}

	// The rows have to be laid out first
	dispatch_async(dispatch_get_main_queue(), ^{ [self loadMoreIfNeeded]; });
}

- (void)showError:(NSError*)error
{
	NSString* symbol = @"exclamationmark.triangle";
	NSString* title  = [NSString stringWithFormat:@"%@ Could Not Be Searched", _registry.name];
	NSString* detail = error.localizedDescription;
	if([error.domain isEqualToString:VSCodeExtensionRegistryErrorDomain] && error.code == VSCodeExtensionRegistryErrorOffline)
	{
		symbol = @"wifi.slash";
		title  = @"You Are Offline";
		detail = @"Searching for available extensions needs an internet connection. Those that are installed can be searched without.";
	}
	else if([error.domain isEqualToString:VSCodeExtensionRegistryErrorDomain] && error.code == VSCodeExtensionRegistryErrorRateLimited)
	{
		symbol = @"hourglass";
		title  = [NSString stringWithFormat:@"%@ Is Limiting Requests", _registry.name];
	}
	[_messageView setImage:[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil] title:title detail:detail];
}

- (void)loadMoreIfNeeded
{
	if(!_results.count || self.view.isHiddenOrHasHiddenAncestor)
		return;
	NSRange const visible = [_tableView rowsInRect:_tableView.visibleRect];
	if(NSMaxRange(visible) + 5 >= _results.count)
		[_search loadMore];
}

- (IBAction)retry:(id)sender
{
	[_search retry];
}

// ========
// = Rows =
// ========

- (void)updateRowsForIdentifier:(NSString*)identifier
{
	for(NSInteger row = 0; row < _results.count; ++row)
	{
		if([_results[row].installedIdentifier isEqualToString:identifier])
			[self updateRow:row];
	}
}

- (void)updateRow:(NSInteger)row
{
	if(row < _tableView.numberOfRows)
	{
		if(ExtensionResultCell* cell = [_tableView viewAtColumn:0 row:row makeIfNecessary:NO])
			[self updateCell:cell forExtension:_results[row]];
	}
}

- (void)updateCell:(ExtensionResultCell*)cell forExtension:(VSCodeRegistryExtension*)extension
{
	Bundle* installed                   = _installed[extension.installedIdentifier];
	ExtensionInstallation* installation = [_installer installationOf:extension];
	BOOL const failed      = installation && installation.phase == ExtensionInstallPhaseFailed;
	BOOL const downloading = installation && installation.phase == ExtensionInstallPhaseDownloading;
	BOOL const isUpdate    = installed && [extension isNewerThanVersion:installed.extensionVersion];

	cell.nameLabel.stringValue = extension.isDeprecated ? [extension.displayName stringByAppendingString:@" (deprecated)"] : extension.displayName;
	cell.infoLabel.stringValue = [@[ extension.identifier, extension.version, DownloadCount(extension.downloadCount), extension.isVerified ? @"verified publisher" : @"publisher not verified" ] componentsJoinedByString:@" · "];
	cell.infoLabel.toolTip     = cell.infoLabel.stringValue;

	cell.summaryLabel.stringValue = failed ? installation.error.localizedDescription ?: @"The download failed." : extension.summary;
	cell.summaryLabel.textColor   = failed ? NSColor.systemRedColor : NSColor.labelColor;
	cell.summaryLabel.toolTip     = cell.summaryLabel.stringValue;

	NSString* state = @"";
	if(installation && !failed)
		state = downloading ? @"Downloading…" : @"Converting…";
	else if(installed)
		state = isUpdate ? [NSString stringWithFormat:@"%@ installed", installed.extensionVersion] : @"Installed";
	cell.stateLabel.stringValue = state;
	cell.stateLabel.hidden      = !state.length;

	cell.installButton.hidden = (installation && !failed) || (installed && !isUpdate);
	cell.installButton.title  = failed ? @"Try Again" : (isUpdate ? @"Update" : @"Install");
	cell.installButton.target = self;
	cell.installButton.action = @selector(install:);
	cell.installButton.toolTip            = @"Download it, and show what TextMate can use of it before installing";
	cell.installButton.accessibilityLabel = [NSString stringWithFormat:@"%@ %@, %@", cell.installButton.title, extension.displayName, extension.identifier];

	cell.cancelButton.hidden  = !downloading;
	cell.cancelButton.target  = self;
	cell.cancelButton.action  = @selector(cancel:);
	cell.cancelButton.accessibilityLabel = [NSString stringWithFormat:@"Cancel downloading %@", extension.displayName];

	cell.pageButton.hidden    = !extension.webURL;
	cell.pageButton.title     = [NSString stringWithFormat:@"Show on %@", _registry.name];
	cell.pageButton.target    = self;
	cell.pageButton.action    = @selector(showPage:);
	cell.pageButton.toolTip   = extension.webURL.absoluteString;
	cell.pageButton.accessibilityLabel = [NSString stringWithFormat:@"Show %@ on %@", extension.displayName, _registry.name];

	cell.progressIndicator.hidden = !(installation && !failed);
	cell.progressIndicator.observedProgress = nil;
	if(downloading)
	{
		cell.progressIndicator.observedProgress = installation.progress;
	}
	else if(!cell.progressIndicator.hidden)
	{
		cell.progressIndicator.indeterminate = YES;
		[cell.progressIndicator startAnimation:self];
	}
}

- (VSCodeRegistryExtension*)extensionForView:(NSView*)view
{
	NSInteger row = [_tableView rowForView:view];
	return row == -1 || row >= _results.count ? nil : _results[row];
}

- (IBAction)install:(id)sender
{
	if(VSCodeRegistryExtension* extension = [self extensionForView:sender])
		[_installer install:extension];
}

- (IBAction)cancel:(id)sender
{
	if(VSCodeRegistryExtension* extension = [self extensionForView:sender])
		[_installer cancel:extension];
}

- (IBAction)showPage:(id)sender
{
	if(NSURL* url = [self extensionForView:sender].webURL)
		[NSWorkspace.sharedWorkspace openURL:url];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView*)tableView
{
	return _results.count + (_showsMoreRow ? 1 : 0);
}

- (CGFloat)tableView:(NSTableView*)tableView heightOfRow:(NSInteger)row
{
	return row < _results.count ? tableView.rowHeight : 32;
}

- (BOOL)tableView:(NSTableView*)tableView shouldSelectRow:(NSInteger)row
{
	return NO;
}

- (NSView*)tableView:(NSTableView*)tableView viewForTableColumn:(NSTableColumn*)column row:(NSInteger)row
{
	if(row >= _results.count)
	{
		ExtensionMoreCell* cell = [tableView makeViewWithIdentifier:@"more" owner:self] ?: [[ExtensionMoreCell alloc] initWithFrame:NSZeroRect];
		cell.identifier         = @"more";
		cell.label.stringValue  = _search.error ? _search.error.localizedDescription : @"Loading more…";
		cell.retryButton.hidden = !_search.error;
		cell.retryButton.target = self;
		cell.retryButton.action = @selector(retry:);
		return cell;
	}

	ExtensionResultCell* cell = [tableView makeViewWithIdentifier:@"extension" owner:self] ?: [[ExtensionResultCell alloc] initWithFrame:NSZeroRect];
	cell.identifier = @"extension";
	[self updateCell:cell forExtension:_results[row]];
	return cell;
}
@end
