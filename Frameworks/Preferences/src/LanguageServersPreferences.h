#import "Preferences.h"
#import "SettingsLink.h"

@class VSCodeLanguageServer;

// The pane's identifier, for showWindowWithPaneIdentifier:. Its items are identified
// by that of the LSPLanguage.
extern NSString* const kLanguageServersPreferencesIdentifier;

@interface LanguageServersPreferences : NSViewController <PreferencesPaneProtocol, SettingsItemRevealing>
@property (nonatomic, readonly) NSImage* toolbarItemImage;
@property (nonatomic, readonly) NSTableView* tableView;
@property (nonatomic, readonly) NSTextView* optionsTextView;
// The servers for the selected language: the default and those of VS Code extensions.
@property (nonatomic, readonly) NSPopUpButton* serverPopUpButton;
@property (nonatomic, readonly) NSButton* askAgainCheckBox;
// Uses the server for the selected language, after the user agreed. Nil for the default.
- (void)useExtensionServer:(VSCodeLanguageServer*)server;
// Runs the executable for the selected language, with the same arguments.
- (void)useServerAtPath:(NSString*)path;
@end
