#!/bin/bash
# Builds Ruby 1.8.7 for arm64, and the extensions bundles use with it.
# Usage: build.sh «work dir» «output dir» «minimum macOS version»
#
# The output is what goes in TextMate.app/Contents/Resources/BundleTools:
#
#   Ruby/1.8.7/…                    can be moved, finds its library relative to bin/ruby
#   plist.bundle, keychain.bundle
set -euo pipefail

SOURCE="$(cd "$(dirname "$0")" && pwd)"
WORK="$1"
OUTPUT="$2"
MIN_OS="$3"
ARCHIVE="$SOURCE/ruby-1.8.7-p374.tar.bz2"
SHA256=b4e34703137f7bfb8761c4ea474f7438d6ccf440b3d35f39cc5e4d4e239c07e3 # from cache.ruby-lang.org/pub/ruby/index.txt

echo "$SHA256  $ARCHIVE" | shasum -a 256 -c --quiet -

rm -rf "$WORK/source" "$WORK/install" "$WORK/output"
mkdir -p "$WORK/source" "$WORK/output/Ruby"
tar -xjf "$ARCHIVE" -C "$WORK/source" --strip-components 1
cd "$WORK/source"
patch --silent -p1 < "$SOURCE/relocatable.patch"

# Link the extensions into the executable, so that there is one file to sign.
# Left out are those which need libraries macOS does not have.
printf '%s\n' "option nodynamic" bigdecimal digest digest/{bubblebabble,md5,rmd160,sha1,sha2} dl etc fcntl \
	iconv io/wait nkf pty racc/cparse sdbm socket stringio strscan syck syslog thread zlib > ext/Setup

# The code predates C99, and its casts and aliasing are not what compilers now expect.
FLAGS="-arch arm64 -mmacosx-version-min=$MIN_OS -std=gnu89 -O2 -fno-strict-aliasing -fwrapv -w"
for warning in implicit-function-declaration implicit-int incompatible-function-pointer-types int-conversion return-mismatch; do
	FLAGS+=" -Wno-error=$warning"
done

# This config.sub does not know arm64, only arm. relocatable.patch depends on the prefix.
run () { "$@" >> "$WORK/build.log" 2>&1 || { tail -40 "$WORK/build.log" >&2; exit 1; }; }
: > "$WORK/build.log"
unset RUBYOPT RUBYLIB MAKEFLAGS MFLAGS
export CC=clang CFLAGS="$FLAGS" LDFLAGS="-arch arm64"
run ./configure --build=arm-apple-darwin --prefix=/ruby --disable-shared --disable-install-doc
run make -j"$(sysctl -n hw.ncpu)"
run make install DESTDIR="$WORK/install"

RUBY="$WORK/output/Ruby/1.8.7"
mv "$WORK/install/ruby" "$RUBY"
cp COPYING LEGAL "$RUBY/"
rm -rf "$RUBY/share" "$RUBY/lib/libruby-static.a"
for script in "$RUBY"/bin/*; do
	[[ "${script##*/}" == ruby ]] || sed -i '' '1s|^#!.*|#!/usr/bin/env ruby18|' "$script"
done

for name in plist keychain; do
	run clang $FLAGS -std=gnu11 -bundle -undefined dynamic_lookup -I"$RUBY/lib/ruby/1.8/arm-darwin" \
		-framework CoreFoundation -framework Security -o "$WORK/output/$name.bundle" "$SOURCE/ext/$name.c"
done

rm -rf "$OUTPUT"
mv "$WORK/output" "$OUTPUT"
