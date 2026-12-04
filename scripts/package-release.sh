#!/bin/zsh
# Packages build/Nar.app for a GitHub release. Run scripts/build-app.sh release first.
# Output: build/release-<version>/ with Nar-macOS-universal-<version>.{zip,dmg}, an unversioned
# Nar.dmg (the website links to it as releases/latest/download/Nar.dmg), and SHA256SUMS.txt.
# RELEASE_OUT sets another output folder.
set -euo pipefail
cd "${0:A:h:h}"
app=build/Nar.app
[[ -f "$app/Contents/Info.plist" ]] || { print -u2 "Build first: scripts/build-app.sh release"; exit 1; }
version=$(plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist")
slices=$(lipo -info "$app/Contents/MacOS/Nar")
[[ "$slices" == *arm64* ]] || { print -u2 "The app has no Apple Silicon code."; exit 1; }
[[ "$slices" == *x86_64* ]] || { print -u2 "The app has no Intel code."; exit 1; }
codesign --verify --deep --strict "$app"
out=${RELEASE_OUT:-"build/release-$version"}
rm -rf "$out"; mkdir -p "$out"; out=${out:A}
name="Nar-macOS-universal-$version"
python3 scripts/archive-app.py "$app" "$out/$name.zip"
scripts/make-dmg.sh "$PWD/$app" "$out/$name.dmg" >/dev/null 2>&1
[[ -f "$out/$name.dmg" ]] || { print -u2 "The disk image was not created."; exit 1; }
cp "$out/$name.dmg" "$out/Nar.dmg"
(cd "$out" && shasum -a 256 "$name.zip" "$name.dmg" Nar.dmg > SHA256SUMS.txt && shasum -a 256 -c SHA256SUMS.txt)
print "$out"
