# 我的游戏簿 (My Gamelog)

<p align="center">
  <img src="appcover.PNG" alt="My Gamelog" width="100%" />
</p>

个人游戏库与通关记录工具，面向 macOS、iOS 与 iPadOS。数据全部保存在本地设备中。

**简体中文** / [English](README.en.md) / [日本語](README.ja.md)

`macOS 14.0+ / iOS 18.0+ / iPadOS 18.0+ | SwiftUI + SwiftData | beta 3.9 | MIT`

---

## 功能

### 游戏库与浏览

- 搜索范围覆盖游戏原名、中文译名、日文译名和自定义别名，支持按状态、平台和分组筛选。
- 排序支持标题、发售日期、通关日期、评分、最近编辑时间以及收藏估值。
- 首页顶部轮播提供五个卡片视图：个人横幅（标题、签名、背景图与头像）、库内随机推荐、我的最爱、全库状态概览以及实体藏品统计。
- 游戏库支持海报网格、紧凑列表、方形封面网格与纯图模式。

### 通关记录与评分

- 每款游戏可标记想玩、在玩、搁置、弃坑、已通关、长线游玩六种状态。
- 单条通关记录可填写平台、日期、通关程度（主线、全结局、白金全收集、速通等）、游玩时长与补充说明。
- 评分拆分为玩法、设计、剧情、美术、音乐、性能六个维度（1 到 10 分，步进 0.1），自动计算平均分并绘制维度条形图。
- 支持一句话评语与 Markdown 长篇评测（标题、加粗、斜体、列表）。macOS 提供独立的写字台编辑窗口，iOS 端在键盘上方提供 Markdown 格式工具栏。

### 统计与排行榜

- 首页统计页提供四格基础指标（已通关数、累计时长、库均分、在玩与想玩数量）以及 Swift Charts 游玩时长分布柱状图（`<10h`、`10-30h`、`30-60h`、`60-100h`、`100h+`）。
- 展示六种状态的分布数量、关联外部账号聚合后的 PSN 奖杯与 Xbox 成就汇总、常玩开发/发行商 Top 5 以及实体藏品总额。
- 排行榜分为分数榜、时长榜、价值榜，按每页 100 条分页展示，支持平台筛选，点击条目可直接进入对应游戏详情。

### 分享卡生成

- 提供暗金与雪岭纯白两套配色主题，以及 `9:16`、`16:9`、`1:1`、`4:5` 四种比例。
- 支持三种版式：单游戏海报卡、多游戏综合总览图（支持手动、评分、日期、发售年、标题五种排序与平台过滤）、系列分组卡（附带分组评语、统计摘要、平台分布与封面矩阵）。
- iPhone 采用简洁的单页/双页签流程，iPad 与 macOS 使用左右分栏实时预览，支持导出 PNG 或 JPEG（FHD / UHD 两档分辨率）。

### 外部账号同步（实验性）

- 支持绑定 Nintendo Account、PlayStation Network 与 Xbox Live，读取游玩日期、时长、PSN 奖杯以及 Xbox 成就与 Gamerscore。
- 同步后的记录可自动匹配本地游戏库，也支持手动关联、合并条目或忽略指定记录（Xbox 仅 PC 端记录默认归入已忽略）。
- 已关联游戏的详情页会显示对应的来源记录卡片。

### 实体藏品档案（收藏家模式）

- 开启收藏家模式后，可在游戏详情页的「持有」页签记录实体卡带、光盘或限定版。
- 可记录版本名称、介质类型（标准版、限定版、铁盒、兑换码等）、发行地区、品相状态、购入渠道、购买日期、买入价格与当前估值，并可附加多张实物照片。

### 本地存储与备份

- 不连接自有后台，无账号体系，所有游戏与藏品资料通过 SwiftData 存放在设备本地。
- 第三方平台登录凭证与 SteamGridDB API Key 仅存储在系统 Keychain 中，不写入数据库、导出文件或日志。
- 数据变更时自动保留本地滚动备份，支持单文件 JSON 导出导入与 AirDrop 跨设备迁移，并在启动时自动检测和修复 SQLite 层的 NULL 异常。

---

## 平台特性

| 平台 | 系统要求 | 说明 |
|---|---|---|
| macOS | macOS 14.0+ | 三栏侧边栏、右键菜单、快捷键（`⌘⇧,` 打开关联设置）、独立写字台窗口、三分页设置窗口与实时 Dock 图标更换。 |
| iOS | iOS 18.0+ | 底部标签栏导航、单手操作卡片布局、标题词边界断行、系统分享面板与相机/相册选图，并针对折叠屏外屏与单手窄屏做了布局适配。 |
| iPadOS | iPadOS 18.0+ | 宽屏双列卡片、横竖屏自适应分栏、全宽横幅展示以及双栏分享工作台。 |

---

## 安装与上手

### 1. 安装应用

- **macOS**：从 Release 页面下载 `GameLog-beta-3.9.dmg`，打开后将 `GameLog.app` 拖入 `Applications` 目录。
- **iOS / iPadOS（未签名 IPA）**：从 Release 或本地 `dist/` 目录获取 `GameLog-beta-3.9.ipa`（arm64 真机包），使用自备证书或工具（TrollStore、SideStore、AltStore、eSign 等）重签后安装。

