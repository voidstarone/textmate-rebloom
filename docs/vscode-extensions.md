# VS Code extensions

TextMate can install the declarative parts of a VS Code extension as a bundle. Find one in **Settings → Bundles**, on the **VS Code Extensions** tab, see [Finding extensions](#finding-extensions).

To add one that you already have, click **Add VS Code Extension…** and choose `.vsix` files, or folders of unpacked extensions such as those in `~/.vscode/extensions` (where the panel opens). Several can be chosen at once. Opening a `.vsix` file in TextMate, or dropping it on the icon, does the same, and shows it on that tab.

Before anything is installed, a summary lists what each extension adds, and what in it is not supported.

## Finding extensions

Type in the search field of the **VS Code Extensions** tab to search the extensions available on [Open VSX](https://open-vsx.org), the registry run by the Eclipse Foundation. Microsoft's own marketplace may only be used with Microsoft's products, so some extensions there can't be found this way.

Each result shows its identifier (`publisher.name`), version, downloads, and whether Open VSX has verified the publisher. Go by the identifier, as several extensions can have the same name. **Install** downloads the extension and then shows the summary of what TextMate can use, as for any other. Many extensions only run code and have nothing for TextMate, which is known only after the download. **Update** is shown for an installed extension when there is a newer version.

Turn on **Only search installed** to search the installed extensions by name and identifier instead. With an empty search field, they are listed in either case.

What is sent and checked:

- What you type is sent to open-vsx.org when you pause typing. Nothing is sent while the field is empty or **Only search installed** is on. Which extensions you have installed is not sent, nor are cookies or the version of TextMate. As with any website, the server sees your IP address.
- Connections are encrypted and go only to open-vsx.org and openvsx.eclipsecontent.org, which has the files. Downloads are limited to 250 MB.
- A download is compared with the SHA-256 checksum published with it, which detects a damaged download. The checksum is from the same server, so it does not prove who made the extension.
- If an extension has several packages, TextMate asks for the one for your Mac's processor. Otherwise the package for all platforms is used.

## What is converted

| VS Code | TextMate |
|---|---|
| Grammars, also those injected into other grammars | Language grammars, with the file types and first line pattern of the extension's language |
| Language configurations | Settings for comments, bracket highlighting, typing pairs, indentation, folding, and what Return inserts (“on enter” rules) |
| Editor defaults for a language | Tab size, soft tabs, and soft wrap, for files whose `.tm_properties` settings have nothing about it |
| Snippets | Snippets with the same tab triggers, limited to the same languages |
| Color themes | Themes, in **View → Theme** |
| File icon themes | Icons for the file browser, in **Settings → Projects → File icons** |

Everything else needs VS Code to run the extension's code: commands, completion, views, and so on. An extension that only has those can't be installed, unless TextMate knows its language server or debug adapter. There is a [prototype](vscode-extension-host.md) that runs the code of some extensions.

## Language servers and debug adapters

A server is not used unless you choose it in **Settings → Languages** or **Settings → Language Servers**, see [Language servers](language-servers.md#servers-of-vs-code-extensions). A debug adapter is used for the types in `launch.json` that it is for, and you are asked before it runs, see [Debugger](debugger.md#adapters-of-vs-code-extensions). Until then, nothing of the extension's code is run. The summary shows what the extension has, or that it can't be used.

If the program is part of the extension, where it is depends on how the extension was added:

- From Open VSX or a `.vsix` file: TextMate unpacks the extension to `~/Library/Application Support/TextMate/VS Code Extensions`. It is removed when you uninstall the extension, and replaced by an update.
- From an unpacked folder: it stays there, so keep that folder.

An extension added from a `.vsix` file by an earlier version of TextMate has to be added again for this. macOS may refuse to run a program from a file that was downloaded with a browser; those TextMate downloads itself are not affected.

## Differences

Some details differ:

- Rules with an invalid regular expression are ignored, and the summary gives their number. TextMate uses the same regular expression library as VS Code (Oniguruma), so this should be rare.
- Semantic highlighting colors are not converted, as TextMate has no semantic highlighting.
- Of the editor defaults, those for all languages are ignored, and so is formatting on save, which would change files without you having asked for it.
- In snippets, variables for the date, clipboard, and the like run a shell command. Transforms on these are dropped. Code in backticks, which TextMate would run, is inserted as text as in VS Code.

## "On enter" rules

These rules continue a `///` comment on the next line, put the caret on an indented line of its own between two tags, and so on. They are converted to the setting `onEnterRules`, which any bundle can use. The format is that of VS Code:

    { onEnterRules = (
        { beforeText = '^\s*///'; action = { indent = 'none'; appendText = '/// '; }; },
        { beforeText = '\($'; afterText = '^\)'; action = { indent = 'indentOutdent'; }; }
    ); }

- `beforeText` is a regular expression for the text of the line before the caret. `afterText` (the rest of the line) and `previousLineText` (the line above) are optional. The first rule for which all match is used.
- `indent` is `none` (same indent as the current line), `indent`, `outdent`, or `indentOutdent`, which adds two lines and leaves the caret on the first, indented one.
- `appendText` is inserted after the indent. A tab at its start is one level of indent. `removeText` is the number of characters to remove from the end of the current line's indent.

When no rule matches, Return indents according to the indentation patterns, as it does without the setting. An empty list turns off the rules for a more specific scope. Bundle items with Return as their key equivalent, such as those of the Source and HTML bundles, take precedence over the rules.

Differences from VS Code:

- A rule with a regular expression that TextMate can't use is left out, and the summary gives their number.
- VS Code ignores brackets in strings and comments when matching the rules, and in embedded code only looks at the text in the language of the caret. TextMate always matches the whole line.

## File icon themes

Choose an installed theme in **Settings → Projects → File icons**; **Default** has the standard icons. The theme is used for the file browser, and wherever else TextMate shows the icon of a file, such as Open Quickly, search results and menus. Source control badges and the badge of links are shown on top.

An icon is looked up as in VS Code: by file name, then by extension (the longest first), then by language, and last the theme's icon for any file. Folders go by name, and can have another icon when expanded. The theme's variants for light appearance and for increased contrast are used when they apply.

- The language of a file follows from its name: from the file types of the installed grammars, also those of VS Code extensions. Settings such as `fileType` in `.tm_properties` and the content of the file are not considered, and without a grammar for it, a file has no language.
- Icons can be SVG, PNG, JPEG, GIF or WebP images, or characters in a font (WOFF, WOFF2, TrueType or OpenType). Images that refer to other files or to the web are left out, and the summary gives the number of icons that can't be used.
- SVG images are drawn by macOS, which blurs the parts that use a `<mask>`.
- When a theme has no icon for a file or folder, the standard one is shown. Applications and volumes always have their own.
- Product icon themes, for VS Code's own buttons, are not supported. Neither is hiding the disclosure triangles, which some themes ask for.

When the bundle with the chosen theme is removed, the standard icons are used. Installing it again brings the theme back.

## Languages you already have

When another bundle has a grammar for the same language, such as Python, the extension's grammar and language configuration are installed but off, so that the other bundle stays in charge. To switch, turn on the extension's parser in **Settings → Languages**, see [Languages](languages.md). Its language configuration then follows.

Extensions added with an earlier version of TextMate lack their language configuration in this case, and their grammar is shown as disabled in the Bundle Editor. Add them again to be able to switch.

## Updating and removing

Installing an extension again replaces its bundle. Extensions are not updated automatically; search for one to see whether there is a newer version. Installed ones are listed on the **VS Code Extensions** tab of Settings → Bundles with their identifier (`publisher.name`) and version. Clear the checkbox to remove one.

The bundles are in `~/Library/Application Support/TextMate/Pristine Copy/Bundles`, named after the extension (`publisher.name.tmbundle`). Changes made in the Bundle Editor are stored separately and are kept when the extension is installed again.
