#import "PluginKind.h"

NSString* PluginKindName (PluginKind kind)
{
	switch(kind)
	{
		case PluginKindBundle:          return @"TextMate bundle";
		case PluginKindVSCodeExtension: return @"VS Code extension";
		case PluginKindLanguageServer:  return @"Language server";
	}
}

static NSString* SymbolName (PluginKind kind)
{
	switch(kind)
	{
		case PluginKindBundle:          return @"puzzlepiece.extension"; // as for the Bundles page
		case PluginKindVSCodeExtension: return @"shippingbox";
		case PluginKindLanguageServer:  return @"server.rack";
	}
}

NSImage* PluginKindImage (PluginKind kind)
{
	return [NSImage imageWithSystemSymbolName:SymbolName(kind) accessibilityDescription:PluginKindName(kind)];
}
