<p align="center">
  <img src="assets/icon_mac.png" width="160" height="160" alt="Downloads Icon" />
</p>

<h1 align="center">Downloads</h1>

<p align="center">
  A native macOS direct-link resolver and multi-threaded download manager for 27 file hosts, powered by <code>aria2c</code>.
</p>

<p align="center">
  <a href="https://github.com/passs0/downloads/releases/latest"><img src="https://img.shields.io/github/v/release/passs0/downloads?label=Latest%20Release&color=007AFF" alt="Latest Release" /></a>
  <img src="https://img.shields.io/badge/macOS-14.0%2B%20%7C%20Apple%20Silicon-black?logo=apple" alt="macOS 14.0+" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="MIT License" /></a>
</p>

<p align="center">
  <img src="assets/preview.png" width="680" alt="Downloads" />
</p>

---

## What it does

- **Resolves 27 file hosts:** paste a link from 1fichier, Gofile, MediaFire, MEGA, Pixeldrain, Hugging Face, Internet Archive and more, and get a direct download.
- **Fast, resumable downloads:** powered by `aria2c` with pause, resume, speed and ETA, a speed limit, and automatic simultaneous multi-mirror pooling.
- **Picks up links for you:** watches the clipboard, opens `.dlc` containers, and accepts browser Click'n'Load.
- **After the download:** verifies MD5/SHA-256 checksums and hands off completed archives to `Archive.app` (or `Archive Utility.app` for unsupported formats), with built-in extraction as a fallback.
- **Feels like a Mac app:** Dock progress, notifications, and full keyboard shortcuts.

## How it compares

| | Downloads | Motrix | JDownloader |
|---|---|---|---|
| Native macOS (SwiftUI) | Yes | No (Electron) | No (Java) |
| Engine | aria2 | aria2 | Built-in |
| File-host link resolving | 27 hosts | No | Hundreds |
| Torrents / magnets | No | Yes | Plugin |
| Premium accounts | No | No | Yes |
| Cross-platform | No | Yes | Yes |
| Free and open source | Yes | Yes | Free, partly closed |

**Where Downloads falls short:**
- No torrent or magnet link support.
- No premium-account login.
- Smaller file-host list than JDownloader, and macOS only.

## Install

Download **`downloads-v1.8.0.dmg`** from [Releases](https://github.com/passs0/downloads/releases/latest) and drag `Downloads.app` to `/Applications`.

Requires `aria2` (`brew install aria2`). Optional: `unar` for `.rar`/`.7z` extraction.

Or build and install from source:
```zsh
git clone https://github.com/passs0/downloads.git && cd downloads
./build_app.sh
```

## Credits

Built with [Google Antigravity](https://antigravity.google) — 100% AI-written code and UI, steered and tested by hand.

## License

[MIT](LICENSE)
