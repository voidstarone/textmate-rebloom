# VS Code extensions

TextMate can install the declarative parts of a VS Code extension as a bundle. In **Settings → Bundles**, click **Add VS Code Extension…** and choose `.vsix` files, or folders of unpacked extensions such as those in `~/.vscode/extensions` (where the panel opens). Several can be chosen at once. Opening a `.vsix` file in TextMate, or dropping it on the icon, does the same.

Before anything is installed, a summary lists what each extension adds, and what in it is not supported.

## What is converted

| VS Code | TextMate |
|---|---|
| Grammars, also those injected into other grammars | Language grammars, with the file types and first line pattern of the extension's language |
| Language configurations | Settings for comments, bracket highlighting, typing pairs, indentation and folding |
| Snippets | Snippets with the same tab triggers, limited to the same languages |
| Color themes | Themes, in **View → Theme** |

Everything else needs VS Code to run the extension's code: commands, completion, debuggers, views, and so on. An extension that only has those can't be installed, unless its language server is known to TextMate.

Such a server is not used unless you choose it in **Settings → Language Servers**, see [Language servers](language-servers.md#servers-of-vs-code-extensions). Until then, nothing of the extension's code is run. If the server is part of the extension, install the extension from its unpacked folder and keep that folder: the bundle has only the folder's location, not the server. The summary shows the server's command, or that it can't be used.

Some details differ:

- TextMate's regular expression library does not support look-behind of variable length. Rules using it are ignored, and the summary gives their number.
- Semantic highlighting colors and "on enter" rules are not converted.
- In snippets, variables for the date, clipboard, and the like run a shell command. Transforms on these are dropped. Code in backticks, which TextMate would run, is inserted as text as in VS Code.

## Languages you already have

When another bundle has a grammar for the same scope, such as `source.python`, the extension's grammar is installed but disabled, and its language configuration is left out: having two would make it arbitrary which is used. To switch, disable the other bundle's grammar in the Bundle Editor and install the extension again.

## Updating and removing

Installing an extension again replaces its bundle. Extensions are not updated automatically. They are listed under **VS Code** in Settings → Bundles; clear the checkbox to remove one.

The bundles are in `~/Library/Application Support/TextMate/Pristine Copy/Bundles`, named after the extension (`publisher.name.tmbundle`). Changes made in the Bundle Editor are stored separately and are kept when the extension is installed again.
