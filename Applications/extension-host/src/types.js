'use strict';

// The classes of the ‘vscode’ module that are values. No editor state in here.
const { fileURLToPath, pathToFileURL } = require('node:url');

class Position {
	constructor(line, character) {
		if(!(line >= 0 && character >= 0))
			throw new Error('A position can’t be negative.');
		this.line = line;
		this.character = character;
	}
	compareTo(other) { return this.line - other.line || this.character - other.character; }
	isEqual(other) { return this.compareTo(other) === 0; }
	isBefore(other) { return this.compareTo(other) < 0; }
	isBeforeOrEqual(other) { return this.compareTo(other) <= 0; }
	isAfter(other) { return this.compareTo(other) > 0; }
	isAfterOrEqual(other) { return this.compareTo(other) >= 0; }
	translate(change = 0, characterDelta = 0) {
		const { lineDelta = 0, characterDelta: delta = 0 } = typeof change === 'object' ? change : { lineDelta: change, characterDelta };
		return new Position(this.line + lineDelta, this.character + delta);
	}
	with(change, character = this.character) {
		const to = typeof change === 'object' ? change : { line: change, character };
		return new Position(to.line ?? this.line, to.character ?? this.character);
	}
}

class Range {
	constructor(start, end, endLine, endCharacter) {
		if(typeof start === 'number')
			[start, end] = [new Position(start, end), new Position(endLine, endCharacter)];
		[this.start, this.end] = start.compareTo(end) <= 0 ? [start, end] : [end, start];
	}
	get isEmpty() { return this.start.isEqual(this.end); }
	get isSingleLine() { return this.start.line === this.end.line; }
	isEqual(other) { return this.start.isEqual(other.start) && this.end.isEqual(other.end); }
	contains(other) {
		const range = other instanceof Position ? { start: other, end: other } : other;
		return this.start.isBeforeOrEqual(range.start) && this.end.isAfterOrEqual(range.end);
	}
	intersection(other) {
		const start = this.start.isAfter(other.start) ? this.start : other.start;
		const end = this.end.isBefore(other.end) ? this.end : other.end;
		return start.isAfter(end) ? undefined : new Range(start, end);
	}
	union(other) {
		return new Range(this.start.isBefore(other.start) ? this.start : other.start, this.end.isAfter(other.end) ? this.end : other.end);
	}
	with(change, end = this.end) {
		const to = change instanceof Position || !change ? { start: change, end } : change;
		return new Range(to.start ?? this.start, to.end ?? this.end);
	}
}

class Selection extends Range {
	constructor(anchor, active, activeLine, activeCharacter) {
		if(typeof anchor === 'number')
			[anchor, active] = [new Position(anchor, active), new Position(activeLine, activeCharacter)];
		super(anchor, active);
		this.anchor = anchor;
		this.active = active;
	}
	get isReversed() { return this.active.isBefore(this.anchor); }
}

class Uri {
	constructor(url) { this.url = url; }
	static parse(value) { return new Uri(new URL(value)); }
	static file(path) { return new Uri(pathToFileURL(path)); }
	static joinPath(base, ...parts) {
		const url = new URL(base.url);
		url.pathname = require('node:path').posix.join(url.pathname, ...parts.map(part => part.split('/').map(encodeURIComponent).join('/')));
		return new Uri(url);
	}
	get scheme() { return this.url.protocol.slice(0, -1); }
	get authority() { return this.url.host; }
	get path() { return decodeURIComponent(this.url.pathname); }
	get query() { return decodeURIComponent(this.url.search.slice(1)); }
	get fragment() { return decodeURIComponent(this.url.hash.slice(1)); }
	get fsPath() { return this.scheme === 'file' ? fileURLToPath(this.url) : this.path; }
	toString() { return this.url.href; }
	toJSON() { return this.url.href; }
}

class RelativePattern {
	constructor(base, pattern) {
		this.baseUri = typeof base === 'string' ? Uri.file(base) : base.uri ?? base;
		this.pattern = pattern;
	}
	get base() { return this.baseUri.fsPath; }
}

class Disposable {
	constructor(callback) { this.callback = callback; }
	static from(...items) { return new Disposable(() => items.forEach(item => item.dispose())); }
	dispose() {
		const callback = this.callback;
		this.callback = undefined;
		callback?.();
	}
}

class EventEmitter {
	constructor() {
		this.listeners = new Set();
		this.event = (listener, thisArg, disposables) => {
			const entry = event => listener.call(thisArg, event);
			this.listeners.add(entry);
			const res = new Disposable(() => this.listeners.delete(entry));
			disposables?.push(res);
			return res;
		};
	}
	// One listener that fails must not keep others from getting the event
	fire(event) {
		for(const listener of [...this.listeners]) {
			try { listener(event); }
			catch(error) { console.error(error); }
		}
	}
	dispose() { this.listeners.clear(); }
}

