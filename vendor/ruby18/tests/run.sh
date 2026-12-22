#!/bin/bash
# Usage: run.sh «output dir of build.sh»
# Runs from a copy, as it has to work from where TextMate installs it. The *.expected
# files are what Ruby 1.8.7 for Intel printed, with the original extensions.
set -euo pipefail
cd "$(dirname "$0")"

dir="$(mktemp -d "${TMPDIR:-/tmp}/ruby18 test.XXXXXX")"
trap 'rm -rf "$dir"' EXIT
cp -R "$1/Ruby" "$dir/"
mkdir -p "$dir/support/lib/osx"
cp "$1/plist.bundle" "$1/keychain.bundle" "$dir/support/lib/osx/"

unset RUBYLIB RUBYOPT
export TM_SUPPORT_PATH="$dir/support"
ruby="$dir/Ruby/1.8.7/bin/ruby"

[[ "$(lipo -archs "$ruby")" == arm64 ]]
for test in smoke plist; do
	"$ruby" "$test.rb" 2>&1 | diff -u "$test.expected" -
done

# Nothing may be loaded from where it was built
"$ruby" -e 'exit $:.all? { |path| path == "." || path.index(File.expand_path(ARGV[0])) == 0 }' "$(cd "$dir" && pwd -P)/Ruby/1.8.7"
echo OK
