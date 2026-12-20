#import "DebuggerPanelViewController.h"
#import "DebuggerConsoleView.h"
#import "DebuggerVariablesView.h"
#import <dap/DAPLaunchConfiguration.h>
#import <OakAppKit/OakUIConstructionFunctions.h>

static NSTimeInterval const kRunningDelay = 0.3; // a step shorter than this does not clear the panel

// A row of the call stack
@interface DebuggerStackNode : NSObject
@property (nonatomic, readonly) DAPThread* thread;    // one of the two
@property (nonatomic, readonly) DAPStackFrame* frame;
@property (nonatomic) NSArray<DebuggerStackNode*>* frames; // of the thread, nil until fetched
@property (nonatomic) NSString* note; // in place of the frames
@end

@implementation DebuggerStackNode
- (instancetype)initWithThread:(DAPThread*)thread frame:(DAPStackFrame*)frame
{
	if(self = [super init])
	{
		_thread = thread;
		_frame  = frame;
	}
	return self;
}
@end

@interface DebuggerPanelViewController () <NSOutlineViewDataSource, NSOutlineViewDelegate>
@end

@implementation DebuggerPanelViewController
{
	NSDictionary<NSString*, NSButton*>* _buttons; // by the name of their action
	NSTextField* _statusField;
	NSSplitView* _splitView;
	NSOutlineView* _stackView;
	DebuggerVariablesView* _variablesView;
	DebuggerConsoleView* _consoleView;

	NSArray<DebuggerStackNode*>* _threads;
	NSUInteger _generation; // of what the session reported last
	DAPStackFrame* _selectedFrame;
}

- (void)loadView
{
	NSView* view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 900, 240)];
	view.accessibilityRole  = NSAccessibilityGroupRole;
	view.accessibilityLabel = @"Debugger";

	_stackView     = [self createStackView];
	_variablesView = [[DebuggerVariablesView alloc] initWithFrame:NSZeroRect];
	_consoleView   = [[DebuggerConsoleView alloc] initWithFrame:NSZeroRect];
	__weak DebuggerPanelViewController* weakSelf = self;
	_consoleView.evaluateHandler = ^(NSString* expression){ [weakSelf evaluate:expression]; };

	NSScrollView* stackScrollView = [[NSScrollView alloc] initWithFrame:NSZeroRect];
	stackScrollView.documentView        = _stackView;
	stackScrollView.hasVerticalScroller = YES;
	stackScrollView.autohidesScrollers  = YES;
	stackScrollView.borderType          = NSNoBorder;

	_splitView = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 900, 200)];
	_splitView.vertical     = YES;
	_splitView.dividerStyle = NSSplitViewDividerStyleThin;
	for(NSView* pane in @[ stackScrollView, _variablesView, _consoleView ])
	{
		[_splitView addArrangedSubview:pane];
		[pane.widthAnchor constraintGreaterThanOrEqualToConstant:100].active = YES;
	}

	NSView* toolbar   = [self createToolbar];
	NSView* separator = OakCreateNSBoxSeparator();
	OakAddAutoLayoutViewsToSuperview(@[ toolbar, separator, _splitView ], view);
	for(NSView* row in @[ toolbar, separator, _splitView ])
	{
		[row.leadingAnchor constraintEqualToAnchor:view.leadingAnchor].active = YES;
		[row.trailingAnchor constraintEqualToAnchor:view.trailingAnchor].active = YES;
	}
	[NSLayoutConstraint activateConstraints:@[
		[toolbar.topAnchor constraintEqualToAnchor:view.topAnchor],
		[toolbar.heightAnchor constraintEqualToConstant:28],
		[separator.topAnchor constraintEqualToAnchor:toolbar.bottomAnchor],
		[_splitView.topAnchor constraintEqualToAnchor:separator.bottomAnchor],
		[_splitView.bottomAnchor constraintEqualToAnchor:view.bottomAnchor],
	]];
	self.view = view;
	[self updateControls];

	// The console takes what the window has beyond the width set here.
	[_splitView setHoldingPriority:NSLayoutPriorityDefaultLow-1 forSubviewAtIndex:2];
	[view layoutSubtreeIfNeeded];
	[_splitView setPosition:240 ofDividerAtIndex:0];
	[_splitView setPosition:520 ofDividerAtIndex:1];
}

