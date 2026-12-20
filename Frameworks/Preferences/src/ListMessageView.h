#import <Cocoa/Cocoa.h>

// Shown in the middle of a list that has nothing to show, to say why.
@interface ListMessageView : NSStackView
- (void)setImage:(NSImage*)image title:(NSString*)title detail:(NSString*)detail;
- (void)setBusyWithTitle:(NSString*)title; // with a spinner in place of the image
@property (nonatomic, readonly) NSString* title;
@property (nonatomic, readonly) NSString* detail;
@property (nonatomic, readonly) NSButton* button; // hidden by default
@end
