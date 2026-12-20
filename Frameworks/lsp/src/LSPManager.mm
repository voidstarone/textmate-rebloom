#import "LSPManager.h"
#import "LSPClient.h"
#import "LSPServerConfiguration.h"
#import "LSPWorkspaceEdit.h"
#import <Preferences/LSPLanguageRegistry.h>
#import <text/types.h>
#import <ns/ns.h>
#import <OakFoundation/NSString Additions.h>

NSString* const LSPDiagnosticsDidChangeNotification = @"LSPDiagnosticsDidChange";
NSString* const LSPServerStatusDidChangeNotification = @"LSPServerStatusDidChange";

@interface LSPManager () <LSPClientDelegate>
{
	NSMutableDictionary<NSString*, LSPClient*>*              _clients; // by LSPServerConfiguration.key
	NSHashTable<OakDocument*>*                               _knownDocuments; // opened and not closed, with or without a server
	NSMutableDictionary<NSUUID*, LSPClient*>*                _documentClients;
	NSMutableDictionary<NSUUID*, NSNumber*>*                 _documentVersions;
	NSMutableSet<NSUUID*>*                                   _openDocuments;
	NSMutableDictionary<NSUUID*, NSTimer*>*                  _changeTimers;
	NSMutableDictionary<NSString*, NSArray<NSDictionary*>*>* _diagnosticsByURI;
	NSMutableDictionary<NSString*, NSString*>*               _diagnosticReportIdentifiers;
	NSMutableSet<NSString*>* _clearCacheKeys;
}
@end

@implementation LSPManager
+ (instancetype)sharedManager
{
	static LSPManager* instance;
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		instance = [LSPManager new];
	});
	return instance;
}

- (instancetype)init
{
	if(self = [super init])
	{
		_clients            = [NSMutableDictionary new];
		_documentClients    = [NSMutableDictionary new];
		_documentVersions   = [NSMutableDictionary new];
		_openDocuments      = [NSMutableSet new];
		_changeTimers       = [NSMutableDictionary new];
		_diagnosticsByURI   = [NSMutableDictionary new];
		_diagnosticReportIdentifiers = [NSMutableDictionary new];
		_clearCacheKeys     = [NSMutableSet new];
		_knownDocuments     = [NSHashTable weakObjectsHashTable];

		[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(applicationWillTerminate:) name:NSApplicationWillTerminateNotification object:nil];
		[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(languageSettingsDidChange:) name:LSPLanguageSettingsDidChangeNotification object:nil];
	}
	return self;
}

- (void)applicationWillTerminate:(NSNotification*)notification
{
	[self shutdownAll];
}

- (NSString*)keyForClient:(LSPClient*)client
{
	for(NSString* key in _clients)
	{
		if(_clients[key] == client)
			return key;
	}
	return nil;
}

- (LSPServerConfiguration*)configurationForDocument:(OakDocument*)document
{
	if(document.disableLanguageServices)
		return nil;
	return [LSPServerConfiguration configurationForPath:document.path fileType:document.fileType directory:document.directory];
}

// Starts and stops servers for the documents already open.
- (void)languageSettingsDidChange:(NSNotification*)notification
{
	NSMutableSet<LSPClient*>* leftClients = [NSMutableSet new];
	for(OakDocument* document in _knownDocuments.allObjects)
	{
		LSPClient* client = _documentClients[document.identifier];
		NSString* newKey  = [self configurationForDocument:document].key;
		if(client ? [newKey isEqualToString:[self keyForClient:client]] : !newKey)
			continue;

		if(client)
		{
			[leftClients addObject:client];
			// The old server's marks would otherwise stay.
			if(document.path)
				[self lspClient:client didReceiveDiagnostics:@[] forDocumentURI:[NSURL fileURLWithPath:document.path].absoluteString];
			[self documentWillClose:document];
		}
		if(document.isLoaded)
				[self documentDidOpen:document];
		else	[_knownDocuments addObject:document];
	}

	for(LSPClient* client in leftClients)
	{
		if([_documentClients.allValues containsObject:client])
			continue;
		if(NSString* key = [self keyForClient:client])
			[_clients removeObjectForKey:key];
		client.delegate = nil; // diagnostics it still sends are not shown
		[client shutdown];
	}
	[NSNotificationCenter.defaultCenter postNotificationName:LSPServerStatusDidChangeNotification object:self];
}

