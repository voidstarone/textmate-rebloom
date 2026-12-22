#!/bin/bash
# Usage: run.sh «output dir of build.sh»
# Runs from a copy, as it has to work from anywhere.
set -euo pipefail

dir="$(mktemp -d "${TMPDIR:-/tmp}/ruby41 test.XXXXXX")"
trap 'rm -rf "$dir"' EXIT
cp -R "$1/Ruby" "$dir/"
unset RUBYLIB RUBYOPT
ruby="$dir/Ruby/4.1/bin/ruby"

[[ "$(lipo -archs "$ruby")" == arm64 ]]

# The revision is Ruby's own, not that of this repository
"$ruby" -v | grep -q '^ruby 4\.1\.0preview2 (2026-12-08 master 30054fe83a)'

# macOS has everything it links to, and nothing is loaded from where it was built
if otool -L "$ruby" | tail -n +2 | grep -vE '^[[:space:]]+(/usr/lib|/System)/'; then exit 1; fi
"$ruby" -e 'exit $:.all? { |path| path.start_with?(ARGV[0]) }' "$(cd "$dir" && pwd -P)/Ruby/4.1"

# What the bundles require
"$ruby" -W:deprecated -e '%w[cgi cgi/escape date digest/md5 erb fcntl fileutils io/console json logger open3 pathname set shellwords socket stringio strscan thread time tmpdir zlib].each { |lib| require lib }
abort unless RUBY_VERSION.start_with?("4.1.") && "é".encoding == Encoding::UTF_8 && Digest::MD5.hexdigest("") == "d41d8cd98f00b204e9800998ecf8427e"'
echo OK
