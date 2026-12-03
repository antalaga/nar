<p align="center"><img src="Resources/Brand/NarIcon.png" width="128" alt="Nar"></p>
<h1 align="center">Nar</h1>
<p align="center">Your files, a little sweeter.</p>

Nar is a native macOS app for converting and editing files. Drag files from Finder onto the wheel to convert them. It handles image, PDF, audio and video conversion, crop and annotation, QR reading and public web-media downloads. The wheel's **Open** action plays photos, videos and music in [Narplayer](https://github.com/antalaga/narplayer), a separate player app that Nar installs for you. "Nar" is the Turkish word for pomegranate. It runs in the background: no menu-bar icon, and a Dock icon only while one of its windows is open. Open Nar again from Applications to see its settings.

- **Updates are off.** The build has no update feed and no update key, so Nar never contacts a server to update itself.
- **Language:** English.

## Build

For macOS: Apple Silicon, macOS 13+ and Xcode/Swift 6.

```sh
scripts/setup-exiftool.sh
swift build --product Nar
swift test --filter AppLocalizationTests
scripts/build-app.sh release
```

The build also builds Narplayer from `../Narplayer` (set `NARPLAYER_SOURCE` for another checkout) and puts a copy inside Nar. Without that checkout, Nar is built without Narplayer.

The app is written to `build/Nar.app`. The build is signed locally and is not notarized, so macOS may ask you to approve the first launch. To install it, copy it to `/Applications`. On first launch, the Welcome page offers to install Narplayer (also in **Set up tools**). The wheel shows **Open** only when Narplayer is installed. **Finish setup → Download missing tools** installs the large media and Office runtimes from their own upstream sources. Core image and PDF features work without them. Exact versions and hashes are listed in [docs/dependencies.md](docs/dependencies.md).

Some tests in `NarCoreTests` need those external tools (LibreOffice, ffmpeg encoders) and fail without them.

To rebuild the icon files after changing `Sources/NarApp/NarArtwork.swift`, see `scripts/make-icon.swift`.

## Discover file capabilities from the terminal

`nar-cli` is a separate product of the same package. It lists the conversion destinations and tools for a format and reads nothing from disk:

```sh
swift build --product nar-cli
.build/debug/nar-cli capabilities jpg
.build/debug/nar-cli catalog
```

## Privacy

Conversion and editing run locally. Web downloads contact the selected media site. There is no analytics, cloud account or browser-cookie import. With updates turned off, Nar makes no update requests.