- (LSPClient*)clientForDocument:(OakDocument*)document
{
	LSPServerConfiguration* configuration = [self configurationForDocument:document];
	if(!configuration)
		return nil;

	if(LSPClient* client = _clients[configuration.key])
		return client;

	NSString* initOptsJSON = configuration.initializationOptions;
	if([_clearCacheKeys containsObject:configuration.key])
	{
		[_clearCacheKeys removeObject:configuration.key];
		// Merge clearCache:true into initializationOptions for servers like Intelephense
		if(initOptsJSON.length)
		{
			NSData* data = [initOptsJSON dataUsingEncoding:NSUTF8StringEncoding];
			NSMutableDictionary* opts = [[NSJSONSerialization JSONObjectWithData:data options:0 error:nil] mutableCopy];
			if(!opts)
				opts = [NSMutableDictionary new];
			opts[@"clearCache"] = @YES;
			NSData* merged = [NSJSONSerialization dataWithJSONObject:opts options:0 error:nil];
			initOptsJSON = [[NSString alloc] initWithData:merged encoding:NSUTF8StringEncoding];
		}
		else
		{
			initOptsJSON = @"{\"clearCache\":true}";
		}
	}

	LSPClient* client = [[LSPClient alloc] initWithCommand:configuration.executable arguments:configuration.arguments workingDirectory:configuration.rootPath initOptions:initOptsJSON environment:configuration.environment];
	client.delegate = self;
	_clients[configuration.key] = client;
	[NSNotificationCenter.defaultCenter postNotificationName:LSPServerStatusDidChangeNotification object:self];
	return client;
}

- (void)documentDidOpen:(OakDocument*)document
{
	if(!document)
		return;

	[_knownDocuments addObject:document];
	NSUUID* docId = document.identifier;
	if([_openDocuments containsObject:docId])
		return;

	LSPClient* client = [self clientForDocument:document];
	if(!client)
		return;

	[_openDocuments addObject:docId];
	_documentClients[docId]  = client;
	_documentVersions[docId] = @1;

	[client openDocument:document languageId:LSPLanguageIdForFile(document.path, document.fileType)];
}

- (void)documentDidChange:(OakDocument*)document
{
	NSUUID* docId = document.identifier;
	if(![_openDocuments containsObject:docId])
		return;

	[_changeTimers[docId] invalidate];

	__weak LSPManager* weakSelf = self;
	_changeTimers[docId] = [NSTimer scheduledTimerWithTimeInterval:0.3 repeats:NO block:^(NSTimer* timer) {
		[weakSelf sendDidChangeForDocument:document];
	}];
}

- (void)sendDidChangeForDocument:(OakDocument*)document
{
	NSUUID* docId = document.identifier;
	[_changeTimers removeObjectForKey:docId];

	LSPClient* client = _documentClients[docId];
	if(!client)
		return;

	int version = [_documentVersions[docId] intValue] + 1;
	_documentVersions[docId] = @(version);
	[client documentDidChange:document version:version];
}

- (void)documentDidSave:(OakDocument*)document
{
	NSUUID* docId = document.identifier;
	if(![_openDocuments containsObject:docId])
		return;

	// Flush any pending change notification
	if(_changeTimers[docId])
	{
		[_changeTimers[docId] invalidate];
		[self sendDidChangeForDocument:document];
	}

	LSPClient* client = _documentClients[docId];
	if(client)
		[client documentDidSave:document];
}

- (void)documentWillClose:(OakDocument*)document
{
	[_knownDocuments removeObject:document];
	NSUUID* docId = document.identifier;
	if(![_openDocuments containsObject:docId])
		return;

	[_changeTimers[docId] invalidate];
	[_changeTimers removeObjectForKey:docId];

	LSPClient* client = _documentClients[docId];
	if(client)
		[client closeDocument:document];

	[_openDocuments removeObject:docId];
	[_documentClients removeObjectForKey:docId];
	[_documentVersions removeObjectForKey:docId];

	NSString* path = document.path;
	if(path)
	{
		NSURL* fileURL = [NSURL fileURLWithPath:path];
		[_diagnosticsByURI removeObjectForKey:fileURL.absoluteString];
		[_diagnosticReportIdentifiers removeObjectForKey:fileURL.absoluteString];
	}
}

