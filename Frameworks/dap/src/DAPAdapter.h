#ifndef DAP_ADAPTER_H_3YG6TS1B
#define DAP_ADAPTER_H_3YG6TS1B

#import <Foundation/Foundation.h>

@class DAPLaunchConfiguration;

// The command that runs a debug adapter.
@interface DAPAdapter : NSObject
@property (nonatomic, readonly) NSString* executable; // full path
@property (nonatomic, readonly) NSArray<NSString*>* arguments;
@property (nonatomic, readonly) NSString* commandLine; // for showing it
- (instancetype)initWithExecutable:(NSString*)path arguments:(NSArray<NSString*>*)arguments;

// The configuration’s debugAdapter setting, a program or an array with its arguments, or
// else lldb-dap for the types it can stand in for, or else the installed command for the
// type: a program with its arguments. nil with an error when there is none. Nothing is run
// to find it. The configuration’s variables must have been replaced.
+ (instancetype)adapterForConfiguration:(DAPLaunchConfiguration*)configuration workspaceFolder:(NSString*)folder searchPath:(NSString*)searchPath installedCommands:(NSDictionary<NSString*, NSArray<NSString*>*>*)commands error:(NSString**)error;

+ (NSString*)pathForLLDBWithSearchPath:(NSString*)searchPath; // nil when not installed
@end

#endif /* end of include guard: DAP_ADAPTER_H_3YG6TS1B */
