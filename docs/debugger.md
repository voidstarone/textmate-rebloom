# Debugger

TextMate can debug a program with a debug adapter: a separate program that speaks the
[Debug Adapter Protocol](https://microsoft.github.io/debug-adapter-protocol/). With Xcode
or its command line tools installed, `lldb-dap` debugs C, C++, Objective-C and Swift
programs. Other adapters work if they run on their own and talk over standard input and
output, also those of some [VS Code extensions](#adapters-of-vs-code-extensions).

## Launch configurations

They are read from `.vscode/launch.json` in the project folder; comments and trailing
commas are allowed. **Debug → Configuration** chooses one, and **Edit launch.json…**
there opens the file, or offers to create it.

```jsonc
{
	"version": "0.2.0",
	"configurations": [
		{
			"name": "Debug",
			"type": "lldb-dap",
			"request": "launch",
			"program": "${workspaceFolder}/build/app",
			"args": ["--verbose"],
			"cwd": "${workspaceFolder}"
		},
		{
			"name": "Attach",
			"type": "lldb-dap",
			"request": "attach",
			"pid": "${command:pickProcess}"
		}
	]
}
```

- The types `lldb-dap`, `lldb`, `cppdbg` and `swift` use `lldb-dap`. The last three belong to
  other adapters in VS Code, so settings only those know have no effect.
- Other types can have an adapter from an installed VS Code extension, see below.
- For any other type, or to use another adapter, name the adapter with `debugAdapter`, a key of TextMate's own: a
  program, or a list with the program and its arguments, such as
  `["python3", "-m", "debugpy.adapter"]`. Programs are found as for
  [language servers](language-servers.md).
- TextMate does not build: `preLaunchTask` and `postDebugTask` are not run. These and
  `envFile`, `debugServer`, and settings for a terminal are reported in the console.

Supported variables are `${workspaceFolder}`, `${workspaceRoot}`, `${cwd}`,
`${workspaceFolderBasename}`, `${file}`, `${fileBasename}`, `${fileBasenameNoExtension}`,
`${fileExtname}`, `${fileDirname}`, `${relativeFile}`, `${relativeFileDirname}`,
`${lineNumber}`, `${env:NAME}`, `${userHome}`, `${pathSeparator}`, `${/}`, and
`${command:pickProcess}`, which asks for a process ID. A configuration with another one,
such as `${input:…}`, `${config:…}`, `${selectedText}` or `${defaultBuildTask}`, is not
started, and the message names the variable.

### Adapters of VS Code extensions

Installing one of these [extensions](vscode-extensions.md) is enough to use its types:

| Extension | Types | Runs |
|---|---|---|
| `ms-python.debugpy` | `debugpy`, `python` | a part of the extension, with `python3` |
| `xdebug.php-debug` | `php` | a script of the extension, with `node` |
| `elixir-lsp.elixir-ls`, `jakebecker.elixir-ls` | `mix_task` | a script of the extension, needs Elixir |
| `dart-code.dart-code` | `dart` | `dart debug_adapter` from `PATH`; not for Flutter |

- The extension's own code is not run, so what it would add to a configuration is missing. For Python, set `python` to the interpreter of a virtual environment; `${command:python.interpreterPath}` is not supported.
- Child processes of Python programs run, but are not debugged: `subProcess` is always off.
- An update of the extension is another adapter, so you are asked again.

### What runs

A project's `launch.json` can name any program, so nothing is started until you choose
**Start Debugging**. The first time, you are shown the adapter, the program, and all
settings. You are asked again if the configuration, the adapter or the folder is another
one. A change to the program file itself is not noticed.

## Debugging

| Debug menu | Key |
| --- | --- |
| Start Debugging / Pause / Continue | F5 |
| Stop Debugging | ⇧F5 |
| Step Over | F6 |
| Step Into | F7 |
| Step Out | F8 |
| Add or Remove Breakpoint | F9 |

Depending on the keyboard settings, hold fn for these keys. F10 and F11 are not used,
because macOS shows the desktop with F11.

**Breakpoints** are toggled by clicking left of the line numbers, or with F9. The column
for them appears when the project has a `launch.json`, or any file has a breakpoint.
View → Show/Hide Breakpoints overrides that. An
adapter can move a breakpoint to a line with code, and the dot moves too. A hollow dot is
a breakpoint that the adapter rejected, for example because the file is not part of the
program. The console says so as well. Breakpoints are kept until TextMate quits.

**While paused**, an arrow and a highlight show the line of the selected stack frame. The
panel has the call stack, the variables of the frame, fetched as you expand them, and the
console. The console shows output, and evaluates what is typed below it; ↑ and ↓ recall
earlier expressions. With `lldb-dap`, the field accepts LLDB commands, too.

**Stopping**, closing the window, or quitting ends a program that the debugger launched,
and the adapter. A program it attached to is left running. If an adapter does not react,
it is killed after a few seconds.

## Limits

- One program is debugged at a time.
- The program has no terminal, and no standard input.
- No conditional, function or data breakpoints, watch expressions, or disassembly. Values
  can't be edited, other than by evaluating an assignment.
- Up to 500 children of a variable are shown.

## Code

`Frameworks/dap` is the protocol: transport, launch configurations, and the session. It
has no user interface. `Frameworks/Debugger` is the panel, the breakpoints, and the
controller that each window has. The suites are `dap`, `dap_session` (with the scripted
adapter `fake_dap.py`), `dap_lldb` (with `lldb-dap`; skipped without it), and `Debugger`.

To see the panel without starting TextMate, set `DEBUGGER_SNAPSHOT_DIR` to a folder and
run `debugger_tests`: it debugs a small program and writes images of the window.
