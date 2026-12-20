#import "Preferences.h"
#import "SettingsLink.h"

@class LanguageList;

// Languages, below each the bundles supporting it, and below these their parts,
// which can be switched on and off for the language.
@interface LanguagesPreferences : NSViewController <PreferencesPaneProtocol>
- (instancetype)initWithLanguageList:(LanguageList*)list;
@property (nonatomic, readonly) NSImage* toolbarItemImage;
@property (nonatomic, readonly) NSOutlineView* outlineView;
@property (nonatomic, readonly) NSSearchField* searchField;
// Opens the places where plugins and servers are managed.
@property (nonatomic, weak) id <SettingsNavigator> navigator;
@end
