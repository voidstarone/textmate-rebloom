#import "BundleInstallHelper.h"
#import "Keys.h"
#import <BundlesManager/BundlesManager.h>

@interface BundleInstallHelper ()
@property (nonatomic) NSMutableSet* bundlesBeingInstalled;
@property (nonatomic, readwrite) NSString* installActivityText;
@end

@implementation BundleInstallHelper
+ (instancetype)sharedInstance
{
	static BundleInstallHelper* sharedInstance = [self new];
	return sharedInstance;
}

+ (NSSet*)keyPathsForValuesAffectingBusy
{
	return [NSSet setWithObjects:@"bundlesBeingInstalled", nil];
}

+ (NSSet*)keyPathsForValuesAffectingActivityText
{
	return [NSSet setWithObjects:@"installActivityText", nil];
}

- (instancetype)init
{
	if(self = [super init])
	{
		_bundlesBeingInstalled = [NSMutableSet set];
	}
	return self;
}

- (BOOL)isBusy
{
	return _bundlesBeingInstalled.count != 0;
}

- (NSString*)activityText
{
	if(_installActivityText)
		return _installActivityText;

	if(NSDate* date = [NSUserDefaults.standardUserDefaults objectForKey:kUserDefaultsLastBundleUpdateCheckKey])
	{
		NSString* dateString = -[date timeIntervalSinceNow] < 5 ? @"Just now" : [[[NSRelativeDateTimeFormatter alloc] init] localizedStringForDate:date relativeToDate:NSDate.now];
		return [NSString stringWithFormat:@"Bundle index last updated: %@", dateString];
	}

	return @"";
}

- (void)clearInstallActivity
{
	if(!self.isBusy)
		self.installActivityText = nil;
}

- (void)installBundle:(Bundle*)bundle
{
	if([_bundlesBeingInstalled containsObject:bundle])
		return;

	[self willChangeValueForKey:@"bundlesBeingInstalled"];
	[_bundlesBeingInstalled addObject:bundle];
	[self didChangeValueForKey:@"bundlesBeingInstalled"];

	self.installActivityText = [NSString stringWithFormat:@"Installing ‘%@’ bundle…", bundle.name];

	[BundlesManager.sharedInstance installBundles:@[ bundle ] completionHandler:^(NSArray<Bundle*>* bundles){
		if(!bundle.installed)
			self.installActivityText = [NSString stringWithFormat:@"Error installing ‘%@’ bundle.", bundle.name];
		else if(bundles.count == 1)
			self.installActivityText = [NSString stringWithFormat:@"Installed ‘%@’ bundle.", bundle.name];
		else if(bundles.count == 2)
			self.installActivityText = [NSString stringWithFormat:@"Installed ‘%@’ bundle and one dependency.", bundle.name];
		else
			self.installActivityText = [NSString stringWithFormat:@"Installed ‘%@’ bundle and %ld dependencies.", bundle.name, bundles.count-1];

		[self willChangeValueForKey:@"bundlesBeingInstalled"];
		[_bundlesBeingInstalled removeObject:bundle];
		[self didChangeValueForKey:@"bundlesBeingInstalled"];
	}];
}

- (void)installVSCodeExtensionsAtPaths:(NSArray<NSString*>*)paths completionHandler:(void(^)(NSArray<Bundle*>* installed))callback
{
	[self convertExtensionsWith:^(void(^handler)(NSArray<Bundle*>*)){
		[BundlesManager.sharedInstance installVSCodeExtensionsAtPaths:paths completionHandler:handler];
	} completionHandler:callback];
}

- (void)installVSCodeExtensionAtPath:(NSString*)path withIdentifier:(NSString*)identifier completionHandler:(void(^)(NSArray<Bundle*>* installed))callback
{
	[self convertExtensionsWith:^(void(^handler)(NSArray<Bundle*>*)){
		[BundlesManager.sharedInstance installVSCodeExtensionAtPath:path withIdentifier:identifier completionHandler:handler];
	} completionHandler:callback];
}

- (void)convertExtensionsWith:(void(^)(void(^handler)(NSArray<Bundle*>* installed)))install completionHandler:(void(^)(NSArray<Bundle*>* installed))callback
{
	id token = [[NSObject alloc] init]; // shows as busy
	[self willChangeValueForKey:@"bundlesBeingInstalled"];
	[_bundlesBeingInstalled addObject:token];
	[self didChangeValueForKey:@"bundlesBeingInstalled"];

	self.installActivityText = @"Converting VS Code extensions…";
	install(^(NSArray<Bundle*>* installed){
		self.installActivityText = installed.count == 0 ? nil : (installed.count == 1 ? [NSString stringWithFormat:@"Installed ‘%@’ extension.", installed.firstObject.name] : [NSString stringWithFormat:@"Installed %lu VS Code extensions.", installed.count]);

		[self willChangeValueForKey:@"bundlesBeingInstalled"];
		[_bundlesBeingInstalled removeObject:token];
		[self didChangeValueForKey:@"bundlesBeingInstalled"];
		callback(installed);
	});
}

- (void)uninstallBundle:(Bundle*)bundle
{
	[BundlesManager.sharedInstance uninstallBundle:bundle];
	self.installActivityText = [NSString stringWithFormat:bundle.extensionIdentifier ? @"Uninstalled ‘%@’ extension." : @"Uninstalled ‘%@’ bundle.", bundle.name];
}
@end

@implementation Bundle (BundleInstallHelper)
+ (NSSet*)keyPathsForValuesAffectingInstalledCellState
{
	return [NSSet setWithObjects:@"installed", @"bundleInstallHelper.bundlesBeingInstalled", nil];
}

- (BundleInstallHelper*)bundleInstallHelper
{
	return BundleInstallHelper.sharedInstance;
}

- (NSControlStateValue)installedCellState
{
	return [self.bundleInstallHelper.bundlesBeingInstalled containsObject:self] ? NSControlStateValueMixed : (self.isInstalled ? NSControlStateValueOn : NSControlStateValueOff);
}

- (void)setInstalledCellState:(NSControlStateValue)newValue
{
	if(self.installedCellState == NSControlStateValueOff && newValue != NSControlStateValueOff)
		[self.bundleInstallHelper installBundle:self];
	else if(self.installedCellState == NSControlStateValueOn && newValue != NSControlStateValueOn)
		[self.bundleInstallHelper uninstallBundle:self];
}
@end
