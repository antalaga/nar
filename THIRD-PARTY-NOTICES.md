# Third-party notices

Nar is licensed under the Apache License, Version 2.0. See `LICENSE` and `NOTICE`.

## Bundled with Nar

### ExifTool 13.59

Copyright 2003-2026 Phil Harvey.

ExifTool is distributed under the Artistic License or the GNU General Public
License. Nar includes a copy of ExifTool with its HTML manual, tests and
Windows files removed, after checking the pinned archive hash. The full
license is in `Contents/Resources/Tools/ExifTool/LICENSE` in the app and in
the upstream repository.

- <https://exiftool.org/>
- <https://github.com/exiftool/exiftool/tree/2200871d9cef988051d2a99d67df3bda6cbb30a8>

### pdf-lib

`Resources/PDFLib.js` and `Resources/PDFInterop.js` include pdf-lib.

Copyright 2019 Andrew Dillon and contributors. MIT License.

- <https://github.com/Hopding/pdf-lib>

### Narplayer

Narplayer is a separate app by the same author. Nar no longer includes or
installs it. Narplayer's license is in its own repository.

- <https://github.com/antalaga/narplayer>

## Downloaded by the user, not part of Nar

These large tools are downloaded from their own upstream sources after the
user chooses to install them. They are not part of Nar's source, and Nar does
not relicense them.

### FFmpeg / ffprobe 9.1 (Apple Silicon) and 8.0 (Intel)

Copyright the FFmpeg developers. GPL 2.0 or later.

- <https://ffmpeg.org/>
- <https://github.com/FFmpeg/FFmpeg>
- <https://www.osxexperts.net/>

### LibreOffice 26.8.1

Copyright The Document Foundation and contributors. MPL 2.0 and included
third-party licenses. The official DMG is used, and the publisher's signature
is kept.

- <https://www.libreoffice.org/>
- <https://www.libreoffice.org/about-us/source-code/>

### yt-dlp 2026.08.19

Copyright yt-dlp contributors. GPLv3 or later. A standalone combination; the
complete third-party licenses are in its release.

- <https://github.com/yt-dlp/yt-dlp/releases/tag/2026.08.19>

### Deno 2.9.7

Copyright the Deno authors. MIT License and included dependency licenses.

- <https://github.com/denoland/deno/releases/tag/v2.9.7>

## Apple frameworks

Nar uses Apple frameworks that are part of macOS, including AppKit, AVFoundation,
CoreGraphics, CoreText, PDFKit, QuickLook and Security. These are not bundled by
Nar and are covered by the macOS license.
