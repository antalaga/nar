#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
configuration=${1:-release}
source scripts/signing-configuration.sh
nar_load_signing_configuration
# Nar fork: no update feed and no update key are baked in, so the app never
# contacts upstream for updates. Set NAR_UPDATE_CONFIG only to opt back in.
nar_selected_update_config=${NAR_UPDATE_CONFIG:-}
# Keep the public-style package (external tools are set up inside the app).
nar_public_build=true
if [[ "$nar_signing_mode" != ad-hoc && "$nar_public_build" == false ]]; then python3 scripts/build-credential-broker.py; fi
# Release binaries do not embed the builder's home-directory/source paths.
swift build -c "$configuration" --product Nar -Xswiftc -file-prefix-map -Xswiftc "$PWD=/nar" -Xswiftc -file-compilation-dir -Xswiftc /nar
binary_dir=$(swift build -c "$configuration" --show-bin-path)
application=${NAR_APP_OUTPUT:-"$PWD/build/Nar.app"}
sparkle_root="$PWD/.build/artifacts/sparkle/Sparkle"
sparkle_framework="$sparkle_root/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
if [[ ! -d "$sparkle_framework" ]]; then print -u2 "Missing Sparkle framework; run swift package resolve"; exit 1; fi
if [[ -f "$application/Contents/Info.plist" ]]; then
  existing_identifier=$(plutil -extract CFBundleIdentifier raw -o - "$application/Contents/Info.plist")
  expected_identifier=$(plutil -extract CFBundleIdentifier raw -o - Resources/Info.plist)
  if [[ "$existing_identifier" != "$expected_identifier" ]]; then print -u2 "Refusing to overwrite a different application at $application"; exit 1; fi
fi
mkdir -p "$application/Contents/MacOS" "$application/Contents/Resources/Tools"
cp "$binary_dir/Nar" "$application/Contents/MacOS/Nar"
if [[ "$configuration" == release ]]; then /usr/bin/strip -S "$application/Contents/MacOS/Nar"; fi
cp Resources/Info.plist "$application/Contents/Info.plist"
if [[ -d "$binary_dir/Nar_NarCore.bundle" ]]; then ditto "$binary_dir/Nar_NarCore.bundle" "$application/Contents/Resources/Nar_NarCore.bundle"; fi
python3 scripts/configure-updates.py "$application/Contents/Info.plist" "${NAR_UPDATE_CONFIG:-}"
if [[ "$nar_signing_mode" != ad-hoc && "$nar_public_build" == false ]]; then
  python3 scripts/build-credential-broker.py --app "$application"
elif [[ -e "$application/Contents/XPCServices/local.nar.app.credentials.v1.xpc" ]]; then
  print -u2 "Use a separate output directory for an ad-hoc build; this output contains a frozen signed credential broker."
  exit 1
fi
mkdir -p "$application/Contents/Frameworks"
if [[ -d "$application/Contents/Frameworks/Sparkle.framework" ]]; then rm -rf "$application/Contents/Frameworks/Sparkle.framework"; fi
ditto "$sparkle_framework" "$application/Contents/Frameworks/Sparkle.framework"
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
    ffmpeg) expected=591260c945d0eef150e3bf82b0ef988bd36a9cecc18ff05d6679617159f0a95e ;;
    ffprobe) expected=e11c17e8200b3ee4c4c186d245e2b4053f01d56957336c1817fca0b997469106 ;;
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
# Narplayer (github.com/antalaga/narplayer) is Nar's media player, a separate app. Nar carries a zip of it
# and installs it from the Welcome page or Set up tools. NARPLAYER_SOURCE is its checkout (default ../Narplayer).
narplayer_source=${NARPLAYER_SOURCE:-"$PWD/../Narplayer"}
rm -f "$application/Contents/Resources/Narplayer.zip"
if [[ -x "$narplayer_source/scripts/build-app.sh" ]]; then
  narplayer_stage=$(mktemp -d)
  NARPLAYER_APP_OUTPUT="$narplayer_stage/Narplayer.app" "$narplayer_source/scripts/build-app.sh" "$configuration" >/dev/null
  ditto -c -k --keepParent "$narplayer_stage/Narplayer.app" "$application/Contents/Resources/Narplayer.zip"
  plutil -replace NarplayerBundledVersion -string "$(plutil -extract CFBundleVersion raw -o - "$narplayer_stage/Narplayer.app/Contents/Info.plist")" "$application/Contents/Info.plist"
  rm -rf "$narplayer_stage"
else
  print -u2 "Narplayer was not found at $narplayer_source. Nar is built without it; set NARPLAYER_SOURCE to include it."
fi
sparkle_embedded="$application/Contents/Frameworks/Sparkle.framework/Versions/B"
# Sign inside out. The downloader's sandbox entitlements must be retained.
codesign "${nar_signing_flags[@]}" "$sparkle_embedded/XPCServices/Installer.xpc"
codesign "${nar_signing_flags[@]}" --preserve-metadata=entitlements "$sparkle_embedded/XPCServices/Downloader.xpc"
codesign "${nar_signing_flags[@]}" "$sparkle_embedded/Autoupdate"
codesign "${nar_signing_flags[@]}" "$sparkle_embedded/Updater.app"
codesign "${nar_signing_flags[@]}" "$application/Contents/Frameworks/Sparkle.framework"
if [[ "$nar_public_build" == false ]]; then
codesign "${nar_signing_flags[@]}" "$application/Contents/Resources/Tools/ffmpeg"
codesign "${nar_signing_flags[@]}" "$application/Contents/Resources/Tools/ffprobe"
codesign "${nar_signing_flags[@]}" "$application/Contents/Resources/Tools/yt-dlp"
codesign "${nar_signing_flags[@]}" --entitlements Configuration/Deno.entitlements "$application/Contents/Resources/Tools/deno"
fi
codesign "${nar_signing_flags[@]}" "$application"
codesign --verify --deep --strict "$application"
nar_verify_signing_identity "$application"
if [[ "$nar_signing_mode" != ad-hoc && "$nar_public_build" == false ]]; then python3 scripts/build-credential-broker.py --verify-app "$application"; fi
print "$application"
