#ifndef DAP_LAUNCH_CONFIGURATION_H_8ZP3LD5M
#define DAP_LAUNCH_CONFIGURATION_H_8ZP3LD5M

#import <Foundation/Foundation.h>

// What the variables in a launch configuration stand for.
@interface DAPVariableContext : NSObject
@property (nonatomic) NSString* workspaceFolder;
@property (nonatomic) NSString* file;         // of the current document, nil when it was never saved
@property (nonatomic) NSInteger lineNumber;
@property (nonatomic) NSDictionary<NSString*, NSString*>* environment;
@property (nonatomic) NSString* processIdentifier; // for ${command:pickProcess}, see needsProcessIdentifier
@end

// A configuration from .vscode/launch.json.
@interface DAPLaunchConfiguration : NSObject
// nil with an error when the file can’t be read. The folder’s file is .vscode/launch.json.
+ (NSString*)pathForWorkspaceFolder:(NSString*)folder;
+ (NSArray<DAPLaunchConfiguration*>*)configurationsWithContentsOfFile:(NSString*)path error:(NSString**)error;
+ (NSArray<DAPLaunchConfiguration*>*)configurationsWithData:(NSData*)data error:(NSString**)error;

- (instancetype)initWithDictionary:(NSDictionary*)dictionary;
@property (nonatomic, readonly) NSDictionary* dictionary;
@property (nonatomic, readonly) NSString* name;
@property (nonatomic, readonly) NSString* type;
@property (nonatomic, readonly) BOOL attaches;
@property (nonatomic, readonly) BOOL needsProcessIdentifier;
@property (nonatomic, readonly) NSArray<NSString*>* ignoredSettings; // settings that have no effect here

// Copy with the variables replaced, or nil with an error naming those that can’t be.
- (DAPLaunchConfiguration*)configurationByReplacingVariables:(DAPVariableContext*)context error:(NSString**)error;

// Arguments of the launch or attach request, without settings meant for the editor.
@property (nonatomic, readonly) NSDictionary* requestArguments;

// Changes with any setting, but not with what variables stand for.
@property (nonatomic, readonly) NSString* fingerprint;
@end

#endif /* end of include guard: DAP_LAUNCH_CONFIGURATION_H_8ZP3LD5M */
