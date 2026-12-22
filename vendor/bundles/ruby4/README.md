# Bundles on Ruby 4

A pilot for moving the default bundles from Ruby 1.8.7 to Ruby 4.1: the Git bundle, and what it uses from Bundle Support. The patches are for the upstream repositories. Nothing installs them yet, see “Next”.

- `git.patch`: textmate/git.tmbundle
- `bundle-support.patch`: textmate/bundle-support.tmbundle
- `plist.patch`: its submodule patsplat/plist

The patched code runs with both versions. Commands use `ruby4` from Bundle Support, which runs the Ruby 4.1 in the app, or `ruby18` when the app has none.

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

All 519 commands of the installed bundles were run in a sandbox, with 1.8.7 and 4.1.0-preview2. 322 use `ruby18`. About 100 of those fail with 4.1, when only Bundle Support has these patches:

- `lib/tm/htmloutput.rb`, `executor.rb`, `save_current_document.rb` and `shelltokenize.rb` in Bundle Support aren't ported yet. These are behind about half of the failures: Run, Help and Preview in most bundles, Mercurial and Subversion.
- Libraries that are gone: `jcode`, `parsedate`, `iconv`.
- `String#to_a`, `each` and `collect`, mostly in Markdown.
- “Optimize Regex Alternations” in Bundle Development gives a wrong result, or doesn't end, without an exception.
- `osx/plist.rb` can't read binary property lists with null values, as `plutil` refuses to convert these. “Completions for Word…” in PHP has one.

## Next

- Put Ruby 4.1 in the app, once it is released.
- Host the bundles, as an update from api.textmate.org would replace patched ones.
- `osx/keychain` needs a replacement before the bundles that use it.
