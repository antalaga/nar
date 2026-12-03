<p align="center"><img src="Resources/Brand/NarIcon.png" width="128" alt="Nar"></p>
<h1 align="center">Nar</h1>
<p align="center">Your files, a little sweeter.</p>

Nar is a native macOS app for converting and editing files. Drag files from Finder onto the wheel to convert them. It handles image, PDF, audio and video conversion, crop and annotation, QR reading and public web-media downloads. The wheel's **Open** action plays photos, videos and music in [Narplayer](https://github.com/antalaga/narplayer), a separate app you download from its website; Nar does not include it. "Nar" is the Turkish word for pomegranate. It runs in the menu bar. Use its menu for **Settings** and **Quit Nar**; keep the app open for the wheel.

- **Updates are off.** The build has no update feed and no update key, so Nar never contacts a server to update itself. **Check for Updates…** in the menu bar opens the releases page.
- **Language:** English.

## Build

For macOS: Apple Silicon, macOS 13+ and Xcode/Swift 6.

```sh
scripts/setup-exiftool.sh
swift build --product Nar
swift test --filter AppLocalizationTests
scripts/build-app.sh release
```

The app is written to `build/Nar.app`. `scripts/notarize.sh` submits and staples an existing build when `NAR_NOTARY_PROFILE` is set.

For a release, set `NAR_SIGNING_MODE=developer-id`, `NAR_SIGNING_IDENTITY` (the certificate SHA-1) and `NAR_NOTARY_PROFILE` (a `notarytool` keychain profile). The build signs with the hardened runtime and, when the profile is set, notarizes and staples the app. Narplayer is separate: notarize it in its own repository. Without a Developer ID, the build is signed locally and is not notarized, so macOS may ask you to approve the first launch. To install it, copy it to `/Applications`. On first launch, Nar opens **Settings**. In **Settings › Tools**, download Narplayer from its website and install the conversion tools. The wheel shows **Open** only when Narplayer is installed. Each tool group installs from **Settings › Tools**: media tools are about 180 MB and Office tools about 285 MB, from their own upstream sources. Core image and PDF features work without them. Exact versions and hashes are listed in [docs/dependencies.md](docs/dependencies.md).

Some tests in `NarCoreTests` need those external tools (LibreOffice, ffmpeg encoders). They skip when a tool or encoder is missing. `PDFPresentationAuditTests` still fails on the slide aspect check; fix it before a public release.

To rebuild the icon files after changing `Sources/NarApp/NarArtwork.swift`, see `scripts/make-icon.swift`.

## License

Nar is licensed under the Apache License, Version 2.0. See [`LICENSE`](LICENSE), [`NOTICE`](NOTICE) and [`THIRD-PARTY-NOTICES.md`](THIRD-PARTY-NOTICES.md).

## Discover file capabilities from the terminal

`nar-cli` is a separate product of the same package. It lists the conversion destinations and tools for a format and reads nothing from disk:

```sh
swift build --product nar-cli
.build/debug/nar-cli capabilities jpg
.build/debug/nar-cli catalog
```

## Privacy

Conversion and editing run locally. Web downloads contact the selected media site. **Chat About This** sends the text and pictures it read from your files to the AI service you choose. There is no analytics, cloud account or browser-cookie import. With updates turned off, Nar makes no update requests.
