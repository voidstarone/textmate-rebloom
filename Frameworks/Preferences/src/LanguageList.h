#import <Foundation/Foundation.h>
#import "PluginKind.h"

@class LanguageChoices;
@class LSPLanguageRegistry;
@class PluginCatalog;
@class SettingsLink;
@class VSCodeLanguageServer;

typedef NS_ENUM(NSUInteger, LanguageNodeKind) {
	LanguageNodeKindLanguage,
	LanguageNodeKindPlugin,
	LanguageNodeKindParser,     // a grammar, only one can be on
	LanguageNodeKindInjections, // what adds to the parser in use
	LanguageNodeKindSnippets,
	LanguageNodeKindCommands,
	LanguageNodeKindSettings,
	LanguageNodeKindServer,     // only one can be on
};

// A language, a plugin (bundle) supporting it, or a part of that plugin.
@interface LanguageNode : NSObject
@property (nonatomic, readonly) NSString* identifier;       // the same after a reload
@property (nonatomic, readonly) LanguageNodeKind kind;
@property (nonatomic, readonly) PluginKind pluginKind;       // only for plugins
@property (nonatomic, readonly) NSString* title;
@property (nonatomic, readonly) NSString* fullTitle;        // also says which plugin and language it belongs to
@property (nonatomic, readonly) NSString* detail;           // for plugins and servers, where they come from
@property (nonatomic, readonly) NSString* note;             // what else to know, nil for languages
@property (nonatomic, readonly) SettingsLink* link;         // to where the plugin or server is managed
@property (nonatomic, readonly) NSControlStateValue state;   // mixed for plugins of which only some parts are on
@property (nonatomic, readonly, getter = isSwitchable) BOOL switchable;
@property (nonatomic, readonly, getter = isExclusive) BOOL exclusive; // turning it on turns off the others
@property (nonatomic, readonly) NSArray<LanguageNode*>* children;
// The LSPLanguage whose server runs for the language, nil if there is none.
@property (nonatomic, readonly) NSString* serverLanguageIdentifier;
// The server of a VS Code extension that has to be approved before turning on the node.
@property (nonatomic, readonly) VSCodeLanguageServer* serverToApprove;
@end

// The contents of the Languages page in the settings: languages, their plugins and
// the parts of these, as they were when last reloaded.
@interface LanguageList : NSObject
- (instancetype)initWithChoices:(LanguageChoices*)choices serverRegistry:(LSPLanguageRegistry*)registry catalog:(PluginCatalog*)catalog;

// By name. Grammars only used inside others are not listed as languages.
@property (nonatomic, readonly) NSArray<LanguageNode*>* languages;
// Those with the text in their name, scope, file types or the name of a bundle with a parser for it.
- (NSArray<LanguageNode*>*)languagesMatching:(NSString*)text;

- (void)reload;

// Changes the node’s language only. Returns NO, changing nothing, if the node can’t
// be switched, or if its server was not approved.
- (BOOL)setOn:(BOOL)flag forNode:(LanguageNode*)node;
// After the user agreed to run the node’s serverToApprove.
- (void)approveServerOfNode:(LanguageNode*)node;
@end
