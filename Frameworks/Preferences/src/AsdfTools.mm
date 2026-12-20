#import "AsdfTools.h"
#import <io/environment.h>
#import <ns/ns.h>

@interface AsdfVersion ()
@property (nonatomic, readwrite) NSString* plugin;
@property (nonatomic, readwrite) NSString* version;
@end

@implementation AsdfVersion
- (NSDictionary<NSString*, NSString*>*)environment
{
	NSString* name = [_plugin.uppercaseString stringByReplacingOccurrencesOfString:@"-" withString:@"_"];
	return @{ [NSString stringWithFormat:@"ASDF_%@_VERSION", name]: _version };
}
@end

// The lines of a file as words, without comments.
static NSArray<NSArray<NSString*>*>* WordsByLine (NSString* content)
{
	NSMutableArray* res = [NSMutableArray array];
	for(NSString* line in [content componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet])
	{
		NSString* text = [line componentsSeparatedByString:@"#"].firstObject;
		NSArray* words = [[text componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]];
		if(words.count)
			[res addObject:words];
	}
	return res;
}

@implementation AsdfTools
{
	NSString* _homeDirectory;
}

+ (instancetype)installed
{
	auto const& environment = oak::basic_environment();
	auto variable = [&environment](char const* name) -> NSString* {
		auto it = environment.find(name);
		return it != environment.end() ? to_ns(it->second) : NSProcessInfo.processInfo.environment[@(name)];
	};

	NSString* home = NSHomeDirectory();
	NSString* data = variable("ASDF_DATA_DIR");
	data = data.length ? data.stringByExpandingTildeInPath : [home stringByAppendingPathComponent:@".asdf"];

	// Apps do not get the shell's PATH, so look where asdf is usually installed too.
	NSMutableArray<NSString*>* directories = [[variable("PATH") componentsSeparatedByString:@":"] mutableCopy] ?: [NSMutableArray array];
	[directories addObjectsFromArray:@[ @"/opt/homebrew/bin", @"/usr/local/bin", [home stringByAppendingPathComponent:@".asdf/bin"], [home stringByAppendingPathComponent:@".local/bin"], [home stringByAppendingPathComponent:@"bin"], [home stringByAppendingPathComponent:@"go/bin"] ]];
	for(NSString* directory in directories)
	{
		NSString* candidate = [directory stringByAppendingPathComponent:@"asdf"];
		BOOL isDirectory = NO;
		if(directory.length && [NSFileManager.defaultManager isExecutableFileAtPath:candidate] && [NSFileManager.defaultManager fileExistsAtPath:candidate isDirectory:&isDirectory] && !isDirectory)
			return [[self alloc] initWithDataDirectory:data executable:candidate homeDirectory:home];
	}
	return nil;
}

- (instancetype)initWithDataDirectory:(NSString*)dataDirectory executable:(NSString*)executable homeDirectory:(NSString*)homeDirectory
{
	if(self = [super init])
	{
		_executable     = executable;
		_shimsDirectory = [dataDirectory stringByAppendingPathComponent:@"shims"];
		_homeDirectory  = homeDirectory.stringByStandardizingPath;
	}
	return self;
}

- (NSString*)shimForCommand:(NSString*)name
{
	if(!name.length || [name containsString:@"/"])
		return nil;
	NSString* shim = [_shimsDirectory stringByAppendingPathComponent:name];
	return [NSFileManager.defaultManager isExecutableFileAtPath:shim] ? shim : nil;
}

// A shim lists the versions having its command: “# asdf-plugin: golang 1.26.2”.
- (NSDictionary<NSString*, NSSet<NSString*>*>*)versionsByPluginInShim:(NSString*)shim
{
	NSMutableDictionary<NSString*, NSMutableSet<NSString*>*>* res = [NSMutableDictionary dictionary];
	NSString* content = [NSString stringWithContentsOfFile:shim encoding:NSUTF8StringEncoding error:nil];
	for(NSString* line in [content componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet])
	{
		NSString* const prefix = @"# asdf-plugin: ";
		if(![line hasPrefix:prefix])
			continue;
		NSArray<NSString*>* words = WordsByLine([line substringFromIndex:prefix.length]).firstObject;
		if(words.count < 2)
			continue;
		if(!res[words[0]])
			res[words[0]] = [NSMutableSet set];
		[res[words[0]] addObject:words[1]];
	}
	return res;
}

- (AsdfVersion*)versionOfCommand:(NSString*)name inDirectory:(NSString*)directory projectOnly:(BOOL)projectOnly
{
	NSString* shim = [self shimForCommand:name];
	if(!shim)
		return nil;

	NSMutableArray<NSString*>* directories = [NSMutableArray array];
	for(NSString* path = directory.stringByStandardizingPath; path.isAbsolutePath; path = path.stringByDeletingLastPathComponent)
	{
		if(![path isEqualToString:_homeDirectory])
			[directories addObject:path];
		if([path isEqualToString:@"/"])
			break;
	}
	if(!projectOnly)
		[directories addObject:_homeDirectory];

	NSDictionary<NSString*, NSSet<NSString*>*>* installed = [self versionsByPluginInShim:shim];
	NSMutableSet<NSString*>* decided = [NSMutableSet set]; // a closer file named them
	for(NSString* path in directories)
	{
		NSString* content = [NSString stringWithContentsOfFile:[path stringByAppendingPathComponent:@".tool-versions"] encoding:NSUTF8StringEncoding error:nil];
		for(NSArray<NSString*>* words in WordsByLine(content))
		{
			NSString* plugin = words[0];
			if(!installed[plugin] || [decided containsObject:plugin])
				continue;
			[decided addObject:plugin];
			for(NSString* version in [words subarrayWithRange:NSMakeRange(1, words.count - 1)]) // in order of preference
			{
				if([installed[plugin] containsObject:version])
				{
					AsdfVersion* res = [[AsdfVersion alloc] init];
					res.plugin  = plugin;
					res.version = version;
					return res;
				}
			}
		}
	}
	return nil;
}
@end
