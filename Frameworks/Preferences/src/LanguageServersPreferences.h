#import "Preferences.h"

// The pane's identifier, for showWindowWithPaneIdentifier:.
extern NSString* const kLanguageServersPreferencesIdentifier;

@interface LanguageServersPreferences : NSViewController <PreferencesPaneProtocol>
@property (nonatomic, readonly) NSImage* toolbarItemImage;
@property (nonatomic, readonly) NSTableView* tableView;
@property (nonatomic, readonly) NSTextView* optionsTextView;
// Runs the executable for the selected language, with the same arguments.
- (void)useServerAtPath:(NSString*)path;
@end
