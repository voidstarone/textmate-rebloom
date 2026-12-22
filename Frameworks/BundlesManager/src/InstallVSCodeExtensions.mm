#import "InstallVSCodeExtensions.h"
#import "VSCodeExtension.h"
#import "VSCodeDebugAdapter.h"
#import "VSCodeExtensionFolder.h"
#import "VSCodeLanguageServer.h"
#import <OakAppKit/NSAlert Additions.h>
#import <OakFoundation/NSString Additions.h>
#import <bundles/bundles.h>
#import <ns/ns.h>

NSString* const kBundleInfoVSCodeExtensionKey = @"vscodeExtension";
NSString* const kVSCodeExtensionIdentifierKey = @"identifier";
NSString* const kVSCodeExtensionVersionKey    = @"version";
NSString* const kVSCodeExtensionFolderKey     = @"folder";
NSString* const kVSCodeExtensionInstallationKey = @"installation";

// A converted extension, waiting for the user to accept it
@interface VSCodeInstallCandidate : NSObject
@property (nonatomic) NSString* path;        // what the user picked
@property (nonatomic) VSCodeExtension* extension;
@property (nonatomic) VSCodeConversion* conversion;
@property (nonatomic) VSCodeLanguageServer* server; // one it makes available, if any
@property (nonatomic) NSArray<NSString*>* debugTypes; // which it has a debug adapter for
@property (nonatomic) NSString* bundlePath;  // in the temporary folder
@property (nonatomic) NSString* unpackedPath; // the same for an extension to keep, otherwise nil
@property (nonatomic) NSString* storedPath;   // where that goes
@property (nonatomic) NSError* error;
@property (nonatomic, readonly, getter = isInstallable) BOOL installable;
@end

@implementation VSCodeInstallCandidate
- (BOOL)isInstallable
{
	return _conversion && (!_conversion.isEmpty || _server || _debugTypes.count);
}
@end

static void AddProvider (NSMutableDictionary<NSString*, NSSet<NSUUID*>*>* providers, std::string const& scope, NSUUID* provider)
{
	NSString* key = to_ns(bundles::canonical_language_scope(scope));
	providers[key] = [providers[key] ?: [NSSet set] setByAddingObject:provider];
}

// The bundles whose grammar is or could be in use, by canonical_language_scope().
static NSMutableDictionary<NSString*, NSSet<NSUUID*>*>* InstalledScopeProviders ()
{
	NSMutableDictionary* res = [NSMutableDictionary dictionary];
	bundles::languages_ptr const languages = bundles::languages();
	for(auto const& language : languages->all())
	{
		for(auto const& parser : language.parsers)
		{
			NSUUID* provider = [[NSUUID alloc] initWithUUIDString:to_ns(to_s(parser->bundle_uuid()))];
			if(provider && bundles::is_switchable(parser))
			{
				for(auto const& scope : language.scopes)
					AddProvider(res, scope, provider);
			}
		}
	}
	return res;
}

// The archive’s extension is in a folder named ‘extension’. Code can be most of the size.
static NSString* Unpack (NSString* archive, NSString* folder, BOOL includeCode, NSError** error)
{
	if(![NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:error])
		return nil;

	NSTask* task = [[NSTask alloc] init];
	task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/tar"]; // does not write outside the folder
	NSArray* const code = @[
		@"--exclude", @"extension/node_modules/*", @"--exclude", @"*.js", @"--exclude", @"*.map", @"--exclude", @"*.wasm",
		@"--exclude", @"*.node", @"--exclude", @"*.dylib", @"--exclude", @"*.dll", @"--exclude", @"*.exe",
	];
	task.arguments = [@[ @"-x", @"-f", archive, @"-C", folder ] arrayByAddingObjectsFromArray:includeCode ? @[ @"extension" ] : code];
	task.standardInput  = NSFileHandle.fileHandleWithNullDevice;
	task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
	task.standardError  = NSFileHandle.fileHandleWithNullDevice;
	if(![task launchAndReturnError:error])
		return nil;
	[task waitUntilExit];

	if(task.terminationStatus != 0)
	{
		if(error)
			*error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError userInfo:@{ NSLocalizedDescriptionKey: [NSString stringWithFormat:@"“%@” could not be unpacked.", archive.lastPathComponent] }];
		return nil;
	}
	return [folder stringByAppendingPathComponent:@"extension"];
}

