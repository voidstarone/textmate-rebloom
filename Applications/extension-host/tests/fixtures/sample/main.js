const vscode = require('vscode');

exports.activate = context => {
	console.log('printed by the extension');
	process.stdout.write('also printed\n');
	const greeting = () => vscode.workspace.getConfiguration('sample').get('greeting');
	const word = (document, position) => document.getText(document.getWordRangeAtPosition(position));
	const problems = vscode.languages.createDiagnosticCollection('sample');
	const check = document => problems.set(document.uri, [...document.getText().matchAll(/bad/g)].map(match =>
		new vscode.Diagnostic(new vscode.Range(document.positionAt(match.index), document.positionAt(match.index + 3)), 'This is bad', vscode.DiagnosticSeverity.Warning)));

	context.subscriptions.push(
		problems,
		vscode.workspace.onDidOpenTextDocument(check),
		vscode.workspace.onDidChangeTextDocument(event => check(event.document)),
		vscode.workspace.onDidCloseTextDocument(document => problems.delete(document.uri)),
		vscode.languages.registerCompletionItemProvider('foo', {
			provideCompletionItems() {
				const snippet = new vscode.CompletionItem('loop', vscode.CompletionItemKind.Snippet);
				snippet.insertText = new vscode.SnippetString('loop ${1:x}');
				return [new vscode.CompletionItem(greeting()), snippet];
			},
		}, '.'),
		vscode.languages.registerCompletionItemProvider('*', { provideCompletionItems() { throw new Error('broken provider'); } }),
		vscode.languages.registerCompletionItemProvider({ language: 'other' }, { provideCompletionItems: () => [new vscode.CompletionItem('wrong language')] }),
		vscode.languages.registerHoverProvider({ scheme: 'file', pattern: '**/*.foo' }, { provideHover: (document, position) => new vscode.Hover(`word: ${word(document, position)}`) }),
		vscode.languages.registerDefinitionProvider('foo', { provideDefinition: document => new vscode.Location(document.uri, new vscode.Position(0, 0)) }),
		vscode.languages.registerDocumentFormattingEditProvider('foo', {
			provideDocumentFormattingEdits: (document, options) => [vscode.TextEdit.insert(new vscode.Position(0, 0), ' '.repeat(options.tabSize))],
		}),
		vscode.languages.registerCodeActionsProvider('foo', {
			provideCodeActions(document, range, { diagnostics }) {
				const action = new vscode.CodeAction('Fix', vscode.CodeActionKind.QuickFix);
				action.edit = new vscode.WorkspaceEdit();
				action.edit.replace(document.uri, diagnostics[0]?.range ?? range, 'good');
				return [action, { title: 'Greet', command: 'sample.greet', arguments: ['you'] }];
			},
		}),
		vscode.commands.registerCommand('sample.greet', async name => {
			vscode.window.showInformationMessage(`${greeting()} ${name}`);
			const edit = new vscode.WorkspaceEdit();
			edit.insert(vscode.workspace.textDocuments[0].uri, new vscode.Position(0, 0), name);
			vscode.window.showInformationMessage(`applied: ${await vscode.workspace.applyEdit(edit)}`);
		}),
		vscode.commands.registerCommand('sample.fail', () => { throw new Error('it failed'); }),
	);
	if(vscode.window.createTreeView)
		throw new Error('unexpected');
};
