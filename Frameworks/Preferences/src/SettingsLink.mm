#import "SettingsLink.h"

@implementation SettingsLink
+ (instancetype)linkToItem:(NSString*)item inPane:(NSString*)paneIdentifier title:(NSString*)title
{
	SettingsLink* res = [[self alloc] init];
	res->_title          = title;
	res->_paneIdentifier = paneIdentifier;
	res->_itemIdentifier = item;
	return res;
}

+ (instancetype)linkToBundleEditorWithItem:(NSString*)uuid title:(NSString*)title
{
	return [self linkToItem:uuid inPane:nil title:title];
}
@end
