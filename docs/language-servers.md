# Language servers

**Settings → Language Servers** lists the languages with the language server each one uses. The same page opens from **Language Server Settings…** in the status bar's LSP menu. Servers can also be turned on and off in **Settings → [Languages](languages.md)**, among the other parts of a language.

- **The checkbox** turns the language's server on in every project. All are off at first. A project can override this, see [Per project](#per-project).
- **Command** is the server and its arguments. Clear it to get the default command back, or that of the [VS Code extension](#servers-of-vs-code-extensions) you chose. **Source** shows which of these is used. **Choose Server…** picks the executable of the selected language's server and keeps the arguments. TextMate does not install servers; **Status** shows whether the executable was found, and its tooltip where.
- **Initialization options** is a JSON object passed to the selected language's server, and returned when it asks for its configuration. Text that is not a JSON object is not saved.

**+** adds a language that is not listed, by its file extension or its grammar's scope without `source.` (`zig` for `source.zig`). **−** removes one you added.

Changes apply to open files at once, starting and stopping servers as needed. Files in the same project with the same command and options share a server; languages with different servers each get their own.

## Servers of VS Code extensions

An installed [VS Code extension](vscode-extensions.md) can have another server for a language than the default. It is never used by itself: select the language, choose the extension next to **Server**, and confirm the command that TextMate shows. Choose **Default** to stop using it. Choosing does not turn the language on, its checkbox does. In **Settings → Languages**, turning on the extension's server does both, after the same confirmation.

What runs for a file is, in this order:

1. `lspCommand` in `.tm_properties`
2. the version of the server that the project's `.tool-versions` selects, see [asdf](#asdf)
3. your own command in Settings
4. the server of the extension you chose
5. the default command

The initialization options belong to the language, and are sent to whichever of the last four runs.

Uninstalling the extension returns to the default and forgets your choice, also when its bundle was deleted in Finder. After installing it again you need to choose its server again. Adding an extension again without uninstalling it first is an update, see below.

### Updates of an extension

VS Code has a folder for each version of an extension. TextMate offers the server of the newest one next to the folder that was added, so the extension does not need to be added again. For an extension from Open VSX or a `.vsix` file, installing the new version is the update. **Ask again when an extension's server changes** sets what happens to servers you already chose, for all languages:

- **On**, the default: the new version is not run until you choose it again. Meanwhile neither version runs: the language uses its default command, and its **Source** is orange.
- **Off**: the new version is used for files opened from then on. This is convenient, but programs from the extension's publisher then run without you having seen that they changed. A bad update, or anything able to write to the folder with the extensions, gets to run code as you.

When off, only other versions in the same folder are accepted, whose `package.json` names the same extension, and only a server file that is inside the extension. A server you did not choose still needs to be chosen. Turning the setting on again asks about everything that changed since you last chose.

### Known extensions

Extensions do not declare their server, so TextMate has a list of known ones:

| Extension | Languages | Runs |
|---|---|---|
| `charliermarsh.ruff` | Python | `ruff server` of the extension (linting and formatting only) |
| `detachhead.basedpyright` | Python | a script of the extension, with `node` |
| `elixir-lsp.elixir-ls`, `jakebecker.elixir-ls` | Elixir | a script of the extension, needs Elixir |
| `hashicorp.terraform` | Terraform | `terraform-ls serve` of the extension |
| `mads-hartmann.bash-ide-vscode` | Shell Script | a script of the extension, with `node` |
| `ms-azuretools.vscode-containers` | Dockerfile | a script of the extension, with `node` |
| `ms-pyright.pyright` | Python | a script of the extension, with `node` |
| `myriad-dreamin.tinymist` | Typst | `tinymist lsp` of the extension |
| `redhat.vscode-yaml` | YAML | a script of the extension, with `node` |
| `rust-lang.rust-analyzer` | Rust | `rust-analyzer` of the extension |
| `sumneko.lua` | Lua | `lua-language-server` of the extension |
| `svelte.svelte-vscode` | Svelte | a script of the extension, with `node` |
| `denoland.vscode-deno` | JavaScript, TypeScript | `deno lsp` from `PATH`. Outside of projects with a `deno.json`, it may need the option `{ "enable": true }`. |
| `jnoortheen.nix-ide` | Nix | `nixd` from `PATH` |
| `ms-python.vscode-pylance` | Python | `basedpyright-langserver --stdio` from `PATH` |
| `ocamllabs.ocaml-platform` | OCaml | `ocamllsp` from `PATH` |
| `swiftlang.swift-vscode` | C, C++, Objective-C, Objective-C++ | `sourcekit-lsp` from `PATH`, the default for Swift |
| `ziglang.vscode-zig` | Zig | `zls` from `PATH` |

Languages without a default server, such as Zig, are listed while such an extension is installed.

- **Servers that are part of an extension** are programs from its publisher, run from the extension's folder. They are only available when the extension was installed from an unpacked folder, as in `~/.vscode/extensions`, not from a `.vsix` file. The folder must stay in place, or be replaced by that of a newer version as VS Code does. Otherwise the server is shown as not found until you add the extension again in **Settings → Bundles → VS Code Extensions**. A server file that links to something outside of the extension is not offered.
- **Servers from `PATH`** are not installed by TextMate. They are shown as not found like any other.
- The server of Pylance may only be used with Microsoft's products, so a free alternative takes its place. The same goes for the C/C++ extension (`ms-vscode.cpptools`), for which that is `clangd`, the default.
- Extensions not in the list, or whose server is the default, change nothing.

## asdf

Servers installed with [asdf](https://asdf-vm.com) are found without adding its shims to `PATH`. A file's server runs with the version selected by the closest `.tool-versions` naming its tool, in the file's folder or one above, so projects (or folders of one project) with different versions get separate servers:

- A command without a folder, such as `gopls`, or an asdf shim uses that version, or the one in `~/.tool-versions`.
- A location chosen with **Choose Server…**, or that of an extension's server, is the default. A project's own `.tool-versions` replaces it, `~/.tool-versions` does not.
- This includes the server of a VS Code extension you chose: the project's version of the same server runs instead, such as `pyright-langserver` for the Pyright extension's script.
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
