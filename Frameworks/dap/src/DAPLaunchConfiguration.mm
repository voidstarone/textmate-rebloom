#import "DAPLaunchConfiguration.h"
#import "DAPTypes.h"

static NSString* const kPickProcessVariable = @"command:pickProcess";

// Settings acted on by VS Code itself, with no equivalent here. Those the user would
// miss are reported by ignoredSettings.
static NSSet<NSString*>* EditorSettings ()
{
	static NSSet* const res = [NSSet setWithArray:@[
		@"preLaunchTask", @"postDebugTask", @"presentation", @"internalConsoleOptions", @"debugServer",
		@"serverReadyAction", @"suppressMultipleSessionWarning", @"debugAdapter",
		@"osx", @"linux", @"windows", @"runInTerminal", @"externalConsole",
	]];
	return res;
}

@implementation DAPVariableContext
- (NSString*)valueForVariable:(NSString*)name
{
	if([name hasPrefix:@"env:"])
		return self.environment[[name substringFromIndex:4]] ?: @"";
	if([name isEqualToString:kPickProcessVariable])
		return self.processIdentifier;
	if([name isEqualToString:@"userHome"])
		return NSHomeDirectory();
	if([name isEqualToString:@"pathSeparator"] || [name isEqualToString:@"/"])
		return @"/";

	NSString* folder = self.workspaceFolder;
	if([name isEqualToString:@"workspaceFolder"] || [name isEqualToString:@"workspaceRoot"] || [name isEqualToString:@"cwd"])
		return folder;
	if([name isEqualToString:@"workspaceFolderBasename"])
		return folder.lastPathComponent;

	NSString* file = self.file;
	if([name isEqualToString:@"file"])
		return file;
	if([name isEqualToString:@"fileBasename"])
		return file.lastPathComponent;
	if([name isEqualToString:@"fileBasenameNoExtension"])
		return file.lastPathComponent.stringByDeletingPathExtension;
	if([name isEqualToString:@"fileExtname"])
		return file.pathExtension.length ? [@"." stringByAppendingString:file.pathExtension] : file ? @"" : nil;
	if([name isEqualToString:@"fileDirname"])
		return file.stringByDeletingLastPathComponent;
	if([name isEqualToString:@"relativeFile"])
		return [self relativePath:file];
	if([name isEqualToString:@"relativeFileDirname"])
		return [self relativePath:file.stringByDeletingLastPathComponent];
	if([name isEqualToString:@"lineNumber"])
		return file && self.lineNumber ? @(self.lineNumber).stringValue : nil;

	return nil;
}

- (NSString*)relativePath:(NSString*)path
{
	NSString* folder = self.workspaceFolder;
	if([path isEqualToString:folder])
		return @".";
	NSString* prefix = [folder hasSuffix:@"/"] ? folder : [folder stringByAppendingString:@"/"];
	return prefix && [path hasPrefix:prefix] ? [path substringFromIndex:prefix.length] : path;
}

// Adds the variables without a value to unresolved. Values are not searched for variables.
- (NSString*)stringByReplacingVariablesIn:(NSString*)string unresolved:(NSMutableOrderedSet<NSString*>*)unresolved
{
	static NSRegularExpression* const pattern = [NSRegularExpression regularExpressionWithPattern:@"\\$\\{([^{}]*)\\}" options:0 error:nil];

	NSMutableString* res = [NSMutableString string];
	NSUInteger from = 0;
	for(NSTextCheckingResult* match in [pattern matchesInString:string options:0 range:NSMakeRange(0, string.length)])
	{
		NSString* value = [self valueForVariable:[string substringWithRange:[match rangeAtIndex:1]]];
		if(!value)
			[unresolved addObject:[string substringWithRange:match.range]];
		[res appendString:[string substringWithRange:NSMakeRange(from, match.range.location - from)]];
		[res appendString:value ?: @""];
		from = NSMaxRange(match.range);
	}
	[res appendString:[string substringFromIndex:from]];
	return res;
}

- (id)objectByReplacingVariablesIn:(id)object unresolved:(NSMutableOrderedSet<NSString*>*)unresolved
{
	// A number on its own, as lldb-dap requires.
	if(self.processIdentifier && [object isEqual:[NSString stringWithFormat:@"${%@}", kPickProcessVariable]])
		return @(self.processIdentifier.integerValue);

	if([object isKindOfClass:NSString.class])
		return [self stringByReplacingVariablesIn:object unresolved:unresolved];

	if([object isKindOfClass:NSArray.class])
	{
		NSMutableArray* res = [NSMutableArray array];
		for(id element in (NSArray*)object)
			[res addObject:[self objectByReplacingVariablesIn:element unresolved:unresolved]];
		return res;
	}

	if([object isKindOfClass:NSDictionary.class])
	{
		NSMutableDictionary* res = [NSMutableDictionary dictionary];
		for(NSString* key in (NSDictionary*)object)
			res[key] = [self objectByReplacingVariablesIn:object[key] unresolved:unresolved];
		return res;
	}

	return object;
}
@end

@implementation DAPLaunchConfiguration
+ (NSString*)pathForWorkspaceFolder:(NSString*)folder
{
	return [folder stringByAppendingPathComponent:@".vscode/launch.json"];
}

+ (NSArray<DAPLaunchConfiguration*>*)configurationsWithContentsOfFile:(NSString*)path error:(NSString**)error
{
	NSError* readError;
	NSData* data = [NSData dataWithContentsOfFile:path options:0 error:&readError];
	if(!data && error)
		*error = readError.localizedDescription;
	return data ? [self configurationsWithData:data error:error] : nil;
}

