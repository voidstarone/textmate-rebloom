'use strict';

const { createAPI, Commands, Diagnostics } = require('./api');
const { Configuration } = require('./configuration');
const { Documents } = require('./documents');
const { Extension, provideAPI } = require('./extension');
const { Providers } = require('./providers');
const { CancellationTokenSource, CodeAction, CodeActionKind, Position, Range, SnippetString, Uri, WorkspaceEdit } = require('./types');

const kActivationTimeout = 10_000;

// ==============================================
// = Between VS Code’s types and the protocol’s =
// ==============================================

const position = ({ line, character }) => ({ line, character });
const range = ({ start, end }) => ({ start: position(start), end: position(end) });
const toPosition = ({ line, character }) => new Position(line, character);
const toRange = ({ start, end }) => new Range(toPosition(start), toPosition(end));
const textEdit = edit => ({ range: range(edit.range), newText: edit.newText });
const workspaceEdit = edit => ({ changes: Object.fromEntries(edit.entries().map(([uri, edits]) => [uri.toString(), edits.map(textEdit)])) });
const location = item => ({ uri: (item.targetUri ?? item.uri).toString(), range: range(item.targetSelectionRange ?? item.targetRange ?? item.range) });

function markdown(content) {
	if(typeof content === 'string')
		return content;
	return content.language !== undefined ? `\`\`\`${content.language}\n${content.value}\n\`\`\`` : content.value;
}

const diagnostic = item => ({
	range: range(item.range), message: item.message, severity: (item.severity ?? 0) + 1, source: item.source,
	code: typeof item.code === 'object' ? item.code?.value : item.code,
});

function completionItem(item) {
	const label = typeof item.label === 'string' ? item.label : item.label.label;
	const text = item.insertText ?? item.textEdit?.newText ?? label;
	const isSnippet = text instanceof SnippetString;
	const documentation = item.documentation && { kind: 'markdown', value: markdown(item.documentation) };
	return {
		label, detail: item.detail, documentation, sortText: item.sortText, filterText: item.filterText, preselect: item.preselect,
		kind: item.kind === undefined ? undefined : item.kind + 1,
		insertText: isSnippet ? text.value : text,
		insertTextFormat: isSnippet ? 2 : 1,
		additionalTextEdits: item.additionalTextEdits?.map(textEdit),
	};
}

// ==========
// = Server =
// ==========

// Runs one extension, and has what it registers as a language server for TextMate.
class Server {
	constructor(connection, folder, manifest) {
		this.connection = connection;
		this.documents = new Documents();
		this.providers = new Providers();
		this.configuration = new Configuration();
		this.commands = new Commands();
		this.workspace = { folders: undefined, applyEdit: edit => this.applyEdit(edit) };
		this.extension = new Extension(folder, manifest);
		this.configuration.addManifest(manifest);
		const diagnostics = new Diagnostics((uri, items) => connection.notify('textDocument/publishDiagnostics', { uri, diagnostics: items.map(diagnostic) }));

		provideAPI(createAPI({ connection, diagnostics, documents: this.documents, providers: this.providers, configuration: this.configuration, commands: this.commands, workspace: this.workspace, extensions: [this.extension] }));
		this.listen();
	}

	listen() {
		const requests = {
			'initialize': params => this.initialize(params),
			'shutdown': () => this.extension.deactivate(),
			'textDocument/completion': params => this.completion(params),
			'textDocument/hover': params => this.hover(params),
			'textDocument/definition': params => this.locations('definition', params, (provider, ...args) => provider.provideDefinition(...args)),
			'textDocument/references': params => this.locations('references', params, (provider, document, at, token) => provider.provideReferences(document, at, params.context ?? { includeDeclaration: true }, token)),
			'textDocument/formatting': params => this.formatting(params),
			'textDocument/rangeFormatting': params => this.rangeFormatting(params),
			'textDocument/codeAction': params => this.codeActions(params),
			'workspace/executeCommand': async ({ command, arguments: args = [] }) => { await this.commands.execute(command, args); },
		};
		const notifications = {
			'textDocument/didOpen': params => this.documents.open(params.textDocument),
			'textDocument/didChange': params => this.documents.change(params.textDocument, params.contentChanges.at(-1).text),
			'textDocument/didSave': params => this.documents.save(params.textDocument.uri),
			'textDocument/didClose': params => this.documents.close(params.textDocument.uri),
			'exit': () => process.exit(0),
		};
		for(const [method, handler] of Object.entries(requests))
			this.connection.onRequest(method, handler);
		for(const [method, handler] of Object.entries(notifications))
			this.connection.onNotification(method, handler);
	}

