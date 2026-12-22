#import "VSCodeExtensionFolder.h"
#import "InstallVSCodeExtensions.h"
#import <io/path.h>
#import <ns/ns.h>

static NSString* AsString (id obj)
{
	return [obj isKindOfClass:NSString.class] ? obj : nil;
}

// ============
// = Versions =
// ============

// The numbers of ‘1.2.3’ without leading zeros. Empty if it is something else.
static std::vector<std::string> ParseVersion (NSString* version, bool* isPreRelease)
{
	std::string str = to_s(version ?: @"");
	str = str.substr(0, str.find('+')); // build metadata
	size_t const dash = str.find('-');
	*isPreRelease = dash != std::string::npos;
	str = str.substr(0, dash);

	std::vector<std::string> res(1);
	for(char ch : str)
	{
		if(ch == '.' && !res.back().empty())
			res.emplace_back();
		else if('0' <= ch && ch <= '9')
			res.back() = res.back() == "0" ? std::string(1, ch) : res.back() + ch;
		else
			return { };
	}
	return res.back().empty() ? std::vector<std::string>() : res;
}

static bool IsOlderVersion (NSString* lhs, NSString* rhs)
{
	bool lhsPreRelease, rhsPreRelease;
	std::vector<std::string> lhsParts = ParseVersion(lhs, &lhsPreRelease), rhsParts = ParseVersion(rhs, &rhsPreRelease);
	size_t const size = std::max(lhsParts.size(), rhsParts.size());
	lhsParts.resize(size, "0");
	rhsParts.resize(size, "0");
	for(size_t i = 0; i < size; ++i)
	{
		// Compared as text: some have a date and time as a part, which can be any size
		if(lhsParts[i].size() != rhsParts[i].size())
			return lhsParts[i].size() < rhsParts[i].size();
		if(lhsParts[i] != rhsParts[i])
			return lhsParts[i] < rhsParts[i];
	}
	return lhsPreRelease && !rhsPreRelease;
}

// VS Code’s name for the folder of a version, for some with the platform: ‘publisher.name-1.2.3-darwin-arm64’.
BOOL VSCodeIsVersionFolderName (NSString* name, NSString* identifier)
{
	NSString* prefix = [identifier stringByAppendingString:@"-"];
	if(name.length <= prefix.length || ![name.lowercaseString hasPrefix:prefix])
		return NO;
	unichar const ch = [name characterAtIndex:prefix.length];
	return '0' <= ch && ch <= '9';
}

static NSDictionary* DictionaryFromJSON (NSString* path)
{
	NSData* data = [NSData dataWithContentsOfFile:path];
	id res = data ? [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingJSON5Allowed error:nil] : nil;
	return [res isKindOfClass:NSDictionary.class] ? res : nil;
}

// Nil if the folder is not of the extension.
static NSString* VersionOfExtensionInFolder (NSString* folder, NSString* identifier)
{
	NSDictionary* manifest = DictionaryFromJSON([folder stringByAppendingPathComponent:@"package.json"]);
	NSString* publisher = AsString(manifest[@"publisher"]);
	NSString* name      = AsString(manifest[@"name"]);
	NSString* version   = AsString(manifest[@"version"]);
	bool isPreRelease;
	if(!publisher || !name || ParseVersion(version, &isPreRelease).empty())
		return nil;
	return [[NSString stringWithFormat:@"%@.%@", publisher, name].lowercaseString isEqualToString:identifier] ? version : nil;
}

BOOL VSCodeFileLinksOutsideFolder (NSString* file, NSString* folder)
{
	char realFolder[PATH_MAX], realFile[PATH_MAX];
	if(!realpath(file.fileSystemRepresentation, realFile))
		return NO; // missing
	return !realpath(folder.fileSystemRepresentation, realFolder) || !path::is_child(realFile, realFolder);
}