### 2. 导入演示数据

仓库根目录附带演示备份 [GameLog-demo-backup.json](GameLog-demo-backup.json)，包含 50 款游戏（中/英/日三语标题）、105 条通关记录、维度评分及分组示例。

导入步骤：打开应用 -> 进入「关联设置」（macOS 快捷键 `⌘⇧,`，iOS 底部「关联」页签）-> 数据备份 -> 导入备份 -> 选择该 JSON 文件。

### 3. 配置 SteamGridDB 封面搜索

1. 在 [steamgriddb.com](https://www.steamgriddb.com) 注册账号并生成 API Key。
2. 打开应用内的「关联设置」-> SteamGridDB -> 填入 API Key。
3. 在新建或编辑游戏时点击配图菜单中的「搜索」，即可按游戏检索竖版封面、方形图标、横版横幅与透明 Logo。

---

## 版本记录

| 版本 | 改动摘要 |
|---|---|
| **beta 3.9**（当前） | 交互与视觉系统整理：macOS 原生三分页设置窗口与 iOS 个人资料子页；iPhone 折叠屏外屏与窄屏适配（含 2 列展柜网格）；全应用按钮、工具栏、表单菜单、确认弹窗与触控热区重构（消除 `ButtonStyle` 状态警告、补齐 44pt 热区与按压反馈、新增 iOS 评语 Markdown 工具栏与 macOS 写作台原生格式开关/未保存确认）；三语文案统一。 |
| beta 3.8 | 审计修复：备份原子提交、导入中断恢复与失败重试、统一写入协调及副本导出、凭证迁移保护、数值校验、试玩版匹配隔离、编辑错误提示与时间保真。 |
| beta 3.7 | 修复大库自动备份漏写问题，macOS 数据库迁入应用专属目录；增加恢复前快照校验、导入后对账与导入前滚动备份留档。 |
| beta 3.6 | 备份文件纳入外部账号与来源记录（含绑定关系与抓取数据）。 |
| beta 3.5 | 分享卡导出支持 FHD / UHD 两档分辨率；iOS 启动页调整为小尺寸图标。 |
| beta 3.4 | 修复分组分享标题串位问题，稳定构建基线。 |
| beta 3.3 | 新增统计看板（指标卡片、时长柱图、三维度排行榜）；重做三端分享卡系统（两套主题、四种比例、三种版式）。 |
| beta 3.2 | 独立「关联设置」页面；解决 iOS 启动与 1GB 以上备份导入内存溢出；重写三语本地化文案。 |
| beta 3.1 | 新增 Nintendo / PlayStation / Xbox 外部账号游玩记录同步与详情页来源卡。 |
| beta 3.0 | 解决导入恢复崩溃问题，引入整库替换后台化与写入互斥门。 |
| beta 2.x | 新增收藏家模式、首页五页轮播、大库性能优化、分享卡改版与 Markdown 长评写字台。 |
| beta 1.x | 基础游戏库、分组、多语言名、六维评分、平台图标、自动封面匹配与自动备份。 |

---

## 开发与测试

### 环境要求

- macOS 14.0+ / iOS 18.0+
- Xcode 27.1+（需 macOS 27 / iOS 27 SDK）

### 编译命令

在仓库根目录执行：

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer

# macOS Debug
xcodebuild -project GameLog.xcodeproj -scheme GameLog -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath /tmp/GameLogDD-mac build

# iOS 模拟器 Debug（按需替换可用模拟器名称或 UDID）
xcodebuild -project GameLog.xcodeproj -scheme GameLog-iOS -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath /tmp/GameLogDD-ios build
```

### 离线回归测试与打包

测试脚本会使用隔离目录和内存凭证替身重新编译源码，不触碰真实数据库或系统钥匙串：

```bash
python3 Scripts/verify.py --build
```

脚本涵盖 12 个测试套件：

- `ScoreMathSelftest`：评分计算
- `RichReviewTest`：Markdown 与富文本互转
- `DataSmokeTest`：SwiftData、级联关系、账号导入与备份往返
- `ShareRenderTest`：分享图实际渲染与排版
- `KeychainSelftest` / `KeychainFaultTest`：凭证读写与迁移、删除故障注入
- `SafetyRegression`：备份恢复中断、重试、原子提交、非法输入与并发隔离
- `AdaptiveLayoutTest`：跨设备尺寸与自适应布局计算
- `ArtworkDownloadTest`：有界图片下载与校验
- `CollectorCurrencyTest`：藏品多币种格式与汇总
- `StartupRecoveryStoreTest` / `StartupRecoveryImporterTest`：启动恢复存储与导入器状态机

如需生成并校验 Release DMG 与 IPA（输出到 `dist/`，不自动发布）：

```bash
python3 Scripts/package_release.py
```

---

## 术语与协议

开发与贡献时请遵循 [CONTEXT.md](CONTEXT.md) 中的领域术语表。本项目基于 [MIT License](LICENSE) 开源。
