# Apple 风格结构重设计 · 2026-10-30

基线：`845adf8`（上一版原生导航）。实施分支：`codex/apple-first-party-redesign`。

## 设计与实现

- 手机首页采用内容发现结构：五页轮播下增加“正在玩”和“我的最爱”横排，再进入完整游戏库。只有一款正在玩时使用横向紧凑卡片；搜索时隐藏发现内容。
- iOS 详情采用封面主视觉、游戏身份、平均分／状态、个人评价、六维评分、通关记录的阅读顺序。别名、开发商、发行商、类型、分组等资料移入“游戏资料”展开区；收藏家模式使用原生分段控件。
- 游戏库使用稳定的 `NavigationSplitView`。普通手机／外屏为单列，regular 宽度显示游戏列表与详情；专用侧栏行提供封面、两行标题、平台和评分。选中游戏由上层持有，避免切换尺寸时重建独立导航树。
- 系统负责标签栏、工具栏、分段控件和菜单的材质与位置；不额外堆叠自绘玻璃。参考 Apple 的 [Duo 设计指南](https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo) 和 [分栏指南](https://developer.apple.com/design/human-interface-guidelines/split-views)。
- 大字号时标题移至图片下方；短高度缩小主视觉，宽屏主视觉高度上限 300pt。

## 保留与范围

玻璃评分徽章、六维彩色条、原卡片材质、轮播的五页和顺序、已认可的统计排版继续保留。`StatusStyle.swift`、`SurfaceStyle.swift`、`GameCardView.swift` 与基线逐字一致。

主要重设计范围为 iOS 首页、详情和展开后的根游戏库。macOS 原有侧栏／详情主体保持原实现；轮播首张的视觉层级跨平台更新。筛选分组与收藏的内容布局继续复用已有实现，不将本轮描述为全应用逐页重做。

## 验证

- 最终代码 iOS Debug、macOS Debug：编译成功。
- AdaptiveLayoutTest：72 通过，0 失败；SafetyRegression：118 通过，0 失败。本轮共 190 项，未重跑全部历史测试。
- 三语各 653 个本地化 key，对齐；新增 6 个 key。
- 与基线比较：所有既有 AppStorage 声明、accessibilityIdentifier、Persistence.perform 调用保留；模型文件未修改。选择与详情读取继续受 `isLive` 和整库替换状态保护。
- `git diff --check` 通过。
- 8 组真实模拟器截图：手机首页、详情、深色首页、最大无障碍字号英文详情、Duo 内屏浏览／详情、半展开、外屏。每组设备、姿态、演示数据、语言、字号相同；左侧基线，右侧本轮实现。封面为固定演示占位图。

交互实测：内屏选择《女神异闻录 5 皇家版》后合上、再展开，详情与侧栏保持同一游戏；进程 PID 全程为 36889，未重启。截图证据见外置预览目录中的 `interaction.json`。截图过程使用独立 bundle 和演示数据根目录，不读写正式游戏库。未将未保存编辑草稿、精确滚动位置或所有编辑／导入流程声称为本轮已验证。

## 预览与回退

预览文件位于仓库外：
`/Users/abc/.codex/visualizations/2026/10/28/01a1844e-d516-7723-a38d-63362489b7c5/gamelog-editorial-v3/`。

本轮作为一个独立提交保存。可使用 `git revert <本轮提交>` 撤销，或切回 `codex/native-duo-navigation` 查看原版本；无需重置旧提交或修改之前保留的 stash。
