# My Gamelog

<p align="center">
  <img src="appcover.PNG" alt="My Gamelog" width="100%" />
</p>

A local-first game library and completion log for macOS, iOS, and iPadOS. All data stays on your device.

[简体中文](README.md) / **English** / [日本語](README.ja.md)

`macOS 14.0+ / iOS 18.0+ / iPadOS 18.0+ | SwiftUI + SwiftData | beta 3.9 | MIT`

---

## Features

### Library and Browsing

- Search across original titles, Chinese/Japanese localized names, and custom aliases. Filter by status, platform, or group.
- Sort by title, release date, completion date, score, last edited date, or estimated collection value.
- Home carousel includes five cards: personal banner (title, motto, backdrop, and avatar), random library pick, favorites, library summary, and collector valuation overview.
- Switch between Poster Grid, Compact List, Square Cover Grid, and Minimalist (cover-only) layouts.

### Completion Logs and Ratings

- Track games across six statuses: Backlog, Playing, Paused, Dropped, Completed, and Long-Running.
- Log each playthrough with platform, completion date, degree (Main Story, All Endings, Platinum / 100%, Speedrun, etc.), playtime, and notes.
- Score six dimensions (Gameplay, Design, Story, Art, Music, Performance) from 1 to 10 in 0.1 steps, with automatic averages and dimension bars.
- Write a one-line tagline and a Markdown review (headings, bold, italic, lists). macOS includes a dedicated Writing Desk window; iOS provides a selection-aware Markdown accessory bar above the keyboard.

### Statistics and Rankings

- Summary tiles for total completions, cumulative playtime, library average score, and playing/backlog counts, paired with a Swift Charts playtime distribution chart (`<10h`, `10-30h`, `30-60h`, `60-100h`, `100h+`).
- Displays status distribution, aggregated PSN trophies and Xbox Gamerscore from linked accounts, top 5 developers/publishers, and physical holdings totals.
- Paginated Score, Playtime, and Value leaderboards (100 entries per page) with platform filtering; tapping any row opens the game detail view.

### Share Cards

- Two themes (Dark Gold and Editorial Light) and four aspect ratios (`9:16`, `16:9`, `1:1`, `4:5`).
- Three layouts: Single Game Poster, Overview Summary (with five sort modes and platform filtering), and Group Card (group review, summary stats, platform distribution, and cover grid).
- iPhone uses a focused single-game/tabbed flow; iPad and macOS provide a split preview-and-options workspace. Export as PNG or JPEG in FHD or UHD resolution.

### External Account Sync (Experimental)

- Link Nintendo Account, PlayStation Network, and Xbox Live to pull play dates, playtime, PSN trophies, and Xbox achievements / Gamerscore.
- Match synced records to local library entries automatically or link, merge, and ignore manually (Xbox PC-only entries are ignored by default).
- Linked games show source record cards inside the detail view.

### Physical Holdings (Collector Mode)

- Enable Collector Mode to track cartridges, discs, and limited editions under the Holdings tab.
- Record edition name, format (standard, limited, steelbook, code-in-box, etc.), region, condition, source, purchase date, price, estimated value, and multiple photos.

### Local Storage and Backups

- No proprietary servers or user accounts; all library and collector data is stored locally with SwiftData.
- External account credentials and SteamGridDB API keys stay in the system Keychain and are never written to the database, backups, or logs.
- Creates rolling local backups on edits, supports single-file JSON export/import and AirDrop transfer, and repairs SQLite NULL anomalies on startup.

---

## Platform Details

| Platform | Minimum OS | Highlights |
|---|---|---|
| macOS | macOS 14.0+ | Three-column sidebar, context menus, shortcuts (`⌘⇧,` for Link Settings), Writing Desk editor window, three-tab Settings window, and live Dock icon customization. |
| iOS | iOS 18.0+ | TabBar navigation, single-column wide cards, word-boundary line wrapping, system share sheet, camera/library photo import, and layout tuning for narrow and foldable cover screens. |
| iPadOS | iPadOS 18.0+ | Two-column wide cards, orientation-aware split layout, full-width hero artwork, and split share workspace. |

---

## Getting Started

### 1. Install

- **macOS**: Download `GameLog-beta-3.9.dmg` from Releases, open it, and drag `GameLog.app` to `Applications`.
- **iOS / iPadOS (Unsigned IPA)**: Grab `GameLog-beta-3.9.ipa` (arm64 device build) from Releases or `dist/`, then re-sign and install with TrollStore, SideStore, AltStore, or eSign.

