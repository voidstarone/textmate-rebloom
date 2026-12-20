#import "ExtensionSearch.h"

@interface ExtensionSearch ()
{
	id <VSCodeExtensionRegistry> _registry;
	NSProgress* _request;
	NSUInteger _generation; // what comes for an older one is ignored
	NSUInteger _nextOffset;
	NSArray<VSCodeRegistryExtension*>* _results;
}
@end

@implementation ExtensionSearch
- (instancetype)initWithRegistry:(id <VSCodeExtensionRegistry>)registry
{
	if(self = [super init])
	{
		_registry   = registry;
		_delay      = 0.35;
		_text       = @"";
		_results    = @[ ];
		_nextOffset = NSNotFound;
	}
	return self;
}

- (void)dealloc
{
	[_request cancel];
}

- (void)notify
{
	if(_didChange)
		_didChange();
}

- (BOOL)hasMore { return _nextOffset != NSNotFound; }

- (void)setText:(NSString*)text
{
	text = [text ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
	if([_text isEqualToString:text])
		return;
	_text = text;
	[self startAfterDelay:_delay];
}

- (void)startAfterDelay:(NSTimeInterval)delay
{
	NSUInteger const generation = ++_generation;
	[_request cancel];
	_request     = nil;
	_results     = @[ ];
	_error       = nil;
	_loadingMore = NO;
	_nextOffset  = NSNotFound;
	_state       = _text.length ? ExtensionSearchStateSearching : ExtensionSearchStateIdle;

	if(_text.length)
	{
		__weak ExtensionSearch* weakSelf = self;
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
			ExtensionSearch* search = weakSelf;
			if(search && search->_generation == generation)
				[search requestFrom:0];
		});
	}
	[self notify];
}

- (void)requestFrom:(NSUInteger)offset
{
	NSUInteger const generation = _generation;
	__weak ExtensionSearch* weakSelf = self;
	_request = [_registry searchFor:_text offset:offset completionHandler:^(VSCodeRegistryPage* page, NSError* error){
		ExtensionSearch* search = weakSelf;
		if(search && search->_generation == generation)
			[search didReceivePage:page error:error];
	}];
}

- (void)didReceivePage:(VSCodeRegistryPage*)page error:(NSError*)error
{
	_request     = nil;
	_loadingMore = NO;
	_error       = error;
	if(page)
	{
		// The same can be in two pages if the registry changed in between
		NSMutableSet* known    = [NSMutableSet setWithArray:[_results valueForKeyPath:@"installedIdentifier"]];
		NSMutableArray* added  = [NSMutableArray array];
		for(VSCodeRegistryExtension* extension in page.extensions)
		{
			NSString* key = extension.installedIdentifier;
			if(![known containsObject:key])
				[added addObject:extension];
			[known addObject:key];
		}
		_results    = [_results arrayByAddingObjectsFromArray:added];
		_nextOffset = page.nextOffset;
		_state      = ExtensionSearchStateResults;
	}
	else if(_state == ExtensionSearchStateSearching)
	{
		_state = ExtensionSearchStateFailed;
	}
	[self notify];
}

- (void)loadMore
{
	if(_state != ExtensionSearchStateResults || _loadingMore || _error || !self.hasMore)
		return;
	_loadingMore = YES;
	[self requestFrom:_nextOffset];
	[self notify];
}

- (void)retry
{
	if(_state == ExtensionSearchStateFailed)
	{
		[self startAfterDelay:0];
	}
	else if(_error)
	{
		_error = nil;
		[self loadMore];
	}
}
@end
