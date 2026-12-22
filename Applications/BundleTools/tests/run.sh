#!/bin/bash
# Usage: run.sh «check_open» «CocoaDialog» «tidy» «pretty_plist»
# Dialogs are shown for a moment, but nothing has to be clicked.
set -uo pipefail
check_open="$1" dialog="$2" tidy="$3" pretty_plist="$4"
failures=0

dir="$(mktemp -d "${TMPDIR:-/tmp}/bundle tools.XXXXXX")"
trap 'rm -rf "$dir"' EXIT

expect () { # «name» «expected» «actual»
	[[ "$2" == "$3" ]] && return
	printf '%s: expected ‘%s’, got ‘%s’\n' "$1" "$2" "$3"
	failures=$((failures + 1))
}

# check_open. Whether a document is open needs permission to control the application, so isn't tested.
expect "not running"        "Application 'No Such App' not running 1" "$("$check_open" 'No Such App' | tr "\n" " "; echo "${PIPESTATUS[0]}")"
expect "not running, quiet" "1"   "$("$check_open" -q 'No Such App' /tmp/x.pdf; echo $?)"
expect "usage"              "255" "$("$check_open" 2>/dev/null; echo $?)"
name="$("$check_open" -l | cut -f2 | grep -m1 .)"
expect "running ($name)"    "0"   "$("$check_open" "$name"; echo $?)"
expect "not MacRoman"       "3"   "$("$check_open" -s "$name" '日本'; echo $?)"

# CocoaDialog
expect "message box times out"  "0"       "$("$dialog" msgbox --title T --text Text --informative-text Info --button1 One --timeout 0.3)"
expect "message box, string"    "timeout" "$("$dialog" ok-msgbox --text Text --string-output --timeout 0.3)"
expect "message box, no button" "1"       "$("$dialog" msgbox --text Text 2>/dev/null; echo $?)"
expect "progress bar"           "0"       "$(printf '10 ten\n50\n' | "$dialog" progressbar --title T --text Text; echo $?)"
expect "progress bar, no input" "0"       "$("$dialog" progressbar --indeterminate < /dev/null; echo $?)"
expect "unsupported"            "1"       "$("$dialog" bubble 2>/dev/null; echo $?)"

# Others go to the original
cp "$dialog" "$dir/CocoaDialog"
printf '#!/bin/sh\necho original "$@"\n' > "$dir/CocoaDialog-intel"
chmod +x "$dir/CocoaDialog-intel"
expect "original"               "original dropdown --text a b" "$("$dir/CocoaDialog" dropdown --text 'a b')"

# tidy, with the options that the HTML bundle uses
html="$(printf '<title>x</title><p>\303\274<section>hi' | "$tidy" -q -utf8 -asxhtml -i --tidy-mark no --show-warnings no 2>/dev/null)"
[[ "$html" == *"<section>"* && "$html" == *"</html>"* ]] || expect "tidy" "a document" "$html"

expect "pretty_plist" "{ a = ( \"1\", \"2\" ); }" "$(printf '{a=(1,2);}' | "$pretty_plist" | tr -s '\n\t ' ' ' | sed 's/ $//')"

[[ $failures == 0 ]] && echo OK
exit $((failures != 0))
