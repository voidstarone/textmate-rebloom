#import "OakTextView.h"
#import <oak/debug.h>

@class OakDocument;

@interface OakDocumentView : NSView
@property (nonatomic, readonly) OakTextView* textView;
@property (nonatomic) OakDocument* document;
@property (nonatomic) BOOL hideStatusBar;
@property (nonatomic) BOOL showsLineNumbers;
- (IBAction)toggleLineNumbers:(id)sender;
@property (nonatomic) BOOL showsBookmarks;
- (IBAction)toggleBookmarks:(id)sender;
@property (nonatomic) BOOL showsFoldingArrows;
- (IBAction)toggleFoldingArrows:(id)sender;
@property (nonatomic) BOOL showsBreakpoints; // the gutter column is also there when the document has any
- (IBAction)toggleBreakpoints:(id)sender;    // the user’s choice of the column, over the above
- (IBAction)toggleBreakpoint:(id)sender;     // on the line of the caret
- (CGFloat)widthForColumns:(NSUInteger)columns; // including the gutter and scroller

- (void)addAuxiliaryView:(NSView*)aView atEdge:(NSRectEdge)anEdge;
- (void)removeAuxiliaryView:(NSView*)aView;

- (IBAction)showSymbolChooser:(id)sender;

- (void)updateCursorLine:(NSUInteger)line;
- (void)invalidateCodeActionProbe;
@end
