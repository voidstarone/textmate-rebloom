#import "OakTextView_Private.h"
#import "OakTextView_LSPUtilities.h"
#import "OakDocumentView.h"
#import <lsp/LSPManager.h>
#import <lsp/LSPClient.h>
#import <lsp/LSPWorkspaceEdit.h>
#import <Preferences/Keys.h>
#import <os/log.h>

@implementation OakTextView (LSP)

// R4: Unified lazy accessor for the shared theme environment
- (OakThemeEnvironment*)lspTheme
{
	if(!_lspTheme)
	{
		_lspTheme = [[OakThemeEnvironment alloc] init];
		NSFont* f = self.font ?: [NSFont userFixedPitchFontOfSize:12];
		[_lspTheme applyTheme:@{
			@"fontName": f.fontName,
			@"fontSize": @(f.pointSize),
		}];
	}
	return _lspTheme;
}

// Leaves out places matching lspDefinitionExcludePattern (.tm_properties), and the
// clicked line itself, unless nothing else remains.
- (NSArray<NSDictionary*>*)definitionCandidates:(NSArray<NSDictionary*>*)locations fromLine:(NSUInteger)line
{
	std::string const pattern = settings_for_path(to_s(self.document.path), to_s(self.document.fileType), to_s(self.document.directory)).get(kSettingsLSPDefinitionExcludePatternKey, "");
	if(!pattern.empty())
	{
		if(NSRegularExpression* regex = [NSRegularExpression regularExpressionWithPattern:to_ns(pattern) options:0 error:nil])
		{
			NSArray* included = [locations filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary* location, NSDictionary*){
				NSString* uri = location[@"uri"];
				return ![regex firstMatchInString:uri options:0 range:NSMakeRange(0, uri.length)];
			}]];
			locations = included.count ? included : locations;
		}
		else
		{
			[self showToolTip:[NSString stringWithFormat:@"Invalid lspDefinitionExcludePattern: %@", to_ns(pattern)]];
		}
	}

	NSString* path = self.document.path;
	NSArray* elsewhere = [locations filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary* location, NSDictionary*){
		return [location[@"line"] unsignedIntegerValue] != line || ![[NSURL URLWithString:location[@"uri"]].path isEqualToString:path];
	}]];
	return elsewhere.count ? elsewhere : locations;
}

// ========================
// = LSP Go to Definition =
// ========================

- (void)lspGoToDefinition:(id)sender
{
	if(documentView)
		[self goToDefinitionAtIndex:documentView->ranges().last().last.index inOtherPane:NO notFound:@"No definition found."];
}

- (void)lspGoToDefinitionInOtherPane:(id)sender
{
	if(documentView)
		[self goToDefinitionAtIndex:documentView->ranges().last().last.index inOtherPane:YES notFound:@"No definition found."];
}

- (void)lspGoToImplementation:(id)sender
{
	OakDocument* doc = self.document;
	if(!documentView || !doc)
		return;

	size_t const index = documentView->ranges().last().last.index;
	lsp_position_t pos = lspPosition(*documentView, index);
	[[LSPManager sharedManager] flushPendingChangesForDocument:doc];

	__weak OakTextView* weakSelf = self;
	[[LSPManager sharedManager] requestImplementationsForDocument:doc line:pos.line character:pos.character completion:^(NSArray<NSDictionary*>* implementations) {
		OakTextView* strongSelf = weakSelf;
		if(strongSelf.window && strongSelf.document == doc)
			[strongSelf showDefinitions:@[ ] implementations:implementations fromLine:pos.line atIndex:index inOtherPane:NO notFound:@"No implementation found."];
	}];
}

- (void)goToDefinitionAtIndex:(size_t)index inOtherPane:(BOOL)otherPane
{
	[self goToDefinitionAtIndex:index inOtherPane:otherPane notFound:nil];
}

// Definitions include implementations. A click passes no notFound message, as it
// may be on anything.
- (void)goToDefinitionAtIndex:(size_t)index inOtherPane:(BOOL)otherPane notFound:(NSString*)message
{
	OakDocument* doc = self.document;
	if(!documentView || !doc)
		return;

	lsp_position_t pos = lspPosition(*documentView, index);
	[[LSPManager sharedManager] flushPendingChangesForDocument:doc];

	__weak OakTextView* weakSelf = self;
	[[LSPManager sharedManager] requestDefinitionsAndImplementationsForDocument:doc line:pos.line character:pos.character completion:^(NSArray<NSDictionary*>* definitions, NSArray<NSDictionary*>* implementations) {
		OakTextView* strongSelf = weakSelf;
		if(strongSelf.window && strongSelf.document == doc)
			[strongSelf showDefinitions:definitions implementations:implementations fromLine:pos.line atIndex:index inOtherPane:otherPane notFound:message];
	}];
}

