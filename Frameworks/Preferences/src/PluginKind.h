#import <Cocoa/Cocoa.h>

typedef NS_ENUM(NSUInteger, PluginKind) {
	PluginKindBundle,          // native TextMate bundle
	PluginKindVSCodeExtension, // bundle made from one
	PluginKindLanguageServer,  // not part of either
};

NSString* PluginKindName (PluginKind kind);
// A template image described by the name. These differ in shape, not only in color.
NSImage* PluginKindImage (PluginKind kind);
