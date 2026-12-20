#import <BundlesManager/VSCodeExtensionRegistry.h>

typedef NS_ENUM(NSUInteger, ExtensionSearchState) {
	ExtensionSearchStateIdle,      // there is no text
	ExtensionSearchStateSearching, // also while waiting for the user to finish typing
	ExtensionSearchStateResults,   // can be none
	ExtensionSearchStateFailed,
};

// Searches a registry while the user types. Results are always for the present text.
@interface ExtensionSearch : NSObject
- (instancetype)initWithRegistry:(id <VSCodeExtensionRegistry>)registry;
@property (nonatomic) NSTimeInterval delay;     // without typing before a request is made
@property (nonatomic, copy) void(^didChange)(); // any of the read-only properties

@property (nonatomic) NSString* text;           // an empty one makes no request, and cancels
@property (nonatomic, readonly) ExtensionSearchState state;
@property (nonatomic, readonly) NSArray<VSCodeRegistryExtension*>* results;
@property (nonatomic, readonly) NSError* error; // when failed, or when loading more did
@property (nonatomic, readonly, getter = isLoadingMore) BOOL loadingMore;
@property (nonatomic, readonly) BOOL hasMore;

- (void)loadMore; // does nothing when there is no more, or when it failed before
- (void)retry;    // what failed
@end