- (void)shutdownAll
{
	for(NSTimer* timer in _changeTimers.allValues)
		[timer invalidate];
	[_changeTimers removeAllObjects];

	for(LSPClient* client in _clients.allValues)
		[client shutdown];

	[_clients removeAllObjects];
	[_documentClients removeAllObjects];
	[_documentVersions removeAllObjects];
	[_openDocuments removeAllObjects];
}

- (void)flushPendingChangesForDocument:(OakDocument*)document
{
	NSUUID* docId = document.identifier;
	if(![_openDocuments containsObject:docId])
		return;

	// Cancel any pending debounce timer
	[_changeTimers[docId] invalidate];
	[_changeTimers removeObjectForKey:docId];

	// Always send current content so server has latest state
	LSPClient* client = _documentClients[docId];
	if(!client)
		return;

	int version = [_documentVersions[docId] intValue] + 1;
	_documentVersions[docId] = @(version);
	[client documentDidChange:document version:version];
}

- (void)requestCompletionsForDocument:(OakDocument*)document line:(NSUInteger)line character:(NSUInteger)character prefix:(NSString*)prefix completion:(void(^)(NSArray<NSDictionary*>*))callback
{
	NSUUID* docId = document.identifier;
	LSPClient* client = _documentClients[docId];
	if(!client)
	{
		if(callback)
			callback(@[]);
		return;
	}

	NSString* path = document.path;
	if(!path)
	{
		if(callback)
			callback(@[]);
		return;
	}

	NSURL* fileURL = [NSURL fileURLWithPath:path];
	NSString* uri = fileURL.absoluteString;

	[client requestCompletionForURI:uri line:line character:character completion:^(NSArray<NSDictionary*>* suggestions) {
		if(callback)
			callback(suggestions);
	}];
}

- (dispatch_block_t)requestLanguageQuery:(NSString*)method forDocument:(OakDocument*)document params:(NSDictionary*)params completion:(void(^)(id, NSString*))callback
{
	NSAssert(NSThread.isMainThread, @"Language queries run on the main thread");
	LSPClient* client = _documentClients[document.identifier];
	if(!client || !client.running || ![_openDocuments containsObject:document.identifier]) { callback(nil, @"server_unavailable"); return nil; }
	if(!client.initialized) { callback(nil, @"server_starting"); return nil; }
	if(![client supportsLanguageQuery:method]) { callback(nil, @"unsupported_capability"); return nil; }
	[self flushPendingChangesForDocument:document];
	int requestId = [client sendCustomRequest:method params:params completion:^(id result){
		callback(result, result ? nil : @"language_request_failed");
	}];
	__weak LSPClient* originalClient = client;
	return ^{ [originalClient cancelRequest:requestId]; };
}

- (void)requestDefinitionForDocument:(OakDocument*)document line:(NSUInteger)line character:(NSUInteger)character completion:(void(^)(NSArray<NSDictionary*>*))callback
{
	NSUUID* docId = document.identifier;
	LSPClient* client = _documentClients[docId];
	if(!client)
	{
		if(callback)
			callback(@[]);
		return;
	}

	NSString* path = document.path;
	if(!path)
	{
		if(callback)
			callback(@[]);
		return;
	}

	NSURL* fileURL = [NSURL fileURLWithPath:path];
	NSString* uri = fileURL.absoluteString;

	[client requestDefinitionForURI:uri line:line character:character completion:callback];
}

