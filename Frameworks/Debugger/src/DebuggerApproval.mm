#import "DebuggerApproval.h"
#import <dap/DAPAdapter.h>
#import <dap/DAPLaunchConfiguration.h>
#import <CommonCrypto/CommonDigest.h>

static NSString* const kUserDefaultsApprovedConfigurationsKey = @"debuggerApprovedConfigurations";
static NSUInteger const kMaximumApprovals = 200;

@implementation DebuggerApproval
{
	DAPLaunchConfiguration* _configuration;
	DAPLaunchConfiguration* _resolved;
	DAPAdapter* _adapter;
	NSString* _folder;
}

- (instancetype)initWithConfiguration:(DAPLaunchConfiguration*)configuration resolved:(DAPLaunchConfiguration*)resolved adapter:(DAPAdapter*)adapter workspaceFolder:(NSString*)folder
{
	if(self = [super init])
	{
		_configuration = configuration;
		_resolved      = resolved;
		_adapter       = adapter;
		_folder        = folder;
		_userDefaults  = NSUserDefaults.standardUserDefaults;
	}
	return self;
}

- (NSString*)digest
{
	// As JSON, so that no two approvals give the same text.
	NSArray* parts = @[ _folder ?: @"", _configuration.fingerprint, _adapter.executable, _adapter.arguments ];
	NSData* data   = [NSJSONSerialization dataWithJSONObject:parts options:0 error:nil];

	unsigned char bytes[CC_SHA256_DIGEST_LENGTH];
	CC_SHA256(data.bytes, (CC_LONG)data.length, bytes);
	return [[NSData dataWithBytes:bytes length:sizeof(bytes)] base64EncodedStringWithOptions:0];
}

- (BOOL)isGiven
{
	return [[_userDefaults stringArrayForKey:kUserDefaultsApprovedConfigurationsKey] containsObject:self.digest];
}

- (void)remember
{
	if(self.isGiven)
		return;
	NSMutableArray* approved = [[_userDefaults stringArrayForKey:kUserDefaultsApprovedConfigurationsKey] ?: @[ ] mutableCopy];
	[approved addObject:self.digest];
	if(approved.count > kMaximumApprovals)
		[approved removeObjectsInRange:NSMakeRange(0, approved.count - kMaximumApprovals)];
	[_userDefaults setObject:approved forKey:kUserDefaultsApprovedConfigurationsKey];
}

// Everything the adapter gets is shown: lldb-dap for one has settings with commands to run.
- (NSString*)explanation
{
	NSMutableString* res = [NSMutableString string];
	[res appendFormat:@"Debug adapter:\n%@\n\n", _adapter.commandLine];

	id program = _resolved.dictionary[@"program"];
	if([program isKindOfClass:NSString.class])
	{
		[res appendFormat:@"%@\n%@\n", _resolved.attaches ? @"Attaches to:" : @"Program:", program];
		NSArray* arguments = _resolved.dictionary[@"args"];
		for(id argument in [arguments isKindOfClass:NSArray.class] ? arguments : @[ ])
			[res appendFormat:@"   %@\n", argument];
		[res appendString:@"\n"];
	}

	if(_configuration.ignoredSettings.count)
		[res appendFormat:@"Without effect in TextMate:\n%@\n\n", [_configuration.ignoredSettings componentsJoinedByString:@", "]];

	NSJSONWritingOptions const options = NSJSONWritingPrettyPrinted|NSJSONWritingSortedKeys|NSJSONWritingWithoutEscapingSlashes;
	NSData* settings = [NSJSONSerialization dataWithJSONObject:_resolved.requestArguments options:options error:nil];
	[res appendFormat:@"All settings for the adapter:\n%@\n", [[NSString alloc] initWithData:settings encoding:NSUTF8StringEncoding]];
	return res;
}

- (NSAlert*)alert
{
	NSTextView* textView = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 460, 200)];
	textView.string   = self.explanation;
	textView.font     = [NSFont userFixedPitchFontOfSize:11];
	textView.editable = NO;
	textView.autoresizingMask   = NSViewWidthSizable;
	textView.textContainerInset = NSMakeSize(4, 6);
	textView.accessibilityLabel = @"What will run";

	NSScrollView* scrollView = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 460, 200)];
	scrollView.borderType            = NSBezelBorder;
	scrollView.hasVerticalScroller   = YES;
	scrollView.autohidesScrollers    = YES;
	scrollView.documentView          = textView;

	NSAlert* alert = [[NSAlert alloc] init];
	alert.messageText     = [NSString stringWithFormat:@"Debug with “%@”?", _configuration.name];
	alert.informativeText = [NSString stringWithFormat:@"This configuration is from the project “%@”, and runs the programs below with your permissions. You are asked again when it changes.", _folder.lastPathComponent];
	alert.accessoryView   = scrollView;
	[alert addButtonWithTitle:@"Debug"];
	[alert addButtonWithTitle:@"Cancel"];
	return alert;
}
@end
