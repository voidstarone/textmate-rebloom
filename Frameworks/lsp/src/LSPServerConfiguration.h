#ifndef LSP_SERVER_CONFIGURATION_H_7Q2KD9
#define LSP_SERVER_CONFIGURATION_H_7Q2KD9

#import <Foundation/Foundation.h>

@class AsdfTools;

// The language identifier sent to servers; plaintext if unknown.
NSString* LSPLanguageIdForFile (NSString* path, NSString* fileType);

// The server to run for a file, from the language's settings (Settings →
// Language Servers) and .tm_properties (lspCommand, lspEnabled, lspRootPath,
// lspInitOptions).
@interface LSPServerConfiguration : NSObject
@property (nonatomic, readonly) NSString* executable;
@property (nonatomic, readonly) NSArray<NSString*>* arguments;
@property (nonatomic, readonly) NSString* rootPath;
@property (nonatomic, readonly) NSString* initializationOptions; // JSON, or nil
// Added to the server's environment: the asdf version to use, if any.
@property (nonatomic, readonly) NSDictionary<NSString*, NSString*>* environment;
// Files with equal keys share a server.
@property (nonatomic, readonly) NSString* key;

// Nil if the file should have no server.
+ (instancetype)configurationForPath:(NSString*)path fileType:(NSString*)fileType directory:(NSString*)directory;
+ (instancetype)configurationForPath:(NSString*)path fileType:(NSString*)fileType directory:(NSString*)directory asdf:(AsdfTools*)asdf;
@end

#endif /* end of include guard: LSP_SERVER_CONFIGURATION_H_7Q2KD9 */
