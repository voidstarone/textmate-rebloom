'use strict';

const assert = require('node:assert/strict');
const { spawn } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { test } = require('node:test');
const { Connection } = require('../src/connection');
const { Documents, TextDocument } = require('../src/documents');
const { fileSystem, findFiles } = require('../src/files');
const { FileType, Position, Range, RelativePattern, Uri } = require('../src/types');

const kHost = path.join(__dirname, '../host.js');
const kSample = path.join(__dirname, 'fixtures/sample');
const kUri = 'file:///work/a%20b.foo';

// What TextMate does as the client
async function start(context, options = {}) {
	const child = spawn(process.execPath, [kHost, kSample], { stdio: 'pipe' });
	context.after(() => child.kill());
	const client = new Connection(child.stdout, data => child.stdin.write(data));
	client.child = child;
	client.log = '';
	child.stderr.on('data', data => client.log += data);

	client.received = [];
	const waiting = [];
	for(const method of ['window/showMessage', 'textDocument/publishDiagnostics']) {
		client.onNotification(method, params => {
			client.received.push({ method, params });
			waiting.splice(0).forEach(check => check());
		});
	}
	client.next = method => new Promise(resolve => {
		const check = () => {
			const index = client.received.findIndex(item => item.method === method);
			if(index === -1)
				return waiting.push(check);
			resolve(client.received.splice(index, 1)[0].params);
		};
		check();
	});

	client.capabilities = (await client.request('initialize', { rootUri: 'file:///work', workspaceFolders: [{ uri: 'file:///work', name: 'work' }], initializationOptions: options })).capabilities;
	client.notify('initialized', {});
	client.notify('textDocument/didOpen', { textDocument: { uri: kUri, languageId: 'foo', version: 1, text: 'one bad\ntwo é𝒳 bad\n' } });
	return client;
}

const at = (line, character) => ({ textDocument: { uri: kUri }, position: { line, character } });

test('capabilities are what the extension registered', async context => {
	const { capabilities } = await start(context);
	assert.deepEqual(capabilities.completionProvider.triggerCharacters, ['.']);
	assert.equal(capabilities.hoverProvider, true);
	assert.equal(capabilities.referencesProvider, false);
	assert.equal(capabilities.documentRangeFormattingProvider, false);
	assert.deepEqual(capabilities.executeCommandProvider.commands, ['sample.greet', 'sample.fail']);
});

test('output and unsupported parts are logged', async context => {
	const client = await start(context);
	assert.match(client.log, /printed by the extension\nalso printed/);
	assert.match(client.log, /Not supported: vscode\.window\.createTreeView/);
});

test('completion, also when a provider fails', async context => {
	const client = await start(context, { sample: { greeting: 'hi' } });
	const { items } = await client.request('textDocument/completion', at(0, 0));
	assert.deepEqual(items.map(({ label, insertText, insertTextFormat, kind }) => [label, insertText, insertTextFormat, kind]), [['hi', 'hi', 1, undefined], ['loop', 'loop ${1:x}', 2, 15]]);
	assert.match(client.log, /broken provider/);
});

test('hover, definition and formatting', async context => {
	const client = await start(context);
	assert.equal((await client.request('textDocument/hover', at(1, 5))).contents.value, 'word: é𝒳');
	assert.deepEqual(await client.request('textDocument/definition', at(1, 5)), [{ uri: kUri, range: { start: { line: 0, character: 0 }, end: { line: 0, character: 0 } } }]);
	const [edit] = await client.request('textDocument/formatting', { textDocument: { uri: kUri }, options: { tabSize: 3, insertSpaces: true } });
	assert.equal(edit.newText, '   ');
});

test('diagnostics follow changes', async context => {
	const client = await start(context);
	const { uri, diagnostics } = await client.next('textDocument/publishDiagnostics');
	assert.equal(uri, kUri);
	assert.deepEqual(diagnostics.map(item => [item.range.start.line, item.range.start.character, item.severity]), [[0, 4, 2], [1, 8, 2]]);
	client.notify('textDocument/didChange', { textDocument: { uri: kUri, version: 2 }, contentChanges: [{ text: 'fine' }] });
	assert.deepEqual((await client.next('textDocument/publishDiagnostics')).diagnostics, []);
});

