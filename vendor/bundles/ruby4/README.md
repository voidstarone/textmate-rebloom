# Bundles on Ruby 4

Moves the default bundles from Ruby 1.8.7 to Ruby 4.1. So far this is the Git bundle, and what bundles share in Bundle Support. All others still use 1.8.7.

It's only in TextMate Rebloom Edge, which `make edge` builds. That has Ruby 4.1 (see `vendor/ruby41`), and puts the files here in the user's bundles, at launch and after installing bundles (see `update_ruby4_bundles`). A bundle with other changes to these files is left as it is.

- `files`: the changed files
- `originals.txt`: checksums of those they replace

The changed code runs with both versions. Commands use `ruby4` from Bundle Support, which runs the Ruby 4.1 in the app, or `ruby18` when the app has none. So a TextMate without Ruby 4.1 can use the same bundles.

To change something: run `tests/setup.sh`, edit the bundles in `DIR/bundles/new`, run the tests, then `update.sh DIR`.

## Test

	tests/setup.sh DIR path/to/TextMate.app
	tests/run.py DIR r18=old=RUBY18 r41=new=RUBY41

`RUBY18` is `Contents/Resources/BundleTools/Ruby/1.8.7/bin/ruby` in the app.

## What had to change

- `ERB.new` with positional arguments, `open("|command")`, `String#each`, `String#to_a` and `File.exists?` are gone, and `-K` gives a warning.
- An array as argument for a command became `["--check"]` instead of `--check`. That doesn't raise an exception, git just gets the wrong argument.
- Strings have an encoding. File contents can be in any, so `Git#command` returns valid UTF-8, and `Git#raw_command` the bytes. `e_sh` and `e_url` work on bytes.
- Extensions for 1.8 don't load. `osx/plist.rb` replaces `osx/plist.bundle`, with `plutil` for formats other than XML.
- The server for streaming output listened on all network interfaces, now only on 127.0.0.1.

## Other bundles

All 519 commands of the installed bundles were run in a sandbox, with 4.1.0-preview2 instead of 1.8.7. 322 use `ruby18`, and 43 of these still raise an exception:

- Libraries that are gone: `jcode` (Markdown, Text, TextMate), `parsedate` (Mercurial), `iconv` (SQL).
- `String#to_a`, `each` and `collect`, mostly in Markdown.
- `File.exists?`, `open("|command")`, `ERB.new` and syntax of 1.8, in single commands.

“Optimize Regex Alternations” in Bundle Development gives a wrong result, or doesn't end, without an exception.

## Next

- Use the final version of Ruby 4.1, once it is released.
- `osx/keychain` needs a replacement before the bundles that use it.
