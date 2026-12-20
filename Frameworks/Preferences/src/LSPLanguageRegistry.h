#import <Foundation/Foundation.h>

@class VSCodeInstalledExtensions;
@class VSCodeLanguageServer;

// Posted on the main thread after a language's settings were changed.
extern NSString* const LSPLanguageSettingsDidChangeNotification;

// A language and its settings, as they were when asked for.
@interface LSPLanguage : NSObject
@property (nonatomic, readonly) NSString* identifier;              // key in the user defaults
@property (nonatomic, readonly) NSString* name;
@property (nonatomic, readonly) NSArray<NSString*>* languageIds;   // LSP language identifiers it covers
@property (nonatomic, readonly) NSString* defaultCommand;          // empty for languages the user added
@property (nonatomic, readonly) BOOL custom;                       // added by the user
@property (nonatomic, readonly) BOOL enabled;                      // the default, .tm_properties can override it
@property (nonatomic, readonly) NSString* command;                 // the user's own, else the chosen extension's, else the default
@property (nonatomic, readonly) BOOL hasOwnCommand;                 // the command is the user's own
// Installed VS Code extensions with another server than the default.
@property (nonatomic, readonly) NSArray<VSCodeLanguageServer*>* extensionServers;
@property (nonatomic, readonly) VSCodeLanguageServer* chosenExtensionServer; // nil if the user chose none
@property (nonatomic, readonly) BOOL usesExtensionServer;           // the command is the chosen extension's
// The user chose a server of this extension, but it changed since. Not used before it is chosen again.
@property (nonatomic, readonly) VSCodeLanguageServer* changedExtensionServer;
// A file of the extension that the command needs and that is gone, otherwise nil.
@property (nonatomic, readonly) NSString* missingFile;
// What the command runs, nil if it was not found.
@property (nonatomic, readonly) NSString* executablePath;
@property (nonatomic, readonly) NSString* initializationOptions;             // a JSON object, or empty
@end

@interface LSPLanguageRegistry : NSObject
@property (class, readonly) LSPLanguageRegistry* sharedInstance;

// Setting it also forgets the choices of servers whose extension was uninstalled,
// unless that is uncertain as not all could be read.
@property (nonatomic) VSCodeInstalledExtensions* installedExtensions;
// The servers of the installed extensions. None is used before it is chosen.
@property (nonatomic) NSArray<VSCodeLanguageServer*>* extensionServers;
// Whether a chosen server has to be chosen again when its command changed, which is
// the default. Otherwise that of another version of the extension is used as well.
@property (nonatomic) BOOL asksWhenExtensionServerChanges;

// The built-in languages, those the user added, and those an extension has a server for, by name.
@property (nonatomic, readonly) NSArray<LSPLanguage*>* languages;

- (LSPLanguage*)languageWithIdentifier:(NSString*)identifier;
// The language of the first identifier that belongs to one.
- (LSPLanguage*)languageForLanguageIds:(NSArray<NSString*>*)languageIds;

- (void)setEnabled:(BOOL)enabled forLanguage:(NSString*)identifier;
// An empty command restores the chosen extension's or the default one. Setting
// the default one also stops using the extension's.
- (void)setCommand:(NSString*)command forLanguage:(NSString*)identifier;
// Uses the server instead of the default, as long as its extension stays installed
// and has this very command, see asksWhenExtensionServerChanges. Nil stops using one.
- (void)setExtensionServer:(VSCodeLanguageServer*)server forLanguage:(NSString*)identifier;
// NO, changing nothing, unless empty or a JSON object.
- (BOOL)setInitOptions:(NSString*)json forLanguage:(NSString*)identifier;

// Returns the new language, or nil if the identifier is blank or already covered.
- (LSPLanguage*)addLanguageWithIdentifier:(NSString*)identifier;
// Only languages the user added can be removed.
- (void)removeLanguage:(NSString*)identifier;
@end

// PATH for language servers: the user's, with asdf and its shims if installed.
NSString* LSPSearchPath ();
// The executable a command runs, searching for a bare name, in asdf's shims last. Nil if there is none.
NSString* LSPPathForExecutable (NSString* executable);
// The same for a whole command line, i.e. for its first word.
NSString* LSPPathForCommand (NSString* command);
// The command line with another executable and the same arguments.
NSString* LSPCommandByReplacingExecutable (NSString* command, NSString* executable);
