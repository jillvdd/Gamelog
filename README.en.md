<div align="center">

<img src="docs/readme/app-icon.png" width="104" height="104" alt="My Gamelog Icon" />

# My Gamelog (我的游戏簿)

A native macOS, iOS, and iPadOS personal game library, completion log, and physical collection tracker. Everything stays on your device.

[简体中文](README.md) · **English** · [日本語](README.ja.md)

<p>
  <img src="https://img.shields.io/badge/macOS-14.0+-111111?style=flat-square&logo=apple&logoColor=white" alt="macOS 14.0+" />
  <img src="https://img.shields.io/badge/iOS_%2F_iPadOS-18.0+-111111?style=flat-square&logo=apple&logoColor=white" alt="iOS 18.0+" />
  <img src="https://img.shields.io/badge/Release-beta_3.10-0A84FF?style=flat-square" alt="beta 3.10" />
  <img src="https://img.shields.io/badge/SwiftUI_%2B_SwiftData-Zero_3rd_Party_Deps-F05138?style=flat-square&logo=swift&logoColor=white" alt="SwiftUI + SwiftData" />
  <img src="https://img.shields.io/badge/License-MIT-34C759?style=flat-square" alt="MIT" />
</p>

**[Download Latest Release](https://github.com/jillvdd/Gamelog/releases)** · **[Demo Backup](GameLog-demo-backup.json)** · **[Changelog](CHANGELOG.md)**

</div>

---

## Screenshots

<table>
  <tr>
    <td width="64%" align="center">
      <img src="docs/readme/ipad-library.png" alt="iPadOS Game Library" />
      <br />
      <sub><b>iPadOS Library</b> — Home carousel banner and multi-view poster grid</sub>
    </td>
    <td width="36%" align="center">
      <img src="docs/readme/iphone-library.png" alt="iOS Game Library" />
      <br />
      <sub><b>iOS Handheld</b> — Adaptive layout for standard and compact screens</sub>
    </td>
  </tr>
</table>

<table>
  <tr>
    <td width="50%" align="center">
      <img src="docs/readme/ipad-detail-dark.png" alt="Detail View and Scores" />
      <br />
      <sub><b>Game Detail (Dark Mode)</b> — Status slider, 6-axis scores, and review</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/readme/mac-share.jpg" alt="macOS Share Card Studio" />
      <br />
      <sub><b>Share Card Studio</b> — Signature Dark / Snow White themes & multi-ratio export</sub>
    </td>
  </tr>
</table>

---

## Highlights

- **Multi-View Library & Home Carousel**
  Search across original, Chinese, and Japanese titles plus custom aliases; filter by status, platform, and group; switch between poster grid, compact list, square grid, and art-only mode. Five home carousel cards cover your custom banner, random picks, favorites, status overview, and collection value.
- **Completions, 6-Axis Scoring & Markdown Reviews**
  Track six play states (Backlog, Playing, Paused, Dropped, Long-Running, Completed) with per-run platform, date, degree, and playtime. Score games across Gameplay, Design, Story, Art, Music, and Performance (1.0–10.0), paired with a tagline and full Markdown review (dedicated macOS writing window and iOS keyboard Markdown bar).
- **Statistics, Rankings & Share Cards**
  KPI cards, Swift Charts playtime histogram, and paginated leaderboards by score, playtime, and collection value. Export single-game posters, multi-game overviews, or group showcase cards in `9:16`, `16:9`, `1:1`, or `4:5` (FHD / UHD PNG & JPEG).
- **External Account Sync & Collector Mode**
  Link Nintendo Account, PlayStation Network, and Xbox Live (experimental) to import playtime, PSN trophies, and Xbox achievements. Enable Collector Mode to catalog physical cartridges, discs, editions, condition, purchase price, estimated value, and up to 6 photos per copy.

---

## Local-First & Lossless Storage

- **Pure Local, Zero Third-Party Dependencies**: No custom backend or account server; built solely on Apple frameworks (`SwiftUI`, `SwiftData`, `CryptoKit`, `SQLite3`, `zlib`).
- **Keychain-Isolated Secrets**: Account session tokens and SteamGridDB API keys stay strictly in the system Keychain and never enter databases, backups, or logs.
- **Content-Addressed `MediaStore`**: Artwork and physical copy photos are stored losslessly by SHA-256 hash with automatic deduplication and one-click storage maintenance in Settings.
- **`.gamelogbackup` v2 & Fast Local Snapshots**: ZIP64 lossless archives (`manifest.json` + `library.json` + deduplicated `media/`) with summary preview without unpacking images, AirDrop migration, and permanent read-only compatibility for legacy `.json` backups.

---

## Install & Quick Start

1. **Install the App**
   - **macOS**: Download `GameLog-beta-3.10.dmg` from [Releases](https://github.com/jillvdd/Gamelog/releases) and drag `GameLog.app` to `Applications`.
   - **iOS / iPadOS (Unsigned IPA)**: Download `GameLog-beta-3.10.ipa` (`arm64`) and sideload/re-sign with your own certificate or tool (TrollStore, SideStore, AltStore, etc.).
2. **Try the Demo Library**
   Import [GameLog-demo-backup.json](GameLog-demo-backup.json) (50 trilingual games, 105 completions, scores, and groups) via **Link Settings** (`⌘⇧,` on macOS) → **Import Backup**.
3. **Enable SteamGridDB Artwork Search**
   Create an API key at [steamgriddb.com](https://www.steamgriddb.com) and paste it into **Link Settings** to search vertical covers, square icons, hero banners, and transparent logos directly inside the editor.

---

## Platform Support

| Platform | Minimum OS | Highlights |
|---|---|---|
| macOS | macOS 14.0+ | Three-column sidebar, context menus, `⌘⇧,` shortcut, 3-column wheel date picker, dedicated review window, tabbed settings, live Dock icon switching |
| iOS | iOS 18.0+ | Bottom tab navigation, one-handed cards, word-boundary title wrapping, camera/photo picker, foldable cover-screen & narrow-pane adaptation |
| iPadOS | iPadOS 18.0+ | Dual-column cards, adaptive split layout across orientations, full-width hero banners, two-pane share studio |

---

## What's New in `beta 3.10`

- Added SHA-256 content-addressed lossless `MediaStore`, background migration, fast iOS SQLite snapshots, and Storage Maintenance cleanup in Settings.
- Added `.gamelogbackup` v2 lossless ZIP64 archive (summary preview without unpacking images, media deduplication, and 19 business preference sync) while keeping permanent `.json` read-only import support.
- Restored the single-sentence review to the info header, kept the long review section always visible, restored the sliding status bar on macOS & iOS, restored the 3-column date wheel, and fixed macOS hover & artwork menu button bezels.

See [CHANGELOG.md](CHANGELOG.md) for full release history.

---

<details>
<summary><b>Development, Verification & Release Packaging</b></summary>

### Requirements

- macOS 14.0+ / iOS 18.0+
- Xcode 27.1+ (macOS 27 / iOS 27 SDK)

### Build Commands

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer

# macOS Debug
xcodebuild -project GameLog.xcodeproj -scheme GameLog -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath /tmp/GameLogDD-mac build

# iOS Simulator Debug
xcodebuild -project GameLog.xcodeproj -scheme GameLog-iOS -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath /tmp/GameLogDD-ios build
```

### Offline Test Suites (14) & Release Packaging

The verification runner uses isolated temp directories and an in-memory Keychain replacement without touching your live library or login keychain:

```bash
python3 Scripts/verify.py --build
```

Covers: `ScoreMathSelftest`, `RichReviewTest`, `DataSmokeTest`, `ShareRenderTest`, `KeychainSelftest`, `KeychainFaultTest`, `SafetyRegression`, `AdaptiveLayoutTest`, `ArtworkDownloadTest`, `CollectorCurrencyTest`, `StartupRecoveryStoreTest`, `StartupRecoveryImporterTest`, `MediaStoreTest`, `BackupArchiveV2Test`.

Build and verify Release `.dmg` and `.ipa` packages into `dist/`:

```bash
python3 Scripts/package_release.py
```

Please follow the domain glossary in [CONTEXT.md](CONTEXT.md). Licensed under the [MIT License](LICENSE).

</details>
