# Language servers

**Settings → Language Servers** lists the languages with the language server each one uses. The same page opens from **Language Server Settings…** in the status bar's LSP menu.

- **The checkbox** turns the language's server on in every project. All are off at first. A project can override this, see [Per project](#per-project).
- **Command** is the server and its arguments. Clear it to get the default command back. **Choose Server…** picks the executable of the selected language's server and keeps the arguments. TextMate does not install servers; **Status** shows whether the executable was found, and its tooltip where.
- **Initialization options** is a JSON object passed to the selected language's server, and returned when it asks for its configuration. Text that is not a JSON object is not saved.

**+** adds a language that is not listed, by its file extension or its grammar's scope without `source.` (`zig` for `source.zig`). **−** removes one you added.

Changes apply to open files at once, starting and stopping servers as needed. Files in the same project with the same command and options share a server; languages with different servers each get their own.

## asdf

Servers installed with [asdf](https://asdf-vm.com) are found without adding its shims to `PATH`. A file's server runs with the version selected by the closest `.tool-versions` naming its tool, in the file's folder or one above, so projects (or folders of one project) with different versions get separate servers:

- A command without a folder, such as `gopls`, or an asdf shim uses that version, or the one in `~/.tool-versions`.
- A location chosen with **Choose Server…** is the default. A project's own `.tool-versions` replaces it, `~/.tool-versions` does not.
- If the selected version does not have the server, the default is used. Install the server for that version and run `asdf reshim`.

Versions selected in other ways, such as `.ruby-version`, work when the server is only available as a shim. After changing `.tool-versions`, use **Restart Server** in the status bar's LSP menu.

## Per project

The page in Settings holds the defaults. A project's `.tm_properties` overrides them, for all its files or some file types:

| Setting | Effect |
|---|---|
| `lspEnabled` | `true` runs the server here although the language is off in Settings, `false` runs none although it is on. |
| `lspCommand` | The server to run, replacing the language's command and its initialization options. Setting it turns the server on, unless `lspEnabled` is `false`. |
| `lspInitOptions` | Initialization options, replacing the language's. |
| `lspRootPath` | The project's folder. By default it is found from files such as `.git` or `package.json`. |

```ini
[ source.python ]
lspCommand = "pylsp"
```
