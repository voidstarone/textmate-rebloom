# Manual test checklist

The automated tests (`ctest` in `build-debug`) cover the editor's frameworks,
Compare, History, textmate-mcp, and A2A routing. Some behaviour can only be seen in the
running app: windows, menus, drag and drop, Settings, and real agents or
language servers. Run through these before a release, or after changing the
area concerned. Each check says what to do and what you should see.

Use a release build (`make release`), installed in `/Applications`, so that
`mate`, the `tm-*` launchers and Settings behave as for users.

## Release build

- [ ] **Embedded helpers are current.** Change only `Applications/mate/src/mate.mm`
  (e.g. a comment), run `make release`, and compare
  `build-release/Applications/mate/mate` with
  `TextMate.app/Contents/MacOS/mate`: the app's copy is newer (it differs only
  by its signature).

## Agents and reviews (A2A)

- [ ] **A review between two agents.** In one project, open two terminal tabs:
  `tm-claude` and `tm-codex`. Ask the first to make a small change and request a
  review. The second tab shows "TextMate: review request … is waiting", its
  agent claims and answers it, and the first agent receives the findings.
- [ ] **A reviewer that cannot be prompted.** With only GitHub Copilot
  (`tm-copilot`) as the other agent, request a review: it fails at once with
  `reviewer_unpromptable`, naming how to start a reviewer that reports status.
- [ ] **A long review.** Have the reviewer take more than ten minutes: the
  requester gets `inProgress` and continues with `a2a_wait_review`.
- [ ] **Return releases a held prompt.** In the reviewer's tab, type something
  and delete it, then request a review from the other tab: nothing is typed.
  Press Return on the empty line: the review request is typed within ~2 s.
- [ ] **Status reports.** A Codex tab shows a status icon (spinner while
  working). If not, `~/Library/Logs/TextMate/agent-status.log` says why.

## Debugger

Use a folder with a small C program built with `clang -g`.

- [ ] **Start to finish.** Debug → Start Debugging offers to create `launch.json`. Set
  `program`, click left of a line number, and press F5: the dialog shows the program, then
  the arrow stops at the breakpoint. F6, F7 and F8 step, F5 continues to the end.
- [ ] **Nothing is left running.** While paused, close the window; repeat and quit
  TextMate. `pgrep -fl lldb-dap` and `pgrep` for the program find nothing.
- [ ] **Panel.** Drag its divider, hide and show it, and use it with the terminal panel
  and the split editor open.

## Language servers (LSP)

Use a project with a language server (e.g. TypeScript, Python, Rust).

- [ ] **Non-ASCII lines.** On a line with `é` or an emoji before the cursor,
  hover, Go to Definition and completion refer to the right symbol, and Rename
  replaces exactly the symbol.
- [ ] **Rename across files.** Rename a symbol used in another file that is
  open with unsaved changes: that buffer is edited (undoably), its unsaved
  changes are kept, and the file on disk is not rewritten.
- [ ] **Slow server.** Open a project whose server takes long to start (e.g.
  jdtls, a large Rust workspace): once it is ready, hover and diagnostics work
  for documents opened before then.
- [ ] **Restart.** Restart the server: the old one exits normally (no
  "terminated" in its log) and diagnostics come back.

- [ ] **Split editor.** In a file with a language server, ⌥-click a name: its
  definition opens in a second pane beside the first, with keyboard focus.
  ⌥-click there: the first pane is used, never a third. ⌥⌘-click does the same.
  On a definition itself, e.g. a struct's name, its references are shown. ⌘-click stays in the
  same pane, and ⌥-drag still makes a column selection. Show one file in both
  panes and type: the other pane redraws at once and does not scroll. ⌘S, the
  title and the selected tab follow the focused pane. Drag the divider, and
  toggle the file browser and the HTML output with the split open.

- [ ] **Several definitions.** ⌘-click and ⌥-click a name with more than one
  implementation (e.g. an interface method): a menu appears at the name. Press
  a number: that place opens, in the same or the other pane. Escape does nothing.

- [ ] **Split panes.** Opening the second pane leaves the first one at least 80
  columns wide if there is room, and the file browser as wide as it was.
  The panes fill the window at any size, also with the file
  browser, terminal and HTML output shown, and the line between them drags.
  Each has its own tab bar: select, close, reorder and drag tabs between them.
  Closing a pane's last tab closes the pane; Hide Split Editor keeps its tabs.
