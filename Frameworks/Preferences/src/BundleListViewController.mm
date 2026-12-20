#import "BundleListViewController.h"
#import "BundleInstallHelper.h"
#import <OakAppKit/OakUIConstructionFunctions.h>

NSUserInterfaceItemIdentifier const kBundleColumnInstalled = @"installedCellState";

static void* kArrangedObjectsContext = &kArrangedObjectsContext;

@interface BundleListViewController ()
{
	NSArrayController* _arrayController;
}
@end

@implementation BundleListViewController
- (instancetype)initWithBundlesSource:(NSObject*)source
{
	if(self = [super initWithNibName:nil bundle:nil])
		_source = source;
	return self;
}

- (void)dealloc
{
	[_arrayController removeObserver:self forKeyPath:@"arrangedObjects" context:kArrangedObjectsContext];
}

// ==================
// = For Subclasses =
// ==================

- (PluginKind)kind                        { [self doesNotRecognizeSelector:_cmd]; return PluginKindBundle; }
- (BOOL)listsBundle:(Bundle*)bundle       { [self doesNotRecognizeSelector:_cmd]; return NO; }
- (NSArray<NSTableColumn*>*)makeColumns   { [self doesNotRecognizeSelector:_cmd]; return nil; }
- (NSView*)makeFilterView                 { return nil; }
- (NSView*)makeControlsView               { return [[NSView alloc] initWithFrame:NSZeroRect]; }
- (NSString*)statusKey                    { return @"installActivityText"; }
- (void)listDidChange                     { }

- (NSPredicate*)predicateForSearch:(NSString*)text
{
	return [NSPredicate predicateWithFormat:@"name CONTAINS[cd] %@", text];
}

- (NSArray<NSPredicate*>*)filterPredicates
{
	__weak BundleListViewController* weakSelf = self;
	NSPredicate* isListed = [NSPredicate predicateWithBlock:^BOOL(Bundle* bundle, NSDictionary* bindings){ return [weakSelf listsBundle:bundle]; }];
	NSString* text = _searchField.stringValue;
	return text.length ? @[ isListed, [self predicateForSearch:text] ] : @[ isListed ];
}

- (void)clearFiltersHidingBundle:(Bundle*)bundle
{
	NSString* text = _searchField.stringValue;
	if(text.length && ![[self predicateForSearch:text] evaluateWithObject:bundle])
		_searchField.stringValue = @"";
}

- (NSTableColumn*)columnWithIdentifier:(NSUserInterfaceItemIdentifier)identifier title:(NSString*)title width:(CGFloat)width resizingMask:(NSTableColumnResizingOptions)resizingMask
{
	NSTableColumn* tableColumn = [[NSTableColumn alloc] initWithIdentifier:identifier];

	tableColumn.title        = title;
	tableColumn.editable     = NO;
	tableColumn.width        = width;
	tableColumn.resizingMask = resizingMask;
	[tableColumn.dataCell setLineBreakMode:NSLineBreakByTruncatingTail];

	if(resizingMask == NSTableColumnNoResizing)
	{
		tableColumn.minWidth = width;
		tableColumn.maxWidth = width;
	}

	return tableColumn;
}

- (NSTableColumn*)makeInstalledColumn
{
	NSButtonCell* installedCell = [[NSButtonCell alloc] init];
	installedCell.buttonType       = NSButtonTypeSwitch;
	installedCell.allowsMixedState = YES;
	installedCell.controlSize      = NSControlSizeSmall;
	installedCell.title            = @"";

	NSTableColumn* res = [self columnWithIdentifier:kBundleColumnInstalled title:@"" width:16 resizingMask:NSTableColumnNoResizing];
	res.editable = YES;
	res.dataCell = installedCell;
	return res;
}

// ========
// = View =
// ========

static NSString* SortKeyForColumn (NSTableColumn* column)
{
	return [column.identifier isEqualToString:kBundleColumnInstalled] ? @"installed" : column.identifier;
}

