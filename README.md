<p align="center">
  <img src="assets/icon_mac.png" width="160" height="160" alt="Downloads Icon" />
</p>

<h1 align="center">Downloads</h1>

<p align="center">
  A native macOS direct-link resolver and multi-threaded download manager for 27 file hosts, powered by <code>aria2c</code>.
</p>

<p align="center">
  <a href="https://github.com/passs0/Downloads/releases/latest"><img src="https://img.shields.io/github/v/release/passs0/Downloads?label=Latest%20Release&color=007AFF" alt="Latest Release" /></a>
  <img src="https://img.shields.io/badge/macOS-14.0%2B%20%7C%20Apple%20Silicon-black?logo=apple" alt="macOS 14.0+" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="MIT License" /></a>
</p>

<p align="center">
  <img src="assets/preview.png" width="680" alt="Downloads" />
</p>

---

## What it does

- **Resolves 27 file hosts:** 1fichier, AkiraBox, Buzzheavier, Catbox, DataNodes, Dropbox, DropDrive, FileDitch, FileKeeper, FilesYard, FuckingFast, GitHub, Gofile, Hugging Face, Internet Archive, KrakenFiles, MediaFire, MEGA (native AES-128-CTR decryption), MegaDB, Mocha, Pixeldrain, Qiwi, Rootz, Send.cm/Send.now, UploadHaven, VikingFile, and Workupload.
- **Multi-threaded `aria2c` downloads:** Built-in JSON-RPC `aria2c` manager with pause, resume, speed/ETA, `Download All` (`⇧⌘D`), live concurrency/speed-limit Settings (`⌘,`), and automatic `Cookie`/`Referer` forwarding.
- **Post-download automation:** Automatic MD5/SHA-256 checksum verification and multi-part `.rar`/`.zip`/`.7z`/`.tar` auto-extraction (via `ditto`/`tar`/`unar`/`7zz`) with optional Trash cleanup.
- **Expandable mirror grouping & concurrent pooling:** Groups identical files across mirrors into a single row with resumability/thread badges, and automatically pools compatible resumable mirrors concurrently in `aria2.addUri` for faster downloads.
- **Smart clipboard & Click'n'Load:** Watches the clipboard for URLs and rich HTML/RTF hyperlinks (`⇧⌘V`), and listens on `127.0.0.1:9666` for browser `Click'n'Load` buttons.
- **Native macOS experience:** Safari-style Dock progress bar, completion notifications, unseen Dock badge, single bounce, and full keyboard shortcuts (`⌘⌫`, `⌘D`, `⇧⌘D`, `⌘.`, `⌘L`, `⌘R`, `⌥⌘I`, `⌘,`).
- **Resumability check:** Probes `Accept-Ranges: bytes` before downloading and exports ready-to-run `curl` / `aria2c` commands when needed.

## Install

Download **`Downloads-1.5.10.dmg`** from [Releases](https://github.com/passs0/Downloads/releases/latest) and drag `Downloads.app` to `/Applications`.

Requires `aria2` (`brew install aria2`). Optional: `unar` (`brew install unar`) for `.rar`/`.7z` auto-extraction.

Or build and install from source:
```zsh
git clone https://github.com/passs0/Downloads.git && cd Downloads
./build_app.sh
```

## Credits

Built with [Google Antigravity](https://antigravity.google) — 100% AI-written code and UI, steered and tested by hand.

## License

[MIT](LICENSE)