NSString* UnpackVSCodePrograms (NSString* archive, NSString* identifier, NSString* stagingFolder)
{
	if(![VSCodeLanguageServer isServerBundledWithExtension:identifier] && ![VSCodeDebugAdapter isAdapterBundledWithExtension:identifier])
		return nil;

	if(NSString* folder = Unpack(archive, stagingFolder, YES, nil))
	{
		if([VSCodeLanguageServer hasServerInFolder:folder ofExtension:identifier] || [VSCodeDebugAdapter adapterForExtension:identifier folder:folder].command)
			return folder;
	}
	[NSFileManager.defaultManager removeItemAtPath:stagingFolder error:nil];
	return nil;
}

static NSArray<VSCodeInstallCandidate*>* ConvertExtensions (NSArray<NSString*>* paths, NSString* expectedIdentifier, NSString* storageDirectory, NSString* temporaryDirectory, NSMutableDictionary<NSString*, NSSet<NSUUID*>*>* scopeProviders)
{
	NSMutableArray* res = [NSMutableArray array];
	NSMutableSet* identifiers = [NSMutableSet set];
	for(NSString* path in paths)
	{
		@autoreleasepool {
			VSCodeInstallCandidate* candidate = [[VSCodeInstallCandidate alloc] init];
			candidate.path = path;

			NSError* error;
			NSString* unpacked = [temporaryDirectory stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
			BOOL isArchive     = [path.pathExtension.lowercaseString isEqualToString:@"vsix"];
			NSString* folder   = isArchive ? Unpack(path, unpacked, NO, &error) : path;
			candidate.extension = folder ? [VSCodeExtension extensionWithFolder:folder error:&error] : nil;
			if(candidate.extension && expectedIdentifier && ![candidate.extension.identifier isEqualToString:expectedIdentifier])
			{
				error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError userInfo:@{ NSLocalizedDescriptionKey: [NSString stringWithFormat:@"This is not the expected extension, but “%@”.", candidate.extension.identifier] }];
				candidate.extension = nil;
			}

			if(VSCodeExtension* extension = candidate.extension)
			{
				if([identifiers containsObject:extension.identifier]) // another version of the same
					continue;
				[identifiers addObject:extension.identifier];

				NSString* folderName = isArchive ? VSCodeStoredFolderName(extension.identifier, extension.version) : nil;
				if(folderName)
				{
					candidate.unpackedPath = UnpackVSCodePrograms(path, extension.identifier, [temporaryDirectory stringByAppendingPathComponent:NSUUID.UUID.UUIDString]);
					candidate.storedPath   = candidate.unpackedPath ? [storageDirectory stringByAppendingPathComponent:folderName].stringByStandardizingPath : nil;
				}

				// What is there now, and where it will be
				NSString* currentFolder   = isArchive ? candidate.unpackedPath : folder.stringByStandardizingPath;
				extension.permanentFolder = isArchive ? candidate.storedPath : currentFolder;

				VSCodeLanguageServer* server = [VSCodeLanguageServer serverForExtension:extension.identifier name:extension.name folder:extension.permanentFolder];
				if(!isArchive)
					server = server.serverInNewestVersion;
				if(!server.bundledFile || (isArchive ? [VSCodeLanguageServer hasServerInFolder:currentFolder ofExtension:extension.identifier] : [NSFileManager.defaultManager fileExistsAtPath:server.bundledFile]))
					candidate.server = server;

				VSCodeDebugAdapter* adapter = [VSCodeDebugAdapter adapterForExtension:extension.identifier folder:currentFolder];
				candidate.debugTypes = adapter.command ? adapter.types : nil;

				candidate.bundlePath = [temporaryDirectory stringByAppendingPathComponent:[extension.identifier stringByAppendingPathExtension:@"tmbundle"]];
				candidate.conversion = [extension writeBundleToPath:candidate.bundlePath scopeProviders:scopeProviders error:&error];
				for(NSString* scope in candidate.conversion.scopes)
					AddProvider(scopeProviders, to_s(scope), extension.bundleIdentifier);
			}

			candidate.error = candidate.conversion ? nil : error;
			[res addObject:candidate];
			if(isArchive)
				[NSFileManager.defaultManager removeItemAtPath:unpacked error:nil];
		}
	}
	return res;
}

static NSString* Count (NSUInteger count, NSString* singular)
{
	return [NSString stringWithFormat:@"%lu %@%s", count, singular, count == 1 ? "" : "s"];
}

