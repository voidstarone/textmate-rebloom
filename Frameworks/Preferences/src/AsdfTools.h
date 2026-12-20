#import <Foundation/Foundation.h>

// A version of a tool managed by asdf (https://asdf-vm.com).
@interface AsdfVersion : NSObject
@property (nonatomic, readonly) NSString* plugin;
@property (nonatomic, readonly) NSString* version;
// Makes asdf use this version whatever the current directory is.
@property (nonatomic, readonly) NSDictionary<NSString*, NSString*>* environment;
@end

@interface AsdfTools : NSObject
// The user's asdf, or nil if it is not installed.
+ (instancetype)installed;
- (instancetype)initWithDataDirectory:(NSString*)dataDirectory executable:(NSString*)executable homeDirectory:(NSString*)homeDirectory;

@property (nonatomic, readonly) NSString* executable;
@property (nonatomic, readonly) NSString* shimsDirectory;

// The shim for a command's name, or nil.
- (NSString*)shimForCommand:(NSString*)name;

// The version of the tool providing the command that .tool-versions selects for
// a directory: the closest file naming the tool counts, and last the one in the
// home folder unless projectOnly. Nil if that version does not have the command.
- (AsdfVersion*)versionOfCommand:(NSString*)name inDirectory:(NSString*)directory projectOnly:(BOOL)projectOnly;
@end
