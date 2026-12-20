#!/usr/bin/env bash
# Uploads the release for HEAD's tag to the Linux server, which offers it for
# download and counts downloads per release in a CSV. Builds, signs and
# notarizes it first if that hasn't been done.
#
#   scripts/upload.sh            upload the release and the download server
#   scripts/upload.sh --counts   print the server's download counts
#
# SERVER=user@host uploads somewhere else.
set -euo pipefail
cd "$(dirname "$0")/.."

SERVER="${SERVER:-192.168.2.5}"
DIR="textmate-rebloom" # in the home folder there

if [[ "${1:-}" == --counts ]]; then
	exec ssh "$SERVER" "cat $DIR/downloads.csv 2>/dev/null || echo 'No downloads counted yet.'"
fi
[[ $# -eq 0 ]] || { echo "Usage: $0 [--counts]" >&2; exit 1; }

tag="$(git describe --tags --exact-match 2>/dev/null)" || {
	echo "ERROR: HEAD is not tagged, so there is no release to upload" >&2
	exit 1
}
version="${tag#v}"
[[ "$version" =~ ^[0-9]+(\.[0-9]+)*$ ]] || { echo "ERROR: $tag is not a release tag" >&2; exit 1; }
name="TextMate-Rebloom-$version.tar.gz"
file="build-release/$name"

# Before a long build, find out whether the server is there.
ssh -o ConnectTimeout=10 "$SERVER" "umask 077 && mkdir -p $DIR/releases .config/systemd/user"
[[ -f "$file" ]] || bash scripts/package.sh
sha="$(shasum -a 256 "$file" | awk '{print $1}')"

echo "==> Uploading $name to $SERVER"
scp "$file" "$SERVER:$DIR/releases/.$name.part"
scp scripts/server/download_server.py "$SERVER:$DIR/"
scp scripts/server/textmate-downloads.service "$SERVER:.config/systemd/user/"

# Offered only once it is all there. Lingering keeps the service up while
# nobody is logged in.
ssh "$SERVER" "set -e
echo '$sha  $DIR/releases/.$name.part' | sha256sum -c --quiet -
mv $DIR/releases/.$name.part $DIR/releases/$name
loginctl enable-linger || echo 'WARNING: run on the server: sudo loginctl enable-linger \$USER' >&2
systemctl --user daemon-reload
systemctl --user enable --quiet textmate-downloads
systemctl --user restart textmate-downloads"
echo "Uploaded $name"
