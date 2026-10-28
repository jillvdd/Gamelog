# 2026-10-29 全量修复与最终复查

原 Task 1–12 及初轮复查发现的已知问题均已修复。此前未通过的最大无障碍字号通关区已关闭：标题完整、日期与时长独立排列、评分名称和小数分值完整，编辑/删除与添加入口可见。本轮所列验证组合中未发现这些问题的回归。

## 本轮修正

- 通关区标题在普通字号下保持紧凑单行，无障碍字号下允许自然换行；计数与添加按钮独立成行。
- 通关卡片在无障碍字号下分行展示日期、时长、平台和通关程度，平均分与编辑/删除按钮另占一行，避免互相挤压。
- 六维评分在普通字号下优先横排，放不下时使用网格；网格列宽通过 `@ScaledMetric` 随字号增长。无障碍字号下逐项纵排，标签允许完整换行，分值保持单行。
- 编辑/删除按钮补充既有本地化读屏名称，触控框采用至少 44pt；原有数据保存、删除回调和模型生命周期保护不变。
- 截图工具增加 `completions`、`completion-scores` 两个 Debug 定位入口，用于分别复核标题/元数据与全部六项评分。

## 新旧证据

| 场景 | 修复前 | 最终结果 |
|---|---|---|
| iPhone 最大字号英文 | [标题和评分省略](ui-recheck-2026-10-29/iphone-max-detail-unresolved.png) | [完整标题/元数据](ui-final-2026-10-29/iphone-max-title-en.png)、[完整六项评分](ui-final-2026-10-29/iphone-final-max-scores.png) |
| iPhone 最大字号中文 | 初轮未单独计为通过 | [标题](ui-final-2026-10-29/iphone-max-title-zh.png)、[六项评分](ui-final-2026-10-29/iphone-max-scores-zh.png) |
| iPhone 最大字号日文 | 初轮未单独计为通过 | [标题](ui-final-2026-10-29/iphone-max-title-ja.png)、[六项评分](ui-final-2026-10-29/iphone-max-scores-ja.png) |
| iPhone XXXL（非无障碍） | 固定横排不能保证长标签可读 | [英文双列网格](ui-final-2026-10-29/iphone-xxxl-scores-en.png)、[日文双列网格](ui-final-2026-10-29/iphone-xxxl-scores-ja.png) |
| Duo 外屏最大字号 | 初轮未覆盖全部评分 | [完整标题](ui-final-2026-10-29/duo-outer-max-title-en.png)、[完整评分](ui-final-2026-10-29/duo-outer-max-scores-en.png)、[日文深色](ui-final-2026-10-29/duo-outer-max-scores-ja-dark.png) |
| Duo 内屏横向最大字号 | 初轮未覆盖全部评分 | [标题](ui-final-2026-10-29/duo-inner-max-title-en.png)、[全部评分](ui-final-2026-10-29/duo-inner-max-scores-en.png) |
| iPad 最大字号 | 初轮仅标题、榜单等局部检查 | [英文通关区](ui-final-2026-10-29/ipad-max-title-en.png)、[日文六项评分](ui-final-2026-10-29/ipad-max-scores-ja.png) |

长标签在必要时换行，例如 Duo 外屏最大字号的 Performance / パフォーマンス；不会通过省略文字或缩成极小字来腾出空间。内容自然增高后通过正常页面滚动阅读，两处 Debug 定位仅帮助截图，不改变生产内容。

## 原 12 项逐项回归

