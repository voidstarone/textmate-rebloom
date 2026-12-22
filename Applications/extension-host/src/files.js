'use strict';

const fs = require('node:fs/promises');
const path = require('node:path');
const { FileType, Uri } = require('./types');

const kAlwaysSkipped = new Set(['.git', '.hg', '.svn', '.DS_Store']);

function typeOf(entry) {
	const type = entry.isDirectory() ? FileType.Directory : entry.isFile() ? FileType.File : FileType.Unknown;
	return entry.isSymbolicLink() ? type | FileType.SymbolicLink : type;
}

// vscode.workspace.fs, for files on disk only.
const fileSystem = {
	readFile: uri => fs.readFile(uri.fsPath), // a Buffer as in VS Code, where extensions call its toString()
	writeFile: (uri, content) => fs.writeFile(uri.fsPath, content),
	createDirectory: async uri => { await fs.mkdir(uri.fsPath, { recursive: true }); },
	readDirectory: async uri => (await fs.readdir(uri.fsPath, { withFileTypes: true })).map(entry => [entry.name, typeOf(entry)]),
	stat: async uri => {
		const stat = await fs.stat(uri.fsPath);
		return { type: typeOf(stat), size: stat.size, ctime: stat.birthtimeMs, mtime: stat.mtimeMs };
	},
	isWritableFileSystem: scheme => scheme === 'file',
};

// Patterns are globs, relative to each folder unless they are a RelativePattern.
// ‘null’ for exclude means nothing at all, undefined the defaults.
async function findFiles(folders, include, exclude, maxResults = Infinity) {
	const places = typeof include === 'string' ? folders.map(folder => [folder.uri.fsPath, include]) : [[include.baseUri.fsPath, include.pattern]];
	const excluded = exclude && (typeof exclude === 'string' ? exclude : exclude.pattern);
	const res = [];
	for(const [base, pattern] of places) {
		const skip = entry => {
			if(exclude !== null && kAlwaysSkipped.has(entry.name))
				return true;
			return Boolean(excluded) && path.matchesGlob(path.relative(base, path.join(entry.parentPath, entry.name)), excluded);
		};
		for await(const entry of fs.glob(pattern, { cwd: base, withFileTypes: true, exclude: skip })) {
			if(res.length >= maxResults)
				return res;
			if(entry.isFile() && !skip(entry))
				res.push(Uri.file(path.join(entry.parentPath, entry.name)));
		}
	}
	return res;
}

module.exports = { fileSystem, findFiles };
