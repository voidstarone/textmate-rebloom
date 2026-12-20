#import "ExtensionInstaller.h"

@interface ExtensionInstallation ()
@property (nonatomic, readwrite) ExtensionInstallPhase phase;
@property (nonatomic, readwrite) NSProgress* progress;
@property (nonatomic, readwrite) NSError* error;
@end

@implementation ExtensionInstallation
@end

@interface ExtensionInstaller ()
{
	id <VSCodeExtensionRegistry> _registry;
	ExtensionInstallHandler _installHandler;
	NSMutableDictionary<NSString*, ExtensionInstallation*>* _installations;
}
@end

@implementation ExtensionInstaller
- (instancetype)initWithRegistry:(id <VSCodeExtensionRegistry>)registry installHandler:(ExtensionInstallHandler)handler
{
	if(self = [super init])
	{
		_registry           = registry;
		_installHandler     = [handler copy];
		_installations      = [NSMutableDictionary dictionary];
		_temporaryDirectory = [NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES];
	}
	return self;
}

- (ExtensionInstallation*)installationOf:(VSCodeRegistryExtension*)extension
{
	return _installations[extension.installedIdentifier];
}

- (void)setInstallation:(ExtensionInstallation*)installation of:(VSCodeRegistryExtension*)extension
{
	_installations[extension.installedIdentifier] = installation;
	if(_didChange)
		_didChange(extension.installedIdentifier);
}

- (void)install:(VSCodeRegistryExtension*)extension
{
	ExtensionInstallation* installation = [self installationOf:extension];
	if(installation && installation.phase != ExtensionInstallPhaseFailed)
		return;

	installation = [[ExtensionInstallation alloc] init];
	NSFileManager* fm = NSFileManager.defaultManager;
	NSURL* folder     = [_temporaryDirectory URLByAppendingPathComponent:[@"VSCodeExtension-" stringByAppendingString:NSUUID.UUID.UUIDString] isDirectory:YES];
	NSError* error;
	if(![fm createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:@{ NSFilePosixPermissions: @0700 } error:&error])
	{
		installation.phase = ExtensionInstallPhaseFailed;
		installation.error = error;
		return [self setInstallation:installation of:extension];
	}

	// Retains self, so that the folder is also removed when the settings are closed
	NSURL* file = [folder URLByAppendingPathComponent:[extension.installedIdentifier stringByAppendingPathExtension:@"vsix"]];
	installation.progress = [_registry downloadExtension:extension toURL:file completionHandler:^(NSError* error){
		if(error)
		{
			[fm removeItemAtURL:folder error:nil];
			if([error.domain isEqualToString:NSCocoaErrorDomain] && error.code == NSUserCancelledError)
				return [self setInstallation:nil of:extension];
			installation.phase = ExtensionInstallPhaseFailed;
			installation.error = error;
			return [self setInstallation:installation of:extension];
		}

		installation.phase = ExtensionInstallPhaseConverting;
		[self setInstallation:installation of:extension];
		self->_installHandler(file.path, extension.installedIdentifier, ^(NSArray<Bundle*>* installed){
			[fm removeItemAtURL:folder error:nil];
			[self setInstallation:nil of:extension];
		});
	}];
	[self setInstallation:installation of:extension];
}

- (void)cancel:(VSCodeRegistryExtension*)extension
{
	ExtensionInstallation* installation = [self installationOf:extension];
	if(installation.phase == ExtensionInstallPhaseDownloading)
		[installation.progress cancel];
}
@end