| 任务 | 结论与证据 |
|---|---|
| 1 横卡封面/爱心 | 保持通过：[iPhone](ui-final-2026-10-29/iphone-cover.png)、[Duo 外屏](ui-final-2026-10-29/duo-outer-favorites.png) |
| 2 竖卡元数据 | 保持通过：[iPad 双列元数据](ui-final-2026-10-29/ipad-cover.png)；Duo 内屏竖向证据见[初轮](ui-recheck-2026-10-29/duo-inner-portrait.png)，本轮未更改该布局 |
| 3 列表开发商 | 已通过且本轮未更改：[macOS 开发商列](ui-recheck-2026-10-29/mac-developer-column.png) |
| 4 轮播 | 状态和金额保持通过：[状态](ui-final-2026-10-29/iphone-overview.png)、[馆藏 2×2](ui-final-2026-10-29/iphone-collector.png)。两处全出血分支均取得有效截图：[随机页](ui-final-2026-10-29/iphone-spotlight.png)、[最爱页](ui-final-2026-10-29/iphone-favorites.png)。矮容器整行预算修复保持原实现，参见[macOS 修复后](ui-recheck-2026-10-29/mac-favorites-after.png) |
| 5 外部平台卡片 | 保持通过：[Duo 内屏双列](ui-final-2026-10-29/duo-external.png) |
| 6 详情/动态字号 | 普通、XXXL 和最大无障碍字号已通过上述专项复核；[普通手机](ui-final-2026-10-29/iphone-regular-scores.png)、[Duo 横向](ui-final-2026-10-29/duo-regular-scores.png)、[iPad 日文深色](ui-final-2026-10-29/ipad-regular-dark-scores.png)、[macOS 宽窗](ui-final-2026-10-29/mac-wide-regular-scores.png)。Hero 遮罩沿用已通过实现 |
| 7 馆藏网格/照片比例 | 保持通过：[手机单张馆藏、1:1 照片](ui-final-2026-10-29/iphone-holdings.png) |
| 8 游戏编辑标签/备注 | Status 保持通过：[手机编辑页](ui-final-2026-10-29/iphone-edit.png)；其他元数据标签和初次通关 Notes 沿用已验证且本轮未改动的[字段](ui-recheck-2026-10-29/mac-game-fields.png)、[备注](ui-recheck-2026-10-29/ipad-first-completion-notes.png) |
| 9 通关编辑备注 | 保持通过：[Notes 标签](ui-final-2026-10-29/iphone-completion-notes.png) |
| 10 设置标题 | 保持通过：[Settings](ui-final-2026-10-29/iphone-settings.png) |
| 11 图表轴色 | 保持通过：[灰色 X 轴刻度](ui-final-2026-10-29/iphone-chart.png) |
| 12 隐藏顶栏榜单标题 | 保持通过：[内容区标题和计数](ui-final-2026-10-29/ipad-ranking-hidden.png) |

## 环境与验证

- Xcode 27.1 (27A9275)，macOS 原生 Debug 应用；iOS 27.0 普通 iPhone/iPad 模拟器，iOS 27.1 真正 iPhone Duo 模拟器。
- iPhone 三语最大无障碍字号；英文/日文 XXXL；iPad、Duo 内屏英文/日文最大字号；Duo 外屏英文最大字号及日文深色最大字号；普通字号与日文深色回归。
- macOS 原生窗口检查包含实际 980×652、1180×760、1440×900。980×600 请求受到应用最小高度限制，实际为 980×652。[窄窗标题](ui-final-2026-10-29/mac-narrow-header.png)可见；完整卡片评分取宽窗证据，共用紧凑评分布局另在更窄的手机宽度复核。后续窗口调整失败而保持宽窗的采集不计为窄窗评分证据。
- 八套现有离线测试：**1,199 PASS / 0 FAIL**。末次字号列宽调整后再次运行布局与安全检查：**179 PASS / 0 FAIL**。两者为重叠测试，不相加计数。中英日各 647 个本地化键集合、格式检查通过。
- 最终 macOS 和 iOS Simulator Debug 构建成功；[结构化验证结果](ui-final-2026-10-29/verification.json)包含构建日志位置、源码哈希及保护表达式检查。
- 所有实例使用独立 Debug bundle、内存合成数据及隔离凭证空间。没有读取真实游戏库或修改原有模型属性、持久化键、生命周期守卫、`Persistence.perform` 和 `.accessibilityIdentifier`。

精选 **35 张**已目检图片及其原图尺寸、来源和哈希保存于[证据清单](ui-final-2026-10-29/evidence.json)。图片仅等比缩小。本轮初始批次和末次列宽调整后的截图均保留；末次调整只作用于非无障碍网格列宽，最大无障碍纵排分支不变，并已再次截图核对。

本结论覆盖原任务及后续发现的已知 UI 问题，不等同于所有可能数据、字号、分屏与设备的完整笛卡尔积发布验收。真机、真实账号同步、照片权限/导出、破坏性确认和开合压力测试未列为本轮通过项。
