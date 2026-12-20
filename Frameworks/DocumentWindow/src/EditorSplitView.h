#ifndef EDITOR_SPLIT_VIEW_H_7KQ2M9XD
#define EDITOR_SPLIT_VIEW_H_7KQ2M9XD

#import <Cocoa/Cocoa.h>

@class OakDocumentView;
@class OakTextView;

// Holds a window’s editor panes side by side: always one, at most two.
@interface EditorSplitView : NSSplitView
- (instancetype)initWithPane:(OakDocumentView*)pane;
- (OakDocumentView*)paneForTextView:(OakTextView*)textView;
- (OakDocumentView*)paneBesides:(OakDocumentView*)pane; // nil when not split
- (void)addPane:(OakDocumentView*)pane;                 // the panes get equal widths
- (void)removePane:(OakDocumentView*)pane;
@property (nonatomic, readonly) NSArray<OakDocumentView*>* panes;
@end

#endif /* end of include guard: EDITOR_SPLIT_VIEW_H_7KQ2M9XD */
