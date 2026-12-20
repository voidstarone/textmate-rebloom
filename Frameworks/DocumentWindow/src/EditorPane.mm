#import "EditorPane.h"
#import <OakAppKit/OakUIConstructionFunctions.h>
#import <OakTabBarView/OakTabBarView.h>
#import <OakTextView/OakDocumentView.h>

@implementation EditorPane
{
	NSLayoutConstraint* _documentViewBelowTabBar;
	NSLayoutConstraint* _documentViewAtTop;
}

- (instancetype)initWithDocumentView:(OakDocumentView*)documentView
{
	if(self = [super initWithFrame:NSZeroRect])
	{
		_documents    = @[ ];
		_documentView = documentView;
		_tabBarView   = [[OakTabBarView alloc] initWithFrame:NSZeroRect];

		OakAddAutoLayoutViewsToSuperview(@[ _tabBarView, _documentView ], self);
		for(NSView* view in @[ _tabBarView, _documentView ])
		{
			[view.leadingAnchor constraintEqualToAnchor:self.leadingAnchor].active = YES;
			[view.trailingAnchor constraintEqualToAnchor:self.trailingAnchor].active = YES;
		}
		[_tabBarView.topAnchor constraintEqualToAnchor:self.topAnchor].active = YES;
		[_documentView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor].active = YES;

		_documentViewBelowTabBar = [_documentView.topAnchor constraintEqualToAnchor:_tabBarView.bottomAnchor];
		_documentViewAtTop       = [_documentView.topAnchor constraintEqualToAnchor:self.topAnchor];
		self.tabBarHidden = YES;
	}
	return self;
}

- (OakTextView*)textView
{
	return _documentView.textView;
}

- (void)setDocuments:(NSArray<OakDocument*>*)newDocuments
{
	_documents = newDocuments ?: @[ ];
}

- (void)setSelectedTabIndex:(NSUInteger)newSelectedTabIndex
{
	_selectedTabIndex = newSelectedTabIndex;
	_tabBarView.selectedTabIndex = newSelectedTabIndex;
}

- (void)setTabBarHidden:(BOOL)flag
{
	_tabBarHidden      = flag;
	_tabBarView.hidden = flag;

	(flag ? _documentViewBelowTabBar : _documentViewAtTop).active = NO;
	(flag ? _documentViewAtTop : _documentViewBelowTabBar).active = YES;
}
@end
