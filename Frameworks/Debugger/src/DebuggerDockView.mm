#import "DebuggerDockView.h"
#import <OakAppKit/OakUIConstructionFunctions.h>

static NSString* const kUserDefaultsDebuggerPanelHeightKey = @"debuggerPanelHeight";
static CGFloat const kDefaultPanelHeight   = 240;
static CGFloat const kMinimumPanelHeight   = 120;
static CGFloat const kMinimumContentHeight = 100;
static CGFloat const kDividerThickness     = 1; // the frame of the separator is larger
static CGFloat const kDividerGrabDistance  = 3;

// Not an NSSplitView: that pins its subviews to their frames, which are empty in a window
// that was never laid out, and the content view’s own constraints can’t be met then.
@implementation DebuggerDockView
{
	NSView* _contentView;
	NSView* _divider;
	NSLayoutConstraint* _heightConstraint; // of the panel
	NSArray<NSLayoutConstraint*>* _constraints;
	CGFloat _dragOffset; // from the top of the panel to the mouse
}

- (instancetype)initWithContentView:(NSView*)contentView
{
	if(self = [super initWithFrame:NSZeroRect])
	{
		_contentView = contentView;
		_divider     = OakCreateNSBoxSeparator();
		OakAddAutoLayoutViewsToSuperview(@[ contentView ], self);
		[self updateLayout];
	}
	return self;
}

- (void)setPanelView:(NSView*)view
{
	if(_panelView == view)
		return;

	[_panelView removeFromSuperview];
	[_divider removeFromSuperview];
	if(_panelView = view)
		OakAddAutoLayoutViewsToSuperview(@[ _divider, view ], self);
	[self updateLayout];
}

- (void)updateLayout
{
	if(_constraints)
		[NSLayoutConstraint deactivateConstraints:_constraints];
	_heightConstraint = nil;

	NSMutableArray<NSLayoutConstraint*>* constraints = [NSMutableArray array];
	NSArray<NSView*>* rows = _panelView ? @[ _contentView, _divider, _panelView ] : @[ _contentView ];
	NSLayoutYAxisAnchor* top = self.topAnchor;
	for(NSView* row in rows)
	{
		[constraints addObjectsFromArray:@[
			[row.topAnchor constraintEqualToAnchor:top],
			[row.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
			[row.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
		]];
		top = row.bottomAnchor;
	}
	[constraints addObject:[top constraintEqualToAnchor:self.bottomAnchor]];

	if(_panelView)
	{
		CGFloat const saved = [NSUserDefaults.standardUserDefaults doubleForKey:kUserDefaultsDebuggerPanelHeightKey];
		_heightConstraint = [_panelView.heightAnchor constraintEqualToConstant:MAX(kMinimumPanelHeight, saved ?: kDefaultPanelHeight)];
		NSLayoutConstraint* minimum = [_contentView.heightAnchor constraintGreaterThanOrEqualToConstant:kMinimumContentHeight];
		// Both give way to the size of the window, and the panel first.
		_heightConstraint.priority = NSLayoutPriorityDragThatCannotResizeWindow-2;
		minimum.priority           = NSLayoutPriorityDragThatCannotResizeWindow-1;
		[constraints addObjectsFromArray:@[ _heightConstraint, minimum ]];
	}
	[NSLayoutConstraint activateConstraints:constraints];
	_constraints = constraints;
	[self.window invalidateCursorRectsForView:self];
}

// ============
// = Dragging =
// ============

- (NSRect)dividerGrabRect
{
	if(!_panelView)
		return NSZeroRect;
	return NSMakeRect(0, NSMaxY(_panelView.frame) - kDividerGrabDistance, NSWidth(self.bounds), kDividerThickness + 2 * kDividerGrabDistance);
}

- (void)layout
{
	[super layout];
	[self.window invalidateCursorRectsForView:self];
}

- (void)resetCursorRects
{
	[self addCursorRect:self.dividerGrabRect cursor:NSCursor.resizeUpDownCursor];
}

- (NSView*)hitTest:(NSPoint)aPoint
{
	return NSMouseInRect([self convertPoint:aPoint fromView:self.superview], self.dividerGrabRect, self.isFlipped) ? self : [super hitTest:aPoint];
}

- (void)mouseDown:(NSEvent*)event
{
	_dragOffset = NSMaxY(_panelView.frame) - [self convertPoint:event.locationInWindow fromView:nil].y;
}

- (void)mouseDragged:(NSEvent*)event
{
	if(!_panelView)
		return;
	CGFloat const maximum = NSHeight(self.bounds) - kDividerThickness - kMinimumContentHeight;
	CGFloat const height  = [self convertPoint:event.locationInWindow fromView:nil].y + _dragOffset;
	_heightConstraint.constant = round(MAX(kMinimumPanelHeight, MIN(height, maximum)));
}

- (void)mouseUp:(NSEvent*)event
{
	if(_panelView)
		[NSUserDefaults.standardUserDefaults setDouble:_heightConstraint.constant forKey:kUserDefaultsDebuggerPanelHeightKey];
}
@end