- (void)requestDefinitionsAndImplementationsForDocument:(OakDocument*)document line:(NSUInteger)line character:(NSUInteger)character completion:(void(^)(NSArray<NSDictionary*>* definitions, NSArray<NSDictionary*>* implementations))callback
{
	static NSTimeInterval const kImplementationGracePeriod = 1;

	LSPClient* client = _documentClients[document.identifier];
	if(!client || !document.path)
		return callback(@[], @[]);

	__block NSArray<NSDictionary*>* definitions;
	__block NSArray<NSDictionary*>* implementations;
	__block BOOL didFinish = NO;

	void(^finish)(void) = ^{
		if(std::exchange(didFinish, YES))
			return;

		NSMutableSet<NSArray*>* seen = [NSMutableSet set];
		NSArray<NSDictionary*>*(^unseen)(NSArray<NSDictionary*>*) = ^(NSArray<NSDictionary*>* locations){
			NSMutableArray<NSDictionary*>* res = [NSMutableArray array];
			for(NSDictionary* location in locations)
			{
				NSArray* place = @[ location[@"uri"], location[@"line"] ];
				if(![seen containsObject:place])
				{
					[seen addObject:place];
					[res addObject:location];
				}
			}
			return res;
		};
		NSArray<NSDictionary*>* uniqueDefinitions = unseen(definitions);
		callback(uniqueDefinitions, unseen(implementations));
	};

	NSString* uri = [NSURL fileURLWithPath:document.path].absoluteString;
	[client requestImplementationForURI:uri line:line character:character completion:^(NSArray<NSDictionary*>* locations){
		implementations = locations;
		if(definitions)
			finish();
	}];
	[client requestDefinitionForURI:uri line:line character:character completion:^(NSArray<NSDictionary*>* locations){
		definitions = locations;
		if(implementations)
			finish();
		else
			dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kImplementationGracePeriod * NSEC_PER_SEC), dispatch_get_main_queue(), finish);
	}];
}

- (void)requestImplementationsForDocument:(OakDocument*)document line:(NSUInteger)line character:(NSUInteger)character completion:(void(^)(NSArray<NSDictionary*>*))callback
{
	LSPClient* client = _documentClients[document.identifier];
	if(!client || !document.path)
		return callback(@[]);
	[client requestImplementationForURI:[NSURL fileURLWithPath:document.path].absoluteString line:line character:character completion:callback];
}

- (void)requestCallersForDocument:(OakDocument*)document line:(NSUInteger)line character:(NSUInteger)character completion:(void(^)(NSArray<NSDictionary*>*))callback
{
	LSPClient* client = _documentClients[document.identifier];
	if(!client || !document.path)
		return callback(@[]);
	[client requestCallersForURI:[NSURL fileURLWithPath:document.path].absoluteString line:line character:character completion:callback];
}

- (BOOL)serverSupportsImplementationsForDocument:(OakDocument*)document { return _documentClients[document.identifier].implementationProvider; }
- (BOOL)serverSupportsCallersForDocument:(OakDocument*)document         { return _documentClients[document.identifier].callHierarchyProvider; }

- (int)requestHoverForDocument:(OakDocument*)document line:(NSUInteger)line character:(NSUInteger)character completion:(void(^)(NSDictionary*))callback
{
	NSUUID* docId = document.identifier;
	LSPClient* client = _documentClients[docId];
	if(!client)
	{
		if(callback)
			callback(nil);
		return 0;
	}

	NSString* path = document.path;
	if(!path)
	{
		if(callback)
			callback(nil);
		return 0;
	}

	NSURL* fileURL = [NSURL fileURLWithPath:path];
	NSString* uri = fileURL.absoluteString;

	return [client requestHoverForURI:uri line:line character:character completion:callback];
}

- (void)cancelRequest:(int)requestId forDocument:(OakDocument*)document
{
	if(requestId == 0)
		return;

	NSUUID* docId = document.identifier;
	LSPClient* client = _documentClients[docId];
	[client cancelRequest:requestId];
}

- (void)requestReferencesForDocument:(OakDocument*)document line:(NSUInteger)line character:(NSUInteger)character completion:(void(^)(NSArray<NSDictionary*>*))callback
{
	NSUUID* docId = document.identifier;
	LSPClient* client = _documentClients[docId];
	if(!client)
	{
		if(callback)
			callback(@[]);
		return;
	}

	NSString* path = document.path;
	if(!path)
	{
		if(callback)
			callback(@[]);
		return;
	}

	NSURL* fileURL = [NSURL fileURLWithPath:path];
	NSString* uri = fileURL.absoluteString;

	[client requestReferencesForURI:uri line:line character:character completion:callback];
}

