#ifndef EDITOR_SPLIT_VIEW_H_7KQ2M9XD
#define EDITOR_SPLIT_VIEW_H_7KQ2M9XD

#import <Cocoa/Cocoa.h>

@class EditorPane;
@class OakTextView;

// Holds a window’s editor panes side by side: always one, at most two. They fill
// the view, and dragging the divider between them changes their share of it.
@interface EditorSplitView : NSSplitView
- (instancetype)initWithPane:(EditorPane*)pane;
- (EditorPane*)paneForTextView:(OakTextView*)textView;
- (EditorPane*)paneBesides:(EditorPane*)pane; // nil when not split
- (void)addPane:(EditorPane*)pane;            // equal widths if both fit 80 columns, else the first one does
- (void)removePane:(EditorPane*)pane;
@property (nonatomic, readonly) NSArray<EditorPane*>* panes;
@end

#endif /* end of include guard: EDITOR_SPLIT_VIEW_H_7KQ2M9XD */
