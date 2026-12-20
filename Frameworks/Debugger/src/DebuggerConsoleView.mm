#import "DebuggerConsoleView.h"
#import <OakAppKit/OakUIConstructionFunctions.h>

static NSUInteger const kMaximumLength       = 200000; // characters kept
static NSTimeInterval const kRefreshInterval = 0.05;   // a program can write faster than text can be laid out

@interface DebuggerConsoleView () <NSTextFieldDelegate>
@end

@implementation DebuggerConsoleView
{
	NSTextView* _textView;
	NSMutableAttributedString* _pending;
	BOOL _flushScheduled;
	NSMutableArray<NSString*>* _history;
	NSUInteger _historyIndex; // _history.count for the line being typed
}

- (instancetype)initWithFrame:(NSRect)aRect
{
	if(self = [super initWithFrame:aRect])
	{
		_pending = [NSMutableAttributedString new];
		_history = [NSMutableArray array];

		NSScrollView* scrollView = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
		scrollView.hasVerticalScroller = YES;
		scrollView.autohidesScrollers  = YES;
		scrollView.borderType          = NSNoBorder;

		_textView = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
		_textView.editable              = NO;
		_textView.verticallyResizable   = YES;
		_textView.autoresizingMask      = NSViewWidthSizable;
		_textView.maxSize               = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
		_textView.textContainerInset    = NSMakeSize(2, 4);
		_textView.accessibilityLabel    = @"Debug Console";
		scrollView.documentView = _textView;

		_inputField = [NSTextField textFieldWithString:@""];
		_inputField.bezeled            = NO;
		_inputField.focusRingType      = NSFocusRingTypeNone;
		_inputField.font               = self.font;
		_inputField.delegate           = self;
		_inputField.target             = self;
		_inputField.action             = @selector(evaluate:);
		_inputField.cell.sendsActionOnEndEditing = NO;
		_inputField.cell.scrollable    = YES;
		_inputField.accessibilityLabel = @"Expression to evaluate";

		NSView* separator = OakCreateNSBoxSeparator();
		OakAddAutoLayoutViewsToSuperview(@[ scrollView, separator, _inputField ], self);
		for(NSView* view in @[ scrollView, separator ])
		{
			[view.leadingAnchor constraintEqualToAnchor:self.leadingAnchor].active = YES;
			[view.trailingAnchor constraintEqualToAnchor:self.trailingAnchor].active = YES;
		}
		[NSLayoutConstraint activateConstraints:@[
			[scrollView.topAnchor constraintEqualToAnchor:self.topAnchor],
			[scrollView.bottomAnchor constraintEqualToAnchor:separator.topAnchor],
			[_inputField.topAnchor constraintEqualToAnchor:separator.bottomAnchor constant:4],
			[_inputField.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-4],
			[_inputField.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:4],
			[_inputField.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-4],
		]];
		self.acceptsExpressions = NO;
	}
	return self;
}

- (NSFont*)font
{
	return [NSFont userFixedPitchFontOfSize:NSFont.smallSystemFontSize] ?: [NSFont monospacedSystemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightRegular];
}

- (void)setAcceptsExpressions:(BOOL)flag
{
	_acceptsExpressions          = flag;
	_inputField.enabled           = flag;
	_inputField.placeholderString = flag ? @"Evaluate expression" : @"Expressions can be evaluated while the program is paused";
}

- (NSString*)text
{
	return _textView.string;
}

// Colors and cursor movements for terminals, and control characters other than tab and newline
static NSString* PlainText (NSString* text)
{
	static NSRegularExpression* const pattern = [NSRegularExpression regularExpressionWithPattern:@"\\x1B(?:\\[[0-?]*[ -/]*[@-~]|\\][^\\x07\\x1B]*(?:\\x07|\\x1B\\\\)|[@-Z\\\\-_])|[\\x00-\\x08\\x0B-\\x1F\\x7F]" options:0 error:nil];
	return [pattern stringByReplacingMatchesInString:text options:0 range:NSMakeRange(0, text.length) withTemplate:@""];
}

- (void)appendOutput:(NSString*)text category:(NSString*)category
{
	NSColor* color = NSColor.secondaryLabelColor;
	if([category isEqualToString:@"stdout"])
		color = NSColor.labelColor;
	else if([category isEqualToString:@"stderr"] || [category isEqualToString:@"important"])
		color = NSColor.systemRedColor;
	else if([category isEqualToString:@"input"])
		color = NSColor.controlAccentColor;

	[_pending appendAttributedString:[[NSAttributedString alloc] initWithString:PlainText(text) attributes:@{ NSFontAttributeName: self.font, NSForegroundColorAttributeName: color }]];
	if(_pending.length > kMaximumLength)
		[_pending deleteCharactersInRange:NSMakeRange(0, _pending.length - kMaximumLength)];

	if(std::exchange(_flushScheduled, YES))
		return;
	__weak DebuggerConsoleView* weakSelf = self;
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kRefreshInterval * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [weakSelf flush]; });
}

- (void)flush
{
	_flushScheduled = NO;
	if(_pending.length == 0)
		return;

	NSClipView* clipView = _textView.enclosingScrollView.contentView;
	BOOL const atEnd = NSMaxY(clipView.bounds) >= NSHeight(_textView.frame) - 20;

	NSTextStorage* storage = _textView.textStorage;
	[storage beginEditing];
	[storage appendAttributedString:_pending];
	if(storage.length > kMaximumLength)
		[storage deleteCharactersInRange:NSMakeRange(0, storage.length - kMaximumLength * 3 / 4)];
	[storage endEditing];
	[_pending deleteCharactersInRange:NSMakeRange(0, _pending.length)];

	if(atEnd) // otherwise the user scrolled back to read
		[_textView scrollRangeToVisible:NSMakeRange(storage.length, 0)];
}

- (void)clear
{
	[_pending deleteCharactersInRange:NSMakeRange(0, _pending.length)];
	_textView.string = @"";
}

// ===============
// = Expressions =
// ===============

- (void)evaluate:(id)sender
{
	NSString* expression = [_inputField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
	if(expression.length == 0 || !_acceptsExpressions)
		return;

	if(![_history.lastObject isEqualToString:expression])
		[_history addObject:expression];
	_historyIndex = _history.count;
	_inputField.stringValue = @"";
	[self appendOutput:[NSString stringWithFormat:@"› %@\n", expression] category:@"input"];
	if(self.evaluateHandler)
		self.evaluateHandler(expression);
}

- (BOOL)control:(NSControl*)control textView:(NSTextView*)textView doCommandBySelector:(SEL)command
{
	NSInteger const offset = command == @selector(moveUp:) ? -1 : command == @selector(moveDown:) ? +1 : 0;
	if(offset == 0)
		return NO;

	NSInteger const index = (NSInteger)_historyIndex + offset;
	if(index < 0 || index > (NSInteger)_history.count)
		return YES;
	_historyIndex   = index;
	textView.string = _historyIndex < _history.count ? _history[_historyIndex] : @"";
	return YES;
}
@end