- (void)requestFormattingForDocument:(OakDocument*)document tabSize:(NSUInteger)tabSize insertSpaces:(BOOL)insertSpaces completion:(void(^)(NSArray<NSDictionary*>*))callback
{
	NSUUID* docId = document.identifier;
	LSPClient* client = _documentClients[docId];
	if(!client || !client.documentFormattingProvider)
	{
		if(callback)
			callback(nil);
		return;
	}

	NSString* path = document.path;
	if(!path)
	{
		if(callback)
			callback(nil);
		return;
	}

	NSURL* fileURL = [NSURL fileURLWithPath:path];
	NSString* uri = fileURL.absoluteString;

	[client requestFormattingForURI:uri tabSize:tabSize insertSpaces:insertSpaces completion:callback];
}

- (void)requestRangeFormattingForDocument:(OakDocument*)document startLine:(NSUInteger)startLine startCharacter:(NSUInteger)startCharacter endLine:(NSUInteger)endLine endCharacter:(NSUInteger)endCharacter tabSize:(NSUInteger)tabSize insertSpaces:(BOOL)insertSpaces completion:(void(^)(NSArray<NSDictionary*>*))callback
{
	NSUUID* docId = document.identifier;
	LSPClient* client = _documentClients[docId];
	if(!client || !client.documentRangeFormattingProvider)
	{
		if(callback)
			callback(nil);
		return;
	}

	NSString* path = document.path;
	if(!path)
	{
		if(callback)
			callback(nil);
		return;
	}

	NSURL* fileURL = [NSURL fileURLWithPath:path];
	NSString* uri = fileURL.absoluteString;

	[client requestRangeFormattingForURI:uri startLine:startLine startCharacter:startCharacter endLine:endLine endCharacter:endCharacter tabSize:tabSize insertSpaces:insertSpaces completion:callback];
}

- (void)resolveCompletionItem:(NSDictionary*)item forDocument:(OakDocument*)document completion:(void(^)(NSDictionary*))callback
{
	NSUUID* docId = document.identifier;
	LSPClient* client = _documentClients[docId];
	if(!client)
	{
		if(callback)
			callback(nil);
		return;
	}

	[client resolveCompletionItem:item completion:^(NSDictionary* resolved) {
		if(callback)
			callback(resolved);
	}];
}

- (BOOL)serverSupportsCompletionResolveForDocument:(OakDocument*)document
{
	NSUUID* docId = document.identifier;
	LSPClient* client = _documentClients[docId];
	return client && client.completionResolveProvider;
}

- (BOOL)serverSupportsFormattingForDocument:(OakDocument*)document
{
	NSUUID* docId = document.identifier;
	LSPClient* client = _documentClients[docId];
	return client && client.documentFormattingProvider;
}

- (BOOL)serverSupportsRangeFormattingForDocument:(OakDocument*)document
{
	NSUUID* docId = document.identifier;
	LSPClient* client = _documentClients[docId];
	return client && client.documentRangeFormattingProvider;
}

- (BOOL)serverSupportsRenameForDocument:(OakDocument*)document
{
	NSUUID* docId = document.identifier;
	LSPClient* client = _documentClients[docId];
	return client && client.renameProvider;
}

- (void)requestPrepareRenameForDocument:(OakDocument*)document line:(NSUInteger)line character:(NSUInteger)character completion:(void(^)(NSDictionary* _Nullable))callback
{
	NSUUID* docId = document.identifier;
	LSPClient* client = _documentClients[docId];
	if(!client)
	{
		if(callback)
			callback(nil);
		return;
	}

	NSString* path = document.path;
	if(!path)
	{
		if(callback)
			callback(nil);
		return;
	}

	NSURL* fileURL = [NSURL fileURLWithPath:path];
	NSString* uri = fileURL.absoluteString;

	[client prepareRenameForURI:uri line:line character:character completion:callback];
}

- (void)requestRenameForDocument:(OakDocument*)document line:(NSUInteger)line character:(NSUInteger)character newName:(NSString*)newName completion:(void(^)(NSDictionary* _Nullable))callback
{
	NSUUID* docId = document.identifier;
	LSPClient* client = _documentClients[docId];
	if(!client)
	{
		if(callback)
			callback(nil);
		return;
	}

	NSString* path = document.path;
	if(!path)
	{
		if(callback)
			callback(nil);
		return;
	}

	NSURL* fileURL = [NSURL fileURLWithPath:path];
	NSString* uri = fileURL.absoluteString;

	[client requestRenameForURI:uri line:line character:character newName:newName completion:callback];
}

