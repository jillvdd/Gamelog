# GameLog · iPhone Duo 适配方案与实施记录

日期：2026-10-28（Pacific/Auckland）
基线：`dev / c5d2280`，beta 3.8
实施分支：`codex/iphone-duo-adaptation`

## 1. 结论与本轮边界

适配的核心是让同一个 GameLog 界面随窗口变化，保持操作层级和编辑上下文，充分利用常规宽度的内屏。无需识别 Duo 型号，也不应通过屏幕像素、设备朝向或铰链角度判断是否显示宽版。

本轮完成共用布局基础和模拟器预览入口，保留原生 TabView、NavigationStack、表单、菜单、分享与确认弹窗。完整的 Duo 全屏布局及侧边工具栏还依赖 **Xcode 27.1 / iOS 27.1 SDK**。本机实际只有 Xcode 26.6、Xcode 27 beta 5 和 iOS 18.0 / 27.0 runtime，设备类型清单没有 Duo，因此本轮不能声称已通过真正的 Duo 模拟器验收。

用户提及的「研究iPhone Duo适配」聊天已定位；聊天读取接口只返回两条回答的内容引用，没有方案正文。本方案基于当前仓库和重新核对的苹果原始资料，没有将无法读取的回答当作已取得的依据。

## 2. 苹果官方依据

