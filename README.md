<p align="center"><img src="Resources/Brand/NarIcon.png" width="128" alt="Nar"></p>
<h1 align="center">Nar</h1>
<p align="center"><strong>Convert and edit files without uploading them.</strong></p>
<p align="center">
<a href="https://github.com/antalaga/nar/releases/latest"><img src="https://img.shields.io/github/v/release/antalaga/nar?label=download" alt="Latest release"></a>
<img src="https://img.shields.io/badge/macOS-13%2B%20Apple%20Silicon%20%26%20Intel-lightgrey" alt="macOS 13 or later, Apple Silicon and Intel">
<a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache--2.0-blue" alt="Apache-2.0 license"></a>
</p>
<p align="center"><a href="https://github.com/antalaga/nar/releases/latest"><strong>Download Nar</strong></a> · <a href="#install">Install</a> · <a href="#privacy">Privacy</a> · <a href="https://github.com/antalaga/nar/issues">Report an issue</a></p>

Nar is a free, open-source Mac app. Most converters make you open an app, upload a file, wait, and download the result. Nar stays in Finder.

Drag files. Hold one key. A wheel opens. Click a slice. The file changes next to its original.

**Chat About This** goes one step further. Ask a question about the selected files. Nar sends the text and pictures it read to the AI service you connect, then answers or suggests the next action. It is optional.

<p align="center"><img src="docs/images/wheel.png" width="360" alt="The Nar wheel with PDF actions"></p>

