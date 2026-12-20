NS_ASSUME_NONNULL_BEGIN

extern NSString* const kUserDefaultsFileIconThemeKey;
extern NSNotificationName const IconThemesDidChangeNotification; // installed themes or the selected one

@interface IconThemeInfo : NSObject
@property (nonatomic, readonly) NSString* name;
@property (nonatomic, readonly) NSString* identifier;
@end

// Knows the icon themes of the installed bundles, and makes TMFileReference use the one the
// user selected. When its bundle is removed, the standard icons are used. Use on main thread.
@interface IconThemeManager : NSObject
@property (class, readonly) IconThemeManager* sharedInstance;

@property (nonatomic, readonly) NSArray<IconThemeInfo*>* themes;      // sorted by name
@property (nonatomic, nullable) NSString* selectedThemeIdentifier;    // nil for the standard icons, also when the selected theme is not installed

- (instancetype)initWithUserDefaults:(NSUserDefaults*)userDefaults;
- (void)startUsingSelectedTheme; // now, and when bundles change
@end

NS_ASSUME_NONNULL_END
