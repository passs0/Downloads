<p align="center">
  <img src="assets/icon_mac.png" width="160" height="160" alt="Conduit Icon" />
</p>

<h1 align="center">Conduit</h1>

<p align="center">
  <strong>Native macOS Direct-Link Resolver & Multi-Threaded Download Manager</strong><br/>
  Direct-link resolution for 18 file hosts with an embedded JSON-RPC <code>aria2c</code> engine and SwiftUI interface.
</p>

<p align="center">
  <a href="https://github.com/passs0/Conduit/releases/latest"><img src="https://img.shields.io/github/v/release/passs0/Conduit?label=Latest%20Release&color=007AFF" alt="Latest Release" /></a>
  <img src="https://img.shields.io/badge/macOS-14.0%2B%20%7C%20Apple%20Silicon-black?logo=apple" alt="macOS 14.0+" />
  <img src="https://img.shields.io/badge/framework-SwiftUI%20%7C%20WebKit%20%7C%20aria2-blue" alt="Frameworks" />
</p>

<p align="center">
  <img src="assets/preview.png" width="680" alt="Conduit Main Window" />
</p>

---

> [!NOTE]
> **AI-Generated Tool Disclosure**
> **Conduit** (including its SwiftUI interface, WebKit Turnstile resolver, and embedded JSON-RPC `aria2c` download manager) is an **AI-generated tool** created with **Antigravity** (Google DeepMind).

---

## Features

- **Native macOS Interface**: Three-pane `NavigationSplitView` with sidebar host filters, unified toolbar, and file inspector.
- **Built-In `aria2c` Downloader**: Multi-threaded JSON-RPC `aria2c` integration with Pause, Resume, Cancel, Show in Finder, live speed/ETA, and automatic Cookie/Referer forwarding.
- **Resumability Probing**: Verifies `Accept-Ranges: bytes` and `206 Partial Content` before starting downloads.
- **One-Click CLI Export**: Copies ready-to-run `curl` or `aria2c` commands with all required headers pre-populated.

## Supported File Hosts (18)

| Host | Domain(s) | Resolution Method | Multi-Thread |
| :--- | :--- | :--- | :--- |
| **Gofile** | `gofile.io/d/{id}` | Guest API token + `wt` SHA-256 signature | `8×` Resumable |
| **VikingFile** | `vikingfile.com/f/{id}`, `vik1ngfile.site/f/{id}` | WebKit Turnstile solver + CDN JSON API | `8×` Resumable |
| **Pixeldrain** | `pixeldrain.com/u/{id}`, `pixeldrain.com/l/{id}` | Direct REST API | `8×` Resumable |
| **Buzzheavier** | `buzzheavier.com/{id}`, `bzzhr.co/{id}` | HTMX `HX-Request` signed CDN stream | `8×` Resumable |
| **FuckingFast** | `fuckingfast.co/{id}` | Direct `dl.fuckingfast.co` extraction | `8×` Resumable |
| **DataNodes** | `datanodes.to/{id}/...` | Two-step XFS form + Turnstile + JSON API | `8×` Resumable |
| **DropDrive** | `dropdrive.rip/d/{id}`, `dropdrive.org/d/{id}` | Turnstile + 24h signed token API | `8×` Resumable |
| **Rootz** | `rootz.so/d/{id}` | Proxy download redirect to Alcyone R2 CDN | `8×` Resumable |
| **Send.cm / Send.now** | `send.cm/{id}`, `send.now/{id}` | `rand` token extraction + `302` stream | `8×` Resumable |
| **AkiraBox** | `akirabox.to/{id}/file`, `akirabox.com/{id}/file` | Turnstile + download API | `8×` Resumable |
| **KrakenFiles** | `krakenfiles.com/view/{id}/file.html` | `#dl-token` + Turnstile (`krakencloud.net`) | `8×` Resumable |
| **Qiwi** | `qiwi.gg/file/{id}` | WebKit challenge bypass (`spyderrock.com`) | `8×` Resumable |
| **MegaDB** | `megadb.net/{id}` | Signed `?pt=` link with WebKit fallback | `4×` Resumable |
| **MediaFire** | `mediafire.com/file/{id}` | Direct redirect or JWT `security_token` | `8×` Resumable |
| **1fichier** | `1fichier.com/?{id}` | Direct `POST` countdown bypass | `1×` Stream |
| **FileDitch** | `fileditchfiles.st/...`, `theditch.st/...` | WebKit Turnstile + SHA-256 PoW solver | `4×` Resumable |
| **Workupload** | `workupload.com/file/{id}`, `/archive/{id}` | SHA-256 PoW solver + download server API | `8×` Resumable |
| **Internet Archive** | `archive.org/details/{id}`, `/download/{id}/...` | Open Metadata API + Storage CDN | `16×` Resumable |

## Installation

### Download Release
1. Download **`Conduit-v1.0.1.dmg`** from [GitHub Releases](https://github.com/passs0/Conduit/releases/latest) and drag **`Conduit.app`** to `/Applications`.
2. Install runtime tools if needed: `brew install aria2` and `pip install curl_cffi`.
3. On first launch, clear Gatekeeper quarantine if prompted: `xattr -cr /Applications/Conduit.app`.

### Build from Source
```zsh
git clone https://github.com/passs0/Conduit.git && cd Conduit
./build_app.sh
cp -R build/Conduit.app /Applications/
```
