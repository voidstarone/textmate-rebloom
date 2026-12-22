#!/bin/bash
# setup.sh DIR APP: gets the bundles for run.py: as they are in DIR/bundles/old, with our patches in DIR/bundles/new.
# APP is a TextMate.app with the arm64 tools for bundles, which the unpatched ones need.
set -e
here=$(cd "$(dirname "$0")/.." && pwd); app=$(cd "$2" && pwd)
mkdir -p "$1/bundles/old"; cd "$1/bundles"
get() { git clone -q "https://github.com/textmate/$1" "$2"; git -C "$2" -c advice.detachedHead=false checkout -q "$3"; }
get git.tmbundle "old/Git.tmbundle" 50e22e79ab3c8874f38fefef8cc6e7da0d0b3bcd
get bundle-support.tmbundle "old/Bundle Support.tmbundle" f2fbd0f9d48293b677f572a28233cdecd24cbde2
git -C "old/Bundle Support.tmbundle" submodule --quiet update --init
cp "$app"/Contents/Resources/BundleTools/{plist,keychain}.bundle "old/Bundle Support.tmbundle/Support/shared/lib/osx/"
cp -R old new
git -C "new/Git.tmbundle" apply "$here/git.patch"
git -C "new/Bundle Support.tmbundle" apply "$here/bundle-support.patch"
git -C "new/Bundle Support.tmbundle/Support/shared/private/vendor/plist" apply "$here/plist.patch"
