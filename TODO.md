# TODO

Deprecated code and risks to the future of the app, from a review on 2026-12-22 with the macOS 27.2 SDK. All sources compile with the deployment target raised to 27.0, so nothing here is broken by the SDK yet.

## Done: Intel-only tools in bundles

macOS 28 only has Rosetta for some older games, so the Intel-only parts of the default bundles stop working. TextMate now has arm64 versions of these and puts them in place, see `Frameworks/BundlesManager/src/BundleTools.h`: Ruby 1.8.7, `tidy`, `check_open`, `pretty_plist`, CocoaDialog, `osx/plist` and `osx/keychain`.

Left over:

- [ ] Try it in a notarized release. So far only a debug build with ad hoc signatures was tested.
- [ ] CocoaDialog: only `msgbox`, `ok-msgbox`, `yesno-msgbox`, `fileselect` and `progressbar` are done. Others run the original (`CocoaDialog-intel`), so third-party bundles which use them break in macOS 28.
- [ ] Bundles that are not installed by default were not checked for Intel-only tools.
- [ ] Mail: “Reformat Quoted Text” already fails, as its `par` is only for i386 and PowerPC.
- [ ] Ruby 1.8.7 can't open https addresses, as it's built without `openssl`. The Intel one had 0.9.8, which has no TLS 1.2, so the two Wikipedia commands in Hyperlink Helper failed with that as well.
- [ ] 11 commands in Markdown and Python need `python`, and 4 in PHP and HTML need `php`. macOS no longer has these.
- [ ] Ruby 1.8.7 gets no security fixes. Port the commands to Ruby 4.1, see the pilot with the Git bundle in `vendor/bundles/ruby4`. Those with `/usr/bin/ruby` depend on the Ruby 2.6 in macOS, which Apple says will go away.
- [ ] `vendor/ruby18/ext/keychain.c` uses the deprecated `SecKeychain` API, as the original did.

## High

- [ ] **Bundle server.** `REST_API` (`CMakeLists.txt`) is `api.textmate.org`, which we don't control. Its index was last changed in May 2022. If it goes away, new users get no bundles. Host a mirror.
- [ ] **Bundle signatures.** `OakDownloadManager.mm` verifies them with `SecTransform`, deprecated since macOS 13. The comment there says to migrate to `SecKeyVerifySignature`, but that has no DSA, and the index is signed with a 1024 bit DSA key. Sign the mirror with a new ECDSA or Ed25519 key.
- [ ] **Quick Look.** macOS 15 dropped `.qlgenerator` plug-ins, so `Applications/QuickLookGenerator` does nothing there. Replace it with preview and thumbnail app extensions, or remove it.
- [ ] **Privileged helper.** Saving protected files, and installing `mate`, use `AuthorizationExecuteWithPrivileges` (`Shared/include/oak/compat.h`), deprecated since 10.7. Move to `SMAppService`.
- [ ] **Privileged helper identity.** It has the same name, path and socket as the one of the official TextMate (`Frameworks/authorization/src/constants.h`), so the two apps can replace each other's.

## Medium

- [ ] **`NSConnection`**, deprecated since 10.13: `CommitWindow` and its tool, `PlugIns/dialog`, `PlugIns/dialog-1.x`. Without it there is no commit window, and no dialogs for bundles. Move to XPC or a Unix socket.
- [ ] **kvdb** (last commit 2015) uses insecure `NSKeyedUnarchiver` methods, for `RecentProjects.db`. Replace with a small SQLite wrapper.
- [ ] **Private WebKit keys** in `HOBrowserView.mm` (`allowFileAccessFromFileURLs`, `allowUniversalAccessFromFileURLs`) and `AboutWindowController.mm` (`drawsBackground`) could raise an exception if WebKit drops them.
- [ ] **Tests.** These have none of their own: BundleEditor, BundleMenu, CommitWindow, crash, HTMLOutputWindow, MenuBuilder, OakCommand, OakDebug, OakFilterList, OakSystem, OakTabBarView, OakTextView, TMFileReference, undo, dialog-1.x. `OakTextView.mm` and `undo` matter most.
- [ ] **CI.** There is none, so breakage by a new SDK only shows on a developer's machine.

## Low

- [ ] `FSEventStreamScheduleWithRunLoop` (13.0): `io/src/events.cc`, `io/src/FSEventsManager.mm`, `scm/src/fs_events.cc`. Use `FSEventStreamSetDispatchQueue`.
- [ ] `launchApplicationAtURL:…` (11.0): `OakOpenWithMenu.mm`
- [ ] `SCNetworkReachability` (14.4): `DocumentWindowController.mm`
- [ ] `posix_spawn_file_actions_addchdir_np` (26.0): `DAPTransport.mm`
- [ ] `LSOpenURLsWithRole` (10.10): `io/src/path.cc`
- [ ] `setAllowedFileTypes:` (12.0): `PlugIns/dialog/Commands/filepanel.mm`
- [ ] `lockFocus`: `OakTextView.mm` (2), `OakTabBarView.mm`, `OakPopOutAnimation.mm`
- [ ] `Gestalt` (`compat.h`) and `GetIconRef` (`TMFileReference.mm`): work in 27.2, but their warnings are turned off
- [ ] `validateMenuItem:` without the `NSMenuItemValidation` protocol, and `commitEditing` without `NSEditor`
- [ ] `io/src/resource.cc`: no callers found, and `resource()` has its error check the wrong way around. Remove.
- [ ] `HOJSBridge` class: looks left over from the old WebView. The protocol in its header is still used.
- [ ] `vendor/Onigmo/vendor`: not tracked, only of use for the optional comparison tool in `vendor/Oniguruma/compare`
