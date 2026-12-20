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
| File icon themes | Icons for the file browser, in **Settings → Projects → File icons** |

Everything else needs VS Code to run the extension's code: commands, completion, debuggers, views, and so on. An extension that only has those can't be installed. For language servers, see [Language servers](language-servers.md).

Some details differ:

- TextMate's regular expression library does not support look-behind of variable length. Rules using it are ignored, and the summary gives their number.
- Semantic highlighting colors and "on enter" rules are not converted.
- In snippets, variables for the date, clipboard, and the like run a shell command. Transforms on these are dropped. Code in backticks, which TextMate would run, is inserted as text as in VS Code.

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

When another bundle has a grammar for the same scope, such as `source.python`, the extension's grammar is installed but disabled, and its language configuration is left out: having two would make it arbitrary which is used. To switch, disable the other bundle's grammar in the Bundle Editor and install the extension again.

## Updating and removing

Installing an extension again replaces its bundle. Extensions are not updated automatically. They are listed under **VS Code** in Settings → Bundles; clear the checkbox to remove one.

The bundles are in `~/Library/Application Support/TextMate/Pristine Copy/Bundles`, named after the extension (`publisher.name.tmbundle`). Changes made in the Bundle Editor are stored separately and are kept when the extension is installed again.
