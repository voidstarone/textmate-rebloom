#import "DebuggerBreakpoints.h"
#import <dap/DAPTypes.h>
#import <document/OakDocument.h>
#import <document/OakDocumentController.h>

NSNotificationName const DebuggerBreakpointsDidChangeNotification = @"DebuggerBreakpointsDidChangeNotification";
NSString* const DebuggerBreakpointsPathKey                        = @"path";

@implementation DebuggerBreakpoints
{
	NSMutableDictionary<NSString*, NSArray<NSNumber*>*>* _lines;
	BOOL _updatingMarks;
}

+ (DebuggerBreakpoints*)sharedInstance
{
	static DebuggerBreakpoints* const res = [self new];
	return res;
}

- (instancetype)init
{
	if(self = [super init])
	{
		_lines = [NSMutableDictionary dictionary];
		[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(documentMarksDidChange:) name:OakDocumentMarksDidChangeNotification object:nil];
		// Last chance to see the lines after edits, which are not announced as changed marks.
		[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(documentMarksDidChange:) name:OakDocumentWillCloseNotification object:nil];
	}
	return self;
}

static NSArray<NSNumber*>* LinesInDocument (OakDocument* document)
{
	NSMutableArray* res = [NSMutableArray array];
	for(NSNumber* line in [document linesWithMarksOfType:OakDocumentBreakpointIdentifier])
		[res addObject:@(line.integerValue + 1)];
	return res;
}

- (BOOL)updateFromDocument:(OakDocument*)document
{
	NSString* path = document.path;
	if(!path)
		return NO;

	NSArray<NSNumber*>* lines = LinesInDocument(document);
	if([_lines[path] ?: @[ ] isEqualToArray:lines])
		return NO;
	_lines[path] = lines.count ? lines : nil;
	return YES;
}

- (void)documentMarksDidChange:(NSNotification*)notification
{
	OakDocument* document = notification.object;
	if(!_updatingMarks && [self updateFromDocument:document])
		[NSNotificationCenter.defaultCenter postNotificationName:DebuggerBreakpointsDidChangeNotification object:self userInfo:@{ DebuggerBreakpointsPathKey: document.path }];
}

- (NSArray<NSString*>*)paths
{
	return [_lines.allKeys sortedArrayUsingSelector:@selector(compare:)];
}

- (NSArray<NSNumber*>*)linesForPath:(NSString*)path
{
	if(_lines[path])
		[self updateFromDocument:[OakDocumentController.sharedInstance documentWithPath:path]];
	return _lines[path] ?: @[ ];
}

- (void)removeAllBreakpoints
{
	for(NSString* path in self.paths)
	{
		OakDocument* document = [OakDocumentController.sharedInstance documentWithPath:path];
		[document removeAllMarksOfType:OakDocumentBreakpointIdentifier];
		// A document that is not open does not announce it.
		if([self updateFromDocument:document])
			[NSNotificationCenter.defaultCenter postNotificationName:DebuggerBreakpointsDidChangeNotification object:self userInfo:@{ DebuggerBreakpointsPathKey: path }];
	}
}

// Content of nil is a breakpoint without a problem.
- (void)setMarks:(NSDictionary<NSNumber*, NSString*>*)contentForLine inDocument:(OakDocument*)document
{
	_updatingMarks = YES;
	[document removeAllMarksOfType:OakDocumentBreakpointIdentifier];
	for(NSNumber* line in contentForLine)
		[document setMarkOfType:OakDocumentBreakpointIdentifier atPosition:text::pos_t(line.integerValue - 1, 0) content:contentForLine[line]];
	_updatingMarks = NO;
	[self updateFromDocument:document];
}

- (void)takeStatusFrom:(NSArray<DAPBreakpoint*>*)breakpoints forPath:(NSString*)path
{
	OakDocument* document = [OakDocumentController.sharedInstance documentWithPath:path];
	NSMutableDictionary<NSNumber*, NSString*>* marks = [NSMutableDictionary dictionary];
	for(NSNumber* line in LinesInDocument(document))
		marks[line] = @"";

	for(DAPBreakpoint* breakpoint in breakpoints)
	{
		NSNumber* line = marks[@(breakpoint.requestedLine)] ? @(breakpoint.requestedLine) : @(breakpoint.line); // or moved already
		if(!marks[line])
			continue;
		[marks removeObjectForKey:line];
		marks[@(breakpoint.line)] = breakpoint.verified ? @"" : breakpoint.message ?: @"The debugger found no code for this line.";
	}
	[self setMarks:marks inDocument:document];
}

- (void)resetStatus
{
	for(NSString* path in self.paths)
	{
		OakDocument* document = [OakDocumentController.sharedInstance documentWithPath:path];
		NSMutableDictionary<NSNumber*, NSString*>* marks = [NSMutableDictionary dictionary];
		for(NSNumber* line in LinesInDocument(document))
			marks[line] = @"";
		[self setMarks:marks inDocument:document];
	}
}
@end
