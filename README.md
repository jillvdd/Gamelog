<div align="center">

<img src="docs/readme/app-icon.png" width="104" height="104" alt="My Gamelog Icon" />

# 我的游戏簿 · My Gamelog

原生 macOS、iOS 与 iPadOS 个人游戏库、通关评价与实体藏品管理工具，数据全部保存在本地。

**简体中文** · [English](README.en.md) · [日本語](README.ja.md)

<p>
  <img src="https://img.shields.io/badge/macOS-14.0+-111111?style=flat-square&logo=apple&logoColor=white" alt="macOS 14.0+" />
  <img src="https://img.shields.io/badge/iOS_%2F_iPadOS-18.0+-111111?style=flat-square&logo=apple&logoColor=white" alt="iOS 18.0+" />
  <img src="https://img.shields.io/badge/Release-beta_3.10-0A84FF?style=flat-square" alt="beta 3.10" />
  <img src="https://img.shields.io/badge/SwiftUI_%2B_SwiftData-Zero_3rd_Party_Deps-F05138?style=flat-square&logo=swift&logoColor=white" alt="SwiftUI + SwiftData" />
  <img src="https://img.shields.io/badge/License-MIT-34C759?style=flat-square" alt="MIT" />
</p>

**[下载最新版（Releases）](https://github.com/jillvdd/Gamelog/releases)** · **[演示备份](GameLog-demo-backup.json)** · **[更新日志](CHANGELOG.md)**

</div>

---

## 界面预览

<table>
  <tr>
    <td width="64%" align="center">
      <img src="docs/readme/ipad-library.png" alt="iPadOS 游戏库" />
      <br />
      <sub><b>iPadOS 媒体库</b> — 个人横幅轮播与多视图海报墙</sub>
    </td>
    <td width="36%" align="center">
      <img src="docs/readme/iphone-library.png" alt="iOS 游戏库" />
      <br />
      <sub><b>iOS 单手浏览</b> — 折叠屏外屏与窄屏自适应</sub>
    </td>
  </tr>
</table>

<table>
  <tr>
    <td width="50%" align="center">
      <img src="docs/readme/ipad-detail-dark.png" alt="详情页与六维评分" />
      <br />
      <sub><b>详情页（深色模式）</b> — 状态滑块、六维评分与长评</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/readme/mac-share.jpg" alt="macOS 分享卡工作台" />
      <br />
      <sub><b>分享卡工作台</b> — 暗金 / 雪岭双主题与多比例导出</sub>
    </td>
  </tr>
</table>

---

## 核心功能

- **多维游戏库与轮播首页**
  支持原名、中文译名、日文译名及自定义别名搜索，按状态、平台与分组筛选，支持海报网格、紧凑列表、方形封面与纯图模式；首页提供个人横幅、随机推荐、我的最爱、全库概览与藏品统计五页轮播。
- **通关记录、六维评分与长评写字台**
  内置想玩、在玩、搁置、弃坑、已通关、长线游玩六种状态；单条通关记录可填写平台、日期、通关程度（主线、全收集、速通等）与游玩时长；评分按玩法、设计、剧情、美术、音乐、性能六个维度打分；支持一句话评语与 Markdown 长篇评测（macOS 独立写字台窗口，iOS 键盘上方格式工具栏）。
- **统计看板、排行榜与分享卡**
  提供核心指标概览、Swift Charts 游玩时长分布柱图、分数 / 时长 / 价值三榜分页排行；分享卡支持暗金与雪岭两套配色、四种画幅比例与三种版式（单游戏海报、多游戏总览、系列分组卡），可导出 FHD / UHD PNG 与 JPEG。
- **外部账号同步与实体藏品档案**
  支持绑定 Nintendo Account、PlayStation Network 与 Xbox Live 读取游玩时长、奖杯与成就（实验性）；开启收藏家模式后，可在「持有」页签记录实体卡带 / 光盘的版本、地区、品相、渠道、购入价、估值与最多 6 张实物照片。

---

## 本地优先与无损存储

- **纯本地、零第三方依赖**：无自有服务器与账号体系，仅依赖 Apple 原生框架（`SwiftUI`、`SwiftData`、`CryptoKit`、`SQLite3`、`zlib`）。
- **凭证严守系统钥匙串**：外部平台登录态与 SteamGridDB API Key 仅存放在系统 Keychain，绝不写入数据库、备份归档或日志。
- **内容寻址无损媒体仓**：封面、背景图与藏品照片按 SHA-256 哈希存放并自动去重，保留原始像素与格式；设置页支持一键清理孤儿缓存。
- **`.gamelogbackup` v2 归档与快速快照**：导出为带 `manifest.json` 摘要与去重原图的 ZIP64 无损归档，支持 O(1) 预览与跨设备 AirDrop 迁移，同时永久保留旧版 `.json` 备份的只读导入兼容。

---

## 安装与 30 秒上手

1. **安装应用**
   - **macOS**：在 [Releases](https://github.com/jillvdd/Gamelog/releases) 下载 `GameLog-beta-3.10.dmg`，打开后将 `GameLog.app` 拖入 `Applications`。
   - **iOS / iPadOS（未签名 IPA）**：下载 `GameLog-beta-3.10.ipa`（arm64 真机包），使用自备证书或重签工具（TrollStore、SideStore、AltStore 等）安装。
2. **导入演示数据**
   仓库根目录附带包含 50 款三语游戏与 105 条通关记录的 [GameLog-demo-backup.json](GameLog-demo-backup.json)：打开应用 →「关联设置」（macOS 快捷键 `⌘⇧,`）→「导入备份」→ 选择该文件即可完整体验。
3. **配置 SteamGridDB 封面搜索**
   在 [steamgriddb.com](https://www.steamgriddb.com) 获取 API Key 后填入「关联设置」，即可在新建/编辑游戏时一键搜索竖版封面、方形图标、横版横幅与透明 Logo。

---

## 平台适配

| 平台 | 系统要求 | 专属体验 |
|---|---|---|
| macOS | macOS 14.0+ | 三栏侧边栏、右键菜单、`⌘⇧,` 快捷键、三列滚轮日期选择器、独立写字台窗口、三分页设置与实时 Dock 图标更换 |
| iOS | iOS 18.0+ | 底部标签栏、单手卡片排版、标题词边界断行、相机/相册选图、折叠屏外屏与单手窄屏适配 |
| iPadOS | iPadOS 18.0+ | 宽屏双列卡片、横竖屏自适应分栏、全宽横幅展示与双栏分享工作台 |

---

## 最新版本：`beta 3.10`

- 新增 SHA-256 内容寻址无损 `MediaStore`、后台渐进迁移、iOS 快速本地 SQLite 快照与设置页存储维护。
- 新增 `.gamelogbackup` v2 无损压缩归档（支持 O(1) 摘要预览、媒体去重与 19 项业务偏好同步），永久保留旧版 `.json` 导入兼容。
- 详情页单句评语回归信息头部、长评区常驻显示、恢复双端滑动状态条与 macOS 三列滚轮日期选择器，并优化卡片悬停与配图按钮外观。

完整更新历史见 [CHANGELOG.md](CHANGELOG.md)。

---

<details>
<summary><b>开发、离线测试与 Release 打包</b></summary>

### 环境要求

- macOS 14.0+ / iOS 18.0+
- Xcode 27.1+（含 macOS 27 / iOS 27 SDK）

### 编译命令

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer

# macOS Debug
xcodebuild -project GameLog.xcodeproj -scheme GameLog -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath /tmp/GameLogDD-mac build

# iOS 模拟器 Debug
xcodebuild -project GameLog.xcodeproj -scheme GameLog-iOS -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath /tmp/GameLogDD-ios build
```

### 离线回归测试（14 套）与打包

测试脚本使用隔离目录与内存 Keychain 替身，不触碰真实数据库或系统钥匙串：

```bash
python3 Scripts/verify.py --build
```

涵盖：`ScoreMathSelftest`、`RichReviewTest`、`DataSmokeTest`、`ShareRenderTest`、`KeychainSelftest`、`KeychainFaultTest`、`SafetyRegression`、`AdaptiveLayoutTest`、`ArtworkDownloadTest`、`CollectorCurrencyTest`、`StartupRecoveryStoreTest`、`StartupRecoveryImporterTest`、`MediaStoreTest`、`BackupArchiveV2Test`。

生成并校验 Release DMG 与 IPA（输出到 `dist/`，不自动发布）：

```bash
python3 Scripts/package_release.py
```

开发请遵循 [CONTEXT.md](CONTEXT.md) 术语表。本项目基于 [MIT License](LICENSE) 开源。

</details>
