# 2026-10-29 四端 UI 修改复查

> 此文为初轮历史记录。后续全量修复已关闭本文的大字号未通过项，当前结论与证据见[最终复查报告](UI-FINAL-VERIFICATION-2026-10-29.md)。

本轮检查 Task 1–12 在当前源码中的实际显示效果。使用 Xcode 27.1 (27A9275)、macOS 原生窗口、iOS 27.0 iPhone/iPad 模拟器及 iOS 27.1 真正 iPhone Duo 模拟器。均为独立 Debug bundle、内存合成游戏和馆藏资料，不读取生产游戏库。

**结论：普通字号下的目标修复在代表场景中生效；最大无障碍字号详情页仍未通过，不能视为全矩阵验收。** 本轮额外修正了最爱轮播仍然裁切一行、通关添加按钮竖向折行，以及通关计数逐字符竖排三处问题。

## 复查结果

| 原任务 | 观察结果 | 证据 |
|---|---|---|
| 1 横卡封面和爱心 | iPhone、Duo 外屏及内屏横卡按实际卡高填满，留白变为模糊封面托底，白色爱心可见 | [iPhone](ui-recheck-2026-10-29/iphone-wide-card.png)、[Duo 外屏](ui-recheck-2026-10-29/duo-outer-wide-card.png)、[内屏横卡](ui-recheck-2026-10-29/duo-favorites-fixed.png) |
| 2 竖卡元数据 | iPad、Duo 内屏竖向采用双列元数据；iPad 完整卡片中右侧不再大片留空 | [iPad](ui-recheck-2026-10-29/ipad-vertical-cards.png)、[Duo 竖向](ui-recheck-2026-10-29/duo-inner-portrait.png) |
| 3 列表开发商 | macOS 每行在评分左侧显示 Preview Studio | [列表](ui-recheck-2026-10-29/mac-developer-column.png) |
| 4 最爱轮播 | 原始修正仍在 macOS 矮窗口裁掉第二行；现按实际行高预算只显示能完整容纳的行。Duo 横向也已复核 | [补修前](ui-recheck-2026-10-29/mac-favorites-before.png)、[补修后](ui-recheck-2026-10-29/mac-favorites-after.png)、[Duo](ui-recheck-2026-10-29/duo-favorites-fixed.png)、[较高 iPad](ui-recheck-2026-10-29/ipad-favorites.png) |
| 4 状态胶囊及馆藏速览 | 状态名称保持完整单行，横向滚动容器保留未露出的状态；馆藏速览为 2×2，$1,140 完整 | [状态](ui-recheck-2026-10-29/iphone-library-overview.png)、[馆藏速览](ui-recheck-2026-10-29/iphone-collector-overview.png) |
| 4 全出血封面对比度 | Duo 外屏最爱页的三段渐变可分离白色标题与底图文字。随机页曾抽到缺横图游戏而进入回退分支，该张不作为全出血证据；未使用实际亮色游戏封面验收所有对比度 | [最爱全出血](ui-recheck-2026-10-29/duo-favorites-fullbleed.png) |
| 5 外部平台关联卡片 | Duo 内屏横向 Xbox/Nintendo 两列，PSN 下一行，右半区不再整片空置 | [三平台卡片](ui-recheck-2026-10-29/duo-external-two-columns.png) |
| 6 详情普通字号 | 六项子评分（含 Performance）完整，Completion Records 单行；窄栏添加按钮回落为加号并保留完整读屏名称；Hero 左侧和底部有渐变托底 | [iPad 评分](ui-recheck-2026-10-29/ipad-completion-scores.png)、[Duo 补修后](ui-recheck-2026-10-29/duo-completion-action-fixed.png)、[Hero](ui-recheck-2026-10-29/duo-hero.png) |
| 6 最大无障碍字号 | **未通过**：iPhone 的通关标题和六项子评分标签仍省略；记录时长也占多行。计数已保持横排。状态/分段字体的语义化改动已编译，但并不代表详情页全区域已适配最大字号 | [未通过证据](ui-recheck-2026-10-29/iphone-max-detail-unresolved.png) |
| 7 馆藏网格和照片 | 单张卡片撑满手机内容列，首图为 1:1，GAME 01 合成文字完整 | [馆藏](ui-recheck-2026-10-29/iphone-holdings.png) |
| 8 游戏编辑标签 | Status、Developer、Publisher、Genre 左标签均显示；初次通关 Notes 有独立标题 | [macOS 字段](ui-recheck-2026-10-29/mac-game-fields.png)、[iPad 备注](ui-recheck-2026-10-29/ipad-first-completion-notes.png) |
| 9 通关编辑备注 | 英文浅色与日文深色均显示 Notes/メモ 标签 | [英文](ui-recheck-2026-10-29/iphone-completion-notes.png)、[日文深色](ui-recheck-2026-10-29/ipad-dark-completion-notes.png) |
| 10 设置标题 | iPhone/iPad 原生设置页显示 Settings 标题 | [iPhone](ui-recheck-2026-10-29/iphone-settings-title.png) |
| 11 图表 X 轴 | 游玩时长的各档刻度为灰色，未继承蓝色主题色 | [图表](ui-recheck-2026-10-29/iphone-chart-axis.png) |
| 12 隐藏顶栏榜单标题 | 隐藏导航标题后，内容区显示奖杯、Overall Ranking 与总数；最大字号的 iPad 截图也可见 | [榜单](ui-recheck-2026-10-29/ipad-hidden-toolbar-ranking.png) |

## 补修说明

- `HomeCarousel.favoritesListPage`：固定的 210pt 分支没有考虑 `contentUnit` 对缩略图与内边距的缩放。现在用 `(缩略图高度 + 8pt 内边距) × contentUnit` 计算行高，预留两个 6pt 间距和 1pt 分隔线，只展示可完整容纳的条目。
- `GameDetailView.completionsSection`：添加按钮使用 `ViewThatFits`，完整文案放不下时展示至少 44×44 的加号，按钮有完整本地化读屏名称；计数使用 `fixedSize(horizontal: true, vertical: false)`。
- 最大字号的通关标题和子评分仍受单行布局限制，后续应采用可换行标题及自适应评分网格。该问题未标记为解决。

## 证据与验证边界

精选保存 25 张已目检证据（包含补修前、补修后及未通过状态），[清单](ui-recheck-2026-10-29/evidence.json) 保留原始截图位置、尺寸和哈希。文档图片仅等比缩小，没有更改页面内容。原始采集在 `/tmp/gamelog-ui-recheck/`，启动屏、旧 macOS 副本和未完成转场均排除，不计为通过。

主基线为英文普通字号；额外采集 Duo 外屏中英日最爱页、iPad 日文深色的库/通关/设置、iPhone 和 iPad 最大无障碍字号。普通 iPhone/iPad 复用项目专属设备；Duo 内外屏和旋转通过 Device Hub 实际姿态切换。部分下半页通过现有 Debug anchor 定位。此次是目标问题复核，不是所有语言、主题、窗口、分屏和字号的笛卡尔积；未覆盖真机、真实账号同步、照片权限与导出、破坏性确认或开合压力测试。

最终源码的 macOS 与 iOS Simulator Debug 构建成功。受保护的生命周期守卫、`Persistence.perform`、`@AppStorage` 和无障碍标识均与本任务修改前快照一致。布局与安全回归的最终结果保存于同目录 `verification.json`。
