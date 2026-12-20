#import "SettingsLink.h"

@protocol PreferencesPaneProtocol <NSObject>
@optional
@property (nonatomic, readonly) NSImage* toolbarItemImage;
@end

NSImage* PreferencesToolbarImage (NSString* symbolName, NSString* description, NSImage* fallbackImage);

@interface Preferences : NSWindowController <SettingsNavigator>
@property (class, readonly) Preferences* sharedInstance;
// Shows the window at the page with this toolbar label, e.g. @"Terminal Panel".
- (void)showWindowWithPaneIdentifier:(NSString*)identifier;
@end
