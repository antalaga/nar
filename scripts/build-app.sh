#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
configuration=${1:-release}
source scripts/signing-configuration.sh
nar_load_signing_configuration
# Nar has no update feed and no update key, so the app never contacts a server
# to update itself.
# Keep the public-style package (external tools are set up inside the app).
nar_public_build=true
if [[ "$nar_signing_mode" != ad-hoc && "$nar_public_build" == false ]]; then python3 scripts/build-credential-broker.py; fi
# Release binaries do not embed the builder's home-directory/source paths.
# The app is universal (Apple Silicon and Intel) unless NAR_ARCHS says otherwise,
# for example NAR_ARCHS=arm64 for a faster local build.
architectures=(${=NAR_ARCHS:-arm64 x86_64})
architecture_flags=()
for architecture in $architectures; do
  [[ "$architecture" == arm64 || "$architecture" == x86_64 ]] || { print -u2 "NAR_ARCHS accepts only arm64 and x86_64"; exit 1; }
  architecture_flags+=(--arch "$architecture")
done
swift build -c "$configuration" --product Nar $architecture_flags -Xswiftc -file-prefix-map -Xswiftc "$PWD=/nar" -Xswiftc -file-compilation-dir -Xswiftc /nar
binary_dir=$(swift build -c "$configuration" --product Nar $architecture_flags --show-bin-path)
application=${NAR_APP_OUTPUT:-"$PWD/build/Nar.app"}
if [[ -f "$application/Contents/Info.plist" ]]; then
  existing_identifier=$(plutil -extract CFBundleIdentifier raw -o - "$application/Contents/Info.plist")
  expected_identifier=$(plutil -extract CFBundleIdentifier raw -o - Resources/Info.plist)
  if [[ "$existing_identifier" != "$expected_identifier" ]]; then print -u2 "Refusing to overwrite a different application at $application"; exit 1; fi
fi
mkdir -p "$application/Contents/MacOS" "$application/Contents/Resources/Tools"
# A stale framework or player from an older build must not ship.
rm -rf "$application/Contents/Frameworks"
rm -f "$application/Contents/Resources/Narplayer.zip"
cp "$binary_dir/Nar" "$application/Contents/MacOS/Nar"
if [[ "$configuration" == release ]]; then /usr/bin/strip -S "$application/Contents/MacOS/Nar"; fi
cp Resources/Info.plist "$application/Contents/Info.plist"
cp LICENSE NOTICE THIRD-PARTY-NOTICES.md "$application/Contents/Resources/"
if [[ -d "$binary_dir/Nar_NarCore.bundle" ]]; then ditto "$binary_dir/Nar_NarCore.bundle" "$application/Contents/Resources/Nar_NarCore.bundle"; fi
if [[ -n "${NAR_APP_VERSION:-}" ]]; then
  [[ "${NAR_APP_VERSION}" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]] || { print -u2 "NAR_APP_VERSION must contain one to three numeric components"; exit 1; }
  plutil -replace CFBundleShortVersionString -string "$NAR_APP_VERSION" "$application/Contents/Info.plist"
fi
if [[ -n "${NAR_BUILD_NUMBER:-}" ]]; then
  [[ "${NAR_BUILD_NUMBER}" =~ ^[0-9]+$ ]] || { print -u2 "NAR_BUILD_NUMBER must be numeric"; exit 1; }
  plutil -replace CFBundleVersion -string "$NAR_BUILD_NUMBER" "$application/Contents/Info.plist"
fi
if [[ "$nar_signing_mode" != ad-hoc && "$nar_public_build" == false ]]; then
  python3 scripts/build-credential-broker.py --app "$application"
elif [[ -e "$application/Contents/XPCServices/local.nar.app.credentials.v1.xpc" ]]; then
  print -u2 "Use a separate output directory for an ad-hoc build; this output contains a frozen signed credential broker."
  exit 1
fi
if [[ "$nar_public_build" == true ]]; then
  if [[ -e "$application/Contents/Resources/Tools/ffmpeg" || -d "$application/Contents/Resources/Tools/LibreOffice.app" ]]; then
    print -u2 'Public packages require a fresh output directory without bundled third-party runtimes.'; exit 1
  fi
  plutil -replace NarExternalTools -bool true "$application/Contents/Info.plist"