- (NSOutlineView*)createStackView
{
	NSOutlineView* res = [[NSOutlineView alloc] initWithFrame:NSZeroRect];
	res.style               = NSTableViewStylePlain;
	res.rowSizeStyle        = NSTableViewRowSizeStyleCustom;
	res.rowHeight           = 18;
	res.intercellSpacing    = NSMakeSize(4, 0);
	res.indentationPerLevel = 10;
	res.headerView          = nil;
	res.accessibilityLabel  = @"Call Stack";
	NSTableColumn* column = [[NSTableColumn alloc] initWithIdentifier:@"frame"];
	[res addTableColumn:column];
	res.outlineTableColumn = column;
	res.dataSource = self;
	res.delegate   = self;
	return res;
}

// ===========
// = Toolbar =
// ===========

- (NSButton*)buttonWithSymbol:(NSString*)symbol label:(NSString*)label key:(NSString*)key action:(SEL)action
{
	NSImage* image   = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:label];
	NSButton* button = [NSButton buttonWithImage:image target:self action:action];
	button.bordered           = NO;
	button.toolTip            = key ? [NSString stringWithFormat:@"%@ (%@)", label, key] : label;
	button.accessibilityLabel = label;
	[button.widthAnchor constraintEqualToConstant:24].active = YES;
	return button;
}

- (NSView*)createToolbar
{
	NSArray<NSButton*>* buttons = @[
		[self buttonWithSymbol:@"play.fill"          label:@"Continue"       key:@"F5"  action:@selector(debugStartOrContinue:)],
		[self buttonWithSymbol:@"arrow.turn.up.right" label:@"Step Over"     key:@"F6"  action:@selector(debugStepOver:)],
		[self buttonWithSymbol:@"arrow.down.to.line" label:@"Step Into"      key:@"F7"  action:@selector(debugStepInto:)],
		[self buttonWithSymbol:@"arrow.up.to.line"   label:@"Step Out"       key:@"F8"  action:@selector(debugStepOut:)],
		[self buttonWithSymbol:@"stop.fill"          label:@"Stop Debugging" key:@"⇧F5" action:@selector(debugStop:)],
	];
	NSMutableDictionary* buttonForAction = [NSMutableDictionary dictionary];
	for(NSButton* button in buttons)
		buttonForAction[NSStringFromSelector(button.action)] = button;
	_buttons = buttonForAction;

	_statusField = OakCreateLabel(@"", [NSFont systemFontOfSize:NSFont.smallSystemFontSize], NSTextAlignmentLeft, NSLineBreakByTruncatingTail);
	[_statusField setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
	[_statusField setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];

	NSButton* closeButton = [self buttonWithSymbol:@"xmark" label:@"Hide Debugger" key:nil action:@selector(close:)];

	NSStackView* res = [NSStackView stackViewWithViews:[buttons arrayByAddingObjectsFromArray:@[ _statusField, closeButton ]]];
	res.spacing      = 2;
	res.edgeInsets   = NSEdgeInsetsMake(0, 6, 0, 6);
	res.distribution = NSStackViewDistributionFill;
	[res setCustomSpacing:10 afterView:buttons.lastObject];
	return res;
}

- (void)debugStartOrContinue:(id)sender { [self.delegate debugStartOrContinue:sender]; }
- (void)debugStepOver:(id)sender        { [self.delegate debugStepOver:sender]; }
- (void)debugStepInto:(id)sender        { [self.delegate debugStepInto:sender]; }
- (void)debugStepOut:(id)sender         { [self.delegate debugStepOut:sender]; }
- (void)debugStop:(id)sender            { [self.delegate debugStop:sender]; }
- (void)close:(id)sender                { [self.delegate debuggerPanelDidRequestClose:self]; }

static NSString* StatusOfSession (DAPSession* session)
{
	NSString* name = session.configuration.name;
	switch(session.state)
	{
		case DAPSessionStateStarting: return [NSString stringWithFormat:@"Starting “%@”…", name];
		case DAPSessionStateRunning:  return [NSString stringWithFormat:@"“%@” is running", name];
		case DAPSessionStateStopped:  return [NSString stringWithFormat:@"“%@” is paused: %@", name, session.stopReason];
		case DAPSessionStateEnding:   return [NSString stringWithFormat:@"Ending “%@”…", name];
		default: break;
	}
	if(session.errorMessage)
		return [NSString stringWithFormat:@"“%@” failed", name];
	if(session.exitCode)
		return [NSString stringWithFormat:@"“%@” ended with exit code %@", name, session.exitCode];
	return session.state == DAPSessionStateEnded ? [NSString stringWithFormat:@"“%@” ended", name] : @"Not debugging";
}

- (void)updateControls
{
	DAPSessionState const state = _session.state;
	BOOL const isRunning = state == DAPSessionStateRunning;
	BOOL const isStopped = state == DAPSessionStateStopped;
	BOOL const isOver    = state == DAPSessionStateNotStarted || state == DAPSessionStateEnded;

	NSButton* resume = _buttons[@"debugStartOrContinue:"];
	NSString* label  = isRunning ? @"Pause" : isOver ? @"Start Debugging" : @"Continue";
	resume.image              = [NSImage imageWithSystemSymbolName:isRunning ? @"pause.fill" : @"play.fill" accessibilityDescription:label];
	resume.toolTip            = [label stringByAppendingString:@" (F5)"];
	resume.accessibilityLabel = label;
	resume.enabled            = isRunning || isStopped || isOver;

	for(NSString* action in @[ @"debugStepOver:", @"debugStepInto:", @"debugStepOut:" ])
		_buttons[action].enabled = isStopped;
	_buttons[@"debugStop:"].enabled = !isOver;

	_consoleView.acceptsExpressions = isStopped;
	_statusField.stringValue = StatusOfSession(_session);
	_statusField.toolTip     = _statusField.stringValue;
}

// ===========
// = Session =
// ===========

- (void)setSession:(DAPSession*)session
{
	[self view]; // loads it
	_session = session;
	[_consoleView clear];
	[self clearStack];
	[self updateControls];
}

- (void)sessionDidChangeState
{
	NSUInteger const generation = ++_generation;
	[self updateControls];

	if(_session.state == DAPSessionStateStopped)
	{
		[self fetchStack];
	}
	else if(_session.state == DAPSessionStateRunning)
	{
		__weak DebuggerPanelViewController* weakSelf = self;
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kRunningDelay * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
			if(DebuggerPanelViewController* panel = weakSelf; panel && panel->_generation == generation)
				[panel clearStack];
		});
	}
	else
	{
		[self clearStack];
	}
}

