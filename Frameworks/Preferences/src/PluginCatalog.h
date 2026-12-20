#import <Foundation/Foundation.h>
#import <bundles/bundles.h>
#import "PluginKind.h"

@class SettingsLink;
@class VSCodeLanguageServer;

// Where a plugin comes from.
@interface PluginOrigin : NSObject
@property (nonatomic, readonly) PluginKind kind;
@property (nonatomic, readonly) NSString* text;       // e.g. ‘VS Code extension ms-python.python 1.2’
@property (nonatomic, readonly) NSString* qualifier;  // to tell plugins of the same name apart, e.g. ‘ms-python.python’
@property (nonatomic, readonly) NSString* extensionIdentifier; // nil unless a VS Code extension
@property (nonatomic, readonly) NSString* path;       // for display, nil if unknown
@property (nonatomic, readonly) SettingsLink* link;   // to where it is managed
@end

// Knows where bundles come from, and whether the Bundles page in the settings has them.
@interface PluginCatalog : NSObject
// The value for the source's key ‘bundles’ are Bundle objects, as for BundlesManager.
- (instancetype)initWithBundlesSource:(NSObject*)source;
// Reads the bundles again.
- (void)reload;

- (PluginOrigin*)originOfBundle:(bundles::item_ptr const&)bundle;
// Of the extension having the server, which can be one without any bundle items.
- (PluginOrigin*)originOfServer:(VSCodeLanguageServer*)server;
@end
