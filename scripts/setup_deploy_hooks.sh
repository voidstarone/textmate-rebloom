#!/usr/bin/env bash
# Sets this checkout up to deploy itself: every pull into main builds the
# release app and installs it in /Applications. Safe to run again.
#
#   scripts/setup_deploy_hooks.sh
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
problems=()

[[ -z "$(git config core.hooksPath || true)" ]] || die "core.hooksPath is set; add the hooks there by hand"
hooks="$(git rev-parse --git-path hooks)"
mkdir -p "$hooks"

# Don't clobber hooks that belong to something else. Check both before writing either.
for name in post-merge post-rewrite; do
	if [[ -e "$hooks/$name" ]] && ! grep -q 'scripts/githooks/deploy' "$hooks/$name"; then
		die "$hooks/$name already exists and isn't ours; merge it by hand"
	fi
done

cat > "$hooks/post-merge" <<'HOOK'
#!/bin/sh
deploy="$(git rev-parse --show-toplevel)/scripts/githooks/deploy"
[ -x "$deploy" ] || exit 0
exec "$deploy"
HOOK
# git pull --rebase
cat > "$hooks/post-rewrite" <<'HOOK'
#!/bin/sh
[ "$1" = rebase ] || exit 0
deploy="$(git rev-parse --show-toplevel)/scripts/githooks/deploy"
[ -x "$deploy" ] || exit 0
exec "$deploy"
HOOK
chmod 755 "$hooks/post-merge" "$hooks/post-rewrite"
echo "Installed post-merge and post-rewrite in $hooks"

export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
command -v cmake >/dev/null || problems+=("cmake is not installed (brew install cmake)")
command -v ninja >/dev/null || problems+=("ninja is not installed (brew install ninja)")
xcrun --find clang >/dev/null 2>&1 || problems+=("Xcode or its command line tools are not installed")
[[ -w "${DEPLOY_DIR:-/Applications}" ]] || problems+=("${DEPLOY_DIR:-/Applications} is not writable by this user")
security find-identity -v -p codesigning | grep -q '"Developer ID Application' || problems+=("no Developer ID certificate: the app will be signed ad hoc, so macOS may ask for its permissions again after each deploy")
[[ "$(git symbolic-ref --quiet --short HEAD || true)" == main ]] || problems+=("this checkout is not on main: the hooks only run on main")

if [[ ${#problems[@]} -gt 0 ]]; then
	printf '\nSort these out before the first pull:\n'
	printf '  - %s\n' "${problems[@]}"
fi
printf '\nTo deploy now without waiting for a pull:\n  scripts/githooks/deploy --run\n'
