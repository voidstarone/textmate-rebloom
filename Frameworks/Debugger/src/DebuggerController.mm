#import "DebuggerController.h"
#import "DebuggerApproval.h"
#import "DebuggerBreakpoints.h"
#import "DebuggerPanelViewController.h"
#import <BundlesManager/VSCodeLanguageServer.h>
#import <dap/DAPAdapter.h>
#import <dap/DAPLaunchConfiguration.h>
#import <dap/DAPSession.h>
#import <document/OakDocument.h>
#import <document/OakDocumentController.h>
#import <ns/ns.h>
#import <Preferences/LSPLanguageRegistry.h>
#import <text/types.h>

static NSTimeInterval const kQuitTimeout = 2;
static NSTimeInterval const kBreakpointReportDelay = 1; // lldb-dap rejects breakpoints until the program is loaded

static NSString* const kLaunchTemplate = [@[
	@"{",
	@"	// Variables such as ${workspaceFolder} and ${file} can be used. See docs/debugger.md.",
	@"	\"version\": \"0.2.0\",",
	@"	\"configurations\": [",
	@"		{",
	@"			\"name\": \"Debug\",",
	@"			\"type\": \"lldb-dap\",",
	@"			\"request\": \"launch\",",
	@"			\"program\": \"${workspaceFolder}/a.out\",",
	@"			\"args\": [],",
	@"			\"cwd\": \"${workspaceFolder}\"",
	@"		}",
	@"	]",
	@"}",
	@"",
] componentsJoinedByString:@"\n"];

@interface DebuggerController () <DAPSessionDelegate, DebuggerPanelDelegate>
@end

@implementation DebuggerController
{
	DebuggerPanelViewController* _panel;
	DAPSession* _session;
	NSString* _configurationName; // chosen by the user
	OakDocument* _executionDocument; // has the mark for the current line
	NSMutableDictionary<NSString*, NSArray<DAPBreakpoint*>*>* _sessionBreakpoints; // what the adapter made of them
	NSMutableSet<NSString*>* _reportedBreakpoints;
}

+ (void)initialize
{
	if(self != DebuggerController.class)
		return;
	[NSNotificationCenter.defaultCenter addObserverForName:NSApplicationWillTerminateNotification object:nil queue:nil usingBlock:^(NSNotification*){
		[DAPSession endAllSessionsWithTimeout:kQuitTimeout];
	}];
}

- (instancetype)init
{
	if(self = [super init])
	{
		_userDefaults = NSUserDefaults.standardUserDefaults;
		[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(breakpointsDidChange:) name:DebuggerBreakpointsDidChangeNotification object:DebuggerBreakpoints.sharedInstance];
		[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(workspaceFolderDidChange) name:NSApplicationDidBecomeActiveNotification object:nil];
		[self updateShowsBreakpoints];
	}
	return self;
}

