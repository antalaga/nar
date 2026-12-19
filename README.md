<p align="center">
<picture>
<source media="(prefers-color-scheme: dark)" srcset="docs/images/lockup-dark.png">
<img src="docs/images/lockup-light.png" width="214" alt="Nar">
</picture>
</p>

<h3 align="center">Convert it, edit it, ask it. Right where it is.</h3>

<p align="center">Drag a file, tap a key, and drop it on what it should become.<br>Conversion and editing stay on your Mac. Optional AI uses the service you choose.</p>

<p align="center"><a href="https://github.com/antalaga/nar/releases/latest/download/Nar.dmg"><img src="docs/images/download.svg" width="300" alt="Download Nar for Mac"></a></p>

<p align="center">
<a href="https://github.com/antalaga/nar/releases/latest"><img alt="Latest version" src="https://img.shields.io/github/v/release/antalaga/nar?style=flat-square&label=version&color=D42A4A"></a>
<img alt="macOS 13 or later" src="https://img.shields.io/badge/macOS-13%2B-1d1d1f?style=flat-square&logo=apple&logoColor=white">
<img alt="Apple Silicon and Intel" src="https://img.shields.io/badge/Apple%20Silicon%20%2B%20Intel-universal-6e6e73?style=flat-square">
<img alt="Free" src="https://img.shields.io/badge/price-free-2E7D4F?style=flat-square">
<a href="LICENSE"><img alt="Apache 2.0 license" src="https://img.shields.io/github/license/antalaga/nar?style=flat-square&color=8E1B33"></a>
</p>

<p align="center"><a href="https://ozdel.eu/nar/">Website</a> · <a href="#new-in-150">What’s new</a> · <a href="#install">Install</a> · <a href="#your-files-stay-yours">Privacy</a></p>

<p align="center"><img src="docs/images/wheel.png" width="360" alt="The Nar wheel with PDF actions"></p>

## New in 1.5.0

**Read Text, rebuilt.** Point Nar at a screenshot, a receipt, a sign or a scanned page. It reads the words in the right order, keeps forms together, and finds QR codes and barcodes on the way.

<p align="center">
<picture>
<source media="(prefers-color-scheme: dark)" srcset="docs/images/read-text-dark.png">
<img src="docs/images/read-text-light.png" width="760" alt="Read Text: a receipt with its lines marked on the left, and the text, a barcode, a QR link and an email address on the right">
</picture>
</p>

- **Right order.** Columns and side panels are read one after another, each from top to bottom.
- **Read one part.** Drag over the picture to read only a sign or a label. Hold **⌘** and drag to move a zoomed picture.
- **AI Read.** When Vision on your Mac cannot read curved lettering, handwriting or a worn sign, your AI model can.
- **Text and picture, linked.** Point at a paragraph and its lines light up on the picture. Click a line to copy it.

