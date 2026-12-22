#!/bin/bash
# update.sh DIR: takes the changes in DIR/bundles/new, from tests/setup.sh, over to files and originals.txt.
#
# Each line in originals.txt has the checksum of the file to replace, or “-” if it's added, and its path.
# Bundles are in the order in which TextMate has to update them.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); cd "$1/bundles"
rm -rf "$here/files"; : > "$here/originals.txt"
for bundle in "Bundle Support.tmbundle" "Git.tmbundle"; do
	(cd "new/$bundle" && find . -type f ! -path '*/.git/*' ! -name .git ! -path './Support/shared/bin/*' ! -name '*.bundle' ! -path '*/spec/*'
		cd "$OLDPWD/new/$bundle" && ls Support/shared/bin/ruby4 2>/dev/null) | sed 's|^\./||' | LC_ALL=C sort -u | while IFS= read -r file; do
		cmp -s "old/$bundle/$file" "new/$bundle/$file" && continue
		sum=-; [ -e "old/$bundle/$file" ] && sum=$(shasum -a 256 < "old/$bundle/$file" | cut -d' ' -f1)
		echo "$sum $bundle/$file" >> "$here/originals.txt"
		mkdir -p "$here/files/$bundle/$(dirname "$file")"; cp "new/$bundle/$file" "$here/files/$bundle/$file"
	done
done
