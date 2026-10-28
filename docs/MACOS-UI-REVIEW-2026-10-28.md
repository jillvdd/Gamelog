# macOS 三语窗口目检（2026-10-28～29）

本轮在独立 Debug 应用中实际渲染 macOS 页面，覆盖中文、英文、日文，主窗口请求尺寸 980×600、1180×760、1440×900，并补查独立窗口、页面下半部、空库、缺图和深色外观。实际窗口可能被系统或内容最小尺寸钳制；记录以窗口读回尺寸为准。

## 修复

| 问题 | 修复与验证 |
| --- | --- |
| 游戏编辑页七项状态分段栏撑宽表单，英文弹窗左右被裁切 | 改为原生菜单选择；三语表单重新目检 |
| 详情状态栏在窄窗口把长标签缩到约 6pt | 空间不足时使用原生菜单，宽窗口保留分段栏 |
| 设置页图标照片选择操作被截断，图片操作排布不一致 | 头像、图标、背景共用按固有宽度换行的布局 |
| 分享页底部设置被压成省略号，格式标签挤成两行 | macOS 控制栏根据空间换行 |
| 英文日期显示为 `2026Year`、`1Day` | 英文年／日只显示数字，月份继续使用本地化短名称；中日文保留后缀 |
| 无横幅／缺图详情在窄窗仍走三栏，标题被挤成窄长列，状态名称被截断 | 以内容真实宽度和封面／文字／评分预算选择布局；空间不足回落双列，新增 6 项宽度临界检查 |
| 统计图坐标文字继承图表前景层级，在浅色外观下呈淡蓝色，辨识度不足 | 坐标与标注明确使用系统次要文字色，不再从图表强调色派生 |
| 评价窗口正文偶发空白，存在覆盖原正文的风险 | 控制器保留文本控件挂载前加载的正文，注册后应用；新增 5 项加载顺序回归检查 |
| 竖图／横图默认头像或图标裁切框内留白，导出可能带透明缺口 | 预览及导出统一使用填满比例；新增 4 项不同图片方向、不同裁切形状的像素检查 |

## 覆盖方法

- 主矩阵复用正式页面：三种库视图、详情、统计、设置、关联设置、新建／编辑游戏、通关编辑、评价窗口、持有、收藏档案编辑、分享、总榜、新建／重命名分组、游戏分组选择、分组游戏选择、账号详情、三个服务的添加账号、关于、封面与背景搜索、头像／图标／横幅裁切、合并。
- 补充入口复用相同页面：最爱、分组库、状态筛选、分享样式、分组分享、统计分享、多游戏总览，以及外部记录关联面板。
- 共检查 38 个页面／模式入口。主矩阵按三语、三个父窗口尺寸采集；逐一目检三语窄窗及六个核心页面的中／宽窗，固定弹窗另检查自身内容，不能把所有重复采集图片计为逐图通过。
- 页面下半部通过显式 Debug 滚动锚点定位；不把未成功的后台滚动当作验证。
- 固定尺寸弹窗检查其自身内容与不同父窗口下的位置；独立设置、关联设置、评价、关于窗口另做缩小检查。
- 屏幕截图由 cua-driver 按进程和精确窗口 ID 获取。原始文件及窗口读回记录位于 `/tmp/gamelog-mac-review/`；截图数量包含中间版本、重复父子窗口和复检，不等于通过用例数量。
- 联系图用于比较排版，发现问题后查看完整原图；`manifest.json` 的 `visuallyReviewed` 初始为 false，截图成功不会自动变为通过。
- 主窗口请求 980×600 时，实际最小外框为 980×652；独立窗口最小外框为关联设置 520×672、评价 640×512、关于 340×322，设置为固定 520×752。尺寸判断以读回值为准。

## 隔离与复现

`Scripts/capture_macos_review.py` 只接受 `com.abcleg.GameLog.mac-review` 且包含 Debug fixture 的应用；拒绝普通包与 Release 包。示例库在内存中，偏好使用独立 bundle，支持文件和凭证使用测试命名空间。未打开或修改真实游戏库，未执行登录、同步、合并、删除、导入或保存分享图。

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild \
  -project GameLog.xcodeproj -scheme GameLog -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath /tmp/gamelog-mac-review/build \
  PRODUCT_BUNDLE_IDENTIFIER=com.abcleg.GameLog.mac-review CODE_SIGNING_ALLOWED=NO build

ditto /tmp/gamelog-mac-review/build/Build/Products/Debug/GameLog.app build/MacUIReview.app
codesign -s - --force --deep build/MacUIReview.app
python3 Scripts/capture_macos_review.py --output /tmp/gamelog-mac-review/reproduce
```

macOS fixture 同时要求预览开关和测试根目录；脚本使用 AppKit 兼容的单横线启动参数。普通 Debug 不安装预览页面查询，Release 不包含预览参数。补充参数包括 `--appearance dark`、`--scenario empty|missing-art|linked-records`、`--anchor` 和 `--resize-auxiliary`。

## 验证

八套离线检查：1,199 PASS / 0 FAIL（DataSmoke 881、ShareRender 71、ScoreMath 16、RichReview 20、Keychain 17、KeychainFault 15、SafetyRegression 118、AdaptiveLayout 61）。三语各 647 key。

macOS Debug、macOS Release 和 iOS Simulator Debug 已构建成功。Release 二进制检查确认不含预览／测试根目录参数。版本号和发布包未变，未推送。

## 边界

这是本机系统、示例数据和已列窗口组合的视觉复核，不能证明所有未来数据和系统状态都没有视觉问题。真实账号联网结果、照片权限及图库、系统分享服务和实际导出交互未纳入通过结论。外部账号页面使用无真实凭证的示例记录，封面搜索没有调用联网搜索。

原生文件选择面板已打开目检，未选择文件；自动化取消操作超时，随后仅终止本轮独立测试进程，因此文件选择的完整交互未计入通过结论。面板截图包含本机文件名，不保存到仓库。

## 证据

[机器可读索引](macos-ui-review/evidence.json) 保留验证来源、实际窗口尺寸和复查范围。原始 PNG 与完整日志留在本机临时目录，仓库只保留以下示例图片；中间版本不作为最终通过证据。

| 复查内容 | 图片 |
| --- | --- |
| 评价正文加载 | [修复前](macos-ui-review/before-empty-review.jpg) · [修复后](macos-ui-review/after-review.jpg) |
| 非正方形图片裁切 | [修复前](macos-ui-review/before-avatar.jpg) · [修复后](macos-ui-review/after-avatar.jpg) |
| 日文设置操作 | [修复后](macos-ui-review/after-settings-ja.jpg) |
| 英文分享控制栏 | [修复后](macos-ui-review/after-share-en.jpg) |
| 英文日期 | [修复后](macos-ui-review/after-date-en.jpg) |
| 缺图详情窄窗 | [修复后](macos-ui-review/after-missing-art.jpg) |
| 浅色统计图坐标 | [修复后](macos-ui-review/after-chart.jpg) |