NSString* VSCodeNewestVersionFolder (NSString* extensionFolder, NSString* identifier, NSString* requiredFile)
{
	if(!VSCodeIsVersionFolderName(extensionFolder.lastPathComponent, identifier))
		return extensionFolder;

	NSFileManager* fileManager = NSFileManager.defaultManager;
	NSString* parent       = extensionFolder.stringByDeletingLastPathComponent;
	NSDictionary* obsolete = DictionaryFromJSON([parent stringByAppendingPathComponent:@".obsolete"]); // not in use, but not removed yet

	NSString* res;
	NSString* newestVersion;
	for(NSString* name in [[fileManager contentsOfDirectoryAtPath:parent error:nil] sortedArrayUsingSelector:@selector(compare:)])
	{
		NSString* folder = [parent stringByAppendingPathComponent:name];
		if(!VSCodeIsVersionFolderName(name, identifier) || [obsolete[name] isEqual:@YES])
			continue;
		if(![[fileManager attributesOfItemAtPath:folder error:nil].fileType isEqualToString:NSFileTypeDirectory]) // a link leads elsewhere
			continue;

		NSString* version = VersionOfExtensionInFolder(folder, identifier);
		if(!version || (newestVersion && !IsOlderVersion(newestVersion, version)))
			continue;

		NSString* file = [folder stringByAppendingPathComponent:requiredFile];
		if(![fileManager fileExistsAtPath:file] || VSCodeFileLinksOutsideFolder(file, folder))
			continue;
		res           = folder;
		newestVersion = version;
	}
	return res ?: extensionFolder;
}

// ===========
// = Storage =
// ===========

NSString* VSCodeStoredFolderName (NSString* identifier, NSString* version)
{
	// Becomes a part of a path, and has to be recognized as the folder of a version
	bool isPreRelease;
	if(version.length > 100 || [version rangeOfString:@"\\A[0-9A-Za-z.+-]+\\z" options:NSRegularExpressionSearch].location == NSNotFound || ParseVersion(version, &isPreRelease).empty())
		return nil;
	return [NSString stringWithFormat:@"%@-%@", identifier, version];
}

BOOL VSCodeCanRunFile (NSString* path)
{
	NSFileHandle* handle = [NSFileHandle fileHandleForReadingAtPath:path];
	NSData* data = [handle readDataUpToLength:4 error:nil];
	[handle closeFile];
	if(data.length < 4)
		return NO;

	unsigned char bytes[4];
	[data getBytes:bytes length:sizeof(bytes)];
	uint32_t const magic = (uint32_t)bytes[0] << 24 | bytes[1] << 16 | bytes[2] << 8 | bytes[3];
	return (bytes[0] == '#' && bytes[1] == '!') || magic == 0xCFFAEDFE || magic == 0xCAFEBABE; // script, Mach-O, universal
}

void RemoveUnusedVSCodeExtensionFolders (NSString* storageDirectory, NSString* bundlesDirectory)
{
	NSFileManager* fileManager = NSFileManager.defaultManager;
	NSArray<NSString*>* names = [fileManager contentsOfDirectoryAtPath:bundlesDirectory error:nil];
	if(!names)
		return;

	NSMutableSet<NSString*>* used = [NSMutableSet set];
	for(NSString* name in names)
	{
		if(![name.pathExtension.lowercaseString isEqualToString:@"tmbundle"])
			continue;
		NSDictionary* info = [NSDictionary dictionaryWithContentsOfFile:[NSString pathWithComponents:@[ bundlesDirectory, name, @"info.plist" ]]];
		if(!info) // can’t tell what it uses
			return;
		NSDictionary* extension = info[kBundleInfoVSCodeExtensionKey];
		if(NSString* folder = [extension isKindOfClass:NSDictionary.class] ? AsString(extension[kVSCodeExtensionFolderKey]) : nil)
			[used addObject:folder.stringByStandardizingPath];
	}

	for(NSString* name in [fileManager contentsOfDirectoryAtPath:storageDirectory error:nil])
	{
		NSString* folder = [storageDirectory stringByAppendingPathComponent:name].stringByStandardizingPath;
		if([used containsObject:folder] || ![[fileManager attributesOfItemAtPath:folder error:nil].fileType isEqualToString:NSFileTypeDirectory])
			continue;
		if([fileManager fileExistsAtPath:[folder stringByAppendingPathComponent:@"package.json"]]) // not something the user put there
			[fileManager removeItemAtPath:folder error:nil];
	}
}