- (BOOL)serverSupportsCodeActionsForDocument:(OakDocument*)document
{
	NSUUID* docId = document.identifier;
	LSPClient* client = _documentClients[docId];
	return client && client.codeActionProvider;
}

- (BOOL)serverSupportsCodeActionResolveForDocument:(OakDocument*)document
{
	NSUUID* docId = document.identifier;
	LSPClient* client = _documentClients[docId];
	return client && client.codeActionResolveProvider;
}

- (void)requestCodeActionsForDocument:(OakDocument*)document line:(NSUInteger)line character:(NSUInteger)character endLine:(NSUInteger)endLine endCharacter:(NSUInteger)endCharacter completion:(void(^)(NSArray<NSDictionary*>*))callback
{
	NSUUID* docId = document.identifier;
	LSPClient* client = _documentClients[docId];
	if(!client)
	{
		if(callback) callback(nil);
		return;
	}

	NSString* path = document.path;
	if(!path)
	{
		if(callback) callback(nil);
		return;
	}

	NSURL* fileURL = [NSURL fileURLWithPath:path];
	NSString* uri = fileURL.absoluteString;

	NSArray<NSDictionary*>* diagnostics = [self diagnosticsForDocument:document atLine:line character:character endLine:endLine endCharacter:endCharacter];

	[self flushPendingChangesForDocument:document];
	[client requestCodeActionsForURI:uri line:line character:character endLine:endLine endCharacter:endCharacter diagnostics:diagnostics completion:callback];
}

- (void)resolveCodeAction:(NSDictionary*)codeAction forDocument:(OakDocument*)document completion:(void(^)(NSDictionary*))callback
{
	NSUUID* docId = document.identifier;
	LSPClient* client = _documentClients[docId];
	if(!client)
	{
		if(callback) callback(nil);
		return;
	}
	[client resolveCodeAction:codeAction completion:callback];
}

- (void)executeCommand:(NSString*)command arguments:(NSArray*)arguments forDocument:(OakDocument*)document completion:(void(^)(id))callback
{
	NSUUID* docId = document.identifier;
	LSPClient* client = _documentClients[docId];
	if(!client)
	{
		if(callback) callback(nil);
		return;
	}
	[client executeCommand:command arguments:arguments completion:callback];
}

- (BOOL)hasClientForDocument:(OakDocument*)document
{
	return document && _documentClients[document.identifier] != nil;
}

- (NSDictionary<NSString*, NSNumber*>*)diagnosticCountsForDocument:(OakDocument*)document
{
	NSUInteger errors = 0, warnings = 0, info = 0;
	NSString* path = document.path;
	if(path)
	{
		NSURL* fileURL = [NSURL fileURLWithPath:path];
		NSArray<NSDictionary*>* diags = _diagnosticsByURI[fileURL.absoluteString];
		for(NSDictionary* diag in diags)
		{
			switch([diag[@"severity"] intValue])
			{
				case 1:  errors++;   break;
				case 2:  warnings++; break;
				case 3:
				case 4:  info++;     break;
				default: break;
			}
		}
	}
	return @{ @"errors": @(errors), @"warnings": @(warnings), @"info": @(info) };
}

- (NSArray<NSDictionary*>*)diagnosticsForDocument:(OakDocument*)document
{
	NSString* path = document.path;
	if(!path)
		return @[];

	NSURL* fileURL = [NSURL fileURLWithPath:path];
	return _diagnosticsByURI[fileURL.absoluteString] ?: @[];
}

- (NSDictionary*)diagnosticReportForDocument:(OakDocument*)document
{
	NSAssert(NSThread.isMainThread, @"Capture diagnostics on the main thread");
	NSString* uri = document.path ? [NSURL fileURLWithPath:document.path].absoluteString : nil;
	NSArray* diagnostics = uri ? _diagnosticsByURI[uri] : nil;
	NSString* serverStatus = uri ? ([self serverStatusForDocument:document] ?: @"unavailable") : @"unavailable";
	return @{ @"diagnostics": [diagnostics copy] ?: @[],
	          @"reportId": (uri ? _diagnosticReportIdentifiers[uri] : nil) ?: (id)NSNull.null,
	          @"status": diagnostics ? @"reported" : ([serverStatus isEqual:@"unavailable"] ? @"unavailable" : @"pending"),
	          @"serverStatus": serverStatus,
	          @"pendingChanges": @(_changeTimers[document.identifier] != nil),
	          // LSP diagnostics do not always carry a document version. The
	          // current buffer revision must not be presented as their revision.
	          @"freshness": @"unknown" };
}

