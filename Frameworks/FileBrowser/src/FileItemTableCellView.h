@interface FileItemTableCellView : NSTableCellView
@property (nonatomic) NSButton* openButton;
@property (nonatomic) NSButton* closeButton;
@property (nonatomic, getter = isExpanded) BOOL expanded; // shown in the icon of a folder
@end
