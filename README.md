# Conduit

A native macOS SwiftUI direct-link resolver and multi-threaded `aria2c` download manager built with Apple's Human Interface Guidelines in mind.

## Supported File Hosts (16)

| Host | Domain(s) | Resolution Method | Multi-Thread / Resume |
| :--- | :--- | :--- | :--- |
| **Gofile** | `gofile.io/d/{id}` | Guest API token + `wt` SHA-256 signature | `8×` Resumable |
| **VikingFile** | `vikingfile.com/f/{id}`, `vik1ngfile.site/f/{id}` | WebKit Turnstile solver + CDN JSON API | `8×` Resumable |
| **Pixeldrain** | `pixeldrain.com/u/{id}`, `pixeldrain.com/l/{id}` | Direct REST API (`/api/file/{id}?download` & `/api/list/{id}`) | `8×` Resumable |
| **Buzzheavier** | `buzzheavier.com/{id}`, `bzzhr.co/{id}` | HTMX `HX-Request` -> `hx-redirect` signed CDN stream | `8×` Resumable |
| **FuckingFast** | `fuckingfast.co/{id}` | Direct `dl.fuckingfast.co` extraction / `/f/{id}/go` | `8×` Resumable |
| **DataNodes** | `datanodes.to/{id}/...` | Two-step XFS form + Turnstile + `X-Dn-Dl: 1` JSON endpoint | `8×` Resumable |
| **DropDrive** | `dropdrive.rip/d/{id}`, `dropdrive.org/d/{id}` | Turnstile verification + `/api/files/{id}/token` 24h signed URL | `8×` Resumable |
| **Rootz** | `rootz.so/d/{id}`, `www.rootz.so/d/{id}` | `/api/files/proxy-download/{id}` -> `302` Alcyone R2 CDN | `8×` Resumable |
| **Send.cm / Send.now** | `send.cm/{id}`, `send.now/{id}` | Hidden `rand` token extraction + `op=download2` `302` stream | `8×` Resumable |
| **AkiraBox** | `akirabox.to/{id}/file`, `akirabox.com/{id}/file` | Turnstile (`action: "download"`) + `POST /api/files/{id}/download` | `8×` Resumable |
| **KrakenFiles** | `krakenfiles.com/view/{id}/file.html` | `#dl-token` + Turnstile -> `POST /download/{id}` (`krakencloud.net`) | `8×` Resumable |
| **Qiwi** | `qiwi.gg/file/{id}` | WebKit challenge bypass -> `https://spyderrock.com/{id}.{ext}` | `8×` Resumable |
| **MegaDB** | `megadb.net/{id}` | Signed `?pt=` link extraction with WebKit interactive fallback | `4×` Resumable |
| **MediaFire** | `mediafire.com/file/{id}` | Direct redirect, `download*.mediafire.com`, or 2026 JWT `security_token` | `8×` Resumable |
| **1fichier** | `1fichier.com/?{id}` | Direct `POST` countdown bypass | `1×` Single-Stream |
| **FileDitch** | `fileditchfiles.st/...`, `theditch.st/...` | WebKit Turnstile + SHA-256 Proof-of-Work solver | `4×` Resumable |

## Features

- **Native macOS Sonoma / Sequoia Interface**: Three-pane `NavigationSplitView` with sidebar filters, unified toolbar, and right-hand file inspector.
- **Built-In `aria2c` Multi-Threaded Downloader**: JSON-RPC `aria2c` daemon integration (`Aria2DownloadManager`) with Pause, Resume, Cancel, and Show in Finder controls, live speed/ETA telemetry, and automatic Cookie/Referer forwarding.
- **Automatic Resumability Probing**: Verifies `Accept-Ranges: bytes` and `206 Partial Content` (`Range: bytes=0-0`) headers before starting downloads.
- **One-Click CLI Export**: Copy ready-to-run `curl` or `aria2c` commands with all required headers (`Cookie`, `Referer`) pre-populated.

## Building & Installing

### Prerequisites
- macOS 14.0+ (Swift 5.10 / 6.0)
- `aria2` (`brew install aria2`)
- Python 3 with `curl_cffi` (`pip install curl_cffi`)

### Build `.app` Bundle & `.dmg`
```bash
# Build .app
./build_app.sh
cp -R build/Conduit.app /Applications/Conduit.app
open /Applications/Conduit.app

# Package distributable macOS DMG
./create_dmg.sh 1.0.0
# Outputs: dist/Conduit-1.0.0.dmg
```

## GitHub Actions & Releases

A GitHub Actions CI workflow ([`.github/workflows/release.yml`](.github/workflows/release.yml)) is included.
- On push to `main` or pull requests, it automatically builds the project and uploads the DMG artifact for verification.
- On pushing a version tag (e.g., `git tag v1.0.0 && git push origin v1.0.0`), it automatically creates a GitHub Release and attaches the packaged `Conduit-1.0.0.dmg`.
