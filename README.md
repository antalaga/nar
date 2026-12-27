<p align="center">
<picture>
<source media="(prefers-color-scheme: dark)" srcset="docs/images/lockup-dark.png">
<img src="docs/images/lockup-light.png" width="214" alt="Nar">
</picture>
</p>

<h3 align="center">Convert it, edit it, ask it. Right where it is.</h3>

<p align="center">Your files should not have to leave your Mac to change shape.</p>

<p align="center"><a href="https://github.com/antalaga/nar/releases/latest/download/Nar.dmg"><img src="docs/images/download.svg" width="300" alt="Download Nar for Mac"></a></p>

<p align="center">
<a href="https://github.com/antalaga/nar/releases/latest"><img alt="Latest version" src="https://img.shields.io/github/v/release/antalaga/nar?style=flat-square&label=version&color=D42A4A"></a>
<img alt="macOS 13 or later" src="https://img.shields.io/badge/macOS-13%2B-1d1d1f?style=flat-square&logo=apple&logoColor=white">
<img alt="Free" src="https://img.shields.io/badge/price-free-2E7D4F?style=flat-square">
<a href="LICENSE"><img alt="Apache 2.0 license" src="https://img.shields.io/github/license/antalaga/nar?style=flat-square&color=8E1B33"></a>
</p>

<p align="center">
<picture>
<source media="(prefers-color-scheme: dark)" srcset="docs/images/wheels-dark.png">
<img src="docs/images/wheels-light.png" width="400" alt="The Nar wheel for a photo: Convert, Change, Send and Info. Convert is open and shows the formats.">
</picture>
</p>

<p align="center"><sub>Drag a file. Hold a key or scroll. Pick what to do.</sub></p>

## Why Nar

To change a file, you usually upload it to a website, wait in a queue, make an account and download it again. A copy now sits on a server you do not know. Nar does the same work on your Mac, in the place where the file already is.

<table>
<tr>
<td width="33%" valign="top">

**It stays yours**

Nothing is uploaded. No account, no analytics. Conversion and editing run on your Mac.

</td>
<td width="33%" valign="top">

**It stays where it is**

There is no window to open. Drag the file in Finder, hold a key, and click. The new file is right there.

</td>
<td width="33%" valign="top">

**You stay in control**

Nothing happens until you click. Undo brings back the original. AI is off until you connect it.

</td>
</tr>
</table>

## One wheel for every file

One wheel, always with the same four groups: **Convert**, **Change**, **Send** and **Info**. Point at a group and its choices open around it. They fit the file: formats for a photo, merge for PDFs, split for a video.

While you drag, hold **⌘** or scroll to open the wheel. Scroll again to move from group to group.

<details>
<summary><strong>What Nar can do</strong></summary>

- **Images:** convert JPG, PNG, WEBP, HEIC, TIFF, AVIF, BMP, SVG and PDF. Open Photoshop and camera RAW photos too. Crop, annotate, frame, redact, resize, compress and edit metadata.
- **PDF:** convert, merge, split, compress, unlock, turn pages into images and read text.
- **Audio and video:** convert, trim, crop, change speed, normalise, mute and redact.
- **Documents:** convert Word, Pages, spreadsheets, slides, EPUB and text.
- **Archives, folders and the web:** extract archives, make a ZIP, TAR or GZIP from a folder, see what fills a folder, download public media or save a page as PDF.
- **Text:** translate, explain simpler, correct (with the changed words marked, and styles such as Humanize and Formal) and summarize selected text. Each has its own window.
</details>

## It reads, too

Point Nar at a screenshot, a receipt or a sign. It gives you the words in the right order, and finds the links, emails, QR codes and barcodes in them.

<p align="center">
<picture>
<source media="(prefers-color-scheme: dark)" srcset="docs/images/read-text-dark.png">
<img src="docs/images/read-text-light.png" width="680" alt="Read Text: a receipt with its lines marked, and the text, a barcode, a QR link and an email address beside it">
</picture>
</p>

## AI, only if you want it

Ask a file what it says, or drag a sentence to translate it. Connect the service you choose: OpenRouter, OpenAI, Anthropic, Google Gemini, or Ollama and LM Studio, which run on your Mac.

<details>
<summary><strong>Exactly what leaves your Mac</strong></summary>

- **Without AI:** nothing. Once a day Nar asks GitHub if a new version exists. It sends no file data. Turn this off in **Settings › General › Updates**.
- **With AI:** Chat sends the text and pictures Nar read from the files you chose. AI Read sends the picture you read. Text actions send only the selected text. All of it goes only to the service you chose. Your key stays on your Mac.
</details>

## Plays well with Nar Player

[Nar Player](https://github.com/antalaga/narplayer) is a free player for photos, videos and music from the same family.

## Install

1. Download [Nar.dmg](https://github.com/antalaga/nar/releases/latest/download/Nar.dmg).
2. Open it and drag **Nar.app** to **Applications**.
3. Open Nar. **Settings** opens on the first launch.

Nar runs in the background, with no Dock icon. See [what is new](https://github.com/antalaga/nar/releases/latest) in this version.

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
<summary><strong>Extra tools</strong></summary>

Images and PDFs work as soon as you install Nar. Video, audio and Office files need free tools that Nar does not include. Open **Settings › Formats** and click **Install**.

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

- **A conversion fails.** Install the Media or Office tools in **Settings › Formats**.
- **Chat or text actions do not answer.** Connect a service and choose a model in **Settings › AI**.
- **A group is grey.** It has nothing to offer for that file. A folder, for example, has nothing under Change.
- **Window arranging does not work.** Turn it on in **Settings › Wheel**, then allow Nar in **System Settings → Privacy & Security → Accessibility**.
- **Something else.** In **Settings › About**, click **Report an issue**. **Copy Diagnostics** copies the versions and the tool state, never your files or keys.
</details>

<details>
<summary><strong>Build from source</strong></summary>

You need macOS 13 or later, Xcode and Swift 6.

```sh
scripts/setup-exiftool.sh
swift build --product Nar
scripts/build-app.sh release
```

The app is written to `build/Nar.app`. The release build is universal. For a faster build for your own Mac, run `NAR_ARCHS=arm64 scripts/build-app.sh release`. `scripts/make-dmg.sh build/Nar.app build/Nar.dmg` makes a disk image. Some tests need ffmpeg encoders or LibreOffice and skip without them. Tool versions and hashes: [docs/dependencies.md](docs/dependencies.md).
</details>

## License

Free and open source under the [Apache License 2.0](LICENSE). See also [NOTICE](NOTICE) and [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md). The same notices are in **Settings › About**.

<p align="center"><sub><a href="https://ozdel.eu/nar/">ozdel.eu/nar</a> · <a href="https://github.com/antalaga/nar/issues">Report an issue</a> · <a href="CONTRIBUTING.md">Contributing</a> · <a href="SECURITY.md">Security</a></sub></p>
