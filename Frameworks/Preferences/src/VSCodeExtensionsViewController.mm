#import "VSCodeExtensionsViewController.h"
#import "BundleInstallHelper.h"
#import <OakAppKit/OakUIConstructionFunctions.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@interface VSCodeExtensionsViewController ()
{
	NSStackView* _emptyView;
	NSTextField* _emptyTitle;
	NSTextField* _emptyDetail;
}
@end

@implementation VSCodeExtensionsViewController
- (instancetype)initWithBundlesSource:(NSObject*)source
{
	if(self = [super initWithBundlesSource:source])
		self.title = @"VS Code Extensions";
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

- (NSView*)makeControlsView
{
	NSTextField* hint = [NSTextField labelWithString:@"To update an extension, add its new version. Clear a checkbox to remove one."];
	hint.font      = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
	hint.textColor = NSColor.secondaryLabelColor;

	NSButton* addButton = [NSButton buttonWithTitle:@"Add VS Code Extension…" target:self action:@selector(addVSCodeExtension:)];
	addButton.toolTip = @"Install the grammars, language configurations, snippets and color themes of a VS Code extension";

	NSStackView* res = [[NSStackView alloc] initWithFrame:NSZeroRect];
	[res addView:hint inGravity:NSStackViewGravityLeading];
	[res addView:addButton inGravity:NSStackViewGravityTrailing];
	return res;
}

- (void)loadView
{
	_emptyTitle = [NSTextField labelWithString:@""];
	_emptyTitle.font      = [NSFont systemFontOfSize:15 weight:NSFontWeightSemibold];
	_emptyTitle.textColor = NSColor.secondaryLabelColor;

	_emptyDetail = [NSTextField wrappingLabelWithString:@""];
	_emptyDetail.textColor  = NSColor.secondaryLabelColor;
	_emptyDetail.alignment  = NSTextAlignmentCenter;
	_emptyDetail.selectable = NO;

	NSImageView* icon = [NSImageView imageViewWithImage:PluginKindImage(self.kind)];
	icon.symbolConfiguration  = [NSImageSymbolConfiguration configurationWithPointSize:36 weight:NSFontWeightLight];
	icon.contentTintColor     = NSColor.tertiaryLabelColor;
	icon.accessibilityElement = NO;

	_emptyView = [NSStackView stackViewWithViews:@[ icon, _emptyTitle, _emptyDetail ]];
	_emptyView.orientation = NSUserInterfaceLayoutOrientationVertical;

	[super loadView];

	OakAddAutoLayoutViewsToSuperview(@[ _emptyView ], self.view);
	[NSLayoutConstraint activateConstraints:@[
		[_emptyView.centerXAnchor constraintEqualToAnchor:self.scrollView.centerXAnchor],
		[_emptyView.centerYAnchor constraintEqualToAnchor:self.scrollView.centerYAnchor],
		[_emptyDetail.widthAnchor constraintLessThanOrEqualToConstant:380],
	]];
}

- (NSString*)emptyMessage { return _emptyView.hidden ? nil : _emptyTitle.stringValue; }

- (void)listDidChange
{
	_emptyView.hidden = self.arrangedBundles.count != 0;
	NSString* text = self.searchField.stringValue;
	if(text.length)
	{
		_emptyTitle.stringValue  = [NSString stringWithFormat:@"No Extensions Match “%@”", text];
		_emptyDetail.stringValue = @"The name and identifier are searched.";
	}
	else
	{
		_emptyTitle.stringValue  = @"No VS Code Extensions";
		_emptyDetail.stringValue = @"Add an extension to use its grammars, language settings, snippets and color themes in TextMate. Choose a .vsix file, or the folder of one installed in VS Code.";
	}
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
