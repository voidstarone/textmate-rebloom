'use strict';

const fs = require('node:fs/promises');
const { EndOfLine, EventEmitter, Position, Range, Uri } = require('./types');

const kWord = /(-?\d*\.\d\w*)|([^`~!@#%^&*()\-=+[{\]}\\|;:'",.<>/?\s]+)/g;

// A copy of a document that is open in TextMate.
class TextDocument {
	constructor({ uri, languageId, version, text }) {
		this.uri = Uri.parse(uri);
		this.languageId = languageId;
		this.isUntitled = this.uri.scheme !== 'file';
		this.isDirty = false;
		this.isClosed = false;
		this.setText(text, version);
	}

	setText(text, version) {
		this.text = text;
		this.version = version;
		this.eol = text.includes('\r\n') ? EndOfLine.CRLF : EndOfLine.LF;
		this.lineStarts = [0];
		for(let index = text.indexOf('\n'); index !== -1; index = text.indexOf('\n', index + 1))
			this.lineStarts.push(index + 1);
	}

	get fileName() { return this.uri.fsPath; }
	get lineCount() { return this.lineStarts.length; }

	lineText(line) {
		return this.text.slice(this.lineStarts[line], this.lineStarts[line + 1] ?? this.text.length).replace(/\r?\n$/, '');
	}

	lineAt(lineOrPosition) {
		const line = typeof lineOrPosition === 'number' ? lineOrPosition : lineOrPosition.line;
		if(!(line >= 0 && line < this.lineCount))
			throw new Error(`There is no line ${line}.`);
		const text = this.lineText(line);
		const indent = text.search(/\S/);
		const range = new Range(line, 0, line, text.length);
		return {
			lineNumber: line, text, range,
			rangeIncludingLineBreak: line + 1 < this.lineCount ? new Range(line, 0, line + 1, 0) : range,
			firstNonWhitespaceCharacterIndex: indent === -1 ? text.length : indent,
			isEmptyOrWhitespace: indent === -1,
		};
	}

	validatePosition(position) {
		if(position.line >= this.lineCount)
			return new Position(this.lineCount - 1, this.lineText(this.lineCount - 1).length);
		return new Position(position.line, Math.min(position.character, this.lineText(position.line).length));
	}
	validateRange(range) { return new Range(this.validatePosition(range.start), this.validatePosition(range.end)); }

	offsetAt(position) {
		const { line, character } = this.validatePosition(position);
		return this.lineStarts[line] + character;
	}

	positionAt(offset) {
		offset = Math.max(0, Math.min(offset, this.text.length));
		let line = this.lineStarts.findLastIndex(start => start <= offset);
		return this.validatePosition(new Position(line, offset - this.lineStarts[line]));
	}

	getText(range) { return range ? this.text.slice(this.offsetAt(range.start), this.offsetAt(range.end)) : this.text; }

	getWordRangeAtPosition(position, pattern = kWord) {
		const { line, character } = this.validatePosition(position);
		const regexp = new RegExp(pattern.source, [...new Set(`${pattern.flags}g`)].join('').replace('y', ''));
		for(const match of this.lineText(line).matchAll(regexp)) {
			if(match[0] && match.index <= character && character <= match.index + match[0].length)
				return new Range(line, match.index, line, match.index + match[0].length);
		}
		return undefined;
	}
}

class Documents {
	constructor() {
		this.byUri = new Map();
		for(const name of ['didOpen', 'didChange', 'didSave', 'didClose'])
			this[name] = new EventEmitter();
	}

	get all() { return [...this.byUri.values()]; }

	get(uri) {
		const document = this.byUri.get(uri);
		if(!document)
			throw new Error(`${uri} is not open.`);
		return document;
	}

	// One that is not open in TextMate is a copy of the file as it is now
	async openOrRead(target) {
		if(typeof target !== 'string' && !(target instanceof Uri))
			throw new Error('TextMate does not let extensions create documents.');
		const uri = typeof target === 'string' ? Uri.file(target) : target;
		return this.byUri.get(uri.toString()) ?? new TextDocument({ uri: uri.toString(), languageId: 'plaintext', version: 1, text: await fs.readFile(uri.fsPath, 'utf8') });
	}

	open(item) {
		const document = new TextDocument(item);
		this.byUri.set(item.uri, document);
		this.didOpen.fire(document);
	}

	change({ uri, version }, text) {
		const document = this.get(uri);
		const range = new Range(new Position(0, 0), document.positionAt(document.text.length));
		const rangeLength = document.text.length;
		document.setText(text, version);
		document.isDirty = true;
		this.didChange.fire({ document, contentChanges: [{ range, rangeOffset: 0, rangeLength, text }], reason: undefined });
	}

	save(uri) {
		const document = this.get(uri);
		document.isDirty = false;
		this.didSave.fire(document);
	}

	close(uri) {
		const document = this.get(uri);
		document.isClosed = true;
		this.byUri.delete(uri);
		this.didClose.fire(document);
	}
}

module.exports = { Documents, TextDocument };
