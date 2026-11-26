<p align="center">
  <img src="assets/icon_mac.png" width="160" height="160" alt="Conduit Icon" />
</p>

<h1 align="center">Conduit</h1>

<p align="center">
  A native macOS direct-link resolver and multi-threaded download manager for 22 file hosts, powered by <code>aria2c</code>.
</p>

<p align="center">
  <a href="https://github.com/passs0/Conduit/releases/latest"><img src="https://img.shields.io/github/v/release/passs0/Conduit?label=Latest%20Release&color=007AFF" alt="Latest Release" /></a>
  <img src="https://img.shields.io/badge/macOS-14.0%2B%20%7C%20Apple%20Silicon-black?logo=apple" alt="macOS 14.0+" />
</p>

<p align="center">
  <img src="assets/preview.png" width="680" alt="Conduit" />
</p>

---

## What it does

- **Resolves 22 file hosts:** 1fichier, AkiraBox, Buzzheavier, Catbox, DataNodes, Dropbox, DropDrive, FileDitch, FuckingFast, GitHub, Gofile, Hugging Face, Internet Archive, KrakenFiles, MediaFire, MegaDB, Pixeldrain, Qiwi, Rootz, Send.cm/Send.now, VikingFile, and Workupload.
- **Multi-threaded `aria2c` downloads:** Built-in JSON-RPC `aria2c` manager with pause, resume, speed/ETA, and automatic `Cookie`/`Referer` forwarding.
- **Resumability check:** Probes `Accept-Ranges: bytes` before downloading and exports ready-to-run `curl` / `aria2c` commands when needed.

## Install

Download **`Conduit-v1.0.3.dmg`** from [Releases](https://github.com/passs0/Conduit/releases/latest) and drag `Conduit.app` to `/Applications`.

Requires `aria2` (`brew install aria2`) and `curl_cffi` (`pip install curl_cffi`).

Or build from source:
```zsh
git clone https://github.com/passs0/Conduit.git && cd Conduit
./build_app.sh
cp -R build/Conduit.app /Applications/
```

## AI Scope

All code, UI/assets, and documentation in this project were generated with [Google Antigravity](https://antigravity.google). Human involvement was limited to direction, design feedback, and hands-on testing.
