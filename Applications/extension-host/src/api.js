'use strict';

const { fileSystem, findFiles } = require('./files');
const types = require('./types');
const { matches } = require('./providers');
const { Disposable, EventEmitter, Uri } = types;

// Extensions often test for parts of the API, so what is missing is undefined. That it
// was looked for is logged, once, as it is the likely reason for an extension to fail.
function reporting(name, object, missing) {
	return new Proxy(object, {
		get(target, key) {
			if(!(key in target) && typeof key === 'string' && key !== 'then' && key !== '__esModule' && !missing.has(`${name}.${key}`)) {
				missing.add(`${name}.${key}`);
				console.error(`Not supported: ${name}.${key}`);
			}
			return target[key];
		},
	});
}

const MessageType = { Error: 1, Warning: 2, Information: 3 };

function createAPI({ connection, documents, providers, configuration, commands, diagnostics, workspace, extensions }) {
	const missing = new Set();
	const never = () => new EventEmitter().event;

	// Buttons can’t be shown, so it is as if the message was dismissed
	const show = type => async message => { connection.notify('window/showMessage', { type, message: String(message) }); return undefined; };

	const outputChannel = name => {
		const log = text => console.error(`[${name}] ${text}`);
		return { name, append: log, appendLine: log, replace: log, trace: log, debug: log, info: log, warn: log, error: log, clear() {}, show() {}, hide() {}, dispose() {} };
	};

	const register = kind => (selector, provider, ...rest) => providers.add(kind, selector, provider, rest);

	return reporting('vscode', {
		...types,
		version: '1.90.0',

		commands: reporting('vscode.commands', {
			registerCommand: (id, callback, thisArg) => commands.register(id, callback, thisArg),
			executeCommand: async (id, ...args) => commands.execute(id, args),
			getCommands: async () => commands.ids,
		}, missing),

		languages: reporting('vscode.languages', {
			registerCompletionItemProvider: register('completion'),
			registerHoverProvider: register('hover'),
			registerDefinitionProvider: register('definition'),
			registerReferenceProvider: register('references'),
			registerDocumentFormattingEditProvider: register('formatting'),
			registerDocumentRangeFormattingEditProvider: register('rangeFormatting'),
			registerCodeActionsProvider: register('codeAction'),
			createDiagnosticCollection: name => diagnostics.createCollection(name),
			match: (selector, document) => matches(selector, document) ? 10 : 0,
		}, missing),

		window: reporting('vscode.window', {
			showErrorMessage: show(MessageType.Error),
			showWarningMessage: show(MessageType.Warning),
			showInformationMessage: show(MessageType.Information),
			createOutputChannel: outputChannel,
			activeTextEditor: undefined,
			visibleTextEditors: [],
			onDidChangeActiveTextEditor: never(),
		}, missing),

		workspace: reporting('vscode.workspace', {
			get textDocuments() { return documents.all; },
			get workspaceFolders() { return workspace.folders; },
			get rootPath() { return workspace.folders?.[0].uri.fsPath; },
			get name() { return workspace.folders?.[0].name; },
			isTrusted: true,
			getConfiguration: section => configuration.section(section),
			getWorkspaceFolder: uri => workspace.folders?.find(folder => `${uri.fsPath}/`.startsWith(`${folder.uri.fsPath}/`)),
			asRelativePath: value => {
				const file = typeof value === 'string' ? value : value.fsPath;
				const root = workspace.folders?.[0].uri.fsPath;
				return root && file.startsWith(`${root}/`) ? file.slice(root.length + 1) : file;
			},
			fs: reporting('vscode.workspace.fs', fileSystem, missing),
			findFiles: (include, exclude, maxResults) => findFiles(workspace.folders ?? [], include, exclude, maxResults),
			openTextDocument: target => documents.openOrRead(target),
			applyEdit: edit => workspace.applyEdit(edit),
			onDidOpenTextDocument: documents.didOpen.event,
			onDidChangeTextDocument: documents.didChange.event,
			onDidSaveTextDocument: documents.didSave.event,
			onDidCloseTextDocument: documents.didClose.event,
			onDidChangeConfiguration: never(),
			onDidChangeWorkspaceFolders: never(),
		}, missing),

		extensions: reporting('vscode.extensions', {
			get all() { return extensions; },
			getExtension: id => extensions.find(extension => extension.id.toLowerCase() === id.toLowerCase()),
			onDidChange: never(),
		}, missing),

		env: reporting('vscode.env', {
			appName: 'TextMate',
			language: 'en',
			uiKind: 1,
			isTelemetryEnabled: false,
			onDidChangeTelemetryEnabled: never(),
		}, missing),

		UIKind: { Desktop: 1, Web: 2 },
		ExtensionMode: { Production: 1, Development: 2, Test: 3 },
		ConfigurationTarget: { Global: 1, Workspace: 2, WorkspaceFolder: 3 },
	}, missing);
}

class Commands {
	constructor() { this.callbacks = new Map(); }
	get ids() { return [...this.callbacks.keys()]; }

	register(id, callback, thisArg) {
		if(this.callbacks.has(id))
			throw new Error(`The command ${id} exists already.`);
		this.callbacks.set(id, args => callback.apply(thisArg, args));
		return new Disposable(() => this.callbacks.delete(id));
	}

	async execute(id, args) {
		if(id === 'setContext') // for the visibility of menu items
			return undefined;
		const callback = this.callbacks.get(id);
		if(!callback)
			throw new Error(`There is no command ${id}.`);
		return callback(args);
	}
}

// The server protocol has one list per document, but each extension can have several.
class Diagnostics {
	constructor(publish) { this.publish = publish; this.collections = new Set(); }

	update(uri) {
		this.publish(uri, [...this.collections].flatMap(collection => collection.get(uri) ?? []));
	}

	createCollection(name = '') {
		const items = new Map();
		this.collections.add(items);
		const clear = () => { const uris = [...items.keys()]; items.clear(); uris.forEach(uri => this.update(uri)); };
		const set = (uri, diagnostics) => {
			if(diagnostics)
					items.set(uri.toString(), [...diagnostics]);
			else	items.delete(uri.toString());
			this.update(uri.toString());
		};
		return {
			name,
			set: (target, diagnostics) => Array.isArray(target) ? target.forEach(([uri, list]) => set(uri, list)) : set(target, diagnostics),
			delete: uri => set(uri, undefined),
			get: uri => items.get(uri.toString()),
			has: uri => items.has(uri.toString()),
			forEach: callback => items.forEach((list, uri) => callback(Uri.parse(uri), list)),
			clear,
			dispose: () => { clear(); this.collections.delete(items); },
		};
	}
}

module.exports = { createAPI, Commands, Diagnostics };
