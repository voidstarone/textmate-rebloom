#import "EditorSplitView.h"
#import "EditorPane.h"
#import <OakTextView/OakDocumentView.h>
#import <oak/debug.h>

static NSUInteger const kMaximumPaneCount  = 2;
static NSUInteger const kPreferredColumns  = 80;
static CGFloat const kMinimumNewPaneWidth  = 200;

@implementation EditorSplitView
- (instancetype)initWithPane:(EditorPane*)pane
{
	if(self = [super initWithFrame:NSZeroRect])
	{
		self.vertical     = YES;
		self.dividerStyle = NSSplitViewDividerStyleThin;
		[self addArrangedSubview:pane];
	}
	return self;
}

- (NSColor*)dividerColor
{
	return NSColor.separatorColor;
}

- (NSArray<EditorPane*>*)panes
{
	return (NSArray<EditorPane*>*)self.arrangedSubviews;
}

- (EditorPane*)paneForTextView:(OakTextView*)textView
{
	for(EditorPane* pane in self.panes)
	{
		if(pane.textView == textView)
			return pane;
	}
	return nil;
}

- (EditorPane*)paneBesides:(EditorPane*)pane
{
	for(EditorPane* candidate in self.panes)
	{
		if(candidate != pane)
			return candidate;
	}
	return nil;
}

- (void)addPane:(EditorPane*)pane
{
	ASSERT(self.panes.count < kMaximumPaneCount);
	[self addArrangedSubview:pane];

	// The divider must stay where it is dragged to, against the widths that the
	// status bars prefer. The second pane takes the space that is left.
	[self setHoldingPriority:NSLayoutPriorityDragThatCannotResizeWindow-1 forSubviewAtIndex:0];
	[self setHoldingPriority:NSLayoutPriorityDragThatCannotResizeWindow-2 forSubviewAtIndex:1];

	// The new pane needs its size before it can scroll a selection into view.
	[self layoutSubtreeIfNeeded];
	[self setPosition:[self initialWidthOfFirstPane] ofDividerAtIndex:0];
	[self layoutSubtreeIfNeeded];
}

// Half of the space, or more if that is too little for the preferred columns: the
// first pane then gets those, and the second one what is left.
- (CGFloat)initialWidthOfFirstPane
{
	CGFloat const available = NSWidth(self.bounds) - self.dividerThickness;
	CGFloat const preferred = [self.panes.firstObject.documentView widthForColumns:kPreferredColumns];
	return round(MAX(available / 2, MIN(preferred, available - kMinimumNewPaneWidth)));
}

- (void)removePane:(EditorPane*)pane
{
	[pane removeFromSuperview];
}
@end