Nar needs no account. Conversion and editing run on your Mac. It runs on macOS 13 or later, on Apple Silicon and Intel Macs. The Intel build has had less testing; please [report problems](https://github.com/antalaga/nar/issues).

## Why Nar

- **Your files are not uploaded.** Conversion and editing happen on your Mac.
- **You do not leave Finder.** Drag files and hold one key. There is no app to open and no menus to hunt through.
- **One app for many kinds of files.** Images, PDFs, audio, video, documents, archives, QR codes and public web links.
- **Ask about a file.** Chat About This reads the selected files and answers, or suggests the next action. You connect the AI service; it is off until you do.
- **You can take it back.** A converted file replaces the original, and the original goes to the Trash. **Undo** brings it back.
- **Free and open source.** Apache-2.0. No subscription and no account.
- **No analytics.** Nar does not collect usage data.

## What this replaces

| The usual way | With Nar |
|---|---|
| Upload to a converter website | The file stays on your Mac |
| One app for each format | One wheel for many formats |
| Dig through menus | Drag, hold, click |
| Overwrite and hope | Trash and Undo |
| Account or subscription | Free, no account |
| Open another AI chat app | Ask in the same wheel (optional) |

## In ten seconds

1. Drag files from Finder.
2. Hold **⇧ Shift**, **⌘ Command** or **⌃ Control**.
3. Click a slice. Scroll for the next menu. Press Esc to cancel.

| Hold | Wheel | What it does |
|---|---|---|
| **⇧ Shift** | Convert | Saves the file in another format. The result replaces the original; the original goes to the Trash, and **Undo** brings it back. |
| **⌘ Command** | Tools | Edit Photo, Edit Video, Edit Audio, Read Text, Compress, Metadata and more. |
| **⌃ Control** | File actions | AirDrop, Float, Copy, Move, Copy Path, Terminal, and web downloads. |

You can change the keys, the menu order, the wheel size and the wheel style in **Settings › Wheel**.

## Ask about your files (optional)

**Chat About This** answers questions about the files you select. It can also suggest a rename, a conversion or another action; you click to run it.

Nar can answer questions about the files you select. This is off until you connect an AI service.

1. Open **Settings › AI**.
2. Choose a service: OpenRouter, OpenAI, Anthropic, Google Gemini, Ollama, LM Studio or a custom service.
3. Paste the key you got from that service. A local service may need no key.
4. Choose a model.

**Chat About This** then appears in the Command wheel.

Chat is not private in the same way as conversion. Nar sends the text and pictures it read from your files to the AI service you chose. The key stays on your Mac and is sent only to that service. If you turn on web search, Nar sends short search words to Firecrawl.

## What people use it for

- **Convert HEIC photos to JPG** so every app and every client can open them.
- **Merge several PDFs into one** file, then compress it for email.
- **Make a video smaller** for a message or an upload limit.
- **Trim a video or change its speed** without opening a timeline editor.
- **Read a QR code** from a screenshot or a photo.
- **Download a public video or audio link**, or save a web page as PDF.
- **Remove metadata** before sharing a photo or a document.
- **Ask what a PDF or a photo shows** instead of reading all of it.
- **Ask for the next action** — rename, convert, move — and click to run it.

## What Nar can do

- **Images:** convert JPG, PNG, WEBP, HEIC, TIFF, AVIF, BMP, SVG and PDF. Crop, annotate, frame, redact, resize, compress and edit metadata.
- **PDF:** convert, merge, split, compress, unlock with a password, turn pages into images, read text and fix page labels.
- **Audio:** convert MP3, M4A, WAV, FLAC, OGG, OPUS, AIFF and WMA. Trim, normalise, change channels, redact and edit metadata.
- **Video:** convert MP4, MOV, MKV, WEBM, AVI and WMV. Crop, trim, change speed, take snapshots, redact, mute and edit metadata.
- **Documents:** convert Word, Pages, spreadsheets and EPUB. Spreadsheet pages become CSV.
- **Archives:** read ZIP, TAR, GZ and RAR, and extract their contents.
- **Web:** download a public video, audio file or image, or save a web page as PDF. Download only media you have the right to use.
- **Chat:** ask about the selected files and get an answer. Nar can suggest a rename, a conversion or another action, and you click to run it. Optional; needs an AI service.

Nar saves the result next to the original file.

## Install

1. Open the [Releases](https://github.com/antalaga/nar/releases) page.
2. Download `Nar-macOS-universal-<version>.dmg` (or the matching `.zip`). Optional: compare its SHA-256 with `SHA256SUMS.txt` on the same page. In Terminal, run `shasum -a 256 <file>`.
3. Open the DMG and drag **Nar.app** to **Applications**. If you used the zip, unzip it and move the app.
4. Open Nar. **Settings** opens on the first launch.
5. Install the optional tools if you need them. See [Extra tools](#extra-tools).

Nar runs in the background. It has no Dock icon. The menu-bar icon is **off by default**; turn it on in **Settings › General › Startup**. When it is on, it opens **Settings**, **Check for Updates** and **Quit Nar**.

### If macOS warns you

Apple has not checked this build. macOS may say it cannot verify Nar. This is normal for a free build that is not in the App Store.

1. Make sure **Nar.app** is in **Applications**.
2. Try to open Nar.
3. Open **System Settings → Privacy & Security**.
4. Scroll down to **Security**.
5. Click **Open Anyway** next to Nar.
6. Confirm with your password or Touch ID.

On macOS 13 and 14 you can also Control-click **Nar.app** in Finder and choose **Open**.

If macOS says Nar is damaged, make sure you unzipped it into Applications. Do not run it from Downloads. If it still refuses, open an [issue](https://github.com/antalaga/nar/issues).

## Extra tools

Nar works for most images and PDFs as soon as you install it. Some file types need extra tools. They are free, and Nar does not include them. You choose when to download them.

Open **Settings › Tools** and click **Install**:

<p align="center"><img src="docs/images/tools.png" width="520" alt="Settings, Tools page with Media tools, Office tools and Narplayer"></p>

| Group | What it adds | Download size |
|---|---|---|
| **Media tools** | Video and audio conversion, media previews, web downloads and some image formats. | About 180 MB |
| **Office tools** | Word, Excel, PowerPoint and Pages conversions. | About 285 MB (Apple Silicon) or 310 MB (Intel) to download, about 1 GB installed |

Nar downloads each group from its own official source. It checks the file before it uses it. Nar does not change the license of these tools. The licenses are listed in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) and in **Settings › About › Versions and licenses**.

**Remove…** asks first, then deletes Nar's own copy of a group. A copy already on the Mac, in Applications or from Homebrew, stays. Nar can download the group again later.

If Nar installed `yt-dlp` itself, **Update yt-dlp…** in **Settings › Tools** downloads the latest official version. If `yt-dlp` came from Homebrew, update it there.

## Open needs Narplayer

**Open** plays photos, videos and music. Nar does not include a player of its own.

1. Open **Settings › Tools**.
2. Find **Player**.
3. Click **Download…**.
4. Install [Narplayer](https://github.com/antalaga/narplayer).
5. Open Nar again.

**Open** appears in the Command wheel only after Narplayer is installed.

## Privacy

- **Conversion and editing run on your Mac.** Your files are not uploaded.
- **Chat About This** sends the text and pictures Nar read from the chosen files to the AI service you chose.
- **Web downloads** contact the site you choose.
- **There is no analytics, no cloud account and no browser-cookie import.**
- **Updates are informed, not installed.** Nar has no update feed and no update key. Once a day it asks GitHub if a new version exists, and shows a dot on the menu-bar icon if one does. It sends no file data and no key. **Settings › General › Updates** turns this off.

## Updates

Nar does not update itself. It only tells you that a new version exists.

- **Automatic:** once a day Nar asks GitHub for the latest release. If it is newer, Nar tells you once. If the menu-bar icon is on, it also shows a dot. Turn this off in **Settings › General › Updates**.
- **Manual:** open **Settings › General › Updates** and click **Check for Updates…**. When the menu-bar icon is on, the icon's menu has the same command. Nar checks now and tells you the result.
- **Install:** download the new zip from the Releases page, quit Nar, replace the old **Nar.app** in Applications, and open Nar again.

Your settings stay the same when the app has the same bundle ID. Extra tools and Narplayer update separately.

## Problems

- **Open is missing from the wheel.** Install Narplayer in **Settings › Tools › Player**.
- **A conversion fails.** Install the Media or Office tools in **Settings › Tools**.
- **Chat is missing or does not answer.** Connect a service and choose a model in **Settings › AI**.
- **The menu-bar icon is missing.** Turn on **Show the menu bar icon** in **Settings › General › Startup**.
- **Window arranging does not work.** Turn it on in **Settings › Wheel**, then allow Nar in **System Settings → Privacy & Security → Accessibility**.
- **Something else.** In **Settings › About**, click **Report an issue**. **Copy Diagnostics** copies the app version, macOS version and tool state. It does not copy your files or keys.

## Questions

**Is Nar really free?** Yes. It is open source under Apache-2.0. There is no account, no subscription and no paid tier.

**Why does macOS warn me?** Apple charges developers a yearly fee to notarize apps. Nar is a free project and does not pay it. The app is the same code you can read here. See [If macOS warns you](#if-macos-warns-you).

**Does it work on an Intel Mac?** Yes. One download runs on Apple Silicon and Intel Macs. Apple's last macOS for Intel Macs is macOS 26. The Intel build is newer and has had less testing. Its Media tools use FFmpeg 8.0, because no newer Intel build exists.

**Does Nar send my files anywhere?** Not for conversion and editing. Only the optional Chat About This feature and web downloads use the network. See [Privacy](#privacy).

**Does it update itself?** No. It tells you when a new version exists. You replace the app by hand. See [Updates](#updates).

## Build from source

This section is for developers.

You need a Mac with macOS 13 or later, Xcode and Swift 6. The release build is universal (Apple Silicon and Intel) and takes about two minutes longer. For a faster build for your own Mac, run `NAR_ARCHS=arm64 scripts/build-app.sh release`.

```sh
scripts/setup-exiftool.sh
swift build --product Nar
swift test --filter AppLocalizationTests
scripts/build-app.sh release
```

The app is written to `build/Nar.app`. `scripts/make-dmg.sh build/Nar.app build/Nar-macOS-universal-<version>.dmg` makes a disk image. The build signs the app locally. For a Developer ID release, set:

```sh
NAR_SIGNING_MODE=developer-id
NAR_SIGNING_IDENTITY=<certificate SHA-1>
NAR_NOTARY_PROFILE=<notarytool keychain profile>
scripts/build-app.sh release
```

The build then signs with the hardened runtime, and `scripts/notarize.sh` submits and staples the app. Narplayer is a separate app. Nar does not build or include it. Its changes go in the [Narplayer repository](https://github.com/antalaga/narplayer).

Some tests need ffmpeg encoders or LibreOffice. They skip when a tool is missing.

Tool versions, URLs and hashes: [docs/dependencies.md](docs/dependencies.md). To rebuild the icon after changing `Sources/NarApp/NarArtwork.swift`, see `scripts/make-icon.swift`.

## License

Nar is free and open source under the **Apache License, Version 2.0**.

- [LICENSE](LICENSE)
- [NOTICE](NOTICE)
- [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)

The same notices are in **Settings › About › Versions and licenses**. Narplayer is a separate app with its own license.

## Help and contributing

- [Report an issue](https://github.com/antalaga/nar/issues)
- [Contributing guide](CONTRIBUTING.md)
- [Security policy](SECURITY.md): how to report a vulnerability in private
- [Narplayer](https://github.com/antalaga/narplayer): the media player that Open uses
