#import "Preferences.h"

@class LanguageList;

// Languages, below each the bundles supporting it, and below these their parts,
// which can be switched on and off for the language.
@interface LanguagesPreferences : NSViewController <PreferencesPaneProtocol>
- (instancetype)initWithLanguageList:(LanguageList*)list;
@property (nonatomic, readonly) NSImage* toolbarItemImage;
@property (nonatomic, readonly) NSOutlineView* outlineView;
@property (nonatomic, readonly) NSSearchField* searchField;
// Called with the LSPLanguage whose server's command and options should be shown.
@property (nonatomic, copy) void(^showServerOptions)(NSString* languageIdentifier);
@end
