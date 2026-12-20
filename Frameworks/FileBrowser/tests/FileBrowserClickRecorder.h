#import "../src/FileBrowserViewController.h"
#import "../src/FileItem.h"
#import "../src/FileBrowserOutlineView.h"

// Stands in for the window, and for the applications that binary files open in.
@interface FileBrowserClickRecorder : NSObject <FileBrowserDelegate>
@property (nonatomic, readonly) NSMutableArray<NSString*>* log; // e.g. “other: a.txt b.txt”
@end

@implementation FileBrowserClickRecorder
- (instancetype)init
{
	if(self = [super init])
		_log = [NSMutableArray array];
	return self;
}

- (void)record:(NSString*)what URLs:(NSArray<NSURL*>*)urls
{
	[_log addObject:[NSString stringWithFormat:@"%@: %@", what, [[urls valueForKey:@"lastPathComponent"] componentsJoinedByString:@" "]]];
}

- (void)fileBrowser:(FileBrowserViewController*)fileBrowser openURLs:(NSArray*)someURLs            { [self record:@"active" URLs:someURLs]; }
- (void)fileBrowser:(FileBrowserViewController*)fileBrowser openURLsInOtherPane:(NSArray*)someURLs { [self record:@"other" URLs:someURLs]; }
- (void)fileBrowser:(FileBrowserViewController*)fileBrowser closeURL:(NSURL*)anURL                 { }
@end

@interface FileBrowserViewController (ClickTests) <NSMenuDelegate, NSMenuItemValidation>
@end

// The row of a click is known only while the table view handles a real event.
@interface ClickTestOutlineView : FileBrowserOutlineView
@property (nonatomic) NSInteger testClickedRow;
@end

static NSInteger ClickTestRow = -1;

@implementation ClickTestOutlineView
- (NSInteger)testClickedRow              { return ClickTestRow; }
- (void)setTestClickedRow:(NSInteger)row { ClickTestRow = row; }
- (NSInteger)clickedRow                  { return ClickTestRow; }
@end