- (NSString*)serverStatusForDocument:(OakDocument*)document
{
	LSPClient* client = _documentClients[document.identifier];
	if(!client)
		return nil;
	if(client.initialized && client.indexing)
		return @"indexing";
	if(client.initialized)
		return @"running";
	if(client.running)
		return @"starting";
	return nil;
}

- (NSString*)serverNameForDocument:(OakDocument*)document
{
	return _documentClients[document.identifier].serverName;
}

- (void)restartServerForDocument:(OakDocument*)document
{
	LSPClient* client = _documentClients[document.identifier];
	if(!client)
		return;

	// Collect affected documents and clean up state synchronously
	// so documentDidOpen: can re-register them with a fresh client
	NSMutableArray<OakDocument*>* affectedDocs = [NSMutableArray new];
	for(NSUUID* docId in _documentClients)
	{
		if(_documentClients[docId] == client)
		{
			OakDocument* doc = [OakDocument documentWithIdentifier:docId];
			if(doc && doc.isLoaded)
				[affectedDocs addObject:doc];
		}
	}

	// Remove client from _clients so a new one will be created
	NSString* keyToRemove = [self keyForClient:client];
	if(keyToRemove)
		[_clients removeObjectForKey:keyToRemove];

	// Dissociate documents before shutdown
	for(OakDocument* doc in affectedDocs)
	{
		NSUUID* docId = doc.identifier;
		[_changeTimers[docId] invalidate];
		[_changeTimers removeObjectForKey:docId];
		[_documentClients removeObjectForKey:docId];
		[_documentVersions removeObjectForKey:docId];
		[_openDocuments removeObject:docId];
	}

	// Old process shuts down asynchronously; lspClientDidTerminate: will be a no-op
	[client shutdown];

	// Re-open with fresh client immediately
	for(OakDocument* doc in affectedDocs)
		[self documentDidOpen:doc];

	[NSNotificationCenter.defaultCenter postNotificationName:LSPServerStatusDidChangeNotification object:self];
}

- (void)reindexWorkspaceForDocument:(OakDocument*)document
{
	LSPClient* client = _documentClients[document.identifier];
	if(!client)
		return;

	// Check if server advertises a reindex-like command
	for(NSString* cmd in client.executeCommands)
	{
		NSString* lower = cmd.lowercaseString;
		if([lower containsString:@"reindex"] || [lower containsString:@"index.workspace"] || [lower containsString:@"index-workspace"])
		{
			NSLog(@"[LSP:%@] Re-index: using server command '%@'", client.serverName, cmd);
			[client executeCommand:cmd arguments:nil completion:^(id result) {
				if(!result)
					NSLog(@"[LSP:%@] Re-index command '%@' failed or returned null", client.serverName, cmd);
			}];
			return;
		}
	}
	NSLog(@"[LSP:%@] Re-index: restarting with clearCache", client.serverName);

	// Fallback: restart with clearCache in initializationOptions
	NSString* keyToFlag = [self keyForClient:client];
	if(keyToFlag)
		[_clearCacheKeys addObject:keyToFlag];

	[self restartServerForDocument:document];
}

- (NSArray<NSDictionary*>*)diagnosticsForDocument:(OakDocument*)document atLine:(NSUInteger)line character:(NSUInteger)character endLine:(NSUInteger)endLine endCharacter:(NSUInteger)endCharacter
{
	NSString* path = document.path;
	if(!path)
		return @[];

	NSURL* fileURL = [NSURL fileURLWithPath:path];
	NSString* uri = fileURL.absoluteString;
	NSArray<NSDictionary*>* allDiags = _diagnosticsByURI[uri];
	if(!allDiags)
		return @[];

	NSMutableArray<NSDictionary*>* result = [NSMutableArray array];
	for(NSDictionary* diag in allDiags)
	{
		NSUInteger dLine    = [diag[@"line"] unsignedIntegerValue];
		NSUInteger dEndLine = [diag[@"endLine"] unsignedIntegerValue];

		// Simple line-range overlap check
		if(dEndLine >= line && dLine <= endLine)
			[result addObject:diag];
	}
	return result;
}

