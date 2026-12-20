#import "LSPServerApproval.h"
#import "LSPLanguageRegistry.h"
#import <BundlesManager/VSCodeLanguageServer.h>
#import <io/path.h>
#import <ns/ns.h>

void LSPAskToUseServer (VSCodeLanguageServer* server, NSString* languageName, NSWindow* window, void(^completionHandler)(BOOL approved))
{
	NSString* path = LSPPathForCommand(server.command);
	NSString* origin;
	if(server.bundledFile)
	{
		origin = @"The program is part of the extension and runs from the folder it was installed from. Only use extensions you trust.";
		if(!path)
			origin = [origin stringByAppendingFormat:@"\n\nIt can’t run yet: “%@” was not found.", to_ns(path::unescape(to_s(server.command)).front())];
	}
	else if(path)
		origin = [NSString stringWithFormat:@"This is %@, which is not part of the extension.", path];
	else
		origin = @"The program is not part of the extension and was not found. You need to install it.";

	NSAlert* alert = [[NSAlert alloc] init];
	alert.messageText     = [NSString stringWithFormat:@"Use the language server of “%@” for %@?", server.extensionName, languageName];
	alert.informativeText = [NSString stringWithFormat:@"When a file of this language is open and its checkbox is on, TextMate will run:\n\n%@\n\n%@", server.command, origin];
	[alert addButtonWithTitle:@"Use Server"];
	[alert addButtonWithTitle:@"Cancel"];
	[alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse response){
		completionHandler(response == NSAlertFirstButtonReturn);
	}];
}
