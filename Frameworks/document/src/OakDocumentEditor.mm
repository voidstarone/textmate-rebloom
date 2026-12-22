#import "OakDocumentEditor.h"
#import "OakDocument Private.h"
#import "clipboard.h"
#import "editor_defaults.h"
#import <OakAppKit/OakPasteboard.h>
#import <settings/settings.h>
#import <ns/ns.h>
#import <editor/editor.h>
#import <layout/layout.h>

// Defined in OakTextView.h
static int32_t const NSWrapColumnWindowWidth = 0;

@interface OakDocumentEditor ()
{
	NSInteger _changeGroupLevel;
	BOOL _isEditing; // YES while our own editor changes the buffer outside a change group
	std::unique_ptr<ng::editor_t> _editor;
	std::unique_ptr<ng::layout_t> _layout;
	std::unique_ptr<ng::callback_t> _buffer_callback;
}
@property (nonatomic, readwrite) OakDocument* document;
@end

// ====================================
// = OakDocumentEditor Implementation =
// ====================================

@implementation OakDocumentEditor
+ (instancetype)documentEditorWithDocument:(OakDocument*)aDocument fontScaleFactor:(CGFloat)scale themeUUID:(NSString*)themeUUID
{
	return [[OakDocumentEditor alloc] initWithDocument:aDocument fontScaleFactor:scale themeUUID:themeUUID];
}

- (instancetype)initWithDocument:(OakDocument*)aDocument fontScaleFactor:(CGFloat)scale themeUUID:(NSString*)themeUUID
{
	if(self = [self init])
	{
		ASSERT(aDocument.isLoaded);

		// TODO Get from somewhere else (settings?)
		bool scrollPastEnd = false;

		_document = aDocument;
		[_document loadModalForWindow:nil completionHandler:nil];

		_editor = std::make_unique<ng::editor_t>([_document buffer]);
		_editor->set_clipboard(get_clipboard(OakPasteboard.generalPasteboard));
		_editor->set_find_clipboard(get_clipboard(OakPasteboard.findPasteboard));
		_editor->set_replace_clipboard(get_clipboard(OakPasteboard.replacePasteboard));

		settings_t const settings = settings_for_path(to_s(_document.virtualPath ?: _document.path), to_s(_document.fileType), to_s(_document.directory ?: [_document.path stringByDeletingLastPathComponent]));
		std::string const invisibles_map = settings.get(kSettingsInvisiblesMapKey, "");

		NSString* fontName = to_ns(settings.get(kSettingsFontNameKey, NULL_STR));
		CGFloat fontSize = settings.get(kSettingsFontSizeKey, 11.0);
		_font = fontName ? [NSFont fontWithName:fontName size:fontSize] : [NSFont userFixedPitchFontOfSize:fontSize];
		_fontScaleFactor = scale;

		bool softWrap     = settings.get(kSettingsSoftWrapKey, editor_defaults(to_s(_document.fileType)).soft_wrap);
		size_t wrapColumn = settings.get(kSettingsWrapColumnKey, NSWrapColumnWindowWidth);

		theme_ptr theme = parse_theme(bundles::lookup(to_s(themeUUID)));
		_layout = std::make_unique<ng::layout_t>([_document buffer], theme, to_s(_font.fontName), _font.pointSize * _fontScaleFactor, softWrap, scrollPastEnd, wrapColumn, to_s(_document.folded));

		if(settings.get(kSettingsShowWrapColumnKey, false))
			_layout->set_draw_wrap_column(true);

		if(settings.get(kSettingsShowIndentGuidesKey, false))
			_layout->set_draw_indent_guides(true);

		[_document registerDocumentEditor:self];

		struct callback_t : ng::callback_t
		{
			callback_t (OakDocumentEditor* self) : _self(self) { }

			void did_replace (size_t from, size_t to, char const* buf, size_t len)
			{
				[_self didReplaceFrom:from to:to length:len];
			}

		private:
			__weak OakDocumentEditor* _self;
		};

		_buffer_callback = std::make_unique<callback_t>(self);
		self.buffer.add_callback(_buffer_callback.get());
	}
	return self;
}

