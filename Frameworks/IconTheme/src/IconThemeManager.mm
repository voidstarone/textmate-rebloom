#import "IconThemeManager.h"
#import "IconThemeProvider.h"
#import "IconTheme.h"
#import "FileLanguages.h"
#import <bundles/bundles.h>
#import <io/path.h>
#import <ns/ns.h>

NSString* const kUserDefaultsFileIconThemeKey = @"fileIconTheme";
NSNotificationName const IconThemesDidChangeNotification = @"IconThemesDidChangeNotification";

@interface IconThemeInfo ()
@property (nonatomic, readwrite) NSString* name;
@property (nonatomic, readwrite) NSString* identifier;
@property (nonatomic) NSString* folder;
@end

@implementation IconThemeInfo
@end

namespace
{
	struct bundles_callback_t : bundles::callback_t
	{
		bundles_callback_t (std::function<void()> const& handler) : _handler(handler) { }
		void bundles_did_change () { _handler(); }
	private:
		std::function<void()> _handler;
	};
}

@interface IconThemeManager ()
{
	NSUserDefaults* _userDefaults;
	NSArray<IconThemeInfo*>* _themes;
	BOOL _isActive;
	std::unique_ptr<bundles_callback_t> _bundlesCallback;
}
@end

static std::vector<std::string> BundleFolders ()
{
	std::vector<std::string> res;
	for(auto const& bundle : bundles::query(bundles::kFieldAny, NULL_STR, scope::wildcard, bundles::kItemTypeBundle))
	{
		for(auto const& path : bundle->paths()) // of info.plist
			res.push_back(path::parent(path));
	}
	return res;
}

static FileLanguages* LanguagesForTheme (IconTheme* theme)
{
	NSMutableDictionary<NSString*, NSString*>* scopesForFileTypes = [NSMutableDictionary dictionary];
	for(auto const& item : bundles::query(bundles::kFieldAny, NULL_STR, scope::wildcard, bundles::kItemTypeGrammar))
	{
		NSString* scope = to_ns(item->value_for_field(bundles::kFieldGrammarScope));
		for(auto const& ext : item->values_for_field(bundles::kFieldGrammarExtension))
		{
			NSString* fileType = to_ns(ext);
			if(scope && fileType && !scopesForFileTypes[fileType]) // the first is also what is used for opening the file
				scopesForFileTypes[fileType] = scope;
		}
	}

	// The languages of converted extensions
	NSMutableDictionary<NSString*, NSArray<NSString*>*>* scopesForLanguages = [theme.scopesForLanguages mutableCopy];
	for(auto const& folder : BundleFolders())
	{
		NSDictionary* info      = [NSDictionary dictionaryWithContentsOfFile:to_ns(path::join(folder, "info.plist"))];
		NSDictionary* extension = info[@"vscodeExtension"];
		NSDictionary* languages = [extension isKindOfClass:NSDictionary.class] ? extension[@"languages"] : nil;
		if(![languages isKindOfClass:NSDictionary.class])
			continue;
		for(NSString* languageId in languages)
		{
			NSArray* scopes = scopesForLanguages[languageId];
			if(scopes && [languages[languageId] isKindOfClass:NSString.class])
				scopesForLanguages[languageId] = [scopes arrayByAddingObject:languages[languageId]];
		}
	}
	return [[FileLanguages alloc] initWithScopesForFileTypes:scopesForFileTypes scopesForLanguages:scopesForLanguages];
}

@implementation IconThemeManager
+ (instancetype)sharedInstance
{
	static IconThemeManager* sharedInstance = [[self alloc] initWithUserDefaults:NSUserDefaults.standardUserDefaults];
	return sharedInstance;
}

- (instancetype)initWithUserDefaults:(NSUserDefaults*)userDefaults
{
	if(self = [super init])
	{
		_userDefaults = userDefaults;

		__weak IconThemeManager* weakSelf = self;
		_bundlesCallback = std::make_unique<bundles_callback_t>([weakSelf]{ [weakSelf bundlesDidChange]; });
		bundles::add_callback(_bundlesCallback.get());
	}
	return self;
}

- (void)dealloc
{
	bundles::remove_callback(_bundlesCallback.get());
}

- (void)startUsingSelectedTheme
{
	_isActive = YES;
	[self updateIconProvider];
}

- (void)bundlesDidChange
{
	_themes = nil;
	if(_isActive)
		[self updateIconProvider];
	[NSNotificationCenter.defaultCenter postNotificationName:IconThemesDidChangeNotification object:self];
}

- (NSArray<IconThemeInfo*>*)themes
{
	if(!_themes)
	{
		NSMutableDictionary<NSString*, IconThemeInfo*>* res = [NSMutableDictionary dictionary];
		for(auto const& bundleFolder : BundleFolders())
		{
			NSString* folder = to_ns(path::join(bundleFolder, "Icon Themes"));
			for(NSString* name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:nil])
			{
				IconTheme* theme = [name.pathExtension isEqualToString:@"tmIconTheme"] ? [IconTheme themeWithContentsOfFolder:[folder stringByAppendingPathComponent:name]] : nil;
				if(!theme || res[theme.identifier])
					continue;
				IconThemeInfo* info = [[IconThemeInfo alloc] init];
				info.name       = theme.name;
				info.identifier = theme.identifier;
				info.folder     = [folder stringByAppendingPathComponent:name];
				res[theme.identifier] = info;
			}
		}
		_themes = [res.allValues sortedArrayUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES selector:@selector(localizedStandardCompare:)], [NSSortDescriptor sortDescriptorWithKey:@"identifier" ascending:YES] ]];
	}
	return _themes;
}

- (IconThemeInfo*)selectedTheme
{
	// Kept in the settings when it is not installed, as a bundle is also briefly missing while it is updated
	NSString* identifier = [_userDefaults stringForKey:kUserDefaultsFileIconThemeKey];
	if(identifier.length)
	{
		for(IconThemeInfo* info in self.themes)
		{
			if([info.identifier isEqualToString:identifier])
				return info;
		}
	}
	return nil;
}

- (NSString*)selectedThemeIdentifier
{
	return self.selectedTheme.identifier;
}

- (void)setSelectedThemeIdentifier:(NSString*)newIdentifier
{
	if(newIdentifier)
			[_userDefaults setObject:newIdentifier forKey:kUserDefaultsFileIconThemeKey];
	else	[_userDefaults removeObjectForKey:kUserDefaultsFileIconThemeKey];

	if(_isActive)
		[self updateIconProvider];
	[NSNotificationCenter.defaultCenter postNotificationName:IconThemesDidChangeNotification object:self];
}

- (void)updateIconProvider
{
	IconThemeInfo* info = self.selectedTheme;
	IconTheme* theme    = info ? [IconTheme themeWithContentsOfFolder:info.folder] : nil;
	if(theme || TMFileReference.iconProvider)
		TMFileReference.iconProvider = theme ? [[IconThemeProvider alloc] initWithTheme:theme languages:LanguagesForTheme(theme)] : nil;
}
@end
