#import "OakDocument.h"
#import <undo/undo.h> // ng::buffer_t and ng::undo_manager_t types

@class OakDocumentEditor;

@interface OakDocument (Private)
- (instancetype)initWithPath:(NSString*)aPath;

@property (nonatomic) NSUInteger  untitledCount;
@property (nonatomic) NSString*   folded;

// With the document in two editor panes: the one the user works in. It is first
// in documentEditors, and so gives and gets undo selections and command output.
- (void)activateDocumentEditor:(OakDocumentEditor*)anEditor;

- (ng::buffer_t&)buffer;
- (ng::undo_manager_t&)undoManager;

- (BOOL)performReplacements:(std::multimap<std::pair<size_t, size_t>, std::string> const&)someReplacements checksum:(uint32_t)crc32;
@end