- (void)dealloc
{
	if(_changeGroupLevel != 0)
		[_document endUndoGrouping];

	[self documentWillSave:_document];
	if(_document && _buffer_callback)
		self.buffer.remove_callback(_buffer_callback.get());
	_layout.reset();
	_editor.reset();
	[_document close];
	[_document unregisterDocumentEditor:self];
}

- (void)didReplaceFrom:(size_t)from to:(size_t)to length:(size_t)len
{
	if(_changeGroupLevel != 0)
		return;

	// Edited in another pane: keep our carets at the same text.
	if(!_isEditing && _document.documentEditors.count > 1)
	{
		auto const moved = [from, to, len](ng::index_t const& index) -> ng::index_t {
			if(index.index <= from)
				return index;
			if(index.index < to)
				return ng::index_t(from + std::min(index.index - from, len));
			return ng::index_t(index.index - (to - from) + len, index.carry);
		};

		ng::ranges_t selection;
		for(auto const& range : _editor->ranges())
		{
			ng::range_t newRange = range;
			newRange.first = moved(range.first);
			newRange.last  = moved(range.last);
			selection.push_back(newRange);
		}
		_editor->set_selections(selection);
	}
	_editor->sanitize_selection();
}

- (ng::buffer_t&)buffer { return [_document buffer]; }
- (ng::editor_t&)editor { return *_editor; }
- (ng::layout_t&)layout { return *_layout; }

- (void)activate
{
	[_document activateDocumentEditor:self];
}

- (BOOL)beginChangeGrouping
{
	if(++_changeGroupLevel == 1)
		[_document beginUndoGrouping];
	return _changeGroupLevel == 1;
}

- (BOOL)endChangeGrouping
{
	if(--_changeGroupLevel == 0)
		[_document endUndoGrouping];
	return _changeGroupLevel == 0;
}

- (void)setFont:(NSFont*)newFont
{
	_font = newFont;
	_layout->set_font(to_s(_font.fontName), _font.pointSize * _fontScaleFactor);
}

- (void)setFontScaleFactor:(CGFloat)scale
{
	_fontScaleFactor = scale;
	_layout->set_font(to_s(_font.fontName), _font.pointSize * _fontScaleFactor);
}

- (ng::ranges_t)selection
{
	return _editor->ranges();
}

- (void)setSelection:(ng::ranges_t)newSelection
{
	_editor->clear_snippets();
	_editor->set_selections(newSelection);
}

- (void)documentWillSave:(OakDocument*)aDocument
{
	if(!_layout || !_editor)
		return;

	text::selection_t ranges;
	for(auto const& range : _editor->ranges())
	{
		text::pos_t from = [self buffer].convert(range.first.index);
		text::pos_t to   = [self buffer].convert(range.last.index);
		from.offset = range.first.carry;
		to.offset   = range.last.carry;
		ranges.push_back(text::range_t(from, to, range.columnar));
	}

	ng::index_t visibleIndex = aDocument.visibleIndex;
	aDocument.selection    = to_ns(ranges); // This resets visibleIndex
	aDocument.visibleIndex = visibleIndex;
	aDocument.folded       = to_ns(_layout->folded_as_string());
}

- (void)performReplacements:(std::multimap<std::pair<size_t, size_t>, std::string> const&)someReplacements
{
	[_document beginUndoGrouping];
	BOOL const wasEditing = std::exchange(_isEditing, YES);
	_editor->perform_replacements(someReplacements);
	_isEditing = wasEditing;
	[_document endUndoGrouping];
}

- (BOOL)handleOutput:(std::string const&)string placement:(output::type)place format:(output_format::type)format caret:(output_caret::type)caret inputRanges:(ng::ranges_t const&)ranges environment:(std::map<std::string, std::string> const&)environment
{
	BOOL const wasEditing = std::exchange(_isEditing, YES);
	BOOL const res = _editor->handle_result(string, place, format, caret, ranges, environment);
	_isEditing = wasEditing;
	return res;
}
@end
