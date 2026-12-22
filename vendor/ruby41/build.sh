#!/bin/bash
# Builds Ruby 4.1 for arm64, for bundles that were moved from 1.8.7.
# Usage: build.sh «work dir» «output dir» «minimum macOS version»
#
# The output is Ruby/4.1, for TextMate.app/Contents/Resources/BundleTools. It can be moved,
# as it finds its library relative to bin/ruby.
#
# The source is downloaded once, as it's too large for the repository.
set -euo pipefail

WORK="$1"
OUTPUT="$2"
MIN_OS="$3"
VERSION=4.1.0-preview2
SHA256=1a7e6b5f74dd41f4ead4b7a5834a7bd824dbb9dccc44c209a94d890872eece4c # from cache.ruby-lang.org/pub/ruby/index.txt
ARCHIVE="$WORK/ruby-$VERSION.tar.gz"

mkdir -p "$WORK"
if ! echo "$SHA256  $ARCHIVE" | shasum -a 256 -c --status - 2>/dev/null; then
	curl --fail --silent --show-error --location -o "$ARCHIVE" "https://cache.ruby-lang.org/pub/ruby/4.1/ruby-$VERSION.tar.gz"
	echo "$SHA256  $ARCHIVE" | shasum -a 256 -c --quiet -
fi

rm -rf "$WORK/source" "$WORK/install" "$WORK/output" "$WORK/logger"
mkdir -p "$WORK/source" "$WORK/output/Ruby"
tar -xzf "$ARCHIVE" -C "$WORK/source" --strip-components 1
cd "$WORK/source"

# Without the bundled gems, as some have extensions, except for one that bundles use. The
# build would download those that are in the list but not in the folder.
mkdir "$WORK/logger"
tar -xOf gems/logger-*.gem data.tar.gz | tar -xz -C "$WORK/logger"
rm -rf gems/*.gem .bundle/gems/* .bundle/specifications/*
: > gems/bundled_gems

run () { "$@" >> "$WORK/build.log" 2>&1 || { tail -40 "$WORK/build.log" >&2; exit 1; }; }
: > "$WORK/build.log"
unset RUBYOPT RUBYLIB MAKEFLAGS MFLAGS CFLAGS LDFLAGS CPPFLAGS PKG_CONFIG_PATH
# Or “ruby -v” would have the revision of the repository which the work dir is in
export GIT_CEILING_DIRECTORIES="$(cd "$WORK" && pwd -P)"
unset GIT_DIR GIT_WORK_TREE

# Extensions are linked into the executable, so that there is one file to sign. Left out are
# those which need libraries macOS does not have, i.e. there is no https or YAML.
run ./configure --prefix=/ruby --enable-load-relative --disable-shared --with-static-linked-ext \
	--disable-install-doc --disable-yjit --disable-zjit --without-gmp \
	--with-out-ext=openssl,psych,readline,win32,win32ole \
	CC=clang optflags=-O2 debugflags= cflags="-arch arm64 -mmacosx-version-min=$MIN_OS" ldflags="-arch arm64 -mmacosx-version-min=$MIN_OS" \
	PKG_CONFIG=/usr/bin/false
run make -j"$(sysctl -n hw.ncpu)"
run make install-nodoc DESTDIR="$WORK/install"

RUBY="$WORK/output/Ruby/4.1"
mv "$WORK/install" "$RUBY" # the prefix is left out with --enable-load-relative
cp -R "$WORK/logger/lib/" "$RUBY"/lib/ruby/4.*/
cp COPYING LEGAL "$RUBY/"
strip -S -x "$RUBY/bin/ruby"

# What is for installing gems and building extensions. The other scripts in bin need these.
find "$RUBY/bin" -type f ! -name ruby -delete
rm -rf "$RUBY/share" "$RUBY/include" "$RUBY"/lib/*.a "$RUBY/lib/pkgconfig" "$RUBY"/lib/ruby/gems \
	"$RUBY"/lib/ruby/4.*/{bundler,mkmf.rb,syntax_suggest,ruby_vm/rjit}

rm -rf "$OUTPUT"
mv "$WORK/output" "$OUTPUT"