// Goes to the only place there is, or shows a menu if there are several.
- (void)showDefinitions:(NSArray<NSDictionary*>*)definitions implementations:(NSArray<NSDictionary*>*)implementations fromLine:(NSUInteger)line atIndex:(size_t)index inOtherPane:(BOOL)otherPane notFound:(NSString*)message
{
	NSArray<NSDictionary*>* candidates = [self definitionCandidates:[definitions arrayByAddingObjectsFromArray:implementations] fromLine:line];
	if(candidates.count > 1)
		[self showDefinitionMenuForLocations:candidates implementations:implementations atIndex:index inOtherPane:otherPane];
	else if(candidates.count == 1 && [self isLocation:candidates.firstObject ofWordAtIndex:index])
		[self showReferencesAtIndex:index inOtherPane:otherPane]; // already at the definition
	else if(candidates.count == 1)
		[self showDefinition:candidates.firstObject inOtherPane:otherPane];
	else if(message)
		[self showToolTip:message];
}

- (BOOL)isLocation:(NSDictionary*)location ofWordAtIndex:(size_t)index
{
	if(!documentView || index > documentView->size() || ![[NSURL URLWithString:location[@"uri"]].path isEqualToString:self.document.path])
		return NO;

	lsp_position_t const word = lspPosition(*documentView, ng::extend(*documentView, ng::index_t(index), kSelectionExtendToWord).last().min().index);
	return [location[@"line"] unsignedIntegerValue] == word.line && [location[@"character"] unsignedIntegerValue] == word.character;
}

- (void)showDefinition:(NSDictionary*)location inOtherPane:(BOOL)otherPane
{
	NSString* filePath = [NSURL URLWithString:location[@"uri"]].path;
	if(!filePath)
		return;

	text::range_t selection(lspPositionInFile(filePath, [location[@"line"] unsignedIntegerValue], [location[@"character"] unsignedIntegerValue]));
	[self showFile:filePath andSelect:selection inOtherPane:otherPane];
}

- (void)showFile:(NSString*)filePath andSelect:(text::range_t const&)selection inOtherPane:(BOOL)otherPane
{
	OakDocument* targetDoc = [OakDocumentController.sharedInstance documentWithPath:filePath];

	id <OakTextViewDelegate> delegate = self.delegate;
	if(otherPane && [delegate respondsToSelector:@selector(textView:showDocumentInOtherPane:andSelect:)])
			[delegate textView:self showDocumentInOtherPane:targetDoc andSelect:to_ns(selection)];
	else	[OakDocumentController.sharedInstance showDocument:targetDoc andSelect:selection inProject:nil bringToFront:YES];
}

