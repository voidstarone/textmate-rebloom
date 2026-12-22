'use strict';

const fs = require('node:fs');
const Module = require('node:module');
const os = require('node:os');
const path = require('node:path');
const { Uri } = require('./types');

function readManifest(folder) {
	const manifest = JSON.parse(fs.readFileSync(path.join(folder, 'package.json'), 'utf8').replace(/^\uFEFF/, ''));
	if(!manifest.name || !manifest.engines?.vscode)
		throw new Error(`${folder} is not a VS Code extension.`);
	if(!manifest.main)
		throw new Error(`${manifest.name} has no code to run.`);
	return manifest;
}

// Makes require('vscode') return the API, for the extension and the modules it uses.
function provideAPI(api) {
	const load = Module._load;
	Module._load = function(request, ...rest) {
		return request === 'vscode' ? api : load.call(this, request, ...rest);
	};
}

// Lasts as long as the process
class Memento {
	constructor() { this.values = new Map(); }
	keys() { return [...this.values.keys()]; }
	get(key, fallback) { return this.values.has(key) ? this.values.get(key) : fallback; }
	async update(key, value) { this.values.set(key, value); }
	setKeysForSync() {}
}

class Extension {
	constructor(folder, manifest) {
		this.id = `${manifest.publisher ?? 'unknown'}.${manifest.name}`;
		this.extensionPath = folder;
		this.extensionUri = Uri.file(folder);
		this.packageJSON = manifest;
		this.isActive = false;
		this.exports = undefined;
		this.extensionKind = 1;
	}

	activate() { return this.activation ??= this.load(); }

	async load() {
		const storage = path.join(os.tmpdir(), 'textmate-extension-host', this.id);
		fs.mkdirSync(storage, { recursive: true });
		this.context = {
			subscriptions: [],
			extension: this,
			extensionPath: this.extensionPath,
			extensionUri: this.extensionUri,
			extensionMode: 1,
			globalState: new Memento(),
			workspaceState: new Memento(),
			storagePath: storage, globalStoragePath: storage, logPath: storage,
			storageUri: Uri.file(storage), globalStorageUri: Uri.file(storage), logUri: Uri.file(storage),
			asAbsolutePath: relative => path.join(this.extensionPath, relative),
		};
		this.module = require(path.resolve(this.extensionPath, this.packageJSON.main));
		this.exports = await this.module.activate?.(this.context);
		this.isActive = true;
		return this.exports;
	}

	async deactivate() {
		if(!this.isActive)
			return;
		this.isActive = false;
		await this.module.deactivate?.();
		for(const item of this.context.subscriptions.reverse())
			item?.dispose?.();
	}
}

module.exports = { Extension, provideAPI, readManifest };
