# My Gamelog (我的游戏簿)

A personal macOS 14+ / iOS 18+ app for managing video games, completion records, physical copies, linked accounts and artwork. Built with SwiftUI and SwiftData, with local storage and Chinese, English and Japanese interfaces.

## Language

**Game 游戏**: A library entry representing a video game at any progress state. Holds the name, aliases, the release date, the cover, and the review.
_Avoid_: Title, record, entry

**Alias 别名**: An alternate name for a Game, set on its detail page and used by search. A Game can have several (e.g. English and Chinese titles).
_Avoid_: Nickname, aka, keyword

**Release Date 发售日期**: The day the Game was released. Used to sort the library.
_Avoid_: Launched, shipped

**Group 分组**: A user-defined collection of Games, typically a series, used to organize the library. A Game can belong to several Groups.
_Avoid_: Collection, tag, folder, category

**Completion 通关记录**: A single playthrough of a Game that the user finished. Holds platform, completion date, completion degree, playtime, notes, and optionally scores. Appended to its Game after finishing.
_Avoid_: Playthrough, 通关

**Completion Degree 通关程度**: How thoroughly a Completion finished the game. Chosen from presets (main story, all endings, platinum…) or a custom value.
_Avoid_: Progress, status

**Platform 平台**: Where the Game was played for a given Completion. Chosen from presets (PC, Switch, PlayStation…) or a custom value.
_Avoid_: System, console

**Playtime 时长**: How long the user spent on one Completion, in hours with one decimal place.
_Avoid_: Hours, time played

**Dimension Scores 维度评分**: Six optional scores (1–10, slider with 0.1 steps) on a Completion: Gameplay 玩法, Design 设计, Story 剧情, Art 美术, Music 音乐 and Performance 性能. At least one dimension is required on the first scored Completion; later Completions may omit all scores.
_Avoid_: Ratings, stars

**Record Average 平均总分**: The arithmetic mean of the enabled Dimension Scores of one Completion, displayed to 0.1.
_Avoid_: Score

**Library Score 库显示分**: The score displayed for a Game in the library. It is the mean of the Record Averages of every scored Completion of that Game, displayed to 0.1; blank if no Completion is scored.
_Avoid_: Total, grade

**Cover 封面**: The game's cover image. Imported manually or fetched from the SteamGridDB API.
_Avoid_: Art, image, poster

**Completion Notes 通关内容**: Free-text notes the user writes about one specific Completion.
_Avoid_: Memo, journal, diary

**Review 评价**: The user's long-form opinion of the Game itself, not of any single playthrough. Has a short **title** (required when creating a completed or long-running Game; the one-line verdict shown on the Share Card) and a full **body** (always optional).
_Avoid_: Comment, feedback, review text

**Share Card 分享图**: An exported image at phone or desktop dimensions for posting to Weibo or Twitter. Selecting a single Game renders one card for that Game; selecting several renders one combined overview image of all of them. The card style follows the macOS system appearance (light/dark); the overview image's top title is user-customizable.
_Avoid_: Export, screenshot, card


## Data protection and development

- macOS uses `~/Library/Application Support/GameLog/GameLog.store` with sibling `.GameLog_SUPPORT`; iOS uses its sandbox store. External image files are part of the database and must travel with it.
- UI commits use `Persistence`; live writes and snapshot capture share `LibraryIOGate`. Autosave is disabled. Network requests and encoding a frozen copy run outside the write lease.
- Import validates an immutable staged file before replacing anything, writes a recovery journal and snapshot, and checks the result. Startup recovers an interrupted import even when its partial library is nonempty; a failed recovery blocks editing until retry succeeds.
- Account and artwork-service credentials stay in Keychain and are excluded from JSON backups. The default test runner replaces Security with an in-memory backend and isolates preferences and stores.
- Run `python3 Scripts/verify.py --build` for the offline suites, localization and both Debug builds. Run `python3 Scripts/package_release.py` only after the matching local version commit and tag. It makes fresh Release builds, verifies both packages and never publishes.

## Adaptive iOS layout

- Content layouts use local size classes and measured available width through `AdaptiveLayout`, including iPhone Duo and narrow iPad windows. Do not use device idiom or orientation as a content-layout switch.
- Keep the native tab/navigation hierarchy stable through resizing. UIKit action-sheet anchoring retains a documented legacy presentation compatibility check.
- See `docs/IPHONE-DUO-ADAPTATION.md` for implementation and verification limits. Xcode 27.1 / SDK+runtime 27.1 are now installed. Basic real Duo simulator open/close/partial-fold and draft continuity checks passed; the full release matrix remains pending. See section 7 for runtime mount recovery and verified evidence.
- `python3 Scripts/preview_iphone_duo.py` builds a separate simulator-only preview with in-memory synthetic data; `--device UDID` explicitly selects a baseline device. The default fails clearly if Duo is unavailable.

- The 2026-10-28 Duo UI review covers Chinese/English/Japanese, library modes, normal/max accessibility text, light/dark, both inner orientations, outer landscape, keyboard and one draft-preserving fold sequence. See `docs/IPHONE-DUO-UI-REVIEW.md` and its 350-capture audit. Seventeen readability/layout issues were addressed, including app-language dates, responsive scoring/actions and metadata-first horizontal cards. Full release acceptance remains pending.
- `Scripts/capture_ui_review.py` uses an isolated Debug bundle and credential namespace; `--anchor` can inspect lower detail sections without foreground input. Preview queries and navigation are gated behind the explicit simulator fixture flag.

## macOS visual review

- The 2026-10-28–29 review covers Chinese/English/Japanese, 38 page/mode entries, three parent window sizes, auxiliary windows and selected empty/missing-art/dark/lower-section states. Nine issue categories were fixed. See `docs/MACOS-UI-REVIEW-2026-10-28.md` for evidence and limits.
- `Scripts/capture_macos_review.py` requires the isolated `com.abcleg.GameLog.mac-review` Debug bundle and uses an in-memory synthetic library. Successful capture does not imply visual approval. Release excludes the fixture.
- Latest offline checks total 1,199 passes, with macOS Debug/Release and iOS Simulator Debug builds successful. Live account, Photos and actual export flows remain outside the visual acceptance result.
