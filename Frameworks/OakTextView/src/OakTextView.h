#import "GutterView.h"
#import <selection/types.h>
#import <OakAppKit/OakView.h>
#import <theme/theme.h>
#import <command/parser.h>
#import <oak/debug.h>

extern NSNotificationName const OakTextViewThemeDidChangeNotification;

extern int32_t const NSWrapColumnWindowWidth;
extern int32_t const NSWrapColumnAskUser;
extern NSString* const kUserDefaultsWrapColumnPresetsKey;

@class OakDocument;
@class OakTextView;

namespace bundles { struct item_t; typedef std::shared_ptr<item_t> item_ptr; }

enum folding_state_t { kFoldingNone, kFoldingTop, kFoldingCollapsed, kFoldingBottom };

enum OTVFontSmoothing : NSUInteger
{
	OTVFontSmoothingDisabled             = 0,
	OTVFontSmoothingEnabled              = 1,
	OTVFontSmoothingDisabledForDark      = 2,
	OTVFontSmoothingDisabledForDarkHiDPI = 3,
};

@protocol OakTextViewDelegate <NSObject>
@optional
// Return YES to consume a Command-click for scope inspection.
- (BOOL)textView:(OakTextView*)textView inspectScope:(NSString*)scope;
// The text view got keyboard focus.
- (void)textViewDidBecomeFirstResponder:(OakTextView*)textView;
// NO for the pane the user is not working in: it leaves save callbacks and format
// on save alone, as for any document that is not the selected one. Default is YES.
- (BOOL)textViewIsActivePane:(OakTextView*)textView;
// Show the document in the pane beside textView, opening that pane if necessary.
- (void)textView:(OakTextView*)textView showDocumentInOtherPane:(OakDocument*)document andSelect:(NSString*)selection;
- (NSString*)scopeAttributes;
- (std::map<std::string, std::string>)variables;
@end

@interface OakTextView : OakView <NSAccessibilityNavigableStaticText, NSStandardKeyBindingResponding>
@property (nonatomic) OakDocument* document;
@property (nonatomic) NSString* themeUUID;

@property (nonatomic, weak) id <OakTextViewDelegate>        delegate;
@property (nonatomic) theme_ptr                             theme;
@property (nonatomic) NSCursor*                             ibeamCursor;
@property (nonatomic) NSFont*                               font;
@property (nonatomic) CGFloat                               fontScaleFactor;
- (CGFloat)widthForColumns:(NSUInteger)columns; // of text, with margins
@property (nonatomic) BOOL                                  antiAlias;
@property (nonatomic) OTVFontSmoothing                      fontSmoothing;
@property (nonatomic) NSUInteger                            tabSize;
@property (nonatomic) BOOL                                  showInvisibles;
@property (nonatomic) BOOL                                  softWrap;
@property (nonatomic) BOOL                                  scrollPastEnd;
@property (nonatomic) BOOL                                  softTabs;

@property (nonatomic, readonly) BOOL                        hasMultiLineSelection;
@property (nonatomic, readonly) BOOL                        hasSelection;
@property (nonatomic) NSString*                             selectionString;
- (void)ensureSelectionIsInVisibleArea:(id)sender;
@property (nonatomic, readonly) NSString*                   symbol;

@property (nonatomic, getter = isRecordingMacro) BOOL       recordingMacro;

- (GVLineRecord)lineRecordForPosition:(CGFloat)yPos;
- (GVLineRecord)lineFragmentForLine:(NSUInteger)aLine column:(NSUInteger)aColumn;

- (BOOL)filterDocumentThroughCommand:(NSString*)commandString input:(input::type)inputUnit output:(output::type)outputUnit;

- (NSPoint)positionForWindowUnderCaret;
- (scope::context_t)scopeContext;
- (folding_state_t)foldingStateForLine:(NSUInteger)lineNumber;

// Raw byte coordinates in editor order, capped at 129 (128 plus truncation sentinel).
- (ng::ranges_t)editorContextByteRanges;
- (NSUInteger)editorContextCaretByteOffset;

- (void)updateDocumentMetadata;
- (void)documentDidChangeInOtherPane;

- (IBAction)toggleColumnSelection:(id)sender;
- (IBAction)toggleMacroRecording:(id)sender;
- (IBAction)toggleFoldingAtLine:(NSUInteger)lineNumber recursive:(BOOL)flag;
- (IBAction)toggleShowInvisibles:(id)sender;
- (IBAction)toggleScrollPastEnd:(id)sender;
- (IBAction)toggleInlineDiagnostics:(id)sender;

- (IBAction)saveScratchMacro:(id)sender;

- (void)performBundleItem:(bundles::item_ptr)anItem;
- (void)updateEnvironment:(std::map<std::string, std::string>&)res;

@end