- (void)appendOutput:(NSString*)text category:(NSString*)category
{
	[_consoleView appendOutput:text category:category];
}

- (void)focusConsole
{
	[self.view.window makeFirstResponder:_consoleView.inputField];
}

- (void)evaluate:(NSString*)expression
{
	__weak DebuggerConsoleView* console = _consoleView;
	[_session evaluate:expression inFrame:_selectedFrame ? @(_selectedFrame.identifier) : nil completion:^(DAPVariable* result, NSString* error){
		NSString* text = error ?: result.value;
		if(text.length)
			[console appendOutput:[text hasSuffix:@"\n"] ? text : [text stringByAppendingString:@"\n"] category:error ? @"important" : @"stdout"];
	}];
}

// ==============
// = Call stack =
// ==============

- (void)clearStack
{
	_threads       = nil;
	_selectedFrame = nil;
	[_stackView reloadData];
	[_variablesView showFrame:nil ofSession:nil];
}

- (void)fetchStack
{
	NSUInteger const generation = _generation;
	NSInteger const stopped     = _session.stoppedThreadIdentifier;
	__weak DebuggerPanelViewController* weakSelf = self;
	[_session fetchThreadsWithCompletion:^(NSArray<DAPThread*>* threads, NSString* error){
		DebuggerPanelViewController* panel = weakSelf;
		if(!panel || panel->_generation != generation)
			return;

		NSMutableArray<DebuggerStackNode*>* nodes = [NSMutableArray array];
		DebuggerStackNode* stoppedNode;
		for(DAPThread* thread in threads)
		{
			DebuggerStackNode* node = [[DebuggerStackNode alloc] initWithThread:thread frame:nil];
			[nodes addObject:node];
			stoppedNode = thread.identifier == stopped ? node : stoppedNode;
		}
		panel->_threads = nodes;
		[panel->_stackView reloadData];
		if(DebuggerStackNode* node = stoppedNode ?: nodes.firstObject)
			[panel->_stackView expandItem:node]; // which fetches its frames
		else if(error)
			[panel appendOutput:[error stringByAppendingString:@"\n"] category:@"important"];
	}];
}

