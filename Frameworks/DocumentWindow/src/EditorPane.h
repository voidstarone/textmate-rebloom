#ifndef EDITOR_PANE_H_4TN8W2LC
#define EDITOR_PANE_H_4TN8W2LC

#import <Cocoa/Cocoa.h>

@class OakDocument;
@class OakDocumentView;
@class OakTabBarView;
@class OakTextView;

// An editor with its own tabs. The pane’s tab bar is for split windows; a sole
// pane has its tabs in the window’s title bar.
@interface EditorPane : NSView
- (instancetype)initWithDocumentView:(OakDocumentView*)documentView;
@property (nonatomic, readonly) OakDocumentView* documentView;
@property (nonatomic, readonly) OakTextView*     textView;
@property (nonatomic, readonly) OakTabBarView*   tabBarView;
@property (nonatomic) BOOL                       tabBarHidden; // YES by default

@property (nonatomic) NSArray<OakDocument*>*     documents;    // one per tab, never nil
@property (nonatomic) NSUInteger                 selectedTabIndex;
@end

#endif /* end of include guard: EDITOR_PANE_H_4TN8W2LC */
