#import <Cocoa/Cocoa.h>

@class VSCodeLanguageServer;

// Asks whether to run the server of a VS Code extension for a language, showing its
// command. To be used before LSPLanguageRegistry is told to use the server.
void LSPAskToUseServer (VSCodeLanguageServer* server, NSString* languageName, NSWindow* window, void(^completionHandler)(BOOL approved));