- (void)fetchFramesOf:(DebuggerStackNode*)node
{
	if(node.frames)
		return;
	node.frames = @[ ];

	NSUInteger const generation = _generation;
	__weak DebuggerPanelViewController* weakSelf = self;
	[_session fetchStackOfThread:node.thread.identifier completion:^(NSArray<DAPStackFrame*>* frames, NSString* error){
		DebuggerPanelViewController* panel = weakSelf;
		if(!panel || panel->_generation != generation)
			return;

		NSMutableArray<DebuggerStackNode*>* nodes = [NSMutableArray array];
		for(DAPStackFrame* frame in frames)
			[nodes addObject:[[DebuggerStackNode alloc] initWithThread:nil frame:frame]];
		if(nodes.count == 0)
		{
			DebuggerStackNode* note = [[DebuggerStackNode alloc] initWithThread:nil frame:nil];
			note.note = error ?: @"No frames";
			[nodes addObject:note];
		}
		node.frames = nodes;
		[panel->_stackView reloadItem:node reloadChildren:YES];
		if(!panel->_selectedFrame || panel->_session.stoppedThreadIdentifier == node.thread.identifier)
			[panel selectInitialFrameOf:nodes];
	}];
}

// The top one, unless it has no source file: a program is often paused in a system function.
- (void)selectInitialFrameOf:(NSArray<DebuggerStackNode*>*)nodes
{
	DebuggerStackNode* initial;
	for(DebuggerStackNode* node in nodes)
	{
		if(node.frame.path && !initial)
			initial = node;
	}
	initial = initial ?: nodes.firstObject;

	_selectedFrame = nil; // it can be equal to that of the last stop, but its variables are not
	NSInteger const row = [_stackView rowForItem:initial];
	if(row == -1 || !initial.frame)
		return;
	[_stackView deselectAll:self];
	[_stackView selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
	[_stackView scrollRowToVisible:row];
}

- (void)outlineViewSelectionDidChange:(NSNotification*)notification
{
	NSInteger const row = _stackView.selectedRow;
	DAPStackFrame* frame = row == -1 ? nil : ((DebuggerStackNode*)[_stackView itemAtRow:row]).frame;
	if(!frame || frame == _selectedFrame)
		return;
	_selectedFrame = frame;
	[_variablesView showFrame:frame ofSession:_session];
	[self.delegate debuggerPanel:self didSelectFrame:frame];
}

- (void)outlineViewItemWillExpand:(NSNotification*)notification
{
	[self fetchFramesOf:notification.userInfo[@"NSObject"]];
}

- (NSInteger)outlineView:(NSOutlineView*)outlineView numberOfChildrenOfItem:(DebuggerStackNode*)node
{
	return node ? node.frames.count : _threads.count;
}

- (id)outlineView:(NSOutlineView*)outlineView child:(NSInteger)index ofItem:(DebuggerStackNode*)node
{
	return node ? node.frames[index] : _threads[index];
}

- (BOOL)outlineView:(NSOutlineView*)outlineView isItemExpandable:(DebuggerStackNode*)node
{
	return node.thread != nil;
}

- (BOOL)outlineView:(NSOutlineView*)outlineView shouldSelectItem:(DebuggerStackNode*)node
{
	return node.frame != nil;
}

- (NSView*)outlineView:(NSOutlineView*)outlineView viewForTableColumn:(NSTableColumn*)column item:(DebuggerStackNode*)node
{
	NSTextField* field = [outlineView makeViewWithIdentifier:column.identifier owner:self];
	if(!field)
	{
		field = [NSTextField labelWithString:@""];
		field.identifier    = column.identifier;
		field.lineBreakMode = NSLineBreakByTruncatingTail;
	}

	if(DAPStackFrame* frame = node.frame)
	{
		field.font        = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
		field.textColor   = frame.path ? NSColor.labelColor : NSColor.secondaryLabelColor;
		field.stringValue = frame.path ? [NSString stringWithFormat:@"%@ — %@:%ld", frame.name, frame.path.lastPathComponent, (long)frame.line] : frame.name;
		field.toolTip     = frame.path ? [NSString stringWithFormat:@"%@\n%@:%ld", frame.name, frame.path, (long)frame.line] : frame.name;
	}
	else
	{
		field.font        = node.thread ? [NSFont boldSystemFontOfSize:NSFont.smallSystemFontSize] : [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
		field.textColor   = node.thread ? NSColor.labelColor : NSColor.secondaryLabelColor;
		field.stringValue = node.note ?: (node.thread.name.length ? node.thread.name : [NSString stringWithFormat:@"Thread %ld", (long)node.thread.identifier]);
		field.toolTip     = field.stringValue;
	}
	return field;
}
@end