static NSString* Describe (VSCodeInstallCandidate* candidate)
{
	if(!candidate.conversion)
		return [NSString stringWithFormat:@"%@\n• %@", candidate.path.lastPathComponent, candidate.error.localizedDescription ?: @"Unknown error."];

	VSCodeConversion* conversion = candidate.conversion;
	NSMutableArray* lines = [NSMutableArray arrayWithObject:candidate.extension.name];

	NSMutableArray* parts = [NSMutableArray array];
	if(conversion.grammarCount)
		[parts addObject:Count(conversion.grammarCount, @"grammar")];
	if(conversion.settingsCount)
		[parts addObject:Count(conversion.settingsCount, @"language configuration")];
	if(conversion.editorDefaultsCount)
		[parts addObject:[NSString stringWithFormat:@"tab and wrap settings for %@", Count(conversion.editorDefaultsCount, @"language")]];
	if(conversion.snippetCount)
		[parts addObject:Count(conversion.snippetCount, @"snippet")];
	if(conversion.themeCount)
		[parts addObject:Count(conversion.themeCount, @"theme")];
	if(conversion.iconThemeCount)
		[parts addObject:Count(conversion.iconThemeCount, @"file icon theme")];
	[lines addObject:[@"• " stringByAppendingString:parts.count ? [@"Adds " stringByAppendingString:[parts componentsJoinedByString:@", "]] : (candidate.isInstallable ? @"Adds no bundle items" : @"Has nothing that TextMate can use")]];

	if(candidate.server)
		[lines addObject:[NSString stringWithFormat:@"• Language server for %@, not used unless you choose it in Settings → Languages: %@", [candidate.server.languageIds componentsJoinedByString:@", "], candidate.server.command]];
	else if([VSCodeLanguageServer isServerBundledWithExtension:candidate.extension.identifier])
		[lines addObject:@"• Its language server can’t be used, as it is missing or for another platform"];

	if(candidate.debugTypes.count)
		[lines addObject:[NSString stringWithFormat:@"• Debug adapter for configurations of type %@ in launch.json. You are asked before it runs", [candidate.debugTypes componentsJoinedByString:@", "]]];
	else if([VSCodeDebugAdapter isAdapterBundledWithExtension:candidate.extension.identifier])
		[lines addObject:@"• Its debug adapter can’t be used, as it is missing"];

	if(conversion.disabledScopes.count)
		[lines addObject:[NSString stringWithFormat:@"• Off, as another bundle has a grammar for it. To use this one instead, choose it in Settings → Languages: %@", [conversion.disabledScopes componentsJoinedByString:@", "]]];
	if(candidate.extension.unsupportedContributions.count)
		[lines addObject:[@"• Not supported: " stringByAppendingString:[candidate.extension.unsupportedContributions componentsJoinedByString:@", "]]];
	for(NSString* problem in conversion.problems)
		[lines addObject:[@"• " stringByAppendingString:problem]];
	return [lines componentsJoinedByString:@"\n"];
}

static NSView* DetailsView (NSString* text)
{
	NSScrollView* scrollView = [NSTextView scrollableTextView];
	scrollView.frame      = NSMakeRect(0, 0, 420, 180);
	scrollView.borderType = NSBezelBorder;

	NSTextView* textView = scrollView.documentView;
	textView.editable           = NO;
	textView.font               = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
	textView.textContainerInset = NSMakeSize(4, 6);
	textView.string             = text;
	return scrollView;
}

static BOOL ConfirmInstall (NSArray<VSCodeInstallCandidate*>* candidates, NSUInteger installableCount)
{
	NSMutableArray* descriptions = [NSMutableArray array];
	for(VSCodeInstallCandidate* candidate in candidates)
		[descriptions addObject:Describe(candidate)];

	NSAlert* alert = [[NSAlert alloc] init];
	alert.accessoryView = DetailsView([descriptions componentsJoinedByString:@"\n\n"]);
	if(installableCount == 0)
	{
		alert.messageText     = candidates.count == 1 ? @"The VS Code extension can’t be installed." : @"None of the VS Code extensions can be installed.";
		alert.informativeText = @"Grammars, language configurations, snippets, color themes and file icon themes can be used, and some language servers and debug adapters. Extensions that only run other code can’t.";
		[alert addButtonWithTitle:@"OK"];
		[alert runModal];
		return NO;
	}

	alert.messageText     = installableCount == 1 ? @"Would you like to install the VS Code extension as a bundle?" : [NSString stringWithFormat:@"Would you like to install %lu VS Code extensions as bundles?", installableCount];
	alert.informativeText = @"An earlier version installed from the same extension is replaced.";
	[alert addButtons:@"Install", @"Cancel", nil];
	return [alert runModal] == NSAlertFirstButtonReturn;
}

