#import "BundlesPreferences.h"
#import "NativeBundlesViewController.h"
#import "VSCodeExtensionsViewController.h"
#import "Keys.h"
#import "BundleInstallHelper.h"
#import <BundlesManager/BundlesManager.h>
#import <BundlesManager/OpenVSXRegistry.h>
#import <OakAppKit/OakUIConstructionFunctions.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

NSString* const kBundlesPreferencesIdentifier = @"Bundles";

@interface BundlesPreferences ()
{
	NSObject* _source;
	NSView* _contentView;
}
@end

@implementation BundlesPreferences
- (NSImage*)toolbarItemImage { return PreferencesToolbarImage(@"puzzlepiece.extension", @"Bundles", [NSWorkspace.sharedWorkspace iconForContentType:[UTType typeWithFilenameExtension:@"tmbundle"]]); }

- (instancetype)init
{
	return [self initWithBundlesSource:BundlesManager.sharedInstance extensionRegistry:[[OpenVSXRegistry alloc] init] installHandler:^(NSString* path, NSString* identifier, void(^done)(NSArray<Bundle*>* installed)){
		[BundleInstallHelper.sharedInstance installVSCodeExtensionAtPath:path withIdentifier:identifier completionHandler:done];
	}];
}

- (instancetype)initWithBundlesSource:(NSObject*)source extensionRegistry:(id <VSCodeExtensionRegistry>)registry installHandler:(ExtensionInstallHandler)handler
{
	if(self = [super initWithNibName:nil bundle:nil])
	{
		_source = source;
		self.identifier = kBundlesPreferencesIdentifier;
		self.title      = @"Bundles";

		_tabs = @[
			[[NativeBundlesViewController alloc] initWithBundlesSource:source],
			[[VSCodeExtensionsViewController alloc] initWithBundlesSource:source registry:registry installHandler:handler],
		];
		for(BundleListViewController* tab in _tabs)
			[self addChildViewController:tab];

		NSUInteger index = [[_tabs valueForKey:@"title"] indexOfObject:[NSUserDefaults.standardUserDefaults stringForKey:kUserDefaultsBundlesPreferencesTabKey] ?: @""];
		_selectedTab = _tabs[index == NSNotFound ? 0 : index];
	}
	return self;
}

- (void)loadView
{
	_tabControl = [NSSegmentedControl segmentedControlWithLabels:[_tabs valueForKey:@"title"] trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(takeSelectedTabFrom:)];
	_tabControl.accessibilityLabel = @"Kind of bundles";
	for(NSUInteger i = 0; i < _tabs.count; ++i)
		[_tabControl setImage:PluginKindImage(_tabs[i].kind) forSegment:i];

	_contentView = [[NSView alloc] initWithFrame:NSZeroRect];

	NSDictionary* views = @{ @"tabs": _tabControl, @"content": _contentView };
	NSView* view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 720, 494)];
	OakAddAutoLayoutViewsToSuperview(views.allValues, view);
	[view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|[content]|" options:0 metrics:nil views:views]];
	[view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|-12-[tabs]-4-[content]|" options:0 metrics:nil views:views]];
	[_tabControl.centerXAnchor constraintEqualToAnchor:view.centerXAnchor].active = YES;
	self.view = view;

	[self showSelectedTab];
}

- (void)showSelectedTab
{
	_tabControl.selectedSegment = [_tabs indexOfObject:_selectedTab];
	for(NSView* view in [_contentView.subviews copy])
		[view removeFromSuperview];

	NSDictionary* views = @{ @"list": _selectedTab.view };
	OakAddAutoLayoutViewsToSuperview(views.allValues, _contentView);
	[_contentView addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|[list]|" options:0 metrics:nil views:views]];
	[_contentView addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|[list]|" options:0 metrics:nil views:views]];
	[self.view.window recalculateKeyViewLoop];
}

- (void)setSelectedTab:(BundleListViewController*)tab
{
	[NSUserDefaults.standardUserDefaults setObject:tab.title forKey:kUserDefaultsBundlesPreferencesTabKey];
	if(_selectedTab == tab)
		return;
	_selectedTab = tab;
	if(self.isViewLoaded)
		[self showSelectedTab];
}

- (IBAction)takeSelectedTabFrom:(NSSegmentedControl*)sender
{
	self.selectedTab = _tabs[sender.selectedSegment];
}

- (BOOL)revealItem:(NSString*)identifier
{
	NSUUID* uuid = [[NSUUID alloc] initWithUUIDString:identifier];
	for(Bundle* bundle in [_source valueForKey:@"bundles"])
	{
		if(![bundle.identifier isEqual:uuid])
			continue;

		for(BundleListViewController* tab in _tabs)
		{
			if([tab listsBundle:bundle])
			{
				self.selectedTab = tab;
				[tab revealBundle:bundle];
				return YES;
			}
		}
	}
	return NO;
}
@end
