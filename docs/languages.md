# Languages

**Settings → Languages** lists the languages TextMate knows. Below each are the plugins supporting it: bundles, including [VS Code extensions](vscode-extensions.md) added as one. Below a plugin are the parts it has for that language:

| Part | What it is |
|---|---|
| Parser | The grammar, which recognizes the language's syntax |
| Grammar additions | Grammars that add to the parser in use ("injections") |
| Snippets | |
| Commands and macros | |
| Language settings | Comment markers, indentation, what Return inserts, and so on |
| Language server | See [Language servers](language-servers.md) |

The search field finds languages by name, scope, file type, or the bundle with the parser. Space switches the selected row. Selecting a row shows more about it below the list.

## Where things come from

The icon before a plugin's name tells what it is: a puzzle piece for a TextMate bundle, a box for a VS Code extension, and a server for a language server that is part of neither. **Origin** says more:

| Origin | Link |
|---|---|
| TextMate bundle | **Show in Bundles**, or **Open in Bundle Editor** if it was not installed from **Settings → Bundles** |
| TextMate bundle, edited by you (with changes made in the Bundle Editor) | the same |
| TextMate bundle, added by you (only in your own bundles folder) | **Open in Bundle Editor** |
| VS Code extension, with its identifier (`publisher.name`) and version | **Show in Extensions**, the **VS Code Extensions** tab of Settings → Bundles |
| Language server: the built-in default, your own command, or the extension it is from | **Server Options** |

The link opens the place where it is managed, with it selected. It is also in the context menu, and Return follows it for the selected row. For the parts of a plugin, these lead to the plugin. The tooltip of a part names its plugin, and that of a plugin its folder.

## What can be switched

- **A language has one parser.** Turning one on turns off the others. Clicking the one in use turns it off, leaving the language without one. Grammar additions are not parsers, and any number can be on.
- **A language has one language server**, or none. Turning on that of a VS Code extension first asks, showing the program that will run. **Server Options…** leads to its command and initialization options.
- **A plugin's checkbox** switches all of its parts, except that its language server is only ever turned on by itself. Turning off the plugin whose parser is in use returns the language to another plugin's parser, if there is one.
- **Only the language the row is under changes.** A plugin with snippets for JavaScript and TypeScript can have them off for JavaScript alone. In embedded code, the language at the caret counts. Language servers are the exception: some serve several languages with a single setting, and their row names the others.
- Items that are not limited to a language are not listed. Neither are themes.
- What was disabled in the Bundle Editor stays disabled, and is shown so.

Changes apply at once, also to open files and to grammars including the language, such as JavaScript in HTML. Only when a language is left without a parser do open files keep the one they have until they are opened again. Files of that language are then no longer recognized by their name.

## Defaults

Until you change something, bundles work as they did before there was this page. If several have a parser for a language, the one in use is:

1. the one you chose
2. the one that was in use so far. TextMate remembers it, so another one does not take over when it is installed, also while TextMate is not running.
3. one that is not off by default. VS Code extensions added while another bundle has the language have their parser and language settings off by default. If several are left, it is the one TextMate loaded last, which is what was used before there was a choice.
4. one that is off by default, when there is no other

When the parser in use is uninstalled, the next one by these rules takes its place. If it is installed again, it is used again. So updating a bundle changes nothing.

Language settings that are off by default are on while the parser of the same plugin is in use. Where settings or snippets of several plugins conflict, those of the plugin whose parser you chose win.

## What counts as the same language

Grammars are for the same language when

- they have the same root scope, such as `source.python`, or
- their root scopes are known names for the same language, such as `source.css.scss` and `source.scss`, or
- a VS Code extension declares its grammar to be for a language whose usual scope is that of the other.

Sharing a file type or the start of a scope is not enough: HTML and its template languages, or Ruby and Ruby on Rails, are separate languages. If a single bundle has several scopes that would be one language, it needs all of them, and they are listed separately.

A plugin is listed under a language if the scope selectors of its items name the language's scope or the start of it. HTML's snippets for `text.html` are therefore also listed under, and can be turned off for, Markdown (`text.html.markdown`).

When the parsers of a language have different root scopes, files get that of the one in use, and other bundles' items for only the other scope do not apply.

## Where it is stored

In TextMate's preferences: your choices under `languageChoices`, and the parsers in use that you did not choose under `languageParsersUsed`. Bundles are not changed, so choices survive updates of a bundle and can't conflict with them. The `gtm` command line tool ignores the choices.
