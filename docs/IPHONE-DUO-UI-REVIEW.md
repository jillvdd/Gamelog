# iPhone Duo 三语 UI 目检与优化

环境：Xcode 27.1（27A9275）、iOS 27.1（24A94425），真实 iPhone Duo 模拟器类型。沿用 `codex/iphone-duo-adaptation` 分支。

## 检查方法

使用独立 Debug bundle `com.abcleg.GameLog.ui-review`，合成封面、三语游戏名、长评价、收藏价格及账号状态。数据仅在内存中；凭证使用 `ui-verification` 命名空间，文件使用独立应用容器。没有同步外部账号、读取真实游戏库或触发照片权限。

`Scripts/capture_ui_review.py` 使用实际设备姿态下的原生 display 截图，输出逐项清单。截图等待完成不等于通过；目检发现的启动屏／未完成转场不计为通过。修改前后分开保存。

检查覆盖库的横卡／网格／列表、详情、统计、设置、关联设置、新建／编辑游戏、通关记录、评价、收藏概览／档案、分享、整体排名、分组管理／选择、账号详情／添加账号和关于。辅助页面通过 Debug 入口复用生产视图；收藏概览使用单独滚动容器，排名与账号详情使用导航容器，这些截图不代表生产导航链路已经逐项验证。

## 已实施的改进

| 问题 | 调整 |
|---|---|
| 横向内屏横卡模式首屏只有封面，标题被推到下方 | 总宽达到 760pt 时使用双列横卡；窄内屏保留竖卡，网格模式保留大封面；横卡封面按实际列宽限制占比，给文字保留至少 160pt |
| 外屏横屏轮播挤占列表空间 | 紧凑高度下采用更扁的轮播比例，五页保持同高 |
| 库内速览把游戏总数标成通关总数 | 改用三语“游戏数”标签，不改变统计值 |
| 英文统计页出现原始中文通关类型 | 通过 Presets 显示转换，保持存储值和自定义类型不变 |
| 统计指标标题截断 | 标题允许两行，按可用宽度选择列数，无障碍字体回落单列 |
| 设置图片操作挤成细长多行按钮 | 空间不足时纵排完整操作文案 |
| 评分标签、开关、数值挤占滑块 | 空间不足或使用无障碍字体时把滑块放到下一行，并补全读屏标签 |
| 收藏金额换行，长版本名提前截断 | 汇总改为自适应网格，版本名允许三行 |
| 榜单七段选择器把英文缩成极小字 | 保持可读字体，空间不足时横向滚动，选择后滚动到当前项 |
| 账号昵称被状态徽章挤掉 | 空间不足时将状态与同步按钮放到下一行 |
| 分组名只能显示一行 | 允许三行，保留右侧操作 |
| 部分日期跟随系统而非应用语言 | 详情、关联账号、外部游玩卡片和收藏日期统一使用应用内语言 |
| 关于页缺少明确关闭入口，大字体可能溢出 | iOS 添加完成按钮与滚动容器 |
| 日文设置标签截断 | iOS 个性化输入使用上下排列的完整标签与输入框 |
| 最大字号下收藏编辑操作挤占正文 | iOS 改用原生导航栏取消／保存，表单占满可用高度 |
| 最大字号下榜单分页文案破行 | 无障碍字号使用有完整读屏名称的箭头，页码保持完整 |
| 最大字号下详情评分数字竖排、标签被截断 | 详情回落单列；评分标签与数值一行，进度条独立一行 |

## 复现

先在 Device Hub 选择实际的 Open / Closed 姿态，再指定该姿态的显示器 ID。工具不会把普通 iPhone 改名成 Duo。

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer python3 Scripts/capture_ui_review.py \
  --device 22127CD5-2DF9-4330-8C41-92302AFB95CC --display 1 --pose outer-portrait \
  --output /tmp/gamelog-ui-review/reproduce
