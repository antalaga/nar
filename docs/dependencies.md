# Runtime setup and third-party licenses

The public Nar packages contain Nar, the platform runtime where needed, and the open-source libraries listed in their notices. Large media/Office executables are downloaded **directly from upstream**, after the user chooses setup. They are not relicensed under Nar’s Apache-2.0 license. The pinned hashes in source are checked before a tool directory is published. A failed or cancelled setup keeps existing tools and removes its own staging files. No GitHub token or browser cookies are used.

## Nar and third-party licenses

Nar is licensed under the Apache License, Version 2.0. The bundled and downloaded third-party notices are in [`THIRD-PARTY-NOTICES.md`](../THIRD-PARTY-NOTICES.md) and in **Settings › About › Versions and licenses**. Narplayer is a separate app and is not included.

## macOS

Nar does not include Narplayer. **Settings › Tools › Player** opens the Narplayer page; the wheel shows **Open** only after Narplayer is installed.

First launch opens Settings. In **Settings › Tools**, choose **Install** for the Media tools group and for the Office tools group. Each group installs from its own upstream source. Cancelled/failed downloads retain completed groups and can be retried with **Install**. Incomplete installations are repaired without asking users to remove folders.

Media tools enable video/audio conversion, media previews, less common image encoders and web downloads. Office tools enable Office conversions. Native image/PDF features can be used without those downloads. Readiness uses the same executable resolution as actual conversions: bundled tools, existing Nar tools, and supported system locations (including `/Applications/LibreOffice.app`) do not require duplicate downloads.

- [ExifTool 13.59](https://exiftool.org/), Artistic License or GPL. Bundled from the pinned upstream archive; the HTML manual, tests and Windows files are removed from the copy in the app. [Sources](https://github.com/exiftool/exiftool/tree/2200871d9cef988051d2a99d67df3bda6cbb30a8).
- [FFmpeg / ffprobe 9.1 for Apple Silicon and 8.0 for Intel, OSXExperts](https://www.osxexperts.net/), GPL 2.0 or later. Downloaded executables are matched against the upstream published SHA-256. [FFmpeg sources](https://github.com/FFmpeg/FFmpeg). This is an end-user acquisition, not a redistribution of the upstream build by Nar.
- [LibreOffice 26.8.1, The Document Foundation](https://www.libreoffice.org/download/), MPL 2.0 and included third-party licenses. Official 285 MB DMG from The Document Foundation’s permanent download archive, with its `stable` mirror as fallback; SHA-256 pinned from its official mirror listing. The publisher’s app signature is retained. [Sources](https://www.libreoffice.org/about-us/source-code/).
- [yt-dlp 2026.08.19](https://github.com/yt-dlp/yt-dlp/releases/tag/2026.08.19), GPLv3+ standalone combination. **Update yt-dlp…** in **Settings › Tools** downloads the latest official release and checks its published SHA2-256SUMS. [Sources and complete third-party licenses](https://github.com/yt-dlp/yt-dlp/tree/2026.08.19).
- [Deno 2.9.7](https://github.com/denoland/deno/releases/tag/v2.9.7), MIT and included dependency licenses. [Sources](https://github.com/denoland/deno/tree/v2.9.7).

Exact URLs, limits and hashes: [`ExternalToolSetup.swift`](../Sources/NarCore/ExternalToolSetup.swift) and [`setup-exiftool.sh`](../scripts/setup-exiftool.sh).

We do not change operating-system security settings or request administrator access for this setup. Nar is not Apple-notarized, so macOS asks you to confirm the first launch (see the README, “If macOS warns you”). Nar has no update feed; the daily update check only reads the latest release number from GitHub.
