<div align="center">

<img src="docs/readme/app-icon.png" width="104" height="104" alt="My Gamelog Icon" />

# マイゲームログ · My Gamelog

macOS / iOS / iPadOS 向けのローカル完結型ゲームライブラリ・クリア記録・実物コレクション管理アプリ。

[简体中文](README.md) · [English](README.en.md) · **日本語**

<p>
  <img src="https://img.shields.io/badge/macOS-14.0+-111111?style=flat-square&logo=apple&logoColor=white" alt="macOS 14.0+" />
  <img src="https://img.shields.io/badge/iOS_%2F_iPadOS-18.0+-111111?style=flat-square&logo=apple&logoColor=white" alt="iOS 18.0+" />
  <img src="https://img.shields.io/badge/Release-beta_3.10-0A84FF?style=flat-square" alt="beta 3.10" />
  <img src="https://img.shields.io/badge/SwiftUI_%2B_SwiftData-Zero_3rd_Party_Deps-F05138?style=flat-square&logo=swift&logoColor=white" alt="SwiftUI + SwiftData" />
  <img src="https://img.shields.io/badge/License-MIT-34C759?style=flat-square" alt="MIT" />
</p>

**[最新リリースをダウンロード](https://github.com/jillvdd/Gamelog/releases)** · **[デモバックアップ](GameLog-demo-backup.json)** · **[更新履歴](CHANGELOG.md)**

</div>

---

## スクリーンショット

<table>
  <tr>
    <td width="64%" align="center">
      <img src="docs/readme/ipad-library.png" alt="iPadOS ライブラリ" />
      <br />
      <sub><b>iPadOS ライブラリ</b> — バナーカルーセルとポスターグリッド</sub>
    </td>
    <td width="36%" align="center">
      <img src="docs/readme/iphone-library.png" alt="iOS ライブラリ" />
      <br />
      <sub><b>iOS 片手操作</b> — 通常画面と狭幅レイアウトに最適化</sub>
    </td>
  </tr>
</table>

<table>
  <tr>
    <td width="50%" align="center">
      <img src="docs/readme/ipad-detail-dark.png" alt="ゲーム詳細と6軸スコア" />
      <br />
      <sub><b>詳細画面（ダークモード）</b> — ステータススライダー・6軸評価・レビュー</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/readme/mac-share.jpg" alt="macOS シェアカード作成" />
      <br />
      <sub><b>シェアカードスタジオ</b> — ダーク/ホワイトテーマと比率別書き出し</sub>
    </td>
  </tr>
</table>

---

## 主な特徴

- **多言語検索と柔軟なライブラリ表示**
  原題・中国語・日本語タイトルとエイリアスで検索でき、ステータス・プラットフォーム・グループで絞り込み可能。ポスターグリッド、コンパクトリスト、スクエア、画像のみモードに対応し、ホームカルーセル（バナー・ランダム・お気に入り・統計・コレクション）を備えています。
- **クリア記録・6軸評価・Markdown レビュー**
  6つのプレイ状態（積みゲー・プレイ中・中断・離脱・長期プレイ・クリア済み）とクリアごとの周回・プレイ時間を記録。ゲーム性・デザイン・シナリオ・美術・音楽・パフォーマンスの6軸採点に加え、一言コメントと Markdown 長文レビュー（macOS 専用編集ウィンドウ / iOS キーボードツールバー）に対応します。
- **統計ダッシュボード・ランキング・シェアカード**
  Swift Charts によるプレイ時間分布やスコア / 時間 / 資産価値ランキングを表示。ダークゴールド / スノーホワイトの2テーマ、4種類のアスペクト比、3種類のレイアウトで FHD / UHD の PNG・JPEG カードを書き出せます。
- **外部アカウント連携とコレクターズモード**
  Nintendo Account、PlayStation Network、Xbox Live（実験的機能）と連携し、プレイ時間やトロフィー・実績を取り込み可能。コレクターズモードではパッケージ版・限定版の地域・状態・購入価格・評価額と写真（最大6枚）を管理できます。

---

## ローカル完結 & ロスレス保存

- **完全ローカル・外部依存ゼロ**：独自サーバーやアカウント不要。Apple 標準フレームワーク（`SwiftUI`、`SwiftData`、`CryptoKit`、`SQLite3`、`zlib`）のみで構築。
- **Keychain による認証情報保護**：外部アカウントのトークンと SteamGridDB API キーはシステム Keychain にのみ保存され、DB・バックアップ・ログには一切出力しません。
- **コンテンツアドレス型 `MediaStore`**：ジャケットや実物写真を SHA-256 ハッシュで重複排除しつつ無劣化保存。設定画面から孤立キャッシュの一括整理も可能です。
- **`.gamelogbackup` v2 と高速スナップショット**：`manifest.json`・`library.json`・重複排除済み `media/` を収めた ZIP64 アーカイブにより 画像を展開せずに概要をプレビューと AirDrop 移行を実現。従来の `.json` バックアップ読み込みも永続サポートします。

---

## インストールとクイックスタート

1. **インストール**
   - **macOS**：[Releases](https://github.com/jillvdd/Gamelog/releases) から `GameLog-beta-3.10.dmg` をダウンロードし、`GameLog.app` を `Applications` にドラッグします。
   - **iOS / iPadOS（未署名 IPA）**：`GameLog-beta-3.10.ipa`（arm64）を取得し、ご自身の証明書または署名ツール（TrollStore、SideStore、AltStore 等）でインストールしてください。
2. **デモデータのインポート**
   50作品（3言語タイトル）・105件のクリア記録を含む [GameLog-demo-backup.json](GameLog-demo-backup.json) を同梱しています。アプリ内の「連携設定」（macOS は `⌘⇧,`）→「バックアップを読み込む」から選択してすぐ試せます。
3. **SteamGridDB アートワーク検索**
   [steamgriddb.com](https://www.steamgriddb.com) で取得した API キーを「連携設定」に入力すると、編集画面から縦長カバー・スクエア・ヒーローバナー・透過ロゴを直接検索できます。

---

## プラットフォーム別対応

| プラットフォーム | 対応 OS | 専用機能 |
|---|---|---|
| macOS | macOS 14.0+ | 3ペインサイドバー、コンテキストメニュー、`⌘⇧,` ショートカット、3列ホイール日付ピッカー、専用レビューウィンドウ、タブ式設定、Dock アイコン即時変更 |
| iOS | iOS 18.0+ | 下部タブバー、片手操作レイアウト、語境界での改行最適化、カメラ/写真選択、折りたたみ外画面・狭幅画面対応 |
| iPadOS | iPadOS 18.0+ | 2列グリッド、縦横アダプティブ分割、フル幅ヒーローバナー、2ペイン構成のシェアスタジオ |

---

## 最新版 `beta 3.10` のハイライト

- SHA-256 コンテンツアドレス型ロスレス `MediaStore`、バックグラウンド移行、iOS 高速 SQLite スナップショット、設定画面のストレージメンテナンスを追加。
- `.gamelogbackup` v2 ロスレス ZIP64 アーカイブ（画像を展開せずに概要をプレビュー、メディア重複排除、19項目の環境設定同期）を導入し、旧 `.json` バックアップの読み取り互換も維持。
- 詳細画面の一言コメントをゲーム情報ヘッダーへ戻し、長文レビュー欄を常時表示化。ステータススライダー、3列日付ホイール、macOS ホバー挙動、画像変更ボタンの枠表示を修正。

全バージョンの履歴は [CHANGELOG.md](CHANGELOG.md) をご覧ください。

---

<details>
<summary><b>開発・オフラインテスト・Release パッケージング</b></summary>

### 動作要件

- macOS 14.0+ / iOS 18.0+
- Xcode 27.1+（macOS 27 / iOS 27 SDK）

### ビルドコマンド

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer

# macOS Debug
xcodebuild -project GameLog.xcodeproj -scheme GameLog -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath /tmp/GameLogDD-mac build

# iOS シミュレータ Debug
xcodebuild -project GameLog.xcodeproj -scheme GameLog-iOS -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath /tmp/GameLogDD-ios build
```

### オフライン回帰テスト（14スイート）とパッケージング

テストスクリプトは隔離ディレクトリとメモリ内 Keychain モックを使用し、実データやログインキーチェーンには一切触れません：

```bash
python3 Scripts/verify.py --build
```

対象：`ScoreMathSelftest`、`RichReviewTest`、`DataSmokeTest`、`ShareRenderTest`、`KeychainSelftest`、`KeychainFaultTest`、`SafetyRegression`、`AdaptiveLayoutTest`、`ArtworkDownloadTest`、`CollectorCurrencyTest`、`StartupRecoveryStoreTest`、`StartupRecoveryImporterTest`、`MediaStoreTest`、`BackupArchiveV2Test`。

Release 版の DMG と IPA を `dist/` に生成・検証する場合：

```bash
python3 Scripts/package_release.py
```

開発時は [CONTEXT.md](CONTEXT.md) の用語集に従ってください。本プロジェクトは [MIT License](LICENSE) の下で公開されています。

</details>
