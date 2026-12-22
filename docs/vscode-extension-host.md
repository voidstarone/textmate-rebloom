# Extension host (prototype)

`Applications/extension-host` runs the code of a VS Code extension in Node, with a part of the `vscode` module. It is not included in the application, and has no user interface. It is there to find out how far this approach goes.

**An extension's code runs with your permissions**, as in VS Code: it can read and change your files and use the network. Only use it with extensions you trust.

## Trying it

It needs Node 22 or later, and an unpacked extension that is JavaScript in one folder. In the project's `.tm_properties`:

    [ *.html ]
    lspCommand = "node /path/to/textmate/Applications/extension-host/host.js /path/to/extension"

Settings of the extension go in `lspInitOptions`, as `{ "css": { "styleSheets": [ "site.css" ] } }` or `{ "css.styleSheets": [ "site.css" ] }`. What the extension prints, errors, and parts of the API that it looked for but are missing are written to standard error.

Tested with `ecmel.vscode-html-css` 2.1.0, which completes class names from style sheets.

## Design

The host is a language server. TextMate has a client for that protocol, which was modelled on VS Code's API, so providers that an extension registers become the server's capabilities, and nothing had to be added to the application.

| Part | Does |
|---|---|
| `connection.js` | messages on standard input and output |
| `types.js` | classes of the API that are values: positions, edits, URIs, events |
| `documents.js` | copies of the documents open in TextMate |
| `providers.js` | what was registered, and for which documents |
| `configuration.js` | defaults from the manifest, and the user's settings |
| `files.js` | `workspace.fs` and `findFiles` |
| `api.js` | the `vscode` module, commands and diagnostics |
| `extension.js` | the manifest, and activation |
| `server.js` | requests of the protocol, converted for the providers |

There is one process per extension and project, so an extension that hangs or crashes affects neither TextMate nor others. It ends with TextMate.

## What works

Completion, hover, definitions, references, formatting, code actions, diagnostics, commands started by a code action, messages, output channels (in the log), settings, and reading and writing files.

## What does not

- **Commands in menus or with keys.** The protocol has no way to offer them. This needs work in TextMate: listing `contributes.commands` as bundle commands that ask the running host.
- **The active editor.** `window.activeTextEditor` is always undefined, as the protocol doesn't tell. Most extensions with commands need it, along with the selection.
- **Extensions with their own language server**, which use `vscode-languageclient`. They need more of the API, and are better served by running that server directly, see [Language servers](language-servers.md#known-extensions).
- **Views, webviews, tree views, status bar items, quick picks, input boxes, terminals, tasks, debuggers and notebooks.**
- **Registration after activation.** The extension is activated at once, whatever its activation events, and what it registers later is not offered.
- **Several servers for a language.** TextMate uses one, so the host replaces the language's usual server.
- **State** (`globalState`, `workspaceState`) is lost when the process ends, and there are no secrets.
- **File watchers**, cancellation, and changes of settings while running.

## If this is continued

1. Several servers per language, so that the host adds to the usual server. Without it, few would want to use this.
2. The active editor and selection, with a notification of our own.
3. Commands in the menu.
4. Settings to choose an extension, with a confirmation that says that all of its code will run, as for servers now.