- (void)showDefinitionMenuForLocations:(NSArray<NSDictionary*>*)locations implementations:(NSArray<NSDictionary*>*)implementations atIndex:(size_t)index inOtherPane:(BOOL)otherPane
{
	NSMenu* menu = [[NSMenu alloc] initWithTitle:@"Definitions"];
	menu.autoenablesItems = NO;

	NSMutableDictionary<NSString*, NSArray<NSString*>*>* linesByPath = [NSMutableDictionary dictionary];
	NSUInteger number = 0;
	NSString* currentSection = nil;
	for(NSDictionary* location in locations)
	{
		NSString* section = [implementations containsObject:location] ? @"Implementations" : @"Definitions";
		if(![section isEqualToString:currentSection])
			[menu addItem:[NSMenuItem sectionHeaderWithTitle:currentSection = section]];

		NSString* path = [NSURL URLWithString:location[@"uri"]].path ?: @"";
		if(!linesByPath[path])
		{
			OakDocument* doc  = [OakDocumentController.sharedInstance documentWithPath:path];
			NSString* content = doc.isLoaded ? doc.content : [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
			linesByPath[path] = [content ?: @"" componentsSeparatedByString:@"\n"];
		}

		NSUInteger const line = [location[@"line"] unsignedIntegerValue];
		NSString* text  = line < linesByPath[path].count ? [linesByPath[path][line] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] : @"";
		NSString* title = [NSString stringWithFormat:@"%@:%lu", path.lastPathComponent, (unsigned long)line + 1];
		if(text.length > 80)
			text = [[text substringToIndex:[text rangeOfComposedCharacterSequenceAtIndex:80].location] stringByAppendingString:@"…"];
		if(text.length)
			title = [title stringByAppendingFormat:@" — %@", text];

		// The first ten are picked by pressing 1-9 and 0.
		NSString* key = ++number <= 10 ? [NSString stringWithFormat:@"%lu", (unsigned long)number % 10] : @"";
		NSMenuItem* item = [menu addItemWithTitle:title action:@selector(takeDefinitionFrom:) keyEquivalent:key];
		item.keyEquivalentModifierMask = 0;
		item.target            = self;
		item.toolTip           = path;
		item.representedObject = @{ @"location": location, @"inOtherPane": @(otherPane) };
	}

	CGRect const rect = documentView->rect_at_index(std::min(index, documentView->size()));
	[menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(NSMinX(rect), NSMaxY(rect)) inView:self];
}

- (void)takeDefinitionFrom:(NSMenuItem*)sender
{
	[self showDefinition:sender.representedObject[@"location"] inOtherPane:[sender.representedObject[@"inOtherPane"] boolValue]];
}

// =======================
// = Symbol Context Menu =
// =======================

// The symbol part of the context menu, after Xcode’s. The commands act at the
// caret. Unsupported ones are disabled by validateMenuItem:.
- (NSArray<NSMenuItem*>*)symbolMenuItems
{
	static struct { NSString* title; SEL action; } const items[] =
	{
		{ @"Jump to Definition",               @selector(lspGoToDefinition:)            },
		{ @"Jump to Definition in Other Pane", @selector(lspGoToDefinitionInOtherPane:) },
		{ @"Jump to Implementation",           @selector(lspGoToImplementation:)        },
		{ nil,                                 nil                                      },
		{ @"Find References",                  @selector(lspFindReferences:)            },
		{ @"Show Callers",                     @selector(lspShowCallers:)               },
		{ @"Show Quick Help",                  @selector(lspShowHoverInfo:)             },
		{ nil,                                 nil                                      },
	};

	NSMutableArray<NSMenuItem*>* res = [NSMutableArray array];
	for(auto const& item : items)
	{
		[res addObject:item.title ? [[NSMenuItem alloc] initWithTitle:item.title action:item.action keyEquivalent:@""] : NSMenuItem.separatorItem];
		res.lastObject.target = item.title ? self : nil;
	}

	NSMenu* refactorMenu = [[NSMenu alloc] initWithTitle:@"Refactor"];
	[refactorMenu addItemWithTitle:@"Rename…" action:@selector(lspRename:) keyEquivalent:@""].target = self;
	[refactorMenu addItemWithTitle:@"Code Actions…" action:@selector(lspCodeActions:) keyEquivalent:@""].target = self;

	NSMenuItem* refactorItem = [[NSMenuItem alloc] initWithTitle:@"Refactor" action:nil keyEquivalent:@""];
	refactorItem.submenu = refactorMenu;
	[res addObjectsFromArray:@[ refactorItem, NSMenuItem.separatorItem ]];
	return res;
}

// ==================
// = LSP References =
// ==================

- (void)lspFindReferences:(id)sender
{
	if(!documentView)
		return;

	[self showUsesAtIndex:documentView->ranges().last().last.index inOtherPane:NO request:^(OakDocument* doc, lsp_position_t pos, void(^completion)(NSArray<NSDictionary*>*)) {
		[[LSPManager sharedManager] requestReferencesForDocument:doc line:pos.line character:pos.character completion:completion];
	} notFound:@"No references found."];
}

// All references but the one at the index itself.
- (void)showReferencesAtIndex:(size_t)index inOtherPane:(BOOL)otherPane
{
	__weak OakTextView* weakSelf = self;
	[self showUsesAtIndex:index inOtherPane:otherPane request:^(OakDocument* doc, lsp_position_t pos, void(^completion)(NSArray<NSDictionary*>*)) {
		[[LSPManager sharedManager] requestReferencesForDocument:doc line:pos.line character:pos.character completion:^(NSArray<NSDictionary*>* locations) {
			completion([locations filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary* location, NSDictionary*){
				return ![weakSelf isLocation:location ofWordAtIndex:index];
			}]]);
		}];
	} notFound:@"No other references found."];
}