test('code actions and commands', async context => {
	const client = await start(context);
	const edits = [];
	client.onRequest('workspace/applyEdit', ({ edit }) => { edits.push(edit); return { applied: true }; });

	const range = { start: { line: 0, character: 4 }, end: { line: 0, character: 7 } };
	const [fix, greet] = await client.request('textDocument/codeAction', { textDocument: { uri: kUri }, range, context: { diagnostics: [{ range, message: 'x' }] } });
	assert.deepEqual(fix.edit.changes, { [kUri]: [{ range, newText: 'good' }] });
	assert.equal(fix.kind, 'quickfix');

	await client.request('workspace/executeCommand', greet.command);
	assert.equal((await client.next('window/showMessage')).message, 'hello you');
	assert.equal((await client.next('window/showMessage')).message, 'applied: true');
	assert.equal(edits[0].changes[kUri][0].newText, 'you');

	await assert.rejects(client.request('workspace/executeCommand', { command: 'sample.fail' }), /it failed/);
	await assert.rejects(client.request('workspace/executeCommand', { command: 'no.such' }), /no command/);
	await assert.rejects(client.request('textDocument/rename', {}), /not supported/);
});

test('ends with TextMate', async context => {
	const client = await start(context);
	const exited = new Promise(resolve => client.child.on('exit', resolve));
	client.child.stdin.end();
	assert.equal(await exited, 0);
});

test('a folder without an extension', async () => {
	const child = spawn(process.execPath, [kHost, __dirname], { stdio: ['ignore', 'ignore', 'pipe'] });
	assert.equal(await new Promise(resolve => child.on('exit', resolve)), 1);
});

test('positions in documents', () => {
	const document = new TextDocument({ uri: kUri, languageId: 'foo', version: 1, text: 'ab\r\n\ncd' });
	assert.equal(document.fileName, '/work/a b.foo');
	assert.equal(document.lineCount, 3);
	assert.equal(document.lineAt(0).text, 'ab');
	assert.equal(document.lineAt(1).isEmptyOrWhitespace, true);
	assert.equal(document.offsetAt(new Position(2, 1)), 6);
	assert.equal(document.offsetAt(new Position(0, 99)), 2);
	assert.equal(document.offsetAt(new Position(99, 0)), 7);
	assert.deepEqual(document.positionAt(6), new Position(2, 1));
	assert.equal(document.getText(new Range(0, 1, 2, 1)), 'b\r\n\nc');
	assert.equal(document.getWordRangeAtPosition(new Position(1, 0)), undefined);
	assert.equal(Uri.joinPath(Uri.file('/a b'), 'c d', '../e').fsPath, '/a b/e');
});

test('files', async context => {
	const root = fs.mkdtempSync(path.join(os.tmpdir(), 'extension-host-'));
	context.after(() => fs.rmSync(root, { recursive: true }));
	for(const file of ['a.css', 'sub/b.css', 'sub/c.txt', 'lib/d.css', '.git/e.css']) {
		fs.mkdirSync(path.dirname(path.join(root, file)), { recursive: true });
		fs.writeFileSync(path.join(root, file), file);
	}
	const folders = [{ uri: Uri.file(root) }];
	const find = async (...args) => (await findFiles(folders, ...args)).map(uri => path.relative(root, uri.fsPath)).sort();
	assert.deepEqual(await find('**/*.css'), ['a.css', 'lib/d.css', 'sub/b.css']);
	assert.deepEqual(await find('**/*.css', 'lib/**'), ['a.css', 'sub/b.css']);
	assert.deepEqual(await find(new RelativePattern(folders[0], 'sub/*')), ['sub/b.css', 'sub/c.txt']);
	assert.deepEqual(await find(new RelativePattern(path.join(root, 'sub'), '*.css')), ['sub/b.css']);
	assert.equal((await find('**/*.css', undefined, 1)).length, 1);
	assert.deepEqual(await findFiles([], '**'), []);

	const file = Uri.joinPath(folders[0].uri, 'a.css');
	assert.equal((await fileSystem.readFile(file)).toString(), 'a.css');
	assert.equal((await fileSystem.stat(folders[0].uri)).type, FileType.Directory);
	assert.deepEqual((await fileSystem.readDirectory(Uri.joinPath(folders[0].uri, 'sub'))).sort(), [['b.css', FileType.File], ['c.txt', FileType.File]]);

	const documents = new Documents();
	assert.equal((await documents.openOrRead(file)).getText(), 'a.css');
	documents.open({ uri: file.toString(), languageId: 'css', version: 1, text: 'edited' });
	assert.equal((await documents.openOrRead(file.fsPath)).getText(), 'edited');
	await assert.rejects(documents.openOrRead({ content: 'x' }), /create documents/);
});
