#!/bin/sh
# Publishes a GitHub release with the app for the version in Info.plist, unless that version already has one.
# The notes are the subjects of the feat and fix commits since the last release.
# GitHub Actions runs it after the tests pass.
set -eu
cd "$(dirname "$0")/.."
version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
tag=v$version
if git rev-parse -q --verify "refs/tags/$tag" >/dev/null; then
  echo "$version is already released."
  exit 0
fi
last=$(git describe --tags --abbrev=0 --match 'v*' 2>/dev/null || true)

./build.sh
ditto -c -k --keepParent build/ClaudeWatch.app build/ClaudeWatch.zip  # the README installs this file name from the latest release

# section <heading> <commit type>
section() {
  items=$(git log --reverse --format=%s "$last..HEAD" | sed -nE "s/^$2(\([^)]*\))?!: /- **Breaking:** /p; s/^$2(\([^)]*\))?: /- /p")
  [ -z "$items" ] || printf '## %s\n\n%s\n\n' "$1" "$items"
}

if [ -z "$last" ]; then
  notes='First release.'
else
  notes=$(section New feat; section Fixed fix)
  notes="${notes:-Maintenance only, nothing changes for you.}

**All changes:** https://github.com/$GITHUB_REPOSITORY/compare/$last...$tag"
fi
notes="$notes

[How to install or update](https://github.com/$GITHUB_REPOSITORY#install)"
printf '%s\n' "$notes" | gh release create "$tag" build/ClaudeWatch.zip --target "$GITHUB_SHA" --title "claude-watch $version" --notes-file -
