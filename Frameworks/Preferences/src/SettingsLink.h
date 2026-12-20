#import <Foundation/Foundation.h>

// A place in the application where something is managed.
@interface SettingsLink : NSObject
+ (instancetype)linkToItem:(NSString*)item inPane:(NSString*)paneIdentifier title:(NSString*)title;
+ (instancetype)linkToBundleEditorWithItem:(NSString*)uuid title:(NSString*)title;

@property (nonatomic, readonly) NSString* title;          // of the control opening it, says where it leads
@property (nonatomic, readonly) NSString* paneIdentifier; // nil for the Bundle Editor
@property (nonatomic, readonly) NSString* itemIdentifier;
@end

// Implemented by settings pages that can be opened with an item selected.
@protocol SettingsItemRevealing
// Selects the item and makes it visible, also when a filter hides it. NO if there is
// no such item. Can be called before the page is shown.
- (BOOL)revealItem:(NSString*)identifier;
@end

// Opens links for settings pages, which thus need not know each other.
@protocol SettingsNavigator
// NO, changing nothing, if the place or the item in it doesn't exist.
- (BOOL)openLink:(SettingsLink*)link;
@end