- [ ] **Open in the other pane.** ⌥-click a file in the file browser: it opens in
  a second pane, which gets the focus. ⌥-click another: it opens in the first
  one, and so on. An ⌥-double-click opens the file once. With several files
  selected, right-click one and choose Open in Other Pane: all open in the same
  pane, the clicked one selected. ⌥-click the name of a selected file: it is
  opened, not renamed. ⌥-drag still copies a file, ⌥-clicking a triangle still
  expands all levels, and ⌥-double-clicking a package shows its contents.
- [ ] **Symbol context menu.** Right-click a name, also in the pane without
  focus: the caret moves there and the menu starts with Jump to Definition.
  Try each item, including Refactor ▸ Rename…. Right-click in blank space, and
  in a file without a language server: only the usual items show.

## Formatters

- [ ] **The prompt.** In a project whose `.tm_properties` sets
  `formatCommand`, save a file: "Run this formatter?" appears once. Run formats;
  Don't Run saves unformatted. Saving again does not ask.
- [ ] **Settings → Formatters.** The command is listed with its answer. Untick
  Allowed: the next save does not format. Remove it: the next save asks again.
- [ ] **Bookmarks survive formatting.** Set bookmarks, save with a formatter
  that changes one line elsewhere: the bookmarks stay.

## Compare

- [ ] **Files under /tmp.** `tm-compare /tmp/a.txt /tmp/b.txt`, copy a change,
  ⌘S: it saves (paths show as `/private/tmp/…`).
- [ ] **A symlinked file.** Drop a symlink to a file (e.g. `~/.zshrc` from a
  dotfiles repository) and another file onto New Comparison: a text diff, not
  "symbolic link".
- [ ] **Nested worktree.** Compare a repository with a worktree inside it
  (e.g. `.worktrees/feature`), edit a file in the worktree in TextMate: the
  comparison refreshes.
- [ ] **Uncommitted changes.** In a worktree with an edited, a staged, a
  deleted and a new file, choose Projects → View Uncommitted Changes: exactly
  those four are listed, HEAD on the left. Copy one to the right: the edit is
  reverted; ⌘Z brings it back. Commit one in TextMate's terminal: it drops out.
  Close the window: `~/Library/Caches/com.macromates.TextMate.Compare/Uncommitted` is
  empty.

## Projects popup

- [ ] **Projects, then Recent Folders.** Press ⌘⇧P: your projects (folders
  holding a main checkout and its worktrees) are listed with their worktrees,
  then Recent Folders. Open some other folder and press ⌘⇧P again: it is under
  Recent Folders only.
- [ ] **Rename and remove.** Right-click a project's worktree: Rename Project…
  changes its heading only; Remove Project takes it off the list and leaves its
  folders; Projects → Add Project… on its folder adds it back.
- [ ] **Add Project.** Add Project… on a folder of several repositories, and
  on a plain clone: each is refused with a reason. On a recent folder that
  holds a main checkout: it moves up into the projects.
- [ ] **Remove Worktree.** Right-click a project's worktree: the main
  checkout has no Remove Worktree…. With an unsaved document from the
  worktree, it's refused. With an untracked file, the confirmation warns it
  is lost; Remove deletes the folder, closes its window, and `git branch`
  still lists the branch.
- [ ] **A folder disappears.** In a terminal, `git worktree remove` a
  worktree that has a window: that window shows "… is gone"; Keep Open leaves
  it, Close Window closes it.
- [ ] **Convert a plain clone.** `git clone` a small repository into
  `~/src/demo`, add a worktree beside it (`git worktree add ../demo-x`),
  leave an untracked file, then Add Project… on `~/src/demo` and choose
  Convert: `~/src/demo/<branch>/` opens with the untracked file, `git status`
  works there and in `~/src/demo-x`, and the project is listed. With a
  window open on it, Convert is refused.
- [ ] **Choosing a project.** Select a project's own row: its open worktree's
  window comes forward; with none open, its last-used worktree opens.
- [ ] **New Project.** New Project… with Worktrees: the new project is listed
  at once.
- [ ] **Projects menu.** In a project's window: Projects ▸ Open Worktree
  lists its worktrees with this one ticked, and choosing another opens it;
  Remove Worktree lists all but the main checkout. In a window that isn't a
  project, New Worktree… is disabled and both submenus say "No Project in
  Front".
