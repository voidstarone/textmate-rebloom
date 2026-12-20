#import "ListMessageView.h"

@interface ListMessageView ()
{
	NSImageView* _imageView;
	NSProgressIndicator* _spinner;
	NSTextField* _titleLabel;
	NSTextField* _detailLabel;
}
@end

@implementation ListMessageView
- (instancetype)initWithFrame:(NSRect)frame
{
	if(self = [super initWithFrame:frame])
	{
		_titleLabel = [NSTextField labelWithString:@""];
		_titleLabel.font          = [NSFont systemFontOfSize:15 weight:NSFontWeightSemibold];
		_titleLabel.textColor     = NSColor.secondaryLabelColor;
		_titleLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
		[_titleLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

		_detailLabel = [NSTextField wrappingLabelWithString:@""];
		_detailLabel.textColor  = NSColor.secondaryLabelColor;
		_detailLabel.alignment  = NSTextAlignmentCenter;
		_detailLabel.selectable = NO;

		_imageView = [[NSImageView alloc] initWithFrame:NSZeroRect];
		_imageView.symbolConfiguration  = [NSImageSymbolConfiguration configurationWithPointSize:36 weight:NSFontWeightLight];
		_imageView.contentTintColor     = NSColor.tertiaryLabelColor;
		_imageView.accessibilityElement = NO;

		_spinner = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
		_spinner.style = NSProgressIndicatorStyleSpinning;

		_button = [NSButton buttonWithTitle:@"" target:nil action:nil];
		_button.hidden = YES;

		self.orientation = NSUserInterfaceLayoutOrientationVertical;
		for(NSView* view in @[ _imageView, _spinner, _titleLabel, _detailLabel, _button ])
			[self addArrangedSubview:view];
		[NSLayoutConstraint activateConstraints:@[
			[_titleLabel.widthAnchor constraintLessThanOrEqualToConstant:480],
			[_detailLabel.widthAnchor constraintLessThanOrEqualToConstant:380],
		]];
	}
	return self;
}

- (NSString*)title  { return _titleLabel.stringValue; }
- (NSString*)detail { return _detailLabel.stringValue; }

- (void)setImage:(NSImage*)image title:(NSString*)title detail:(NSString*)detail busy:(BOOL)busy
{
	_imageView.image         = image;
	_imageView.hidden        = busy;
	_spinner.hidden          = !busy;
	_titleLabel.stringValue  = title;
	_detailLabel.stringValue = detail;
	_detailLabel.hidden      = !detail.length;
	if(busy)
			[_spinner startAnimation:self];
	else	[_spinner stopAnimation:self];
}

- (void)setImage:(NSImage*)image title:(NSString*)title detail:(NSString*)detail
{
	[self setImage:image title:title detail:detail busy:NO];
}

- (void)setBusyWithTitle:(NSString*)title
{
	[self setImage:nil title:title detail:@"" busy:YES];
}
@end