<sub>All changes: [release notes](https://github.com/antalaga/nar/releases/latest).</sub>

## Converting a file shouldn’t mean giving it away.

A converter website asks you to upload the file, wait in a queue, make an account and download it again. A copy now sits on a server you do not know.

With Nar, you drag the file, hold **⇧** and click the format. By default, converted photos, videos and songs take the original’s place. Nar moves the original to the Trash. Choose **Keep it** in **Settings › Formats** to save a copy instead. Documents are saved alongside the original.

## One wheel for every file

Drag files from Finder, or select text in any app and drag it. Then hold a key, or scroll once.

| Hold | Wheel | What it does |
|---|---|---|
| **⇧ Shift** | Convert | Photos, PDFs, documents, audio and video, into the format you need. |
| **⌘ Command** | Tools | Edit, compress, crop, trim, split, merge, redact, read text, metadata. |
| **⌃ Control** | Actions | AirDrop, Float, copy, move, copy path, Terminal, web downloads. |

Click a slice. Scroll for the next menu. Press Esc to cancel. You can change the keys and the menus in **Settings › Wheel**.

## While Nar works

Use the wheel again to queue another conversion. It starts when the current one finishes. Closing the progress card with the red button stops the running job and clears the queue. Finished files stay saved. **Undo** on the success card restores replaced originals while they are still in the Trash.

Save a combination of quality, size, naming and layout settings under **Settings › Formats › Presets**. Choose **Use for a format** to apply a preset automatically to a particular output format. Picking a preset leaves your choice about keeping originals alone. In **Compress**, press **Hold to compare** on a single photo to check the original against the preview.

## It reads. You decide.

AI is built in, and it stays off until you connect it.

- **Chat About This.** Ask a file what it says. Nar reads it and answers. It can suggest the next step, such as a new name or a conversion. Nothing happens until you click.
- **Text actions.** Drag a sentence to **Translate**, **Explain Simpler**, **Correct** or **Summarize**. The result opens in a small window.
- **AI Read.** In **Read Text**, the AI model reads the picture, or the part you marked, when Vision on your Mac cannot: curved lettering, handwriting, worn signs.

Connect a service in **Settings › AI**: OpenRouter, OpenAI, Anthropic, Google Gemini, Ollama, LM Studio or your own. With Ollama or LM Studio, it runs on your Mac.

## Your files stay yours

- **Conversion and editing run on your Mac.** Nothing is uploaded.
- **You can take it back.** A converted photo, video or song replaces the original, and the original goes to the Trash. **Undo** brings it back. A converted document is saved next to the original.
- **AI is optional.** Chat sends the text and pictures Nar read from the chosen files, AI Read sends the picture you read, and text actions send only the selected text, to the service you chose. Your key stays on your Mac.
- **No account, no analytics.** Once a day Nar asks GitHub if a new version exists. It sends no file data. Turn this off in **Settings › General › Updates**.

## Install

1. Download [Nar.dmg](https://github.com/antalaga/nar/releases/latest/download/Nar.dmg).
2. Open it and drag **Nar.app** to **Applications**.
3. Open Nar. **Settings** opens on the first launch.

Nar runs in the background, with no Dock icon. You can turn on a menu-bar icon in **Settings › General**.

<details>
<summary><strong>If macOS warns you</strong></summary>

Apple has not notarized this free build, so macOS may say it cannot verify Nar.

1. Make sure **Nar.app** is in **Applications**, then try to open it.
2. Open **System Settings → Privacy & Security**.
3. Scroll to **Security** and click **Open Anyway**.
4. Confirm with your password or Touch ID.

On macOS 13 and 14 you can also Control-click **Nar.app** in Finder and choose **Open**. If macOS says Nar is damaged, move it out of Downloads and into Applications.

To check the download, compare its SHA-256 with `SHA256SUMS.txt` on the [Releases](https://github.com/antalaga/nar/releases) page: `shasum -a 256 Nar.dmg`.
</details>

<details>
<summary><strong>What Nar can do</strong></summary>

- **Images:** convert JPG, PNG, WEBP, HEIC, TIFF, AVIF, BMP, SVG and PDF. Crop, annotate, type on the picture, frame, redact, resize, compress and edit metadata.
- **PDF:** convert, merge, split, compress, unlock with a password, turn pages into images, read text and fix page labels.
- **Audio:** convert MP3, M4A, WAV, FLAC, OGG, OPUS, AIFF and WMA. Trim, normalise, change channels, redact and edit metadata.
- **Video:** convert MP4, MOV, MKV, WEBM, AVI and WMV. Crop, trim, change speed, take snapshots, redact, mute and edit metadata.
- **Documents:** convert Word, Pages, spreadsheets, slides, EPUB and text.
- **Folders:** see the size, kinds and largest files in **Metadata**.
- **Archives:** read and extract ZIP, TAR, GZ and RAR.
- **Web:** download a public video, audio file or image, or save a web page as PDF. Download only media you have the right to use.
- **Text:** translate, explain simpler, correct and summarize selected text.
</details>

<details>
<summary><strong>Extra tools</strong></summary>

Images and PDFs work as soon as you install Nar. Video, audio and Office files need free tools that Nar does not include. Open **Settings › Tools** and click **Install**.

| Group | What it adds | Download |
|---|---|---|
| **Media tools** | Video and audio conversion, previews, web downloads, some image formats. | About 180 MB |
| **Office tools** | Word, Excel, PowerPoint and Pages conversions. | About 300 MB |

Nar downloads each group from its official source and checks it before use. **Remove…** deletes Nar's copy. The licenses are in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
</details>

<details>
<summary><strong>Updates</strong></summary>

Nar does not update itself. It tells you once when a new version exists. To update, download the new version, quit Nar, replace **Nar.app** in Applications and open it again. Your settings stay.
</details>

<details>
<summary><strong>Problems</strong></summary>

- **A conversion fails.** Install the Media or Office tools in **Settings › Tools**.
- **Chat or text actions do not answer.** Connect a service and choose a model in **Settings › AI**.
- **Open is missing from the wheel.** Open plays files in a separate free player. Get it in **Settings › Tools › Player**.
- **Window arranging does not work.** Turn it on in **Settings › Wheel**, then allow Nar in **System Settings → Privacy & Security → Accessibility**.
- **Something else.** In **Settings › About**, click **Report an issue**. **Copy Diagnostics** copies the versions and the tool state, never your files or keys.
</details>

## Plays well with Nar Player

The wheel's **Open** action plays photos, videos and music in [Nar Player](https://github.com/antalaga/narplayer), a free player in the same family. Open one file, and the rest of the folder follows. In full screen, the colours at the picture's edges glow around it.

<p align="center"><a href="https://github.com/antalaga/narplayer"><img src="https://raw.githubusercontent.com/antalaga/narplayer/main/docs/images/ambient.png" width="560" alt="Nar Player in full screen: a sunset photo, with its colours glowing around it"></a></p>

## Build from source

You need macOS 13 or later, Xcode and Swift 6.

```sh
scripts/setup-exiftool.sh
swift build --product Nar
scripts/build-app.sh release
```

The app is written to `build/Nar.app`. The release build is universal. For a faster build for your own Mac, run `NAR_ARCHS=arm64 scripts/build-app.sh release`. `scripts/make-dmg.sh build/Nar.app build/Nar.dmg` makes a disk image. Some tests need ffmpeg encoders or LibreOffice and skip without them. Tool versions and hashes: [docs/dependencies.md](docs/dependencies.md).

## License

Free and open source under the [Apache License 2.0](LICENSE). See also [NOTICE](NOTICE) and [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md). The same notices are in **Settings › About**.

<p align="center"><sub><a href="https://ozdel.eu/nar/">ozdel.eu/nar</a> · <a href="https://github.com/antalaga/nar/issues">Report an issue</a> · <a href="CONTRIBUTING.md">Contributing</a> · <a href="SECURITY.md">Security</a></sub></p>
