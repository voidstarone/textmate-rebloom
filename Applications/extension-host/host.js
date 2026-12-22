#!/usr/bin/env node
'use strict';

// Runs the code of a VS Code extension, as a language server: host.js <extension folder>
//
// This is a prototype. See docs/vscode-extension-host.md.

const path = require('node:path');
const { Connection } = require('./src/connection');
const { readManifest } = require('./src/extension');
const { Server } = require('./src/server');

// Standard output is for the protocol only, so what extensions print goes to standard error.
const write = process.stdout.write.bind(process.stdout);
process.stdout.write = process.stderr.write.bind(process.stderr);

// VS Code goes on as well when an extension forgets to handle an error
process.on('unhandledRejection', error => console.error('Unhandled rejection:', error));
process.on('uncaughtException', error => console.error('Uncaught exception:', error));

try {
	if(process.argv.length !== 3)
		throw new Error('Usage: host.js <extension folder>');
	const folder = path.resolve(process.argv[2]);
	new Server(new Connection(process.stdin, write), folder, readManifest(folder));
	process.stdin.on('end', () => process.exit(0)); // TextMate is gone
}
catch(error) {
	console.error(error.message);
	process.exit(1);
}