- (void)dealloc
{
	[NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)invalidate
{
	if(self.isDebugging)
	{
		_session.delegate = nil;
		[_session stop]; // goes on without us
		[self clearSessionMarks];
	}
	_session = nil;
	[NSObject cancelPreviousPerformRequestsWithTarget:self];
	[NSNotificationCenter.defaultCenter removeObserver:self];
}

- (BOOL)isDebugging
{
	return _session && _session.state != DAPSessionStateNotStarted && _session.state != DAPSessionStateEnded;
}

- (NSString*)workspaceFolder
{
	return [self.delegate workspaceFolderForDebugger:self];
}

// ===========
// = Display =
// ===========

- (NSView*)panelView
{
	return _panel.view;
}

- (void)setPanelVisible:(BOOL)flag
{
	if(flag && !_panel)
	{
		_panel = [DebuggerPanelViewController new];
		_panel.delegate = self;
		_panel.session  = _session;
	}
	if(_panelVisible == flag)
		return;
	_panelVisible = flag;
	[self.delegate debuggerDidChangeDisplay:self];
}

- (void)updateShowsBreakpoints
{
	NSString* folder = self.workspaceFolder;
	BOOL const flag = self.isDebugging || DebuggerBreakpoints.sharedInstance.paths.count || (folder && [NSFileManager.defaultManager fileExistsAtPath:[DAPLaunchConfiguration pathForWorkspaceFolder:folder]]);
	if(_showsBreakpoints == flag)
		return;
	_showsBreakpoints = flag;
	[self.delegate debuggerDidChangeDisplay:self];
}

- (void)workspaceFolderDidChange
{
	[self updateShowsBreakpoints];
}

- (void)showAlert:(NSString*)message information:(NSString*)information
{
	NSAlert* alert = [[NSAlert alloc] init];
	alert.messageText     = message;
	alert.informativeText = information ?: @"";
	[alert addButtonWithTitle:@"OK"];
	[self.delegate debugger:self showAlert:alert completionHandler:^(NSModalResponse){ }];
}

// =========================
// = Launch configurations =
// =========================

- (NSArray<DAPLaunchConfiguration*>*)configurationsWithError:(NSString**)error
{
	NSString* folder = self.workspaceFolder;
	return folder ? [DAPLaunchConfiguration configurationsWithContentsOfFile:[DAPLaunchConfiguration pathForWorkspaceFolder:folder] error:error] : @[ ];
}

// The chosen one, or the first when that is gone.
- (DAPLaunchConfiguration*)selectedAmong:(NSArray<DAPLaunchConfiguration*>*)configurations
{
	for(DAPLaunchConfiguration* configuration in configurations)
	{
		if([configuration.name isEqualToString:_configurationName])
			return configuration;
	}
	return configurations.firstObject;
}

- (void)updateDebugConfigurationsMenu:(NSMenu*)menu
{
	NSArray<DAPLaunchConfiguration*>* configurations = [self configurationsWithError:nil];
	DAPLaunchConfiguration* selected = [self selectedAmong:configurations];
	for(DAPLaunchConfiguration* configuration in configurations)
	{
		NSMenuItem* item = [menu addItemWithTitle:configuration.name action:@selector(takeDebugConfigurationFrom:) keyEquivalent:@""];
		item.target            = self;
		item.representedObject = configuration.name;
		item.state             = configuration == selected ? NSControlStateValueOn : NSControlStateValueOff;
	}
	if(configurations.count)
		[menu addItem:NSMenuItem.separatorItem];
	[menu addItemWithTitle:@"Edit launch.json…" action:@selector(editLaunchConfigurations:) keyEquivalent:@""].target = self;
}

- (IBAction)takeDebugConfigurationFrom:(NSMenuItem*)sender
{
	_configurationName = sender.representedObject;
}

- (IBAction)editLaunchConfigurations:(id)sender
{
	NSString* path = [DAPLaunchConfiguration pathForWorkspaceFolder:self.workspaceFolder];
	if([NSFileManager.defaultManager fileExistsAtPath:path])
		[self.delegate debugger:self showFile:path selection:nil];
	else
		[self offerToCreateFile:path];
}

- (void)offerToCreateFile:(NSString*)path
{
	NSAlert* alert = [[NSAlert alloc] init];
	alert.messageText     = @"This project has no launch configurations.";
	alert.informativeText = [NSString stringWithFormat:@"They say which program to debug, and are read from “%@”. Create this file with an example to edit?", path.stringByAbbreviatingWithTildeInPath];
	[alert addButtonWithTitle:@"Create File"];
	[alert addButtonWithTitle:@"Cancel"];
	[self.delegate debugger:self showAlert:alert completionHandler:^(NSModalResponse response){
		if(response != NSAlertFirstButtonReturn)
			return;

		NSError* error;
		if([NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:&error] && [[kLaunchTemplate dataUsingEncoding:NSUTF8StringEncoding] writeToFile:path options:NSDataWritingWithoutOverwriting error:&error])
		{
			[self updateShowsBreakpoints];
			[self.delegate debugger:self showFile:path selection:nil];
		}
		else
		{
			[self showAlert:@"The file could not be created." information:error.localizedDescription];
		}
	}];
}

// ============
// = Starting =
// ============

- (void)startDebugging
{
	if(DAPSession.activeSessions.count)
		return [self showAlert:@"Another program is being debugged." information:@"TextMate debugs one program at a time. Stop debugging the other one first."];

	NSString* folder = self.workspaceFolder;
	if(!folder)
		return [self showAlert:@"There is no project to debug." information:@"Open a folder, or save the document."];

	NSString* path = [DAPLaunchConfiguration pathForWorkspaceFolder:folder];
	if(![NSFileManager.defaultManager fileExistsAtPath:path])
		return [self offerToCreateFile:path];

	NSString* error;
	NSArray<DAPLaunchConfiguration*>* configurations = [self configurationsWithError:&error];
	if(!configurations)
		return [self showAlert:@"The launch configurations could not be read." information:[NSString stringWithFormat:@"%@\n\n%@", path.stringByAbbreviatingWithTildeInPath, error]];

	DAPLaunchConfiguration* configuration = [self selectedAmong:configurations];
	if(!configuration)
		return [self showAlert:@"This project has no launch configurations." information:[NSString stringWithFormat:@"“%@” has no configuration with a name and type.", path.stringByAbbreviatingWithTildeInPath]];

	if(configuration.needsProcessIdentifier)
			[self askForProcessIdentifier:^(NSString* identifier){ [self prepareConfiguration:configuration inFolder:folder processIdentifier:identifier]; }];
	else	[self prepareConfiguration:configuration inFolder:folder processIdentifier:nil];
}

- (void)askForProcessIdentifier:(void(^)(NSString*))callback
{
	NSTextField* field = [NSTextField textFieldWithString:@""];
	field.frame              = NSMakeRect(0, 0, 200, 22);
	field.placeholderString  = @"Process ID";
	field.accessibilityLabel = @"Process ID";

	NSAlert* alert = [[NSAlert alloc] init];
	alert.messageText     = @"Which process should be debugged?";
	alert.informativeText = @"Enter its process ID, as shown by Activity Monitor or ps.";
	alert.accessoryView   = field;
	[alert addButtonWithTitle:@"Continue"];
	[alert addButtonWithTitle:@"Cancel"];
	alert.window.initialFirstResponder = field;
	[self.delegate debugger:self showAlert:alert completionHandler:^(NSModalResponse response){
		if(response != NSAlertFirstButtonReturn)
			return;
		if(field.integerValue > 1)
				callback(@(field.integerValue).stringValue);
		else	[self showAlert:@"This is not a process ID." information:nil];
	}];
}

- (void)prepareConfiguration:(DAPLaunchConfiguration*)configuration inFolder:(NSString*)folder processIdentifier:(NSString*)identifier
{
	NSMutableDictionary<NSString*, NSString*>* environment = [NSProcessInfo.processInfo.environment mutableCopy];
	environment[@"PATH"] = LSPSearchPath();

	DAPVariableContext* context = [DAPVariableContext new];
	context.workspaceFolder   = folder;
	context.file              = [self.delegate currentDocumentForDebugger:self].path;
	context.lineNumber        = text::selection_t(to_s([self.delegate selectionStringForDebugger:self] ?: @"1")).last().max().line + 1;
	context.environment       = environment;
	context.processIdentifier = identifier;

	NSString* error;
	DAPLaunchConfiguration* resolved = [configuration configurationByReplacingVariables:context error:&error];
	DAPAdapter* adapter = resolved ? [DAPAdapter adapterForConfiguration:resolved workspaceFolder:folder searchPath:environment[@"PATH"] installedCommands:LSPLanguageRegistry.sharedInstance.installedExtensions.debugAdapterCommands error:&error] : nil;
	if(!adapter)
		return [self showAlert:[NSString stringWithFormat:@"“%@” can’t be used.", configuration.name] information:error];

	void(^launch)() = ^{
		[self launchConfiguration:resolved adapter:adapter inFolder:folder environment:environment ignoring:configuration.ignoredSettings];
	};

	DebuggerApproval* approval = [[DebuggerApproval alloc] initWithConfiguration:configuration resolved:resolved adapter:adapter workspaceFolder:folder];
	approval.userDefaults = _userDefaults;
	if(approval.isGiven)
		return launch();

	[self.delegate debugger:self showAlert:approval.alert completionHandler:^(NSModalResponse response){
		if(response != NSAlertFirstButtonReturn)
			return;
		[approval remember];
		launch();
	}];
}

- (void)launchConfiguration:(DAPLaunchConfiguration*)configuration adapter:(DAPAdapter*)adapter inFolder:(NSString*)folder environment:(NSDictionary<NSString*, NSString*>*)environment ignoring:(NSArray<NSString*>*)ignoredSettings
{
	if(DAPSession.activeSessions.count || !self.delegate) // since the user was asked
		return NSBeep();

	_reportedBreakpoints = [NSMutableSet set];
	_session = [[DAPSession alloc] initWithConfiguration:configuration adapter:adapter workingDirectory:folder environment:environment];
	_session.delegate = self;
	for(NSString* path in DebuggerBreakpoints.sharedInstance.paths)
		[_session setBreakpointLines:[DebuggerBreakpoints.sharedInstance linesForPath:path] forPath:path];

	self.panelVisible = YES;
	_panel.session    = _session;
	[_panel appendOutput:[adapter.commandLine stringByAppendingString:@"\n"] category:@"console"];
	if(ignoredSettings.count)
		[_panel appendOutput:[NSString stringWithFormat:@"Settings without effect in TextMate: %@\n", [ignoredSettings componentsJoinedByString:@", "]] category:@"important"];
	[_session start];
}

// ===========
// = Session =
// ===========

- (void)sessionDidChangeState:(DAPSession*)session
{
	if(session != _session)
		return;

	if(session.state != DAPSessionStateStopped)
		[self setExecutionLine:0 inFile:nil];

	if(session.state == DAPSessionStateRunning)
		[self reportBreakpointsSoon];
	else if(session.state == DAPSessionStateStopped)
		[self reportBreakpoints];

	if(session.state == DAPSessionStateEnded)
	{
		if(session.errorMessage)
			[_panel appendOutput:[session.errorMessage stringByAppendingString:@"\n"] category:@"important"];
		else if(session.exitCode)
			[_panel appendOutput:[NSString stringWithFormat:@"The program ended with exit code %@.\n", session.exitCode] category:@"console"];
		else
			[_panel appendOutput:@"The debugging session has ended.\n" category:@"console"];
		[self clearSessionMarks];
	}

	[_panel sessionDidChangeState];
	[self updateShowsBreakpoints];
}

- (void)clearSessionMarks
{
	[self setExecutionLine:0 inFile:nil];
	[DebuggerBreakpoints.sharedInstance resetStatus];
	_sessionBreakpoints = nil;
}

- (void)session:(DAPSession*)session didOutput:(NSString*)text category:(NSString*)category
{
	if(session == _session)
		[_panel appendOutput:text category:category];
}

- (void)setExecutionLine:(NSInteger)line inFile:(NSString*)path
{
	[_executionDocument removeAllMarksOfType:OakDocumentExecutionLineIdentifier];
	_executionDocument = path ? [OakDocumentController.sharedInstance documentWithPath:path] : nil;
	[_executionDocument setMarkOfType:OakDocumentExecutionLineIdentifier atPosition:text::pos_t(MAX(1, line) - 1, 0) content:nil];
}

// ===============
// = Breakpoints =
// ===============

- (void)breakpointsDidChange:(NSNotification*)notification
{
	NSString* path = notification.userInfo[DebuggerBreakpointsPathKey];
	if(self.isDebugging)
		[_session setBreakpointLines:[DebuggerBreakpoints.sharedInstance linesForPath:path] forPath:path];
	[self updateShowsBreakpoints];
}

- (void)session:(DAPSession*)session didUpdateBreakpoints:(NSArray<DAPBreakpoint*>*)breakpoints forPath:(NSString*)path
{
	if(session != _session)
		return;
	_sessionBreakpoints = _sessionBreakpoints ?: [NSMutableDictionary dictionary];
	_sessionBreakpoints[path] = breakpoints;
	[DebuggerBreakpoints.sharedInstance takeStatusFrom:breakpoints forPath:path];
	[self reportBreakpointsSoon];
}

- (void)reportBreakpointsSoon
{
	[NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(reportBreakpoints) object:nil];
	[self performSelector:@selector(reportBreakpoints) withObject:nil afterDelay:kBreakpointReportDelay];
}

- (void)reportBreakpoints
{
	[NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(reportBreakpoints) object:nil];
	if(_session.state != DAPSessionStateRunning && _session.state != DAPSessionStateStopped)
		return;
	for(NSString* path in [_sessionBreakpoints.allKeys sortedArrayUsingSelector:@selector(compare:)])
		[self reportBreakpointsForPath:path];
}

- (void)reportBreakpointsForPath:(NSString*)path
{
	for(DAPBreakpoint* breakpoint in _sessionBreakpoints[path])
	{
		NSString* location = [NSString stringWithFormat:@"%@:%ld", path.lastPathComponent, (long)breakpoint.requestedLine];
		NSString* report;
		if(!breakpoint.verified)
			report = [NSString stringWithFormat:@"The breakpoint at %@ is not active: %@\n", location, breakpoint.message ?: @"the debugger found no code for this line."];
		else if(breakpoint.line != breakpoint.requestedLine)
			report = [NSString stringWithFormat:@"The breakpoint at %@ was moved to line %ld.\n", location, (long)breakpoint.line];

		if(report && ![_reportedBreakpoints containsObject:report])
		{
			[_reportedBreakpoints addObject:report];
			[_panel appendOutput:report category:@"console"];
		}
	}
}

- (IBAction)removeAllBreakpoints:(id)sender
{
	[DebuggerBreakpoints.sharedInstance removeAllBreakpoints];
}

// =========
// = Panel =
// =========

- (void)debuggerPanel:(DebuggerPanelViewController*)panel didSelectFrame:(DAPStackFrame*)frame
{
	if(_session.state != DAPSessionStateStopped)
		return;

	BOOL const hasSource = frame.path && frame.line && [NSFileManager.defaultManager fileExistsAtPath:frame.path];
	[self setExecutionLine:frame.line inFile:hasSource ? frame.path : nil];
	if(hasSource)
		[self.delegate debugger:self showFile:frame.path selection:[NSString stringWithFormat:@"%ld", (long)frame.line]];
}

- (void)debuggerPanelDidRequestClose:(DebuggerPanelViewController*)panel
{
	self.panelVisible = NO;
}

// ===========
// = Actions =
// ===========

- (IBAction)debugStartOrContinue:(id)sender
{
	switch(_session.state)
	{
		case DAPSessionStateNotStarted: // also when there is no session
		case DAPSessionStateEnded:      [self startDebugging];             break;
		case DAPSessionStateStopped:    [_session continueExecution];     break;
		case DAPSessionStateRunning:    [_session pause];                 break;
		default:                        NSBeep();                          break;
	}
}

- (IBAction)debugStop:(id)sender           { [_session stop];     }
- (IBAction)debugStepOver:(id)sender       { [_session stepOver]; }
- (IBAction)debugStepInto:(id)sender       { [_session stepInto]; }
- (IBAction)debugStepOut:(id)sender        { [_session stepOut];  }
- (IBAction)toggleDebuggerPanel:(id)sender { self.panelVisible = !self.panelVisible; }

- (BOOL)validateMenuItem:(NSMenuItem*)item
{
	DAPSessionState const state = _session.state;
	if(item.action == @selector(debugStartOrContinue:))
	{
		item.title = state == DAPSessionStateRunning ? @"Pause" : state == DAPSessionStateStopped ? @"Continue" : @"Start Debugging";
		return state != DAPSessionStateStarting && state != DAPSessionStateEnding;
	}
	if(item.action == @selector(debugStop:))
		return self.isDebugging;
	if(item.action == @selector(debugStepOver:) || item.action == @selector(debugStepInto:) || item.action == @selector(debugStepOut:))
		return state == DAPSessionStateStopped;
	if(item.action == @selector(toggleDebuggerPanel:))
		item.title = self.panelVisible ? @"Hide Debugger" : @"Show Debugger";
	if(item.action == @selector(removeAllBreakpoints:))
		return DebuggerBreakpoints.sharedInstance.paths.count != 0;
	if(item.action == @selector(editLaunchConfigurations:))
		return self.workspaceFolder != nil;
	return YES;
}
@end