BOOL InstallVSCodeBundle (NSString* bundlePath, NSString* destinationPath, NSError** error)
{
	NSDictionary*(^extensionInBundle)(NSString*) = ^NSDictionary*(NSString* path){
		id res = [NSDictionary dictionaryWithContentsOfFile:[path stringByAppendingPathComponent:@"info.plist"]][kBundleInfoVSCodeExtensionKey];
		return [res isKindOfClass:NSDictionary.class] ? res : nil;
	};

	NSURL* infoURL            = [NSURL fileURLWithPath:[bundlePath stringByAppendingPathComponent:@"info.plist"]];
	NSMutableDictionary* info = [[NSDictionary dictionaryWithContentsOfURL:infoURL error:error] mutableCopy];
	if(!info)
		return NO;

	NSMutableDictionary* extension = [extensionInBundle(bundlePath) mutableCopy] ?: [NSMutableDictionary dictionary];
	NSDictionary* replaced         = extensionInBundle(destinationPath);
	extension[kVSCodeExtensionInstallationKey] = replaced ? replaced[kVSCodeExtensionInstallationKey] : NSUUID.UUID.UUIDString;
	info[kBundleInfoVSCodeExtensionKey] = extension;
	if(![info writeToURL:infoURL error:error])
		return NO;

	return [NSFileManager.defaultManager replaceItemAtURL:[NSURL fileURLWithPath:destinationPath isDirectory:YES] withItemAtURL:[NSURL fileURLWithPath:bundlePath isDirectory:YES] backupItemName:nil options:NSFileManagerItemReplacementUsingNewMetadataOnly resultingItemURL:nil error:error];
}

// Replaces a folder of the same version. Those of others are removed when no longer used.
static BOOL StoreExtension (NSString* unpackedPath, NSString* storedPath, NSError** error)
{
	NSFileManager* fm = NSFileManager.defaultManager;
	if(![fm createDirectoryAtPath:storedPath.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:error])
		return NO;
	return [fm replaceItemAtURL:[NSURL fileURLWithPath:storedPath isDirectory:YES] withItemAtURL:[NSURL fileURLWithPath:unpackedPath isDirectory:YES] backupItemName:nil options:NSFileManagerItemReplacementUsingNewMetadataOnly resultingItemURL:nil error:error];
}

void InstallVSCodeExtensions (NSArray<NSString*>* paths, NSString* expectedIdentifier, NSString* bundlesDirectory, NSString* storageDirectory, void(^completionHandler)(NSArray<NSString*>* installedPaths))
{
	NSFileManager* fm = NSFileManager.defaultManager;
	NSURL* bundlesURL = [NSURL fileURLWithPath:bundlesDirectory isDirectory:YES];

	// On the volume of the destination, so that bundles can be moved in place
	NSError* error;
	NSURL* temporaryURL;
	if([fm createDirectoryAtURL:bundlesURL withIntermediateDirectories:YES attributes:nil error:&error])
		temporaryURL = [fm URLForDirectory:NSItemReplacementDirectory inDomain:NSUserDomainMask appropriateForURL:bundlesURL create:YES error:&error];
	if(!temporaryURL)
	{
		[[NSAlert alertWithError:error] runModal];
		return completionHandler(@[ ]);
	}

	NSMutableDictionary* scopeProviders = InstalledScopeProviders();
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		NSArray<VSCodeInstallCandidate*>* candidates = ConvertExtensions(paths, expectedIdentifier, storageDirectory, temporaryURL.path, scopeProviders);
		dispatch_async(dispatch_get_main_queue(), ^{
			NSArray<VSCodeInstallCandidate*>* installable = [candidates filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(VSCodeInstallCandidate* candidate, NSDictionary*){
				return candidate.isInstallable;
			}]];

			NSMutableArray* installedPaths = [NSMutableArray array];
			if(ConfirmInstall(candidates, installable.count))
			{
				for(VSCodeInstallCandidate* candidate in installable)
				{
					NSError* error;
					NSURL* destURL = [bundlesURL URLByAppendingPathComponent:candidate.bundlePath.lastPathComponent isDirectory:YES];
					if((!candidate.unpackedPath || StoreExtension(candidate.unpackedPath, candidate.storedPath, &error)) && InstallVSCodeBundle(candidate.bundlePath, destURL.path, &error))
					{
						os_log(OS_LOG_DEFAULT, "Installed VS Code extension at: %{public}@", destURL.path);
						[installedPaths addObject:destURL.path];
					}
					else
					{
						[[NSAlert alertWithError:error] runModal];
					}
				}
			}
			[fm removeItemAtURL:temporaryURL error:nil];
			completionHandler(installedPaths);
		});
	});
}