- (NSView*)makeStatusView
{
	NSTextField* statusTextField = [NSTextField labelWithString:@""];
	statusTextField.textColor = NSColor.secondaryLabelColor;
	statusTextField.font = [NSFont messageFontOfSize:NSFont.smallSystemFontSize];

	NSProgressIndicator* progressIndicator = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
	progressIndicator.controlSize          = NSControlSizeSmall;
	progressIndicator.displayedWhenStopped = NO;
	progressIndicator.style                = NSProgressIndicatorStyleSpinning;

	NSVisualEffectView* footerView = [[NSVisualEffectView alloc] initWithFrame:NSZeroRect];
	footerView.blendingMode = NSVisualEffectBlendingModeWithinWindow;
	footerView.material     = NSVisualEffectMaterialTitlebar;

	NSDictionary* footerViews = @{
		@"divider": OakCreateNSBoxSeparator(),
		@"spinner": progressIndicator,
		@"status":  statusTextField,
	};
	OakAddAutoLayoutViewsToSuperview(footerViews.allValues, footerView);
	[footerView addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|[divider]|"                        options:0 metrics:nil views:footerViews]];
	[footerView addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|-[spinner]-(>=8)-[status]-(>=8)-|" options:NSLayoutFormatAlignAllCenterY metrics:nil views:footerViews]];
	[footerView addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|[divider(==1)]-4-[status]-4-|"     options:0 metrics:nil views:footerViews]];
	[statusTextField.centerXAnchor constraintEqualToAnchor:footerView.centerXAnchor].active = YES;

	[progressIndicator bind:NSAnimateBinding toObject:BundleInstallHelper.sharedInstance withKeyPath:@"busy" options:nil];
	[statusTextField   bind:NSValueBinding   toObject:BundleInstallHelper.sharedInstance withKeyPath:self.statusKey options:@{ NSNullPlaceholderBindingOption: @"" }];
	return footerView;
}

- (void)loadView
{
	_searchField = [[NSSearchField alloc] initWithFrame:NSZeroRect];
	_searchField.controlSize = NSControlSizeSmall;
	_searchField.font        = [NSFont systemFontOfSize:[NSFont systemFontSizeForControlSize:NSControlSizeSmall]];
	_searchField.target      = self;
	_searchField.action      = @selector(filterStringDidChange:);
	[_searchField.cell setScrollable:YES];
	[_searchField.cell setSendsSearchStringImmediately:YES];

	_tableView = [[NSTableView alloc] initWithFrame:NSZeroRect];
	_tableView.allowsColumnReordering  = NO;
	_tableView.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
	_tableView.delegate                = self;
	_tableView.accessibilityLabel      = self.title;

	NSMutableArray<NSSortDescriptor*>* sortDescriptors = [NSMutableArray array];
	for(NSTableColumn* column in [self makeColumns])
	{
		[_tableView addTableColumn:column];
		NSString* key = SortKeyForColumn(column);
		if(!key.length)
			continue;
		BOOL const isText = ![key isEqualToString:@"installed"] && ![key isEqualToString:@"downloadLastUpdated"];
		NSSortDescriptor* descriptor = isText ? [NSSortDescriptor sortDescriptorWithKey:key ascending:YES selector:@selector(localizedStandardCompare:)] : [NSSortDescriptor sortDescriptorWithKey:key ascending:YES];
		if([key isEqualToString:@"name"])
		{
			[sortDescriptors insertObject:descriptor atIndex:0];
			[_tableView setIndicatorImage:[NSImage imageNamed:@"NSAscendingSortIndicator"] inTableColumn:column];
		}
		else
		{
			[sortDescriptors addObject:descriptor];
		}
	}

	_arrayController = [[NSArrayController alloc] init];
	_arrayController.avoidsEmptySelection = NO;
	_arrayController.sortDescriptors      = sortDescriptors;

	_scrollView = [[NSScrollView alloc] initWithFrame:NSZeroRect];
	_scrollView.hasVerticalScroller   = YES;
	_scrollView.hasHorizontalScroller = NO;
	_scrollView.autohidesScrollers    = YES;
	_scrollView.borderType            = NSBezelBorder;
	_scrollView.documentView          = _tableView;

	NSDictionary* views = @{
		@"filter":     [self makeFilterView] ?: [[NSView alloc] initWithFrame:NSZeroRect],
		@"search":     _searchField,
		@"scrollView": _scrollView,
		@"controls":   [self makeControlsView],
		@"footer":     [self makeStatusView],
	};

	NSView* view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 720, 454)];
	OakAddAutoLayoutViewsToSuperview(views.allValues, view);

	[view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|-8-[filter]-(>=8)-[search(>=50,<=160,==160@250)]-|" options:NSLayoutFormatAlignAllCenterY metrics:nil views:views]];
	[view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|-[scrollView(>=50)]-|" options:0 metrics:nil views:views]];
	[view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|-[controls]-|"         options:0 metrics:nil views:views]];
	[view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|[footer]|"             options:0 metrics:nil views:views]];
	[view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|-8-[search]-8-[scrollView(>=50)]-[controls]-20-[footer]|" options:0 metrics:nil views:views]];

	[_arrayController bind:NSContentBinding toObject:_source withKeyPath:@"bundles" options:nil];
	[_tableView bind:NSContentBinding          toObject:_arrayController withKeyPath:@"arrangedObjects" options:nil];
	[_tableView bind:NSSelectionIndexesBinding toObject:_arrayController withKeyPath:@"selectionIndexes" options:nil];
	for(NSTableColumn* column in _tableView.tableColumns)
	{
		if(column.identifier.length)
			[column bind:NSValueBinding toObject:_arrayController withKeyPath:[@"arrangedObjects." stringByAppendingString:column.identifier] options:nil];
	}

	self.view = view;
	[self updateFilter];
	[_arrayController addObserver:self forKeyPath:@"arrangedObjects" options:NSKeyValueObservingOptionInitial context:kArrangedObjectsContext];
}

- (void)observeValueForKeyPath:(NSString*)keyPath ofObject:(id)object change:(NSDictionary*)change context:(void*)context
{
	if(context == kArrangedObjectsContext)
			[self listDidChange];
	else	[super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
}

- (void)viewWillAppear
{
	[super viewWillAppear];
	[BundleInstallHelper.sharedInstance clearInstallActivity];
}

- (void)viewDidAppear
{
	[super viewDidAppear];
	[self scrollToSelection];
	NSResponder* firstResponder = self.view.window.firstResponder;
	if(!firstResponder || firstResponder == self.view.window || ([firstResponder isKindOfClass:[NSView class]] && [(NSView*)firstResponder isDescendantOf:self.view]))
		[self.view.window makeFirstResponder:_tableView];
}

- (NSArray<Bundle*>*)arrangedBundles { return _arrayController.arrangedObjects; }
- (NSArray<Bundle*>*)selectedBundles { return _arrayController.selectedObjects; }

- (void)revealBundle:(Bundle*)bundle
{
	(void)self.view; // loads it
	[self clearFiltersHidingBundle:bundle];
	[self updateFilter];
	[_arrayController setSelectedObjects:@[ bundle ]];
	[self scrollToSelection];
}

- (void)scrollToSelection
{
	[self.view layoutSubtreeIfNeeded];
	if(_tableView.selectedRow != -1)
		[_tableView scrollRowToVisible:_tableView.selectedRow];
}

- (void)filterStringDidChange:(id)sender
{
	[self updateFilter];
}

- (void)updateFilter
{
	_arrayController.filterPredicate = [NSCompoundPredicate andPredicateWithSubpredicates:[self filterPredicates]];
	[_arrayController rearrangeObjects];
}

// ========================
// = NSTableView Delegate =
// ========================

- (void)tableView:(NSTableView*)aTableView didClickTableColumn:(NSTableColumn*)aTableColumn
{
	NSMutableArray<NSSortDescriptor*>* descriptors = [_arrayController.sortDescriptors mutableCopy];
	NSUInteger i = [[descriptors valueForKey:@"key"] indexOfObject:SortKeyForColumn(aTableColumn)];
	if(i == NSNotFound)
		return;

	NSSortDescriptor* descriptor = descriptors[i];
	descriptor = i == 0 || !descriptor.ascending ? [descriptor reversedSortDescriptor] : descriptor;
	[descriptors removeObjectAtIndex:i];
	[descriptors insertObject:descriptor atIndex:0];
	_arrayController.sortDescriptors = descriptors;

	for(NSTableColumn* tableColumn in aTableView.tableColumns)
		[aTableView setIndicatorImage:nil inTableColumn:tableColumn];
	[aTableView setIndicatorImage:[NSImage imageNamed:(descriptor.ascending ? @"NSAscendingSortIndicator" : @"NSDescendingSortIndicator")] inTableColumn:aTableColumn];
}

- (void)tableView:(NSTableView*)aTableView willDisplayCell:(id)aCell forTableColumn:(NSTableColumn*)aTableColumn row:(NSInteger)rowIndex
{
	if([aTableColumn.identifier isEqualToString:kBundleColumnInstalled])
	{
		Bundle* bundle = self.arrangedBundles[rowIndex];
		[aCell setEnabled:!bundle.isMandatory || !bundle.isInstalled];
	}
}

- (BOOL)tableView:(NSTableView*)aTableView shouldEditTableColumn:(NSTableColumn*)aTableColumn row:(NSInteger)rowIndex
{
	return [aTableColumn.identifier isEqualToString:kBundleColumnInstalled] && self.arrangedBundles[rowIndex].installedCellState != NSControlStateValueMixed;
}

- (BOOL)tableView:(NSTableView*)aTableView shouldSelectRow:(NSInteger)rowIndex
{
	NSInteger clickedColumn = aTableView.clickedColumn;
	return clickedColumn == -1 || ![aTableView.tableColumns[clickedColumn].dataCell isKindOfClass:[NSButtonCell class]];
}
@end
