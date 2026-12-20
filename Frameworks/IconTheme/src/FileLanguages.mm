#import "FileLanguages.h"

@interface FileLanguages ()
{
	NSDictionary<NSString*, NSString*>* _scopesForFileTypes;
	NSDictionary<NSString*, NSString*>* _languagesForScopes;
}
@end

@implementation FileLanguages
- (instancetype)initWithScopesForFileTypes:(NSDictionary<NSString*, NSString*>*)scopesForFileTypes scopesForLanguages:(NSDictionary<NSString*, NSArray<NSString*>*>*)scopesForLanguages
{
	if(self = [super init])
	{
		_scopesForFileTypes = [scopesForFileTypes copy];

		// Several can have the same scope: for ‘source.json’ prefer ‘json’ over ‘jsonc’
		NSMutableDictionary* languages = [NSMutableDictionary dictionary];
		for(NSString* languageId in [scopesForLanguages.allKeys sortedArrayUsingSelector:@selector(compare:)])
		{
			for(NSString* scope in scopesForLanguages[languageId])
			{
				if(!languages[scope] || [scope hasSuffix:[@"." stringByAppendingString:languageId]])
					languages[scope] = languageId;
			}
		}
		_languagesForScopes = languages;
	}
	return self;
}

- (NSString*)scopeForFileName:(NSString*)name
{
	// Same as path::rank: the longest suffix, after one of these characters
	NSCharacterSet* const separators = [NSCharacterSet characterSetWithCharactersInString:@"._"];
	while(name.length)
	{
		if(NSString* scope = _scopesForFileTypes[name])
			return scope;
		NSRange separator = [name rangeOfCharacterFromSet:separators];
		if(separator.location == NSNotFound)
			break;
		name = [name substringFromIndex:NSMaxRange(separator)];
	}
	return nil;
}

- (NSString*)languageForFileName:(NSString*)name
{
	// ‘source.js.jquery’ is also ‘source.js’, but ‘source’ is nothing in particular
	NSString* scope = [self scopeForFileName:name];
	while(scope && [scope rangeOfString:@"."].location != NSNotFound)
	{
		if(NSString* languageId = _languagesForScopes[scope])
			return languageId;
		scope = [scope substringToIndex:[scope rangeOfString:@"." options:NSBackwardsSearch].location];
	}
	return nil;
}
@end