+ (NSArray<DAPLaunchConfiguration*>*)configurationsWithData:(NSData*)data error:(NSString**)error
{
	// JSON5 covers the comments and trailing commas VS Code allows.
	NSError* parseError;
	NSDictionary* contents = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingJSON5Allowed error:&parseError];
	if(![contents isKindOfClass:NSDictionary.class])
	{
		if(error)
			*error = parseError.userInfo[NSDebugDescriptionErrorKey] ?: parseError.localizedDescription ?: @"The file does not contain an object.";
		return nil;
	}

	NSMutableArray* res = [NSMutableArray array];
	for(NSDictionary* dictionary in DAPDictionaries(contents, @"configurations"))
	{
		NSMutableDictionary* merged = [dictionary mutableCopy];
		[merged addEntriesFromDictionary:DAPDictionary(dictionary, @"osx") ?: @{ }];
		if(DAPString(merged, @"name") && DAPString(merged, @"type"))
			[res addObject:[[DAPLaunchConfiguration alloc] initWithDictionary:merged]];
	}
	return res;
}

- (instancetype)initWithDictionary:(NSDictionary*)dictionary
{
	if(self = [super init])
		_dictionary = [dictionary copy];
	return self;
}

- (NSString*)name   { return DAPString(_dictionary, @"name") ?: @""; }
- (NSString*)type   { return DAPString(_dictionary, @"type") ?: @""; }
- (BOOL)attaches    { return [DAPString(_dictionary, @"request") isEqualToString:@"attach"]; }

- (NSString*)fingerprint
{
	NSJSONWritingOptions const options = NSJSONWritingSortedKeys|NSJSONWritingWithoutEscapingSlashes;
	return [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:_dictionary options:options error:nil] encoding:NSUTF8StringEncoding];
}

- (BOOL)needsProcessIdentifier
{
	DAPVariableContext* context = [DAPVariableContext new];
	NSMutableOrderedSet* unresolved = [NSMutableOrderedSet orderedSet];
	[context objectByReplacingVariablesIn:_dictionary unresolved:unresolved];
	return [unresolved containsObject:[NSString stringWithFormat:@"${%@}", kPickProcessVariable]];
}

- (BOOL)isForPython
{
	return [@[ @"debugpy", @"python" ] containsObject:self.type];
}

- (NSArray<NSString*>*)ignoredSettings
{
	NSMutableArray* res = [NSMutableArray array];
	for(NSString* key in @[ @"preLaunchTask", @"postDebugTask", @"envFile", @"debugServer" ])
	{
		if(_dictionary[key])
			[res addObject:key];
	}

	if(self.isForPython && DAPFlag(_dictionary, @"subProcess"))
		[res addObject:@"subProcess"];

	NSString* console = DAPString(_dictionary, @"console");
	if(console && ![console isEqualToString:@"internalConsole"])
		[res addObject:@"console"];
	for(NSString* key in @[ @"externalConsole", @"runInTerminal" ])
	{
		if(DAPFlag(_dictionary, key))
			[res addObject:key];
	}
	return res;
}

- (DAPLaunchConfiguration*)configurationByReplacingVariables:(DAPVariableContext*)context error:(NSString**)error
{
	NSMutableDictionary* relevant = [_dictionary mutableCopy];
	for(NSString* key in @[ @"preLaunchTask", @"postDebugTask", @"serverReadyAction", @"presentation", @"osx", @"linux", @"windows" ])
		[relevant removeObjectForKey:key];

	NSMutableOrderedSet<NSString*>* unresolved = [NSMutableOrderedSet orderedSet];
	NSDictionary* replaced = [context objectByReplacingVariablesIn:relevant unresolved:unresolved];
	if(unresolved.count == 0)
		return [[DAPLaunchConfiguration alloc] initWithDictionary:replaced];

	if(error)
	{
		BOOL const missesFile = !context.file && [unresolved indexOfObjectPassingTest:^BOOL(NSString* name, NSUInteger, BOOL*){
			return [name hasPrefix:@"${file"] || [name hasPrefix:@"${relativeFile"] || [name isEqualToString:@"${lineNumber}"];
		}] != NSNotFound;
		*error = missesFile
			? [NSString stringWithFormat:@"The configuration uses %@, but the current document is not saved as a file.", [unresolved.array componentsJoinedByString:@", "]]
			: [NSString stringWithFormat:@"The configuration uses %@, which TextMate does not support.", [unresolved.array componentsJoinedByString:@", "]];
	}
	return nil;
}

// launch.json files for C and C++ are commonly written for Microsoft’s adapter, which
// has its own names for two of the settings.
- (void)translateMicrosoftSettings:(NSMutableDictionary*)arguments
{
	if(id stop = arguments[@"stopAtEntry"])
		arguments[@"stopOnEntry"] = stop;

	NSMutableDictionary* environment = [NSMutableDictionary dictionary];
	for(NSDictionary* variable in DAPDictionaries(arguments, @"environment"))
	{
		if(NSString* name = DAPString(variable, @"name"))
			environment[name] = DAPString(variable, @"value") ?: @"";
	}
	if(environment.count)
		arguments[@"env"] = environment;

	for(NSString* key in @[ @"stopAtEntry", @"environment", @"MIMode", @"miDebuggerPath", @"setupCommands" ])
		[arguments removeObjectForKey:key];
}

- (NSDictionary*)requestArguments
{
	NSMutableDictionary* res = [_dictionary mutableCopy];
	[res removeObjectsForKeys:EditorSettings().allObjects];
	if([self.type isEqualToString:@"cppdbg"])
		[self translateMicrosoftSettings:res];
	if(self.isForPython)
		res[@"subProcess"] = @NO; // debugpy would hold each child process until it gets a session of its own
	if(!self.attaches)
		res[@"console"] = @"internalConsole"; // adapters may default to a terminal, which we do not offer
	return res;
}
@end