- [Prepare：适配清单](https://developer.apple.com/iphone-duo/prepare/)：移除主屏幕、设备 idiom 和方向假设，持续读取视图几何。SDK 27 与 SDK 27.1 的全屏表现不同。
- [Prepare your app for iPhone Duo](https://developer.apple.com/videos/play/tech-talks/111461/)：内屏常规宽高、外屏紧凑宽度；原生导航、安全区域以及非对称边距是适配基础。Device Hub 用于验证开合、旋转和姿态。
- [Design for iPhone Duo](https://developer.apple.com/videos/play/tech-talks/111466/)：可通过内容重排利用内屏；系统弹窗等组件参与折痕避让。自定义姿态布局是可选增强，功能和导航不应随姿态消失。
- [开发者体验更新](https://www.apple.com/newsroom/2026/10/developers-bring-incredible-new-app-experiences-to-iphone-duo/)：27.1 工具链提供完整模拟与新 API。

设计推论：GameLog 以浏览、记录、评价为主，首先做好可靠缩放、内容重排和状态连续性，收益高于单独设计铰链专属操作模式。本轮不引入尚未验证的 27.1 专属 API；已有原生组件可在新 SDK 下由系统完成适配，仍须实际复验。

## 3. 仓库诊断

| 现状 | Duo 上的影响 | 处理 |
|---|---|---|
| `iPadLayout.isPad` 静态决定宽屏体验 | Duo 展开后仍被当作普通 iPhone | 改为局部 size class 与当前内容宽度 |
| iPad 宽卡固定双列 | 窄分屏仍挤成两列 | 一套稳定的 LazyVGrid，仅动态改变列数 |
| 横卡封面固定 215pt | 窄窗口的元数据空间不足 | 封面宽最多占当前行的 44% |
| 双列竖卡固定总高、文字块 190pt | 完整元数据可能挤出封面、裁掉评分 | 文字块设最小高度，允许自然增高 |
| 轮播缓存缩放值 | 只改变 traits 时可能保留旧缩放 | 缩放从实时宽度和 size class 派生 |
| 大屏详情只在 iPad 开启 | 内屏只是拉宽的手机页面 | 启用宽幅头部、并排评分和内容分栏 |
| 统计断点使用含内边距的父宽度 | 提前进入多列，实际内容被压窄 | 根据扣除左右内容边距后的宽度判断 |
| 统计额外预留 64pt 底部空间 | 侧边标签栏下形成无意义留白 | 交由原生安全区管理 |

未发现 `UIScreen.main` 或通过 UIDevice 朝向决定布局的代码。工程已支持 iPhone 横屏与 iPad 四方向、设备族 1/2，未声明 UIRequiresFullScreen。

`PlatformConfirmDialog` 仍有一次 UIKit idiom 检查，它控制 action sheet 的 popover 锚点，并非内容布局。现有代码记录了旧 iOS 上无条件设置锚点会丢失 iPhone 取消操作的回归，因此本轮保留这一兼容判断。Duo 27.1 上必须复验删除确认与取消；若呈现形式需要改变，应根据实际 presentation controller 修正，并重跑旧系统验证。

## 4. 界面方案

### 导航和状态

继续使用库、统计、关联、设置四个原生标签，保持每页现有 NavigationStack。系统负责工具栏和标签栏的放置，不绘制一套自定义侧边控制条。暂不增加另一套侧栏导航，以避免把筛选、当前游戏与编辑草稿分散到两个视图树。

折叠不重置根视图，不用尺寸作为 `.id`，不重新创建数据库容器。库的筛选、搜索、选中游戏、轮播页码和详情编辑状态继续由原来的视图持有。正常删除和整库替换仍执行原有的失效模型防护与导航清理。这里是实现结构说明；开合过程的实际状态连续性仍需 Duo 验证。

### 内容布局

| 当前画布 | 库宽卡 | 首页 | 详情 |
|---|---|---|---|
| 紧凑宽度、紧凑高度或空间不足 | 单列横卡，封面为文字让出空间 | 聚光灯与紧凑统计 | 纵向信息与记录 |
| 常规宽高且可容纳两列 | 双列，上图下文 | 显示更丰富的最爱内容 | 信息与评分可并排 |
| 常规宽高且内容更宽 | 每列足够宽才采用横卡 | 扁横幅、限制字号过度放大 | hero 横幅及评价／通关内容分栏 |

`AdaptiveLayout` 内的数字是内容预算，不是某款设备尺寸：两列各至少 280pt、间隔 14pt；横卡双列要求总内容宽 1000pt；宽横幅预算 760pt。size class 先选择交互体验，实测空间再判断具体内容能否排下。普通 Pro Max 横屏纵向紧凑，不会仅凭宽度进入完整的大画布版式。

宽屏随机游戏底图沿用旧 iPad 横屏的存储键，三个语言的显示标签改成“宽屏”语义，所有 iOS 设备均可配置。没有修改数据模型、备份字段、正式版本号或用户原有偏好值。

### 安全区、弹窗与折痕

主内容继续由系统容器的安全区约束，内容宽度在本地读取，不镜像假定左右边距相同。背景可延展，交互控件保留在正常内容流中。新增代码不绕过横向 safe area，也不强制全屏弹窗尺寸。

表单、菜单、系统分享和确认框保持原生。暂不实现铰链角度驱动的“上半屏评价、下半屏操作”，也不采集第二屏；这类增强只有在真实 Duo 验证证明有明确收益后再设计。自绘状态滑块和轮播按钮仍需检查是否落在折痕上，不能将“使用 SwiftUI”直接等同于所有控件自动避让。

## 5. 预览、复现与验收

`Scripts/preview_iphone_duo.py` 默认只寻找真实 Duo 设备类型与兼容 runtime，缺失时明确失败；不会把 iPad 改名伪装为 Duo，不下载或修改工具链。

```sh
python3 Scripts/preview_iphone_duo.py
python3 Scripts/preview_iphone_duo.py --detail
# 指定新工具链：
python3 Scripts/preview_iphone_duo.py --developer /Applications/Xcode.app/Contents/Developer
```

预览构建使用独立 bundle `com.abcleg.GameLog.adaptive-preview`。`--gamelog-preview-demo` 只在 Debug 模拟器生效，生成 6 款合成示例游戏、封面和评价，存放在内存库。Release 与真机不启用该路径；不读取或复制真实游戏库及凭证。`--device UDID` 可明确选择普通模拟器作基础检查，但不提供折叠仿真。

统一验证：

```sh
python3 Scripts/verify.py --build
python3 Scripts/verify.py --suite layout
```

Duo 完整验收矩阵：

| 场景 | 操作 | 通过条件 |
|---|---|---|
| 外屏 | 库三种视图、搜索与筛选 | 文本可读，卡片不横向溢出，操作可触达 |
| 内屏两个方向 | 浏览游戏与详情 | 内容重排，侧边系统控件不盖住交互 |
| 连续开合 | 在详情、已改未保存的编辑页各开合十次 | 保持当前游戏、页签与草稿，未触发意外保存或关闭 |
| 轮播 | 选中最爱页，再开合 | 页码和选中的游戏保持，布局不过度放大 |
| Split View 左／右 | 搜索并编辑记录，再改变窗口大小 | 正确回落单列，非对称安全区均正确 |
| 部分折叠两方向 | 弹出编辑、删除确认和分享单 | 取消与保存可用，弹窗／关键按钮不被折痕遮挡 |
| 键盘、PiP、大字体 | 编辑长评价、缩短可用高度 | 可滚到保存按钮，无横向裁切 |
| 中英日、浅／深色 | 长游戏名与完整五项元数据 | 文案不隐藏关键操作，封面与评分不被裁切 |
| 旧系统与 macOS | 原回归与构建 | 保持存储、备份、分享和凭证行为 |

本轮的 iPhone / iPad 预览只证明相应尺寸下的基础界面，不能替代上述 Duo 动态验收。最终测试与截图结果见文末附录。

## 6. 下一步与发布门槛

1. 安装 Xcode 27.1 或更新版本及对应 iOS runtime，在该工具链下重新编译；维持 iOS 18 最低版本。
2. 用预览入口打开真实 Duo，再逐项执行上表。特别记录内外屏切换、工具栏溢出、action sheet 取消、分享单与自绘按钮的折痕位置。
3. 如有自绘控件被折痕挡住，再局部引入带版本保护的 reserved-region / arrangement 能力，不改变现有功能层级。
4. 完成后才考虑升级版本、重新打包和发布。本轮不推送分支、不发布安装包。

## 附录 · 本轮最终结果

八套离线测试合计 **1,177 PASS / 0 FAIL**：DataSmoke 881、ShareRender 71、ScoreMath 16、RichReview 15、Keychain 17、KeychainFault 15、SafetyRegression 109、新增 AdaptiveLayout 53。三语各 647 个 key 的集合、格式和占位符检查通过。macOS / iOS Simulator Debug 构建成功；最后的 iOS hero 封面去重后再次构建成功。macOS 仅有无 AppIntents 依赖的元数据提取提示。

前六套测试在本轮首次运行中通过；布局迭代后重新运行 safety/layout 及双端构建。期间源码变动导致的失效构建已丢弃，不计入成功结果。最后一项 iOS 专属 header 参数修改经过单独 iOS 构建及新预览复验。没有运行 Release 打包或 27.1 构建。

使用 cua-driver 对独立示例实例完成：iPhone 库页单列与点击进入详情；iPad 双列与评分完整显示；详情页旋转后仍显示原游戏；评价草稿修改为“Duo 适配草稿检查”后旋转，标题与编辑弹窗保留；最终 hero 前景封面不再在信息区重复。实际触摸滑动可以滚到评价与通关记录的左右分栏。走查后重新载入内存示例库，未保存测试草稿到用户资料。

[结构化验证记录](iphone-duo/verification.json)

以下均为 **iOS 27.0 普通 iPhone / iPad 模拟器**，使用合成示例封面；不是 Duo 效果截图。原始截图和日志在验证记录列出的 `/tmp/gamelog-duo-*` 目录中，文档版截图缩小至最长边 1400px。

| 预览 | 截图 |
|---|---|
| 普通 iPhone 单列库 | [查看](iphone-duo/iphone-library.png) |
| 普通 iPhone 详情 | [查看](iphone-duo/iphone-detail.png) |
| iPad 竖屏双列库 | [查看](iphone-duo/ipad-library.png) |
| iPad 横屏 hero 与评分 | [查看](iphone-duo/ipad-detail-landscape.png) |
| iPad 横屏评价／通关分栏 | [查看](iphone-duo/ipad-detail-content.png) |
| 编辑草稿旋转后保留 | [查看](iphone-duo/ipad-editor-rotated.png) |

![iPad 横屏内容预览](iphone-duo/ipad-detail-content.png)
