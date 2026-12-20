#import "DebuggerVariablesView.h"
#import <dap/DAPSession.h>

static NSUInteger const kMaximumChildren = 500;
static NSUInteger const kMaximumValueLength = 1000;

@interface DebuggerVariableNode : NSObject
@property (nonatomic, readonly) DAPVariable* variable; // nil for a note to the user
@property (nonatomic, readonly) NSString* note;
@property (nonatomic, readonly) NSArray<NSString*>* path; // names from the scope on, to recognize it after a step
@property (nonatomic) NSArray<DebuggerVariableNode*>* children; // nil until fetched
@property (nonatomic) BOOL fetching;
@end

@implementation DebuggerVariableNode
- (instancetype)initWithVariable:(DAPVariable*)variable parent:(DebuggerVariableNode*)parent
{
	if(self = [super init])
	{
		_variable = variable;
		_path     = [parent.path ?: @[ ] arrayByAddingObject:variable.name];
	}
	return self;
}

- (instancetype)initWithNote:(NSString*)note
{
	if(self = [super init])
		_note = note;
	return self;
}
@end

@interface DebuggerVariablesView () <NSOutlineViewDataSource, NSOutlineViewDelegate>
@end

@implementation DebuggerVariablesView
{
	DAPSession* _session;
	NSArray<DebuggerVariableNode*>* _scopes;
	NSMutableSet<NSArray<NSString*>*>* _expandedPaths;
	NSMutableSet<NSArray<NSString*>*>* _collapsedScopes; // by the user
	NSUInteger _generation; // of the frame shown
}

- (instancetype)initWithFrame:(NSRect)aRect
{
	if(self = [super initWithFrame:aRect])
	{
		_expandedPaths   = [NSMutableSet set];
		_collapsedScopes = [NSMutableSet set];

		_outlineView = [[NSOutlineView alloc] initWithFrame:NSZeroRect];
		_outlineView.style                  = NSTableViewStylePlain;
		_outlineView.rowSizeStyle           = NSTableViewRowSizeStyleCustom;
		_outlineView.rowHeight              = 18;
		_outlineView.intercellSpacing       = NSMakeSize(4, 0);
		_outlineView.indentationPerLevel    = 12;
		_outlineView.headerView             = nil;
		_outlineView.accessibilityLabel     = @"Variables";
		_outlineView.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
		for(NSString* identifier in @[ @"name", @"value" ])
		{
			NSTableColumn* column = [[NSTableColumn alloc] initWithIdentifier:identifier];
			column.width    = 120;
			column.minWidth = 60;
			[_outlineView addTableColumn:column];
		}
		_outlineView.outlineTableColumn = _outlineView.tableColumns.firstObject;
		_outlineView.dataSource = self;
		_outlineView.delegate   = self;

		self.documentView        = _outlineView;
		self.hasVerticalScroller = YES;
		self.autohidesScrollers  = YES;
		self.borderType          = NSNoBorder;
	}
	return self;
}

- (void)showFrame:(DAPStackFrame*)frame ofSession:(DAPSession*)session
{
	NSUInteger const generation = ++_generation;
	_session = session;
	if(!frame)
	{
		_scopes = nil;
		[_outlineView reloadData];
		return;
	}

	__weak DebuggerVariablesView* weakSelf = self;
	[session fetchScopesOfFrame:frame.identifier completion:^(NSArray<DAPVariable*>* scopes, NSString* error){
		if(DebuggerVariablesView* view = weakSelf; view && view->_generation == generation)
			[view showScopes:scopes error:error];
	}];
}

- (void)showScopes:(NSArray<DAPVariable*>*)scopes error:(NSString*)error
{
	_scopes = error ? @[ [[DebuggerVariableNode alloc] initWithNote:error] ] : [self nodesForVariables:scopes parent:nil];
	[_outlineView reloadData];

	BOOL isFirst = YES;
	for(DebuggerVariableNode* scope in _scopes)
	{
		BOOL const byDefault = std::exchange(isFirst, NO) && !scope.variable.expensive && ![_collapsedScopes containsObject:scope.path];
		if(scope.variable && (byDefault || [_expandedPaths containsObject:scope.path]))
			[_outlineView expandItem:scope];
	}
}