#pragma mark - LSPClientDelegate

- (void)lspClient:(LSPClient*)client didReceiveApplyEditRequest:(NSDictionary*)workspaceEdit requestId:(id)requestId
{
	// Applied here, once, whichever views show the files, and always answered.
	dispatch_async(dispatch_get_main_queue(), ^{
		NSString* failureReason;
		BOOL const applied = LSPApplyWorkspaceEdit(workspaceEdit, &failureReason);
		if(requestId)
			[client respondToApplyEdit:requestId applied:applied failureReason:failureReason];
	});
}

- (void)lspClientDidTerminate:(LSPClient*)client
{
	NSLog(@"[LSP:%@] Handling server termination, cleaning up client", client.serverName);

	// Find and remove the dead client from _clients
	NSString* keyToRemove = [self keyForClient:client];
	if(keyToRemove)
		[_clients removeObjectForKey:keyToRemove];

	// Dissociate all documents that were using this client
	NSMutableArray<NSUUID*>* docIdsToRemove = [NSMutableArray new];
	for(NSUUID* docId in _documentClients)
	{
		if(_documentClients[docId] == client)
			[docIdsToRemove addObject:docId];
	}

	for(NSUUID* docId in docIdsToRemove)
	{
		// The crashed server's diagnostics no longer describe the text: clear the
		// cache and the gutter marks, which would otherwise stay indefinitely.
		if(NSString* path = [OakDocument documentWithIdentifier:docId].path)
			[self lspClient:client didReceiveDiagnostics:@[] forDocumentURI:[NSURL fileURLWithPath:path].absoluteString];

		[_changeTimers[docId] invalidate];
		[_changeTimers removeObjectForKey:docId];
		[_documentClients removeObjectForKey:docId];
		[_documentVersions removeObjectForKey:docId];
		[_openDocuments removeObject:docId];
	}

	[NSNotificationCenter.defaultCenter postNotificationName:LSPServerStatusDidChangeNotification object:self];
}

- (void)lspClient:(LSPClient*)client didReceiveDiagnostics:(NSArray<NSDictionary*>*)diagnostics forDocumentURI:(NSString*)uri
{
	// Cache full diagnostics for codeAction requests
	_diagnosticsByURI[uri] = [diagnostics copy];
	_diagnosticReportIdentifiers[uri] = NSUUID.UUID.UUIDString;

	NSURL* url = [NSURL URLWithString:uri];
	NSString* filePath = url.path;
	if(!filePath)
		return;

	OakDocument* doc = [OakDocument documentWithPath:filePath];
	if(!doc || !doc.isLoaded)
		return;

	[doc removeAllMarksOfType:@"error"];
	[doc removeAllMarksOfType:@"warning"];
	[doc removeAllMarksOfType:@"note"];

	for(NSDictionary* diag in diagnostics)
	{
		NSNumber* severity = diag[@"severity"];
		NSString* message  = diag[@"message"];
		NSNumber* line     = diag[@"line"];

		if(!message || !line)
			continue;

		NSString* markType;
		switch(severity.intValue)
		{
			case 1:  markType = @"error";   break;
			case 2:  markType = @"warning"; break;
			default: markType = @"note";    break;
		}

		text::pos_t pos(line.unsignedIntegerValue, 0);
		[doc setMarkOfType:markType atPosition:pos content:message];
	}

	[NSNotificationCenter.defaultCenter postNotificationName:LSPDiagnosticsDidChangeNotification object:self userInfo:@{ @"uri": uri }];
}

- (NSSet<NSString*>*)lspClientOpenDocumentPaths:(LSPClient*)client
{
	NSMutableSet<NSString*>* paths = [NSMutableSet new];
	for(NSUUID* docId in _openDocuments)
	{
		if(_documentClients[docId] != client)
			continue;

		OakDocument* doc = [OakDocument documentWithIdentifier:docId];
		if(doc.path)
			[paths addObject:doc.path];
	}
	return paths;
}
@end
