#import "DAPAdapter.h"
#import "DAPLaunchConfiguration.h"

static BOOL IsExecutableFile (NSString* path)
{
	BOOL isDirectory = NO;
	return [NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&isDirectory] && !isDirectory && [NSFileManager.defaultManager isExecutableFileAtPath:path];
}

static NSString* PathForCommand (NSString* command, NSString* folder, NSString* searchPath)
{
	if([command containsString:@"/"])
	{
		NSString* path = command.stringByExpandingTildeInPath;
		path = path.isAbsolutePath ? path : [folder stringByAppendingPathComponent:path];
		return IsExecutableFile(path) ? path.stringByStandardizingPath : nil;
	}

	for(NSString* directory in [searchPath componentsSeparatedByString:@":"])
	{
		NSString* path = [directory stringByAppendingPathComponent:command];
		if(directory.isAbsolutePath && IsExecutableFile(path))
			return path;
	}
	return nil;
}

@implementation DAPAdapter
- (instancetype)initWithExecutable:(NSString*)path arguments:(NSArray<NSString*>*)arguments
{
	if(self = [super init])
	{
		_executable = path;
		_arguments  = arguments ?: @[ ];
	}
	return self;
}

- (NSString*)commandLine
{
	NSMutableArray* words = [NSMutableArray array];
	for(NSString* word in [@[ _executable ] arrayByAddingObjectsFromArray:_arguments])
		[words addObject:word.length == 0 || [word rangeOfString:@" "].location != NSNotFound ? [NSString stringWithFormat:@"“%@”", word] : word];
	return [words componentsJoinedByString:@" "];
}

// Xcode’s first: one from elsewhere may lack the permission to debug. Same places as
// xcrun, which is not used because without Xcode it offers to install it.
+ (NSString*)pathForLLDBWithSearchPath:(NSString*)searchPath
{
	NSString* selected = [NSFileManager.defaultManager destinationOfSymbolicLinkAtPath:@"/var/db/xcode_select_link" error:nil];
	for(NSString* directory in @[ NSProcessInfo.processInfo.environment[@"DEVELOPER_DIR"] ?: @"", selected ?: @"", @"/Applications/Xcode.app/Contents/Developer", @"/Library/Developer/CommandLineTools" ])
	{
		NSString* path = [directory stringByAppendingPathComponent:@"usr/bin/lldb-dap"];
		if(directory.isAbsolutePath && IsExecutableFile(path))
			return path;
	}
	return PathForCommand(@"lldb-dap", nil, searchPath);
}

+ (instancetype)adapterForConfiguration:(DAPLaunchConfiguration*)configuration workspaceFolder:(NSString*)folder searchPath:(NSString*)searchPath installedCommands:(NSDictionary<NSString*, NSArray<NSString*>*>*)commands error:(NSString**)error
{
	NSString* message;
	if(id setting = configuration.dictionary[@"debugAdapter"])
	{
		NSArray* words = [setting isKindOfClass:NSArray.class] ? setting : @[ setting ];
		if(words.count == 0 || [words indexOfObjectPassingTest:^BOOL(id word, NSUInteger, BOOL*){ return ![word isKindOfClass:NSString.class]; }] != NSNotFound)
			message = @"“debugAdapter” must be the path of a program, or an array with the program and its arguments.";
		else if(NSString* path = PathForCommand(words.firstObject, folder, searchPath))
			return [[DAPAdapter alloc] initWithExecutable:path arguments:[words subarrayWithRange:NSMakeRange(1, words.count - 1)]];
		else
			message = [NSString stringWithFormat:@"The debug adapter “%@” was not found.", words.firstObject];
	}
	else if([@[ @"lldb-dap", @"lldb", @"cppdbg", @"swift" ] containsObject:configuration.type])
	{
		if(NSString* path = [self pathForLLDBWithSearchPath:searchPath])
			return [[DAPAdapter alloc] initWithExecutable:path arguments:nil];
		message = @"lldb-dap was not found. It is part of Xcode 16 or later and its command line tools.";
	}
	else if(NSArray<NSString*>* words = commands[configuration.type])
	{
		if(NSString* path = PathForCommand(words.firstObject, folder, searchPath))
			return [[DAPAdapter alloc] initWithExecutable:path arguments:[words subarrayWithRange:NSMakeRange(1, words.count - 1)]];
		message = [NSString stringWithFormat:@"The debug adapter for the type “%@” needs “%@”, which was not found.", configuration.type, words.firstObject.lastPathComponent];
	}
	else
	{
		message = [NSString stringWithFormat:@"There is no debug adapter for the type “%@”. Add a “debugAdapter” setting with the command that runs one, or install a VS Code extension that has one TextMate can use.", configuration.type];
	}

	if(error)
		*error = message;
	return nil;
}
@end