- (NSArray<DebuggerVariableNode*>*)nodesForVariables:(NSArray<DAPVariable*>*)variables parent:(DebuggerVariableNode*)parent
{
	NSMutableArray* res = [NSMutableArray array];
	for(DAPVariable* variable in variables)
		[res addObject:[[DebuggerVariableNode alloc] initWithVariable:variable parent:parent]];
	return res;
}

- (void)fetchChildrenOf:(DebuggerVariableNode*)node
{
	if(node.children || node.fetching)
		return;
	node.fetching = YES;

	NSUInteger const generation = _generation;
	__weak DebuggerVariablesView* weakSelf = self;
	[_session fetchChildrenOfVariable:node.variable limit:kMaximumChildren completion:^(NSArray<DAPVariable*>* variables, NSString* error){
		DebuggerVariablesView* view = weakSelf;
		if(!view || view->_generation != generation)
			return;

		NSMutableArray* children = [[view nodesForVariables:variables parent:node] mutableCopy];
		if(error)
			[children addObject:[[DebuggerVariableNode alloc] initWithNote:error]];
		else if(children.count >= kMaximumChildren)
			[children addObject:[[DebuggerVariableNode alloc] initWithNote:[NSString stringWithFormat:@"Only the first %lu are shown", (unsigned long)kMaximumChildren]]];
		else if(children.count == 0)
			[children addObject:[[DebuggerVariableNode alloc] initWithNote:@"None"]];

		node.children = children;
		node.fetching = NO;
		[view->_outlineView reloadItem:node reloadChildren:YES];
		for(DebuggerVariableNode* child in children)
		{
			if(child.variable.reference && [view->_expandedPaths containsObject:child.path])
				[view->_outlineView expandItem:child];
		}
	}];
}

// ================
// = Outline view =
// ================

- (NSInteger)outlineView:(NSOutlineView*)outlineView numberOfChildrenOfItem:(DebuggerVariableNode*)node
{
	return node ? node.children.count : _scopes.count;
}

- (id)outlineView:(NSOutlineView*)outlineView child:(NSInteger)index ofItem:(DebuggerVariableNode*)node
{
	return node ? node.children[index] : _scopes[index];
}

- (BOOL)outlineView:(NSOutlineView*)outlineView isItemExpandable:(DebuggerVariableNode*)node
{
	return node.variable.reference != 0;
}

- (void)outlineViewItemWillExpand:(NSNotification*)notification
{
	DebuggerVariableNode* node = notification.userInfo[@"NSObject"];
	[_expandedPaths addObject:node.path];
	[_collapsedScopes removeObject:node.path];
	[self fetchChildrenOf:node];
}

- (void)outlineViewItemDidCollapse:(NSNotification*)notification
{
	DebuggerVariableNode* node = notification.userInfo[@"NSObject"];
	[_expandedPaths removeObject:node.path];
	if([_scopes containsObject:node])
		[_collapsedScopes addObject:node.path];
}

- (NSView*)outlineView:(NSOutlineView*)outlineView viewForTableColumn:(NSTableColumn*)column item:(DebuggerVariableNode*)node
{
	NSTextField* field = [outlineView makeViewWithIdentifier:column.identifier owner:self];
	if(!field)
	{
		field = [NSTextField labelWithString:@""];
		field.identifier    = column.identifier;
		field.font          = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
		field.lineBreakMode = NSLineBreakByTruncatingTail;
	}

	BOOL const isName  = [column.identifier isEqualToString:@"name"];
	BOOL const isScope = [_scopes containsObject:node];
	NSString* text     = node.note && isName ? node.note : isName ? node.variable.name : node.variable.value;
	text = text.length > kMaximumValueLength ? [[text substringToIndex:kMaximumValueLength] stringByAppendingString:@"…"] : text;

	field.stringValue = [text ?: @"" stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
	field.textColor   = node.note ? NSColor.secondaryLabelColor : NSColor.labelColor;
	field.font        = isScope ? [NSFont boldSystemFontOfSize:NSFont.smallSystemFontSize] : [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
	field.toolTip     = node.variable.type.length ? [NSString stringWithFormat:@"%@ %@\n%@", node.variable.type, node.variable.name, text] : text;
	return field;
}
@end
