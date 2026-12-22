# TextMate

A experimental fork of tectiv3/textmate, where I'm making large changes to make it work as a simple AI harness and VSC replacement.

Added features:
- Terminal panel, with multiple tabs ([docs](docs/embedded-terminal.md)).
- MCP Server allowing agents to interogate the editor ([docs](docs/editor-context-mcp.md)).
- A2A support for inter-agent communication ([docs](docs/terminal-a2a.md)).
- Wysiwyg theme editor ([docs](docs/theme-editor.md)).
- Worktree, Folder and file comparison tool ([docs](docs/compare.md)).
- Repository history: a commit graph of local branches and worktrees, coloured to match a sidebar of branch pills ([docs](docs/history.md)).
- Reworked projects panel ([docs](docs/project-popup.md)).
- Language servers set up per language in Settings → Language Servers ([docs](docs/language-servers.md)).
- One page with every language, the bundles supporting it, and which of their parsers, snippets, commands and settings are used ([docs](docs/languages.md)).
- Grammars, snippets, color themes, file icon themes, language configurations and editor defaults of VS Code extensions installed as bundles, with the language servers and debug adapters of some ([docs](docs/vscode-extensions.md)).
- Debugger for C, C++ and other languages with a standalone debug adapter, configured by `.vscode/launch.json` ([docs](docs/debugger.md)).
- Surfaced scoped bundles in the top menu for faster access.
- Split editor with two panes: with a language server ([docs](docs/language-servers.md)), ⌘-click goes to a definition in the same pane and ⌥-click or ⌥⌘-click shows it in the other one. On the definition itself, both show its references. Implementations are included; if there are several places, a menu lists them, and pressing a number picks one. Right-click a name for these and its references, callers, quick help, rename and code actions. ⌥-click a file in the file browser, or choose Open in Other Pane from its context menu, to open it in the pane you are not using; that pane then has the focus, so the next ⌥-click uses the first one again. View → Show Split Editor opens and closes the second pane. Each pane has its own tab bar; drag the line between the panes to resize them. A new second pane gets half of the space, or less if the first one would have under 80 columns.

## Building

Requires macOS 14 or later, Xcode (or its command line tools), CMake and Ninja. Swift is optional; without it the OakSwiftUI framework is skipped.

```bash
brew install cmake ninja
git submodule update --init --recursive
make
```

`make` produces an incremental debug build with AddressSanitizer enabled. Use `make release` for an optimized build, and `make clean` to remove both build directories.

## Running

```bash
make run
```

This builds the debug version and opens `build-debug/Applications/TextMate/TextMate.app`. Quit any running debug copy first, otherwise macOS brings the old one to the front instead of launching the new build.

The debug build uses its own bundle ID, so it can run alongside an installed copy of TextMate.

## Deploying on pull

To have every `git pull` that brings changes into `main` build the release app and install it as `/Applications/TextMate Rebloom.app`, run this once per checkout:

```bash
scripts/setup_deploy_hooks.sh
```

It checks what the machine needs and installs git hooks that call `scripts/githooks/deploy`. The build runs in the background and logs to `.git/deploy.log`; if the app is open, the new one is installed when you quit it. Uncommitted changes in the checkout are built too. To deploy without a pull, run `scripts/githooks/deploy --run`.

## Legal

The source for TextMate is released under the GNU General Public License as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later version.

TextMate is a trademark of Allan Odgaard.