- [ ] **New Worktree fetches.** Push a new branch to the project's `origin`
  from another clone, then New Worktree… with its name: it's created
  tracking `origin/<branch>`. With the network off, a branch that isn't local
  offers Create Without Fetching; a branch that already has a worktree opens
  it.
- [ ] **Stays up without windows.** Close every window: the popup appears.
  Click the desktop, switch to another app and back: it is still there.
  Escape closes it.
- [ ] **A window opens under it.** With no windows and the popup up, switch
  to the Finder and open a text file with TextMate: the popup closes.
- [ ] **Closes with a window.** With a window open, ⌘⇧P then click the
  window: the popup closes.

## History

- [ ] **Menu item.** In a project in a Git repository, **Projects → Repository
  History**: History opens on that repository; choosing it again brings the
  same window to the front.
- [ ] **Graph.** Lines are continuous and curve at branches and merges; merges
  have hollow dots; branch, worktree, remote and tag labels show before the
  subject. Scrolling down loads more ("… commits loaded").
- [ ] **Sidebar and bar.** Worktrees and local branches show as pills in
  their lines' colours (grey until their newest commit loads); clicking one
  selects its commit, as does VoiceOver's press on a pill, which it reads by
  name and counts. The search field finds a message, an author and a hash prefix with Return and
  Shift-Return. Close and reopen: the base branch is kept.
- [ ] **Remote branches and base.** In a repository with many remote
  branches, the graph opens as quickly as with few, and remote branches only
  label commits. Right-click a commit with a remote label and choose **Use as
  Base Branch**: its line runs down the leftmost column, with newer branches to
  its right, and it heads the sidebar's Branches.
- [ ] **Detail.** Select a merge: its parents link to their rows, and its
  files are those against the first parent.
- [ ] **File changes.** The changed files are a table below the message,
  rows in alternating colours; ↓ and ↑ step through them. Click a changed file: its old and new versions show
  side by side below the graph and detail, highlighted, with the repository path in the
  headers and no copy arrows. Select another commit: the diff clears. Click
  into the diff and press ⌘F: its find bar opens; click the graph and press
  ⌘F: the commit search field takes the focus.
- [ ] **Live update.** In TextMate's terminal, make a commit, create a branch
  and run `git worktree add`: each shows within about a second, with the
  selection and the top row kept.
- [ ] **Actions.** Right-click a worktree's commit: **Open in TextMate**,
  **Reveal in Finder** and **Compare With ▸** open the right folder or pair;
  **Copy Hash** and **Copy Message** copy.

## Terminal panel

- [ ] **Drag the last tab away.** Detach a terminal tab into its own window,
  then drag that tab back into the first window's terminal tab bar: the
  detached window closes.
- [ ] **Move a tab to another window.** With two windows open, start
  `tm-claude` in a terminal tab, right-click the tab and choose **Move Tab To ▸**
  the other window: that window comes to the front with the tab focused and
  the agent still running; asking it for the current file names the new
  window's document. Move a window's only tab: its panel empties.
- [ ] **An agent moves itself.** In a Git project, ask `tm-claude` to create a
  worktree, open it in TextMate and move itself there: a window opens on the
  worktree, the agent's tab moves into it still running, and asking for the
  current file now names a document in that window.
- [ ] **Groups and placement.** Settings → Terminal Panel: open a group from
  View → Terminal Panel; change the placement: every window's panel moves.

## Find and the file browser

- [ ] **Where menu.** In Find in Folder, open the Where menu on a large folder
  (e.g. your home folder): it opens without a noticeable pause.
- [ ] **Replace All after editing.** Find in Folder, open one result's file and
  type a line above the match, then Replace All: that file is skipped and the
  status line says so; others are replaced.
- [ ] **Replace in the file browser.** Move a file into a folder that has one
  with the same name, choose Replace: the old one is in the Trash.
- [ ] **Drag from another volume.** Drag a file from an external disk (Finder)
  into the file browser: it is copied, not moved, as the cursor shows.

## HTML output and commands

- [ ] **Auto-scroll.** Run a bundle command that streams long HTML output
  (e.g. a build): the window follows the end.
- [ ] **Cancel.** Start a long `TextMate.system` command from HTML output and
  cancel it: the command and the processes it started stop.
- [ ] **Clipboard history.** Copy several items, open Clipboard History: they
  are all there; flag a mixed selection twice: no entry shows its text twice.