### 2. Import the Demo Dataset

The repository includes [GameLog-demo-backup.json](GameLog-demo-backup.json) with 50 games (English/Chinese/Japanese titles), 105 completion logs, dimension scores, and sample groups.

To import: Open the app -> Link Settings (`⌘⇧,` on macOS, Links tab on iOS) -> Data Backup -> Import Backup -> choose the JSON file.

### 3. Configure SteamGridDB Search

1. Register at [steamgriddb.com](https://www.steamgriddb.com) and copy your API key.
2. Open Link Settings -> SteamGridDB -> paste the API key.
3. Use Search inside the artwork menu when adding or editing a game to fetch portrait covers, square icons, landscape banners, and logos.

---

## Release History

| Version | Summary |
|---|---|
| **beta 3.9** (current) | UI and interaction overhaul: tabbed macOS Settings and iOS profile subpage; adaptive narrow/foldable screen layout including a 2-column Holdings grid; full-app button, toolbar, menu, dialog, and touch-target cleanup (fixed `ButtonStyle` state warnings, >=44pt targets and press feedback, iOS Markdown bar, macOS Writing Desk native toggles and discard guard); three-language copy alignment. |
| beta 3.8 | Audit fixes: atomic backup commits, interrupted-import recovery and retries, coordinated writes and snapshot exports, credential migration guards, numeric validation, demo/full matching isolation, save error prompts, and timestamp preservation. |
| beta 3.7 | Fixed dropped games in large auto backups, moved the macOS store into an app-owned directory, and added pre-restore snapshot verification, post-import reconciliation, and pre-import rolling backup retention. |
| beta 3.6 | Included linked accounts and external records in backups. |
| beta 3.5 | Added FHD / UHD export resolution tiers for share cards; switched iOS launch screen to a compact icon. |
| beta 3.4 | Fixed group share card title carry-over bug. |
| beta 3.3 | Added the statistics dashboard (summary grid, playtime chart, three leaderboards) and rebuilt the share card generator across all platforms. |
| beta 3.2 | Added dedicated Link Settings view; fixed iOS launch and 1GB+ import OOM issues; rewrote three-language localization. |
| beta 3.1 | Added Nintendo / PlayStation / Xbox account sync and detail source cards. |
| beta 3.0 | Eliminated import/restore crashes and added background library replacement with a mutex gate. |
| beta 2.x | Added Collector Mode, five-page home carousel, large-library performance fixes, share card redesign, and Markdown Writing Desk. |
| beta 1.x | Core game library, groups, multilingual titles, six-dimension ratings, platform icons, auto cover matching, and auto backups. |

---

## Development and Testing

### Requirements

- macOS 14.0+ / iOS 18.0+
- Xcode 27.1+ (macOS 27 / iOS 27 SDKs)

### Build Commands

Run from the repository root:

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer

# macOS Debug
xcodebuild -project GameLog.xcodeproj -scheme GameLog -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath /tmp/GameLogDD-mac build

# iOS Simulator Debug
xcodebuild -project GameLog.xcodeproj -scheme GameLog-iOS -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath /tmp/GameLogDD-ios build
```

### Offline Regression Suites and Packaging

The verification script compiles current sources against isolated stores/preferences and an in-memory credential backend without touching your live library or Keychain:

```bash
python3 Scripts/verify.py --build
```

It runs 12 suites:

- `ScoreMathSelftest`: rating calculations
- `RichReviewTest`: Markdown and rich-text conversion
- `DataSmokeTest`: SwiftData, cascades, account import, and backup round trips
- `ShareRenderTest`: image rendering and share card layouts
- `KeychainSelftest` / `KeychainFaultTest`: credential behavior and migration/deletion fault injection
- `SafetyRegression`: interrupted recovery, retries, atomic commits, invalid input, and concurrency isolation
- `AdaptiveLayoutTest`: responsive layout sizing rules
- `ArtworkDownloadTest`: bounded image downloads and validation
- `CollectorCurrencyTest`: collector currency formatting and totals
- `StartupRecoveryStoreTest` / `StartupRecoveryImporterTest`: startup recovery store and importer state machine

To build and verify Release DMG and IPA packages into `dist/` (without publishing):

```bash
python3 Scripts/package_release.py
```

---

## Terminology and License

Please follow the domain vocabulary in [CONTEXT.md](CONTEXT.md) when contributing. Released under the [MIT License](LICENSE).