else
for component in ffmpeg ffprobe yt-dlp deno; do
  if [[ ! -x "Tools/$component" ]]; then print -u2 "Missing Tools/$component; see scripts/setup-tools.sh and scripts/setup-web-download-tools.py"; exit 1; fi
  # Same pins as scripts/setup-tools.sh and scripts/setup-web-download-tools.py. Deno is
  # pinned there only by its release archive digest, so its binary cannot be rechecked here.
  case "$component" in
    ffmpeg) expected=f3cc9de031a39020b7285a62667b951949a0377483b7cbf708c7126234fda34f ;;
    ffprobe) expected=a663dbfafcd144f441834bc4af50077ccb969b635775612e5eddb6574f2caed0 ;;
    yt-dlp) expected=0f192b7ec147ab6288885d6351d9ab67367640029b4377576ef46dd79cf7b202 ;;
    *) expected="" ;;
  esac
  if [[ -n "$expected" && "$(shasum -a 256 "Tools/$component" | awk '{print $1}')" != "$expected" ]]; then
    print -u2 "Checksum mismatch for Tools/$component; refusing to bundle and sign it."; exit 1
  fi
  cp "Tools/$component" "$application/Contents/Resources/Tools/$component"
done
fi
if [[ -f Tools/ExifTool/exiftool ]]; then
  # Ship only an unmodified extraction of the archive pinned in scripts/setup-exiftool.sh.
  # The checksum, the comparison and the bundled copy all use one private copy of that archive.
  exiftool_check=$(mktemp -d)
  exiftool_fail() { rm -rf "$exiftool_check"; print -u2 "$1"; exit 1 }
  cp Downloads/exiftool-13.59.tar.gz "$exiftool_check/archive.tar.gz" 2>/dev/null || exiftool_fail "Missing Downloads/exiftool-13.59.tar.gz; run scripts/setup-exiftool.sh"
  if [[ "$(shasum -a 256 "$exiftool_check/archive.tar.gz" | awk '{print $1}')" != e1e2ad6c6fbf568afee5993ef8b2b91ab013d21698c9304e079e633ad82776f5 ]]; then
    exiftool_fail "Mismatched Downloads/exiftool-13.59.tar.gz; remove it and rerun scripts/setup-exiftool.sh"
  fi
  mkdir "$exiftool_check/tree"
  tar -xzf "$exiftool_check/archive.tar.gz" --strip-components=1 -C "$exiftool_check/tree" || exiftool_fail "Could not extract the pinned ExifTool archive"
  # The same files setup-exiftool.sh removes; docs and tests must not reach the bundle.
  for name in html t windows_exiftool windows_exiftool.txt Changes MANIFEST; do
    rm -rf "$exiftool_check/tree/$name"
  done
  if ! diff -r "$exiftool_check/tree" Tools/ExifTool >/dev/null; then
    exiftool_fail "Tools/ExifTool differs from the pinned ExifTool archive; remove it and rerun scripts/setup-exiftool.sh"
  fi
  # Bundle the verified extraction, not Tools/ExifTool, which could change after the comparison.
  rm -rf "$application/Contents/Resources/Tools/ExifTool"
  ditto "$exiftool_check/tree" "$application/Contents/Resources/Tools/ExifTool" || exiftool_fail "Could not bundle ExifTool"
  rm -rf "$exiftool_check"
else
  print -u2 "Missing Tools/ExifTool; run scripts/setup-exiftool.sh"
  exit 1
fi
if [[ "$nar_public_build" == false ]]; then
if [[ -d Tools/LibreOffice.app ]]; then
  ditto Tools/LibreOffice.app "$application/Contents/Resources/Tools/LibreOffice.app"
else
  print -u2 "Missing Tools/LibreOffice.app; see scripts/setup-tools.sh"
  exit 1
fi
fi
ditto Resources/Sounds "$application/Contents/Resources/Sounds"
cp Resources/PagesInterop.js "$application/Contents/Resources/PagesInterop.js"
cp Resources/PDFLib.js Resources/PDFInterop.js "$application/Contents/Resources/"
if [[ -f Resources/NarIcon.icns ]]; then cp Resources/NarIcon.icns "$application/Contents/Resources/NarIcon.icns"; fi
if [[ "$nar_public_build" == false ]]; then
codesign "${nar_signing_flags[@]}" "$application/Contents/Resources/Tools/ffmpeg"
codesign "${nar_signing_flags[@]}" "$application/Contents/Resources/Tools/ffprobe"
codesign "${nar_signing_flags[@]}" "$application/Contents/Resources/Tools/yt-dlp"
codesign "${nar_signing_flags[@]}" --entitlements Configuration/Deno.entitlements "$application/Contents/Resources/Tools/deno"
fi
codesign "${nar_signing_flags[@]}" "$application"
codesign --verify --deep --strict "$application"
nar_verify_signing_identity "$application"
if [[ "$nar_signing_mode" == developer-id && -n "${NAR_NOTARY_PROFILE:-}" ]]; then scripts/notarize.sh "$application"; fi
if [[ "$nar_signing_mode" != ad-hoc && "$nar_public_build" == false ]]; then python3 scripts/build-credential-broker.py --verify-app "$application"; fi
print "$application"