- (void)lspShowCallers:(id)sender
{
	if(!documentView)
		return;

	[self showUsesAtIndex:documentView->ranges().last().last.index inOtherPane:NO request:^(OakDocument* doc, lsp_position_t pos, void(^completion)(NSArray<NSDictionary*>*)) {
		[[LSPManager sharedManager] requestCallersForDocument:doc line:pos.line character:pos.character completion:completion];
	} notFound:@"No callers found."];
}

// Goes to the only use of the symbol at the index, or lists them in a panel.
- (void)showUsesAtIndex:(size_t)caret inOtherPane:(BOOL)otherPane request:(void(^)(OakDocument* doc, lsp_position_t pos, void(^completion)(NSArray<NSDictionary*>*)))request notFound:(NSString*)message
{
	if(!documentView)
		return;

	lsp_position_t pos = lspPosition(*documentView, caret);

	OakDocument* doc = self.document;
	if(!doc)
		return;

	std::string const buf = documentView->substr();
	size_t wordStart = caret, wordEnd = caret;
	while(wordStart > 0 && (isalnum(buf[wordStart - 1]) || buf[wordStart - 1] == '_'))
		--wordStart;
	while(wordEnd < buf.size() && (isalnum(buf[wordEnd]) || buf[wordEnd] == '_'))
		++wordEnd;
	NSString* symbolName = to_ns(buf.substr(wordStart, wordEnd - wordStart));

	NSString* docPath = doc.path;
	NSString* baseDir = docPath ? [docPath stringByDeletingLastPathComponent] : nil;

	[[LSPManager sharedManager] flushPendingChangesForDocument:doc];

	__weak OakTextView* weakSelf = self;
	request(doc, pos, ^(NSArray<NSDictionary*>* locations) {
			OakTextView* strongSelf = weakSelf;
			if(!strongSelf)
				return;

			if(locations.count == 0)
				return [strongSelf showToolTip:message];

			if(locations.count == 1)
				return [strongSelf showDefinition:locations.firstObject inOtherPane:otherPane];

			NSMutableArray<OakReferenceItem*>* items = [NSMutableArray arrayWithCapacity:locations.count];
			NSMutableDictionary<NSString*, NSArray<NSString*>*>* fileLines = [NSMutableDictionary new];

			for(NSDictionary* loc in locations)
			{
				NSString* uri = loc[@"uri"];
				NSURL* url = [NSURL URLWithString:uri];
				NSString* filePath = url.path;
				if(!filePath)
					continue;

				NSUInteger line = [loc[@"line"] unsignedIntegerValue];
				NSUInteger character = [loc[@"character"] unsignedIntegerValue];

				NSString* displayPath = filePath;
				if(baseDir && [filePath hasPrefix:baseDir])
					displayPath = [filePath substringFromIndex:baseDir.length + 1];

				NSArray<NSString*>* lines = fileLines[filePath];
				if(!lines)
				{
					NSString* fileContent = [NSString stringWithContentsOfFile:filePath encoding:NSUTF8StringEncoding error:nil];
					fileContent = [fileContent stringByReplacingOccurrencesOfString:@"\r" withString:@""];
					lines = fileContent ? [fileContent componentsSeparatedByString:@"\n"] : @[];
					fileLines[filePath] = lines;
				}

				NSString* lineContent = @"";
				if(line < lines.count)
				{
					lineContent = [lines[line] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
				}

				OakReferenceItem* item = [[OakReferenceItem alloc]
					initWithFilePath:filePath
					     displayPath:displayPath
					            line:line
					          column:line < lines.count ? lspByteColumn(lines[line], character) : 0
					         content:lineContent];
				[items addObject:item];
			}

			if(!strongSelf->_lspReferencesPanel)
			{
				strongSelf->_lspReferencesPanel = [[OakReferencesPanel alloc] initWithTheme:[strongSelf lspTheme]];
				strongSelf->_lspReferencesPanel.delegate = (id<OakReferencesPanelDelegate>)strongSelf;
			}

			strongSelf->_lspReferencesInOtherPane = otherPane;
			[strongSelf->_lspReferencesPanel showIn:strongSelf items:items symbol:symbolName ?: @"symbol"];
		});
}

- (void)referencesPanel:(OakReferencesPanel*)panel didSelectItem:(OakReferenceItem*)item
{
	[self showFile:item.filePath andSelect:text::range_t(text::pos_t(item.line, item.column)) inOtherPane:_lspReferencesInOtherPane];
}

- (void)referencesPanelDidClose:(OakReferencesPanel*)panel
{
}

// ==============
// = LSP Rename =
// ==============

- (void)lspRename:(id)sender
{
	if(!documentView)
		return;

	OakDocument* doc = self.document;
	if(!doc)
		return;

	LSPManager* lsp = [LSPManager sharedManager];
	if(![lsp serverSupportsRenameForDocument:doc])
	{
		NSBeep();
		return;
	}

	size_t caret = documentView->ranges().last().last.index;
	lsp_position_t pos = lspPosition(*documentView, caret);

	std::string const buf = documentView->substr();
	size_t wordStart = caret, wordEnd = caret;
	while(wordStart > 0 && (isalnum(buf[wordStart - 1]) || buf[wordStart - 1] == '_'))
		--wordStart;
	while(wordEnd < buf.size() && (isalnum(buf[wordEnd]) || buf[wordEnd] == '_'))
		++wordEnd;
	NSString* fallbackName = to_ns(buf.substr(wordStart, wordEnd - wordStart));

	if(fallbackName.length == 0)
	{
		NSBeep();
		return;
	}

	_renameCaret = caret;
	_renameLine      = pos.line;
	_renameCharacter = pos.character;

	[lsp flushPendingChangesForDocument:doc];

	__weak OakTextView* weakSelf = self;

	[lsp requestPrepareRenameForDocument:doc line:pos.line character:pos.character completion:^(NSDictionary* result) {
		OakTextView* strongSelf = weakSelf;
		if(!strongSelf || !strongSelf->documentView)
			return;

		NSString* placeholder = fallbackName;

		if(result)
		{
			if(result[@"placeholder"])
				placeholder = result[@"placeholder"];
			else if(result[@"start"] && result[@"end"])
			{
				NSDictionary* start = result[@"start"];
				NSDictionary* end = result[@"end"];
				size_t startIdx = lspPositionToOffset(*strongSelf->documentView, [start[@"line"] integerValue], [start[@"character"] integerValue]);
				size_t endIdx = lspPositionToOffset(*strongSelf->documentView, [end[@"line"] integerValue], [end[@"character"] integerValue]);
				std::string const freshBuf = strongSelf->documentView->substr();
				if(startIdx < endIdx && endIdx <= freshBuf.size())
					placeholder = to_ns(freshBuf.substr(startIdx, endIdx - startIdx));
			}
			else if(result[@"range"] && !result[@"placeholder"])
			{
				NSDictionary* range = result[@"range"];
				NSDictionary* start = range[@"start"];
				NSDictionary* end = range[@"end"];
				if(start && end)
				{
					size_t startIdx = lspPositionToOffset(*strongSelf->documentView, [start[@"line"] integerValue], [start[@"character"] integerValue]);
					size_t endIdx = lspPositionToOffset(*strongSelf->documentView, [end[@"line"] integerValue], [end[@"character"] integerValue]);
					std::string const freshBuf = strongSelf->documentView->substr();
					if(startIdx < endIdx && endIdx <= freshBuf.size())
						placeholder = to_ns(freshBuf.substr(startIdx, endIdx - startIdx));
				}
			}
		}
		else
		{
			NSBeep();
			return;
		}

		strongSelf->_pendingRenameOldName = placeholder;
		[strongSelf showRenameFieldWithPlaceholder:placeholder];
	}];
}

- (void)showRenameFieldWithPlaceholder:(NSString*)placeholder
{
	OakThemeEnvironment* theme = [self lspTheme];

	if(!_lspRenameField)
	{
		_lspRenameField = [[OakRenameField alloc] initWithTheme:theme];
		_lspRenameField.delegate = (id<OakRenameFieldDelegate>)self;
	}

	NSPoint caretPoint = [self positionForWindowUnderCaret];
	[_lspRenameField showIn:self at:caretPoint placeholder:placeholder];
}

- (void)renameField:(OakRenameField*)field didConfirmWithName:(NSString*)newName
{
	if(!documentView)
		return;

	if([newName isEqualToString:_pendingRenameOldName])
		return;

	OakDocument* doc = self.document;
	if(!doc)
		return;

	_pendingRenameNewName = newName;
	_renameRevision = documentView->revision();

	[[LSPManager sharedManager] flushPendingChangesForDocument:doc];

	__weak OakTextView* weakSelf = self;

	[[LSPManager sharedManager] requestRenameForDocument:doc line:_renameLine character:_renameCharacter newName:newName completion:^(NSDictionary* workspaceEdit) {
		OakTextView* strongSelf = weakSelf;
		if(!strongSelf || !strongSelf->documentView)
			return;

		if(strongSelf->documentView->revision() != strongSelf->_renameRevision)
			return;

		if(!workspaceEdit)
		{
			NSBeep();
			return;
		}

		strongSelf->_pendingRenameEdits = workspaceEdit;
		[strongSelf showRenamePreviewWithEdit:workspaceEdit];
	}];
}

- (void)renameFieldDidDismiss:(OakRenameField*)field
{
	_pendingRenameOldName = nil;
}

- (void)showRenamePreviewWithEdit:(NSDictionary*)workspaceEdit
{
	NSDictionary<NSString*, NSArray<NSDictionary*>*>* editsByUri = LSPEditsByURI(workspaceEdit);
	if(editsByUri.count == 0)
	{
		NSBeep();
		return;
	}

	NSMutableArray<OakRenameItem*>* items = [NSMutableArray new];
	NSMutableDictionary<NSString*, NSArray<NSString*>*>* fileLines = [NSMutableDictionary new];

	OakDocument* doc = self.document;
	NSString* docPath = doc.path;
	NSString* baseDir = docPath ? [docPath stringByDeletingLastPathComponent] : nil;

	for(NSString* uri in editsByUri)
	{
		NSURL* url = [NSURL URLWithString:uri];
		NSString* filePath = url.path;
		if(!filePath)
			continue;

		NSString* displayPath = filePath;
		if(baseDir && [filePath hasPrefix:baseDir])
			displayPath = [filePath substringFromIndex:baseDir.length + 1];

		NSArray<NSString*>* lines = fileLines[filePath];
		if(!lines)
		{
			NSString* fileContent = [NSString stringWithContentsOfFile:filePath encoding:NSUTF8StringEncoding error:nil];
			fileContent = [fileContent stringByReplacingOccurrencesOfString:@"\r" withString:@""];
			lines = fileContent ? [fileContent componentsSeparatedByString:@"\n"] : @[];
			fileLines[filePath] = lines;
		}

		for(NSDictionary* edit in editsByUri[uri])
		{
			NSDictionary* range = edit[@"range"];
			NSDictionary* start = range[@"start"];
			NSString* newText = edit[@"newText"];
			if(!start || !newText)
				continue;

			NSUInteger line = [start[@"line"] unsignedIntegerValue];
			NSString* fullOldLine = (line < lines.count) ? lines[line] : @"";
			NSString* oldLineText = [fullOldLine stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];

			NSDictionary* end = range[@"end"];
			NSUInteger startChar = [start[@"character"] unsignedIntegerValue];
			NSUInteger endChar = end ? [end[@"character"] unsignedIntegerValue] : startChar;
			NSString* newLineText = fullOldLine;
			if(startChar <= fullOldLine.length && endChar <= fullOldLine.length)
			{
				NSRange replaceRange = NSMakeRange(startChar, endChar - startChar);
				newLineText = [fullOldLine stringByReplacingCharactersInRange:replaceRange withString:newText];
			}
			newLineText = [newLineText stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];

			OakRenameItem* item = [[OakRenameItem alloc]
				initWithFilePath:filePath
				     displayPath:displayPath
				            line:(int)line
				         oldText:oldLineText
				         newText:newLineText];
			[items addObject:item];
		}
	}

	if(items.count == 0)
	{
		NSBeep();
		return;
	}

	if(!_lspRenamePreviewPanel)
	{
		_lspRenamePreviewPanel = [[OakRenamePreviewPanel alloc] initWithTheme:[self lspTheme]];
		_lspRenamePreviewPanel.delegate = (id<OakRenamePreviewPanelDelegate>)self;
	}

	[_lspRenamePreviewPanel showWithItems:items
		oldName:_pendingRenameOldName ?: @""
		newName:_pendingRenameNewName ?: @""
		parentWindow:self.window];
}

- (void)renamePreviewPanelDidConfirm:(OakRenamePreviewPanel*)panel
{
	NSDictionary* workspaceEdit = _pendingRenameEdits;
	_pendingRenameEdits = nil;
	_pendingRenameOldName = nil;
	_pendingRenameNewName = nil;

	if(!workspaceEdit || !documentView)
		return;

	if(documentView->revision() != _renameRevision)
		return;

	[self applyWorkspaceEdit:workspaceEdit];
}

- (void)renamePreviewPanelDidCancel:(OakRenamePreviewPanel*)panel
{
	_pendingRenameEdits = nil;
	_pendingRenameOldName = nil;
	_pendingRenameNewName = nil;
}

- (void)applyWorkspaceEdit:(NSDictionary*)workspaceEdit
{
	NSString* failureReason;
	if(!LSPApplyWorkspaceEdit(workspaceEdit, &failureReason))
		[self showToolTip:failureReason];

	OakDocumentView* docView = (OakDocumentView*)[self enclosingScrollView].superview;
	if([docView respondsToSelector:@selector(invalidateCodeActionProbe)])
		[docView invalidateCodeActionProbe];
}

// = LSP Code Actions =
// ====================

- (BOOL)canRequestCodeActions
{
	OakDocument* doc = self.document;
	if(!doc)
		return NO;

	auto const settings = settings_for_path(doc.virtualPath ? to_s(doc.virtualPath) : to_s(doc.path), to_s(doc.fileType), to_s(doc.directory ?: @""));
	if(!settings.get("lspCodeActions", true))
		return NO;

	return [[LSPManager sharedManager] serverSupportsCodeActionsForDocument:doc];
}

- (void)lspCodeActions:(id)sender
{
	if(!documentView || ![self canRequestCodeActions])
		return;

	OakDocument* doc = self.document;
	LSPManager* lsp = [LSPManager sharedManager];

	ng::range_t sel = documentView->ranges().last();
	lsp_position_t startPos = lspPosition(*documentView, sel.min().index);
	lsp_position_t endPos   = lspPosition(*documentView, sel.max().index);

	[lsp flushPendingChangesForDocument:doc];

	__weak OakTextView* weakSelf = self;
	[lsp requestCodeActionsForDocument:doc
		line:startPos.line character:startPos.character
		endLine:endPos.line endCharacter:endPos.character
		completion:^(NSArray<NSDictionary*>* actions) {
			dispatch_async(dispatch_get_main_queue(), ^{
				OakTextView* strongSelf = weakSelf;
				if(!strongSelf)
					return;
				if(!actions || actions.count == 0)
					return;
				[strongSelf showCodeActionsMenu:actions];
			});
		}];
}

- (void)showCodeActionsMenu:(NSArray<NSDictionary*>*)actions
{
	NSPoint pos = [self positionForWindowUnderCaret];
	pos = [self convertPoint:[self.window convertRectFromScreen:(NSRect){ pos, NSZeroSize }].origin fromView:nil];
	[self showCodeActionsMenu:actions atPoint:pos];
}

- (void)showCodeActionsMenu:(NSArray<NSDictionary*>*)actions atPoint:(NSPoint)point
{
	NSMenu* menu = [[NSMenu alloc] initWithTitle:@"Code Actions"];
	menu.autoenablesItems = NO;

	NSMutableArray* quickFixes = [NSMutableArray array];
	NSMutableArray* refactors  = [NSMutableArray array];
	NSMutableArray* sources    = [NSMutableArray array];
	NSMutableArray* other      = [NSMutableArray array];

	for(NSDictionary* action in actions)
	{
		NSMutableDictionary* item = [NSMutableDictionary dictionaryWithDictionary:action];
		if(!item[@"kind"] && !item[@"edit"] && item[@"command"] && [item[@"command"] isKindOfClass:[NSString class]])
			item[@"_isCommand"] = @YES;

		NSString* kind = item[@"kind"];
		if([kind hasPrefix:@"quickfix"])
			[quickFixes addObject:item];
		else if([kind hasPrefix:@"refactor"])
			[refactors addObject:item];
		else if([kind hasPrefix:@"source"])
			[sources addObject:item];
		else
			[other addObject:item];
	}

	void (^addSection)(NSMenu*, NSString*, NSArray*) = ^(NSMenu* m, NSString* header, NSArray* items) {
		if(items.count == 0)
			return;
		if(m.numberOfItems > 0)
			[m addItem:[NSMenuItem separatorItem]];
		if(header)
		{
			NSMenuItem* headerItem = [[NSMenuItem alloc] initWithTitle:header action:nil keyEquivalent:@""];
			headerItem.enabled = NO;
			NSDictionary* attrs = @{
				NSFontAttributeName: [NSFont systemFontOfSize:11 weight:NSFontWeightMedium],
				NSForegroundColorAttributeName: [NSColor secondaryLabelColor]
			};
			headerItem.attributedTitle = [[NSAttributedString alloc] initWithString:header attributes:attrs];
			[m addItem:headerItem];
		}
		for(NSDictionary* codeAction in items)
		{
			NSString* title = codeAction[@"title"] ?: @"Untitled";
			NSMenuItem* menuItem = [[NSMenuItem alloc] initWithTitle:title action:@selector(performCodeAction:) keyEquivalent:@""];
			menuItem.target = self;
			menuItem.representedObject = codeAction;

			if([codeAction[@"isPreferred"] boolValue])
			{
				NSDictionary* boldAttrs = @{NSFontAttributeName: [NSFont boldSystemFontOfSize:0]};
				menuItem.attributedTitle = [[NSAttributedString alloc] initWithString:title attributes:boldAttrs];
			}

			if(codeAction[@"disabled"])
			{
				menuItem.enabled = NO;
				menuItem.toolTip = codeAction[@"disabled"][@"reason"];
			}

			[m addItem:menuItem];
		}
	};

	addSection(menu, @"Quick Fix", quickFixes);
	addSection(menu, @"Refactor", refactors);
	addSection(menu, @"Source", sources);
	addSection(menu, nil, other);

	[menu popUpMenuPositioningItem:nil atLocation:point inView:self];

	NSEventModifierFlags modifiers = [NSEvent modifierFlags] & (NSEventModifierFlagOption | NSEventModifierFlagCommand);
	self.showDefinitionCursor = (modifiers & NSEventModifierFlagCommand) && [[LSPManager sharedManager] hasClientForDocument:self.document];
}

- (void)performCodeAction:(NSMenuItem*)sender
{
	NSDictionary* action = sender.representedObject;
	if(!action)
		return;

	OakDocument* doc = self.document;
	LSPManager* lsp = [LSPManager sharedManager];

	void(^commandErrorHandler)(id) = ^(id result){ };

	if([action[@"_isCommand"] boolValue])
	{
		[lsp executeCommand:action[@"command"] arguments:action[@"arguments"] forDocument:doc completion:commandErrorHandler];
		return;
	}

	if(action[@"edit"])
	{
		[self applyWorkspaceEdit:action[@"edit"]];
		if(action[@"command"] && [action[@"command"] isKindOfClass:[NSDictionary class]])
		{
			NSDictionary* cmd = action[@"command"];
			[lsp executeCommand:cmd[@"command"] arguments:cmd[@"arguments"] forDocument:doc completion:commandErrorHandler];
		}
		return;
	}

	if([lsp serverSupportsCodeActionResolveForDocument:doc])
	{
		__weak OakTextView* weakSelf = self;
		[lsp resolveCodeAction:action forDocument:doc completion:^(NSDictionary* resolved) {
			dispatch_async(dispatch_get_main_queue(), ^{
				OakTextView* strongSelf = weakSelf;
				if(!strongSelf)
					return;
				if(!resolved)
				return;
				if(resolved[@"edit"])
				{
					[strongSelf applyWorkspaceEdit:resolved[@"edit"]];
				}
				if(resolved[@"command"] && [resolved[@"command"] isKindOfClass:[NSDictionary class]])
				{
					NSDictionary* cmd = resolved[@"command"];
					[lsp executeCommand:cmd[@"command"] arguments:cmd[@"arguments"] forDocument:doc completion:commandErrorHandler];
				}
			});
		}];
	}
	else if(action[@"command"] && [action[@"command"] isKindOfClass:[NSDictionary class]])
	{
		NSDictionary* cmd = action[@"command"];
		[lsp executeCommand:cmd[@"command"] arguments:cmd[@"arguments"] forDocument:doc completion:commandErrorHandler];
	}
}

@end
