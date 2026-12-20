#import <Foundation/Foundation.h>

// The LSP language identifier for a file extension, e.g. ‘javascript’ for ‘js’.
// The extension itself if unknown, ‘plaintext’ without one.
NSString* LSPLanguageIdForExtension (NSString* ext);
// The one for a grammar’s root scope, ‘plaintext’ if it doesn’t tell.
NSString* LSPLanguageIdForScope (NSString* scope);
