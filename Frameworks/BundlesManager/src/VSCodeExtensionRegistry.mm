#import "VSCodeExtensionRegistry.h"
#import "VSCodeExtension.h"
#import <OakFoundation/OakCompareVersionStrings.h>

NSErrorDomain const VSCodeExtensionRegistryErrorDomain       = @"VSCodeExtensionRegistry";
NSErrorUserInfoKey const VSCodeExtensionRegistryRetryAfterKey = @"retryAfter";

static BOOL Matches (NSString* string, NSString* pattern)
{
	return [string rangeOfString:[NSString stringWithFormat:@"\\A(?:%@)\\z", pattern] options:NSRegularExpressionSearch].location != NSNotFound;
}

// Long numbers are not accepted, as they overflow when compared
static BOOL IsVersion (NSString* string)
{
	return string.length <= 100 && Matches(string, @"[0-9A-Za-z][0-9A-Za-z.+_-]*") && !Matches(string, @".*[0-9]{18}.*");
}

static NSString* SingleLine (NSString* text, NSUInteger maxLength)
{
	NSMutableCharacterSet* separators = [NSMutableCharacterSet controlCharacterSet]; // also the format characters that change the writing direction
	[separators formUnionWithCharacterSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
	NSArray* words = [[text componentsSeparatedByCharactersInSet:separators] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]];
	NSString* res = [words componentsJoinedByString:@" "];
	if(res.length <= maxLength)
		return res;
	return [[res substringToIndex:[res rangeOfComposedCharacterSequenceAtIndex:maxLength].location] stringByAppendingString:@"…"];
}

@implementation VSCodeRegistryExtension
- (instancetype)initWithNamespace:(NSString*)publisher name:(NSString*)name version:(NSString*)version
{
	if(publisher.length > 100 || name.length > 100 || !Matches(publisher, @"[0-9A-Za-z_][0-9A-Za-z_-]*") || !Matches(name, @"[0-9A-Za-z_][0-9A-Za-z_.-]*") || !IsVersion(version))
		return nil;
	if(self = [super init])
	{
		_publisher   = publisher;
		_name        = name;
		_identifier  = [NSString stringWithFormat:@"%@.%@", publisher, name];
		_installedIdentifier = [VSCodeExtension identifierForExtensionNamed:name publisher:publisher];
		_version     = version;
		_displayName = name;
		_summary     = @"";
	}
	return self;
}

- (void)setDisplayName:(NSString*)text
{
	NSString* name = SingleLine(text, 100);
	if(name.length)
		_displayName = name;
}

- (void)setSummary:(NSString*)text
{
	_summary = SingleLine(text, 500);
}

- (BOOL)isNewerThanVersion:(NSString*)installedVersion
{
	if(!installedVersion || !IsVersion(installedVersion))
		return ![_version isEqualToString:installedVersion];
	return OakCompareVersionStrings(installedVersion, _version) == NSOrderedAscending;
}
@end

@implementation VSCodeRegistryPage
- (instancetype)initWithExtensions:(NSArray<VSCodeRegistryExtension*>*)extensions nextOffset:(NSUInteger)offset
{
	if(self = [super init])
	{
		_extensions = extensions;
		_nextOffset = offset;
	}
	return self;
}
@end
