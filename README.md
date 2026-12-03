<p align="center"><img src="Resources/Brand/NarIcon.png" width="128" alt="Nar"></p>
<h1 align="center">Nar</h1>
<p align="center">Your files, a little sweeter.</p>

Nar is a free, open-source Mac app for converting and editing files. You do not open a main window and hunt through menus. You drag files from Finder onto a wheel, hold one key, and choose what you want.

Nar is a menu-bar app. The pomegranate icon at the top of the screen has **Settings…**, **Check for Updates…** and **Quit Nar**. A Dock icon appears only while one of Nar's windows is open.

Nar runs on Apple Silicon Macs with macOS 13 or later.

## Start here

1. Download the latest `Nar-macOS-arm64-<version>.zip` from [Releases](https://github.com/antalaga/nar/releases).
2. Unzip it and move **Nar.app** to **Applications**.
3. Open Nar. On first launch, **Settings** opens.

The public builds are signed locally and are **not notarized by Apple**. macOS will warn you the first time. See [If macOS blocks Nar](#if-macos-blocks-nar).

## Use the wheel

Drag files from Finder. While you drag, hold a key. A wheel opens. Click a slice. Keep scrolling to reach the next menu. Press Esc to cancel.

| Hold | Wheel | What it does |
|---|---|---|
| **⇧ Shift** | Convert | Saves the file in another format. The result replaces the original; the original goes to the Trash, and **Undo** brings it back. |
| **⌘ Command** | Tools | Edit Photo, Edit Video, Edit Audio, Read Text, Compress, Metadata and more. |
| **⌃ Control** | File actions | AirDrop, Float, Copy, Move, Copy Path, Terminal, and web downloads. |

**Open** plays photos, videos and music. It needs the separate [Narplayer](https://github.com/antalaga/narplayer) app. Nar does not include it. Install it from **Settings › Tools › Player**. Until then, **Open** stays hidden.

You can change the keys, the menu order, the wheel size and the wheel style in **Settings › Wheel**.

## What Nar can do

- **Images:** convert between JPG, PNG, WEBP, HEIC, TIFF, AVIF, BMP, SVG and PDF. Crop, annotate, frame, redact, resize, compress and edit metadata.
- **PDF:** convert, merge, split, compress, unlock with a password, turn pages into images, read text and fix page labels.
- **Audio:** convert between MP3, M4A, WAV, FLAC, OGG, OPUS, AIFF and WMA. Trim, normalise, change channels, redact and remove or edit metadata.
- **Video:** convert between MP4, MOV, MKV, WEBM, AVI and WMV. Crop, trim, change speed, take snapshots, redact, mute and edit metadata.
- **Documents:** convert Word, Pages, spreadsheets and EPUB. Spreadsheet pages become CSV.
- **Archives:** read ZIP, TAR, GZ and RAR, and extract their contents.
- **QR codes:** read a QR code from an image.
- **Web:** download a public video, audio file or image, or save a web page as PDF. Download only media you have the right to use.

Nar keeps results next to the original file.

## Optional tools

Core image and PDF features work as soon as Nar is installed. Some formats need extra tools. You choose when to download them.

Open **Settings › Tools** and choose **Install**:

| Group | What it enables | Download |
|---|---|---|
| **Media tools** | Video and audio conversion, media previews, web downloads and less common image encoders. | About 180 MB |
| **Office tools** | Word, Excel, PowerPoint and Pages conversions. | About 285 MB download, about 1 GB installed |

Nar downloads each group **directly from its own upstream source** and checks the published checksum. Nar does not relicense these tools. Their licenses are listed in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) and in **Settings › About › Versions and licenses**.

If Nar manages its own `yt-dlp`, **Update yt-dlp…** in **Settings › Tools** downloads the latest official release and checks its published checksum. If `yt-dlp` comes from Homebrew or another system location, update it there.

## Chat About This (optional)

Nar can chat about the files you select. This is off until you connect a service.

1. Open **Settings › AI**.
2. Choose a service: OpenRouter, OpenAI, Anthropic, Google Gemini, Ollama, LM Studio or a custom OpenAI-compatible service.
3. Paste the API key, or connect a local server that needs no key.
4. Choose a model.

**Chat About This** then appears in the Command wheel.

Chat is not private in the same way as conversion. Nar sends the text and pictures it read from your files to the AI service you choose. The key is saved on this Mac and sent only to that service. Web search, if you turn it on, sends short search words to Firecrawl. See [Privacy](#privacy).

## Privacy

- **Conversion and editing run on your Mac.** Your files are not uploaded.
- **Chat About This** sends the text and pictures Nar read from the chosen files to the AI service you chose.
- **Web downloads** contact the site you choose.
- **There is no analytics, no cloud account and no browser-cookie import.**
- **Updates are off.** Nar has no update feed and no update key. **Check for Updates…** in the menu bar only opens the GitHub Releases page in your browser.

## If macOS blocks Nar

The published builds are locally signed and not Apple-notarized. macOS may say it cannot verify Nar. This is expected.

1. Make sure **Nar.app** is in **Applications**.
2. Try to open Nar.
3. Open **System Settings → Privacy & Security**.
4. Scroll to **Security**. Click **Open Anyway** next to Nar.
5. Confirm with your password or Touch ID.

On macOS 13 and 14 you can also Control-click **Nar.app** in Finder and choose **Open**.

If macOS says Nar is damaged, make sure you unzipped it directly into Applications. Do not run Nar from the Downloads folder. If it still refuses, open an [issue](https://github.com/antalaga/nar/issues).

## Updating

- Nar does not update itself.
- Choose **Check for Updates…** in the menu bar. It opens the [Releases](https://github.com/antalaga/nar/releases) page.
- Download the new zip, quit Nar, replace the old app in Applications, and open it again.
- Update the optional tools separately in **Settings › Tools**.
- Your settings are kept across an update with the same bundle ID.

## Troubleshooting

- **Open is missing from the wheel.** Install Narplayer in **Settings › Tools › Player**.
- **A conversion fails.** Install the Media or Office tools in **Settings › Tools**.
- **Chat is missing or does not answer.** Connect a service and choose a model in **Settings › AI**.
- **The menu-bar icon is missing.** Open Nar again from Applications.
- **Window arranging does not work.** Turn it on in **Settings › Wheel**, then allow Nar in **System Settings → Privacy & Security → Accessibility**.
- **Something else.** In **Settings › About**, click **Report an issue**. **Copy Diagnostics** copies the app version, macOS version, tool state and AI state. It does not copy files or keys.

## Build from source

For contributors. Apple Silicon, macOS 13+, Xcode and Swift 6:

```sh
scripts/setup-exiftool.sh
swift build --product Nar
swift test --filter AppLocalizationTests
scripts/build-app.sh release
```

The app is written to `build/Nar.app`. `scripts/build-app.sh` signs it locally. For a Developer ID release, set:

```sh
NAR_SIGNING_MODE=developer-id
NAR_SIGNING_IDENTITY=<certificate SHA-1>
NAR_NOTARY_PROFILE=<notarytool keychain profile>
scripts/build-app.sh release
```

The build then signs with the hardened runtime, and `scripts/notarize.sh` submits and staples the app. Narplayer is separate and is not built or embedded by Nar. Its changes go in the [Narplayer repository](https://github.com/antalaga/narplayer).

Some `NarCoreTests` need ffmpeg encoders or LibreOffice. They skip when a tool or encoder is missing.

Runtime tool versions, URLs and hashes: [docs/dependencies.md](docs/dependencies.md). To rebuild the icon files after changing `Sources/NarApp/NarArtwork.swift`, see `scripts/make-icon.swift`.

## License

Nar is free and open source under the **Apache License, Version 2.0**.

- [LICENSE](LICENSE)
- [NOTICE](NOTICE)
- [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)

The same notices are in **Settings › About › Versions and licenses**. Narplayer is a separate app with its own license.

## Support

- [Report an issue](https://github.com/antalaga/nar/issues)
- [Source code](https://github.com/antalaga/nar)
