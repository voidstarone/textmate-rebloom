#import <Foundation/Foundation.h>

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
@property (nonatomic, readonly) NSString* command;
@property (nonatomic, readonly) NSString* initializationOptions;             // a JSON object, or empty
@end

@interface LSPLanguageRegistry : NSObject
@property (class, readonly) LSPLanguageRegistry* sharedInstance;

// The built-in languages and those the user added, by name.
@property (nonatomic, readonly) NSArray<LSPLanguage*>* languages;

- (LSPLanguage*)languageWithIdentifier:(NSString*)identifier;
// The language of the first identifier that belongs to one.
- (LSPLanguage*)languageForLanguageIds:(NSArray<NSString*>*)languageIds;

- (void)setEnabled:(BOOL)enabled forLanguage:(NSString*)identifier;
// An empty command restores the default one.
- (void)setCommand:(NSString*)command forLanguage:(NSString*)identifier;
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
