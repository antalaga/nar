#!/bin/zsh
# Makes a disk image with Nar.app and an Applications shortcut.
set -euo pipefail
cd "${0:A:h:h}"
app=${1:?"Usage: scripts/make-dmg.sh PATH/Nar.app OUTPUT.dmg"}
output=${2:?"Usage: scripts/make-dmg.sh PATH/Nar.app OUTPUT.dmg"}
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/Nar.app"
ln -s /Applications "$stage/Applications"
rm -f "$output"
hdiutil create -volname Nar -srcfolder "$stage" -ov -format UDZO "$output" >/dev/null
print "$output"