	// The protocol wants to know what is supported before any file is open, so the extension
	// is activated here, whatever its activation events are.
	async initialize({ rootUri, workspaceFolders, initializationOptions }) {
		const folders = workspaceFolders ?? (rootUri ? [{ uri: rootUri, name: '' }] : []);
		this.workspace.folders = folders.length ? folders.map(({ uri, name }, index) => ({ uri: Uri.parse(uri), name, index })) : undefined;
		this.configuration.setValues(initializationOptions);

		let timer;
		const timeout = new Promise(resolve => { timer = setTimeout(() => { console.error('The extension takes long to activate. What it registers from now on is not used.'); resolve(); }, kActivationTimeout); });
		await Promise.race([this.extension.activate(), timeout]);
		clearTimeout(timer);

		const has = kind => this.providers.has(kind);
		return {
			serverInfo: { name: this.extension.id, version: this.extension.packageJSON.version },
			capabilities: {
				positionEncoding: 'utf-16',
				textDocumentSync: { openClose: true, change: 1, save: true },
				completionProvider: has('completion') ? { resolveProvider: false, triggerCharacters: [...new Set(this.providers.all('completion').flatMap(entry => entry.options))].filter(value => typeof value === 'string') } : undefined,
				hoverProvider: has('hover'),
				definitionProvider: has('definition'),
				referencesProvider: has('references'),
				documentFormattingProvider: has('formatting') || has('rangeFormatting'),
				documentRangeFormattingProvider: has('rangeFormatting'),
				codeActionProvider: has('codeAction'),
				executeCommandProvider: { commands: this.commands.ids },
			},
		};
	}

	async applyEdit(edit) {
		return Boolean((await this.connection.request('workspace/applyEdit', { edit: workspaceEdit(edit) }))?.applied);
	}

	collect(kind, uri, callback) {
		const document = this.documents.get(uri);
		return this.providers.collect(kind, document, provider => callback(provider, document, new CancellationTokenSource().token));
	}

	async completion({ textDocument, position: at, context }) {
		const lists = await this.collect('completion', textDocument.uri, (provider, document, token) =>
			provider.provideCompletionItems(document, toPosition(at), token, { triggerKind: (context?.triggerKind ?? 1) - 1, triggerCharacter: context?.triggerCharacter }));
		return {
			isIncomplete: lists.some(list => list.isIncomplete),
			items: lists.flatMap(list => Array.isArray(list) ? list : list.items).map(completionItem),
		};
	}

	async hover({ textDocument, position: at }) {
		const hovers = await this.collect('hover', textDocument.uri, (provider, document, token) => provider.provideHover(document, toPosition(at), token));
		if(!hovers.length)
			return null;
		return {
			contents: { kind: 'markdown', value: hovers.flatMap(hover => hover.contents).map(markdown).join('\n\n') },
			range: hovers[0].range && range(hovers[0].range),
		};
	}

	async locations(kind, { textDocument, position: at }, callback) {
		const results = await this.collect(kind, textDocument.uri, (provider, document, token) => callback(provider, document, toPosition(at), token));
		return results.flat().map(location);
	}

	// Edits of several providers could conflict, so the first one with a result is used
	async formatting({ textDocument, options }) {
		const [edits] = await this.collect('formatting', textDocument.uri, (provider, document, token) => provider.provideDocumentFormattingEdits(document, options, token));
		if(edits || this.providers.has('formatting'))
			return (edits ?? []).map(textEdit);
		const document = this.documents.get(textDocument.uri);
		return this.rangeFormatting({ textDocument, options, range: new Range(new Position(0, 0), document.positionAt(document.text.length)) });
	}

	async rangeFormatting({ textDocument, options, range: selected }) {
		const [edits] = await this.collect('rangeFormatting', textDocument.uri, (provider, document, token) => provider.provideDocumentRangeFormattingEdits(document, toRange(selected), options, token));
		return (edits ?? []).map(textEdit);
	}

	async codeActions({ textDocument, range: selected, context }) {
		const diagnostics = (context?.diagnostics ?? []).map(item => ({ ...item, range: toRange(item.range), severity: (item.severity ?? 1) - 1 }));
		const only = context?.only?.length ? new CodeActionKind(context.only[0]) : undefined;
		const results = await this.collect('codeAction', textDocument.uri, async (provider, document, token) => {
			const actions = await provider.provideCodeActions(document, toRange(selected), { diagnostics, only, triggerKind: 1 }, token) ?? [];
			return Promise.all(actions.map(async action => action instanceof CodeAction && !action.edit && provider.resolveCodeAction ? await provider.resolveCodeAction(action, token) ?? action : action));
		});
		return results.flat().map(action => {
			if(!(action instanceof CodeAction)) // a command
				return { title: action.title, command: action };
			return { title: action.title, kind: action.kind?.value, isPreferred: action.isPreferred, command: action.command, edit: action.edit instanceof WorkspaceEdit ? workspaceEdit(action.edit) : undefined };
		});
	}
}

module.exports = { Server };
