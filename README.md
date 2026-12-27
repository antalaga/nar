<p align="center">
<picture>
<source media="(prefers-color-scheme: dark)" srcset="docs/images/lockup-dark.png">
<img src="docs/images/lockup-light.png" width="190" alt="Nar">
</picture>
</p>

<h1 align="center">Convert it, edit it, ask it.<br>Right where it is.</h1>

<p align="center">Drag a file, hold <strong>⌘</strong>, and drop it on what you want.</p>

<p align="center"><a href="https://github.com/antalaga/nar/releases/latest/download/Nar.dmg"><img src="docs/images/download.svg" width="230" alt="Download Nar for Mac"></a></p>

<p align="center"><sub>Free · macOS 13 or later · 23 MB · <a href="https://ozdel.eu/nar/">Visit the website</a></sub></p>

<p align="center"><img src="docs/images/hero.webp" width="860" alt="A photo is dragged onto the Nar wheel. Convert is open and shows PNG, WEBP, HEIC, TIFF, AVIF and PDF"></p>

## One wheel for every file

Four groups, always in the same place. The choices fit the file.

<p align="center">
<img src="docs/images/wheel-change.webp" width="32%" alt="The Change group: Edit and Compress">
<img src="docs/images/wheel-send.webp" width="32%" alt="The Send group: AirDrop, Move, Float and Trash">
<img src="docs/images/wheel-info.webp" width="32%" alt="The Info group: Metadata and Read Text">
</p>

## Edit without opening an app

Crop, mark up, hide private details, or make a file smaller. Undo brings back the original.

<p align="center"><img src="docs/images/edit.webp" width="860" alt="Two Nar windows: Edit Photo, and Compress, which makes a photo 39 percent smaller"></p>

## Copy the words from any picture

Receipts, signs, screenshots. Links, QR codes and barcodes too.

<p align="center"><img src="docs/images/read.webp" width="860" alt="Read Text: a receipt with its lines marked. Beside it are the text, a barcode, a QR link and an email address"></p>

## Better words, anywhere

Select text, drag it, hold **⌘**. Translate, correct, summarize, or explain it more simply.

<p align="center">
<img src="docs/images/translate.webp" width="32%" alt="Translate: an English message and its Turkish translation">
<img src="docs/images/correct.webp" width="32%" alt="Correct: the fixed words are marked in the text">
<img src="docs/images/summarize.webp" width="32%" alt="Summarize: a short summary with three points">
</p>

You can also chat with a file. These features need AI, and AI is off until you connect the service you choose: OpenRouter, OpenAI, Anthropic, Google Gemini, or Ollama and LM Studio on your own Mac.

## Yours alone

No account. No tracking. Your files change on your Mac, not on a website.

## Install

1. [Download](https://github.com/antalaga/nar/releases/latest/download/Nar.dmg) and drag **Nar** to **Applications**.
2. Open it. If macOS stops it, go to **System Settings → Privacy & Security** and click **Open Anyway**.

macOS asks because this free app is not registered with Apple. Nar runs in the background, with no Dock icon.

<details>
<summary><strong>What Nar can do</strong></summary>
<br>

- **Images:** convert JPG, PNG, WEBP, HEIC, TIFF, AVIF, BMP, SVG and PDF. Open Photoshop and camera RAW photos too. Crop, annotate, frame, redact, resize, compress and edit metadata.
- **PDF:** convert, merge, split, compress, unlock, turn pages into images and read text.
- **Audio and video:** convert, trim, crop, change speed, normalise, mute and redact.
- **Documents:** convert Word, Pages, spreadsheets, slides, EPUB and text.
- **Archives, folders and the web:** extract archives, make a ZIP, TAR or GZIP from a folder, see what fills a folder, download public media or save a page as PDF.
- **Text:** translate, explain simpler, correct (with the changed words marked, and styles such as Humanize and Formal) and summarize selected text. Each has its own window.

</details>

<details>
<summary><strong>Exactly what leaves your Mac</strong></summary>
<br>

- **Without AI:** nothing. Once a day Nar asks GitHub if a new version exists. It sends no file data. Turn this off in **Settings › General › Updates**.
- **With AI:** Chat sends the text and pictures Nar read from the files you chose. AI Read sends the picture you read. Text actions send only the selected text. All of it goes only to the service you chose. Your key stays on your Mac.

</details>

<details>
<summary><strong>If Nar still does not open</strong></summary>
<br>

On macOS 13 and 14 you can also Control-click **Nar.app** in Finder and choose **Open**. If macOS says Nar is damaged, move it out of Downloads and into Applications.

To check the download, compare its SHA-256 with `SHA256SUMS.txt` on the [Releases](https://github.com/antalaga/nar/releases) page: `shasum -a 256 Nar.dmg`.

</details>

<details>
<summary><strong>Extra tools</strong></summary>
<br>

Images and PDFs work as soon as you install Nar. Video, audio and Office files need free tools that Nar does not include. Open **Settings › Formats** and click **Install**.

| Group | What it adds | Download |
|---|---|---|
| **Media tools** | Video and audio conversion, previews, web downloads, some image formats. | About 180 MB |
| **Office tools** | Word, Excel, PowerPoint and Pages conversions. | About 300 MB |

Nar downloads each group from its official source and checks it before use. **Remove…** deletes Nar's copy. The licenses are in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

</details>

<details>
<summary><strong>Updates</strong></summary>
<br>

Nar does not update itself. It tells you once when a new version exists. To update, download the new version, quit Nar, replace **Nar.app** in Applications and open it again. Your settings stay.

</details>

<details>
<summary><strong>Problems</strong></summary>
<br>

- **A conversion fails.** Install the Media or Office tools in **Settings › Formats**.
- **Chat or text actions do not answer.** Connect a service and choose a model in **Settings › AI**.
- **A group is grey.** It has nothing to offer for that file. A folder, for example, has nothing under Change.
- **Window arranging does not work.** Turn it on in **Settings › Wheel**, then allow Nar in **System Settings → Privacy & Security → Accessibility**.
- **Something else.** In **Settings › About**, click **Report an issue**. **Copy Diagnostics** copies the versions and the tool state, never your files or keys.

</details>

<details>
<summary><strong>Build from source</strong></summary>
<br>

You need macOS 13 or later, Xcode and Swift 6.

```sh
scripts/setup-exiftool.sh
swift build --product Nar
scripts/build-app.sh release
```

The app is written to `build/Nar.app`. The release build is universal. For a faster build for your own Mac, run `NAR_ARCHS=arm64 scripts/build-app.sh release`. `scripts/make-dmg.sh build/Nar.app build/Nar.dmg` makes a disk image. Some tests need ffmpeg encoders or LibreOffice and skip without them. Tool versions and hashes: [docs/dependencies.md](docs/dependencies.md).

</details>

<p align="center"><sub><a href="https://ozdel.eu/nar/">Website</a> · <a href="https://github.com/antalaga/nar/releases">Releases</a> · <a href="https://github.com/antalaga/nar/issues">Report a problem</a> · <a href="CONTRIBUTING.md">Contributing</a> · <a href="SECURITY.md">Security</a><br>Free under the <a href="LICENSE">Apache License 2.0</a>. See <a href="NOTICE">NOTICE</a> and <a href="THIRD-PARTY-NOTICES.md">THIRD-PARTY-NOTICES</a>.<br>From the same family: <a href="https://github.com/antalaga/narplayer">Nar Player</a>, for photos, videos and music.</sub></p>
