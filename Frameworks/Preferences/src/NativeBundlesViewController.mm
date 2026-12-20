#import "NativeBundlesViewController.h"
#import "Keys.h"
#import <OakAppKit/OakUIConstructionFunctions.h>
#import <OakAppKit/OakScopeBarView.h>

@interface NativeBundlesViewController ()
{
	OakScopeBarViewController* _scopeBar;
	NSTableColumn* _linkColumn;
}
@property (nonatomic) NSUInteger selectedIndex; // in the scope bar, NSNotFound for none
@end

@implementation NativeBundlesViewController
- (instancetype)initWithBundlesSource:(NSObject*)source
{
	if(self = [super initWithBundlesSource:source])
	{
		self.title     = @"Bundles";
		_selectedIndex = NSNotFound;

		_scopeBar = [[OakScopeBarViewController alloc] init];
		_scopeBar.allowsEmptySelection = YES;
		_scopeBar.controlSize = NSControlSizeSmall;
	}
	return self;
}

- (PluginKind)kind                  { return PluginKindBundle; }
- (BOOL)listsBundle:(Bundle*)bundle { return !bundle.extensionIdentifier; }
- (NSString*)statusKey              { return @"activityText"; }

- (NSArray<NSTableColumn*>*)makeColumns
{
	NSButtonCell* linkCell = [[NSButtonCell alloc] init];
	linkCell.buttonType  = NSButtonTypeMomentaryChange;
	linkCell.bezelStyle  = NSBezelStyleInline;
	linkCell.bordered    = NO;
	linkCell.controlSize = NSControlSizeSmall;
	linkCell.title       = @"";
	linkCell.action      = @selector(didClickBundleLink:);
	linkCell.target      = self;
	_linkColumn = [self columnWithIdentifier:@"" title:@"" width:16 resizingMask:NSTableColumnNoResizing];
	_linkColumn.dataCell = linkCell;

	NSDateFormatter* updatedFormatter = [[NSDateFormatter alloc] init];
	updatedFormatter.dateStyle = NSDateFormatterMediumStyle;

	NSTextFieldCell* updatedCell = [[NSTextFieldCell alloc] initTextCell:@""];
	updatedCell.alignment = NSTextAlignmentRight;
	updatedCell.formatter = updatedFormatter;
	NSTableColumn* updatedColumn = [self columnWithIdentifier:@"downloadLastUpdated" title:@"Updated" width:90 resizingMask:NSTableColumnNoResizing];
	updatedColumn.dataCell = updatedCell;

	return @[
		[self makeInstalledColumn],
		[self columnWithIdentifier:@"name" title:@"Bundle" width:140 resizingMask:NSTableColumnUserResizingMask],
		_linkColumn,
		updatedColumn,
		[self columnWithIdentifier:@"textSummary" title:@"Description" width:140 resizingMask:NSTableColumnAutoresizingMask],
	];
}

- (NSView*)makeFilterView
{
	[self updateCategories];
	[_scopeBar bind:NSValueBinding toObject:self withKeyPath:@"selectedIndex" options:nil];
	return _scopeBar.view;
}

- (NSView*)makeControlsView
{
	NSButton* updateBundlesCheckbox = [NSButton checkboxWithTitle:@"Check for and install updates automatically" target:nil action:nil];
	NSButton* contextualMenusCheckbox = [NSButton checkboxWithTitle:@"Show menus for bundles relevant to the current project and file" target:nil action:nil];
	[updateBundlesCheckbox bind:NSValueBinding toObject:NSUserDefaultsController.sharedUserDefaultsController withKeyPath:@"values.disableBundleUpdates" options:@{ NSValueTransformerNameBindingOption: NSNegateBooleanTransformerName }];
	[contextualMenusCheckbox bind:NSValueBinding toObject:NSUserDefaultsController.sharedUserDefaultsController withKeyPath:[@"values." stringByAppendingString:kUserDefaultsShowContextualBundleMenusKey] options:nil];

	NSStackView* res = [NSStackView stackViewWithViews:@[ updateBundlesCheckbox, contextualMenusCheckbox ]];
	res.orientation = NSUserInterfaceLayoutOrientationVertical;
	res.alignment   = NSLayoutAttributeLeading;
	return res;
}

// ==============
// = Categories =
// ==============

- (NSArray<NSString*>*)categories { return _scopeBar.labels; }
- (NSString*)selectedCategory     { return _selectedIndex < _scopeBar.labels.count ? _scopeBar.labels[_selectedIndex] : nil; }

- (void)setSelectedCategory:(NSString*)category
{
	self.selectedIndex = category ? [_scopeBar.labels indexOfObject:category] : NSNotFound;
}

- (void)setSelectedIndex:(NSUInteger)newSelectedIndex
{
	_selectedIndex = newSelectedIndex;
	if(self.isViewLoaded)
		[self updateFilter];
}

- (void)updateCategories
{
	NSMutableSet* categories = [NSMutableSet set];
	for(Bundle* bundle in [self.source valueForKey:@"bundles"])
	{
		if([self listsBundle:bundle] && bundle.category)
			[categories addObject:bundle.category];
	}

	NSArray* labels = [[categories allObjects] sortedArrayUsingSelector:@selector(localizedCompare:)];
	if(![_scopeBar.labels isEqualToArray:labels])
	{
		NSString* selected = self.selectedCategory; // the index is into the old labels
		_scopeBar.labels = labels;
		self.selectedCategory = selected;
	}
}

- (NSArray<NSPredicate*>*)filterPredicates
{
	NSString* category = self.selectedCategory;
	NSArray* res = [super filterPredicates];
	return category ? [res arrayByAddingObject:[NSPredicate predicateWithFormat:@"category == %@", category]] : res;
}

- (void)clearFiltersHidingBundle:(Bundle*)bundle
{
	[super clearFiltersHidingBundle:bundle];
	[self updateCategories];
	if(self.selectedCategory && ![self.selectedCategory isEqualToString:bundle.category])
		self.selectedCategory = bundle.category;
}

// =========
// = Links =
// =========

- (void)tableView:(NSTableView*)aTableView willDisplayCell:(id)aCell forTableColumn:(NSTableColumn*)aTableColumn row:(NSInteger)rowIndex
{
	if(aTableColumn == _linkColumn)
	{
		BOOL enabled = self.arrangedBundles[rowIndex].htmlURL ? YES : NO;
		[aCell setEnabled:enabled];
		[aCell setImage:enabled ? [NSImage imageNamed:@"NSFollowLinkFreestandingTemplate"] : nil];
	}
	else
	{
		[super tableView:aTableView willDisplayCell:aCell forTableColumn:aTableColumn row:rowIndex];
	}
}

- (void)didClickBundleLink:(NSTableView*)aTableView
{
	NSInteger rowIndex = aTableView.clickedRow;
	if(NSURL* url = rowIndex == -1 ? nil : self.arrangedBundles[rowIndex].htmlURL)
		[NSWorkspace.sharedWorkspace openURL:url];
}
@end