class CancellationTokenSource {
	constructor() {
		const emitter = new EventEmitter();
		this.emitter = emitter;
		this.token = { isCancellationRequested: false, onCancellationRequested: emitter.event };
	}
	cancel() {
		if(this.token.isCancellationRequested)
			return;
		this.token.isCancellationRequested = true;
		this.emitter.fire();
	}
	dispose() { this.emitter.dispose(); }
}

class TextEdit {
	constructor(range, newText) { this.range = range; this.newText = newText; }
	static replace(range, newText) { return new TextEdit(range, newText); }
	static insert(position, newText) { return new TextEdit(new Range(position, position), newText); }
	static delete(range) { return new TextEdit(range, ''); }
}

class WorkspaceEdit {
	constructor() { this.edits = new Map(); }
	get size() { return this.edits.size; }
	has(uri) { return this.edits.has(uri.toString()); }
	get(uri) { return this.edits.get(uri.toString()) ?? []; }
	set(uri, edits) { this.edits.set(uri.toString(), [...edits]); }
	entries() { return [...this.edits].map(([uri, edits]) => [Uri.parse(uri), edits]); }
	replace(uri, range, newText) { this.set(uri, [...this.get(uri), new TextEdit(range, newText)]); }
	insert(uri, position, newText) { this.replace(uri, new Range(position, position), newText); }
	delete(uri, range) { this.replace(uri, range, ''); }
}

class MarkdownString {
	constructor(value = '') { this.value = value; }
	appendText(text) { this.value += text.replace(/[\\`*_{}[\]()#+\-.!~<>|]/g, '\\$&'); return this; }
	appendMarkdown(text) { this.value += text; return this; }
	appendCodeblock(text, language = '') { this.value += `\n\`\`\`${language}\n${text}\n\`\`\`\n`; return this; }
}

class SnippetString {
	constructor(value = '') { this.value = value; }
	appendText(text) { this.value += text.replace(/[\\$}]/g, '\\$&'); return this; }
	appendTabstop(number = 1) { this.value += `$${number}`; return this; }
	appendPlaceholder(text, number = 1) { this.value += `\${${number}:${text}}`; return this; }
}

class CompletionItem { constructor(label, kind) { this.label = label; this.kind = kind; } }
class CompletionList { constructor(items = [], isIncomplete = false) { this.items = items; this.isIncomplete = isIncomplete; } }
class Hover { constructor(contents, range) { this.contents = Array.isArray(contents) ? contents : [contents]; this.range = range; } }
class Location { constructor(uri, range) { this.uri = uri; this.range = range instanceof Position ? new Range(range, range) : range; } }
class CodeAction { constructor(title, kind) { this.title = title; this.kind = kind; } }

class Diagnostic {
	constructor(range, message, severity = DiagnosticSeverity.Error) { this.range = range; this.message = message; this.severity = severity; }
}

class CodeActionKind {
	constructor(value) { this.value = value; }
	append(part) { return new CodeActionKind(this.value ? `${this.value}.${part}` : part); }
	contains(other) { return this.value === '' || other.value === this.value || other.value.startsWith(`${this.value}.`); }
}
CodeActionKind.Empty = new CodeActionKind('');
CodeActionKind.QuickFix = new CodeActionKind('quickfix');
CodeActionKind.Refactor = new CodeActionKind('refactor');
CodeActionKind.Source = new CodeActionKind('source');
CodeActionKind.SourceOrganizeImports = CodeActionKind.Source.append('organizeImports');
CodeActionKind.SourceFixAll = CodeActionKind.Source.append('fixAll');

// As in VS Code, where these are one less than in the Language Server Protocol
const numbered = names => Object.fromEntries(names.flatMap((name, index) => [[name, index], [index, name]]));
const DiagnosticSeverity = numbered(['Error', 'Warning', 'Information', 'Hint']);
const CompletionItemKind = numbered(['Text', 'Method', 'Function', 'Constructor', 'Field', 'Variable', 'Class', 'Interface', 'Module', 'Property', 'Unit', 'Value', 'Enum', 'Keyword', 'Snippet', 'Color', 'File', 'Reference', 'Folder', 'EnumMember', 'Constant', 'Struct', 'Event', 'Operator', 'TypeParameter']);
const CompletionTriggerKind = numbered(['Invoke', 'TriggerCharacter', 'TriggerForIncompleteCompletions']);
const FileType = { Unknown: 0, File: 1, Directory: 2, SymbolicLink: 64 };
const EndOfLine = { LF: 1, CRLF: 2 };

module.exports = {
	Position, Range, Selection, Uri, RelativePattern, Disposable, EventEmitter, CancellationTokenSource, TextEdit, WorkspaceEdit, MarkdownString, SnippetString,
	CompletionItem, CompletionList, Hover, Location, CodeAction, Diagnostic, CodeActionKind,
	DiagnosticSeverity, CompletionItemKind, CompletionTriggerKind, EndOfLine, FileType,
};
