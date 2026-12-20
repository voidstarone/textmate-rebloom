#import <Cocoa/Cocoa.h>
#import "ExtensionInstaller.h"
#import "ExtensionSearch.h"

@class ListMessageView;

// A result, with a button to install it. That an extension is installed is only said:
// removing it is left to the list of installed extensions.
@interface ExtensionResultCell : NSTableCellView
@property (nonatomic, readonly) NSTextField* nameLabel;
@property (nonatomic, readonly) NSTextField* infoLabel;    // identifier, version, downloads and publisher
@property (nonatomic, readonly) NSTextField* summaryLabel; // or what went wrong
@property (nonatomic, readonly) NSTextField* stateLabel;   // e.g. ‘Installed’, when there is no button
@property (nonatomic, readonly) NSButton* installButton;   // hidden when there is nothing to do
@property (nonatomic, readonly) NSButton* pageButton;
@property (nonatomic, readonly) NSButton* cancelButton;
@property (nonatomic, readonly) NSProgressIndicator* progressIndicator;
@end

// What a search in a registry found.
@interface ExtensionResultsViewController : NSViewController
- (instancetype)initWithSearch:(ExtensionSearch*)search installer:(ExtensionInstaller*)installer registry:(id <VSCodeExtensionRegistry>)registry;
@property (nonatomic, copy) NSArray<Bundle*>* installedExtensions; // to mark those in the results
@property (nonatomic, readonly) NSTableView* tableView;
@property (nonatomic, readonly) ListMessageView* messageView; // hidden when there are results
@end