```

首次使用需提供 `--app` 指向用该 bundle ID 构建的 Debug 模拟器应用。可用 `--appearance dark`、`--text-size accessibility-extra-extra-extra-large`、`--scenario empty|missing-art|linked-records`、`--provider nintendo|playstation|xbox`、`--carousel-page 0…4` 复现边界状态。


## 最终复核记录

共采集并目检 **350 张批量截图**，包括修改前、问题复现、迭代和最终复核。3 张启动屏／尚未完成渲染的早期截图已排除，未计为通过；其余截图中也包含修复前的缺陷状态，不能把截图总数当作通过项数。原始图片与逐项清单保存在 `/tmp/gamelog-ui-review/`，精选证据随仓库保存。

| 场景 | 实际检查 |
|---|---|
| 中英日、普通字号 | 内外屏各页面基线；修改涉及的设置、统计、评分、收藏、榜单、详情等逐项复核 |
| 内外屏旋转 | 外屏横向三种库视图与表单；内屏竖向七个页面场景、横向三语主要页面 |
| 深色 | 外屏英文 13 个场景；内屏中文／日文的库、详情、统计、设置、分享 |
| 最大无障碍字号 | 外屏三语的设置、统计、通关编辑、收藏编辑、排名、关于；内屏英文的主要页面与六维评分下半部 |
| 首页五页轮播 | 外屏竖横向、内屏横向；检查聚光灯、最爱、库内与收藏速览 |
| 边界数据 | 三语空库／空统计／未绑定账号；无封面、无背景图的三种库视图和详情 |
| 账号相关 | 三种添加账号表单；三语 Nintendo／PlayStation／Xbox 记录卡与日期 |
| 下半部内容 | 使用预览定位入口检查三语评价、通关记录、外部记录卡；最大字号评分数值完整 |
| 带键盘的草稿连续性 | 收藏版本名改为“Duo 目检未保存草稿”，部分折叠 → 合盖 → 重新展开，文字保留、保存入口可见；结束后重新载入内存示例库 |

后台窗口的原生滚动输入不可用时，用 Debug 的 `--anchor scores|details|external-records` 定位到真实滚动内容；未将被工具拒绝的滚动或取消点击计为通过。该定位入口只在隔离的模拟器预览中生效。

八套离线回归共 **1,184 PASS / 0 FAIL**：ScoreMath 16、RichReview 15、DataSmoke 881、ShareRender 71、Keychain 17、KeychainFault 15、SafetyRegression 114、AdaptiveLayout 55。包含新增的语言日期回归与横卡文字宽度预算检查。三语各 647 个键的集合／格式检查通过。最终 macOS 与 iOS Simulator Debug 构建成功；构建及测试来源见 [结构化记录](iphone-duo/ui-review/verification.json)。

本轮是模拟器视觉与布局验证，覆盖有代表性的组合，并非所有语言、字号、姿态的完整笛卡尔积。没有把真实账号同步、相册导出、破坏性确认、PiP、多窗口 Split View、真机或十次开合循环列为通过项。原适配文档的完整发布验收仍保留。

## 对照与效果

所有图片使用合成示例资料，不代表真实游戏的平台、成就或价格。

| 内容 | 修改前 | 修改后 |
|---|---|---|
| 英文设置按钮与标签 | [查看](iphone-duo/ui-review/before-settings-en.png) | [查看](iphone-duo/ui-review/after-settings-en.png) |
| 英文统计标题 | [查看](iphone-duo/ui-review/before-stats-en.png) | [查看](iphone-duo/ui-review/after-stats-en.png) |
| 内屏横卡首屏标题 | [查看](iphone-duo/ui-review/before-inner-library-en.png) | [查看](iphone-duo/ui-review/after-inner-library-en.png) |
| 最大字号收藏操作 | [查看](iphone-duo/ui-review/before-max-copy-en.png) | [查看](iphone-duo/ui-review/after-max-copy-en.png) |

- [最大字号六项评分](iphone-duo/ui-review/max-score-bars-en.png)
- [评价与通关记录](iphone-duo/ui-review/detail-review-completion-en.png)
- [三种外部记录卡](iphone-duo/ui-review/external-cards-ja.png)
- [深色网格](iphone-duo/ui-review/dark-grid-en.png)、[日文内屏详情](iphone-duo/ui-review/dark-inner-detail-ja.png)
- [部分折叠时的键盘与草稿](iphone-duo/ui-review/partial-fold-draft-host.png)、[合盖后的草稿](iphone-duo/ui-review/closed-fold-draft.png)、[重新展开](iphone-duo/ui-review/reopened-fold-draft.png)
- [最终内屏首页](iphone-duo/ui-review/final-duo-library.png)
