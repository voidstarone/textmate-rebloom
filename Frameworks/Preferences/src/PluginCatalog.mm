#import "PluginCatalog.h"
#import "BundlesPreferences.h"
#import "SettingsLink.h"
#import <BundlesManager/Bundle.h>
#import <BundlesManager/InstallVSCodeExtensions.h>
#import <BundlesManager/VSCodeLanguageServer.h>
#import <io/path.h>
#import <ns/ns.h>

@interface PluginOrigin ()
@property (nonatomic, readwrite) NSString* text;
@property (nonatomic, readwrite) NSString* qualifier;
@property (nonatomic, readwrite) NSString* extensionIdentifier;
@property (nonatomic, readwrite) NSString* path;
@property (nonatomic, readwrite) SettingsLink* link;
@end

@implementation PluginOrigin
@end

static PluginOrigin* OriginOfExtension (NSString* identifier, NSString* version)
{
	PluginOrigin* res = [[PluginOrigin alloc] init];
	res.extensionIdentifier = identifier;
	res.qualifier = identifier;
	res.text      = [@"VS Code extension " stringByAppendingString:identifier];
	if(version.length)
		res.text = [res.text stringByAppendingFormat:@" %@", version];
	return res;
}

static SettingsLink* LinkToBundlesPage (NSUUID* identifier)
{
	return [SettingsLink linkToItem:identifier.UUIDString inPane:kBundlesPreferencesIdentifier title:@"Show in Bundles"];
}

static NSString* StringForKey (plist::dictionary_t const& plist, NSString* key)
{
	std::string res;
	return plist::get_key_path(plist, to_s([NSString stringWithFormat:@"%@.%@", kBundleInfoVSCodeExtensionKey, key]), res) ? to_ns(res) : nil;
}

@interface PluginCatalog ()
{
	NSObject* _source;
	NSDictionary<NSUUID*, Bundle*>* _installed;
	NSMutableDictionary<NSUUID*, PluginOrigin*>* _origins;
}
@end

@implementation PluginCatalog
- (instancetype)initWithBundlesSource:(NSObject*)source
{
	if(self = [super init])
	{
		_source = source;
		[self reload];
	}
	return self;
}

- (void)reload
{
	NSMutableDictionary* installed = [NSMutableDictionary dictionary];
	for(Bundle* bundle in [_source valueForKey:@"bundles"])
	{
		if(bundle.isInstalled)
			installed[bundle.identifier] = bundle;
	}
	_installed = installed;
	_origins   = [NSMutableDictionary dictionary];
}

- (PluginOrigin*)originOfBundle:(bundles::item_ptr const&)bundle
{
	NSUUID* identifier = [[NSUUID alloc] initWithUUIDString:to_ns(to_s(bundle->uuid()))];
	return _origins[identifier] ?: (_origins[identifier] = [self makeOriginOfBundle:bundle identifier:identifier]);
}

- (PluginOrigin*)makeOriginOfBundle:(bundles::item_ptr const&)bundle identifier:(NSUUID*)identifier
{
	// With another path it is a bundle with changes, which are stored separately
	BOOL const isEdited = bundle->paths().size() > 1;
	BOOL const isOwn    = bundle->local() && !isEdited;
	Bundle* installed   = isOwn ? nil : _installed[identifier]; // one's own takes the place of an installed one

	PluginOrigin* res;
	if(!installed || [installed.category isEqualToString:kBundleCategoryVSCode]) // otherwise don't read its file
	{
		if(NSString* extension = StringForKey(bundle->plist(), kVSCodeExtensionIdentifierKey))
			res = OriginOfExtension(extension, StringForKey(bundle->plist(), @"version"));
	}

	if(!res)
	{
		res = [[PluginOrigin alloc] init];
		res.text      = isOwn ? @"TextMate bundle, added by you" : @"TextMate bundle";
		res.qualifier = @"TextMate bundle";
	}
	if(isEdited)
		res.text = [res.text stringByAppendingString:@", edited by you"];

	if(!bundle->paths().empty())
		res.path = to_ns(path::with_tilde(path::parent(bundle->paths().back())));
	res.link = installed ? LinkToBundlesPage(identifier) : [SettingsLink linkToBundleEditorWithItem:identifier.UUIDString title:@"Open in Bundle Editor"];
	return res;
}

- (PluginOrigin*)originOfServer:(VSCodeLanguageServer*)server
{
	PluginOrigin* res = OriginOfExtension(server.extensionIdentifier, nil);
	for(Bundle* bundle in _installed.allValues)
	{
		// The bundle is named after the extension
		if([bundle.category isEqualToString:kBundleCategoryVSCode] && [bundle.path.lastPathComponent.stringByDeletingPathExtension isEqualToString:server.extensionIdentifier])
		{
			res.path = bundle.path.stringByAbbreviatingWithTildeInPath;
			res.link = LinkToBundlesPage(bundle.identifier);
		}
	}
	return res;
}
@end
