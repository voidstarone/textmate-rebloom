#import "EditorSplitView.h"
#import <OakTextView/OakDocumentView.h>

static NSUInteger const kMaximumPaneCount = 2;

@implementation EditorSplitView
- (instancetype)initWithPane:(OakDocumentView*)pane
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

- (NSArray<OakDocumentView*>*)panes
{
	return (NSArray<OakDocumentView*>*)self.arrangedSubviews;
}

- (OakDocumentView*)paneForTextView:(OakTextView*)textView
{
	for(OakDocumentView* pane in self.panes)
	{
		if(pane.textView == textView)
			return pane;
	}
	return nil;
}

- (OakDocumentView*)paneBesides:(OakDocumentView*)pane
{
	for(OakDocumentView* candidate in self.panes)
	{
		if(candidate != pane)
			return candidate;
	}
	return nil;
}

- (void)addPane:(OakDocumentView*)pane
{
	ASSERT(self.panes.count < kMaximumPaneCount);
	[self addArrangedSubview:pane];

	// The new pane needs its size before it can scroll a selection into view.
	[self layoutSubtreeIfNeeded];
	[self setPosition:round((NSWidth(self.bounds) - self.dividerThickness) / 2) ofDividerAtIndex:0];
	[self layoutSubtreeIfNeeded];
}

- (void)removePane:(OakDocumentView*)pane
{
	[pane removeFromSuperview];
}
@end
