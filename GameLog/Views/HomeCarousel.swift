import SwiftUI
import SwiftData

// MARK: - 库首页轮播

/// 库首页「全部游戏」顶端的横向分页轮播（beta 2.8 新增）。
///
/// 原生 `TabView` + `.tabViewStyle(.page)` 实现分页（macOS 用原生分页 `ScrollView`+.paging，
/// 见 `pager`）；固定比例容器只作用在分页区卡片上（图片底图不撑卡片尺寸）+ 下方自绘圆点
/// 指示器（`indexDisplayMode: .never` 关掉系统圆点）。无自动轮播、无无限循环。
///
/// 五页（2026-08-30 用户定稿顺序）：
/// ① 主页横幅——用户可自定义的标题 / 副标题 / 背景图（无背景回退品牌深色渐变）+ 大头像；
/// ② 随机游戏——**从全库直接随机**一款，封面全幅打底（横图优先）+ 底部信息/评价标题 +
///    右上角**突出评分**（琥珀星标胶囊）与 shuffle 再随机；
/// ③ 我的最爱——紧凑画布展示一款聚光灯游戏，宽画布展示置顶卡与最爱列表；
/// ④ 库内速览——游戏数 / 库平均分 / 想玩 / 已通关·长线 + 六状态分布；
/// ⑤ 收藏家速览——收藏档案 / 总数量 / 总花费 / 总估值（无持有记录时提示）。
struct HomeCarousel: View {
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    #endif

    private func usesExpandedLayout(width: CGFloat) -> Bool {
        #if os(iOS)
        AdaptiveLayout.usesExpandedContent(
            regularWidth: horizontalSizeClass == .regular,
            regularHeight: verticalSizeClass == .regular, width: width)
        #else
        false
        #endif
    }

    @Environment(\.appLanguageCode) private var language
    @AppStorage(CollectorCurrency.preferenceKey) private var currencyRaw = ""
    @AppStorage(UserCustomization.bannerTitleKey) private var storedBannerTitle = ""
    @AppStorage(UserCustomization.bannerSubtitleKey) private var storedBannerSubtitle = ""
    private var currency: CollectorCurrency { CollectorCurrency(rawValue: currencyRaw) ?? .defaultCurrency(for: language) }
    /// 全库游戏（统计与榜单的唯一依据）。
    let games: [Game]
    /// 点击游戏行（最爱 / 趣味榜）→ 父视图推详情。
    var onSelect: (Game) -> Void = { _ in }

    @State private var page = 0
    /// 随机游戏：每次进入库首页随机的一款游戏（封面 + 信息 + 评价标题）。
    /// 存 **PersistentIdentifier 而非 Game 引用**——@State 持有已删除 Game 的引用后，
    /// body 重算访问属性会触发 SwiftData fatal（backing data detached，2026-09-05 审计实锤复现）；
    /// 存 ID 则每次求值在新鲜的 `games` 里解析，找不到（已删）自动重抽，天然自愈。
    @State private var spotlightID: PersistentIdentifier?
    /// 我的最爱页「置顶」的随机最爱（每次进入首页轮换一款；其余最爱在下方列表）。同上存 ID。
    @State private var featuredFavoriteID: PersistentIdentifier?
    /// 布局缩放因子：卡片宽/720 设计基准（钳制 0.85–2.0）。窗口缩放时经背景 GeometryReader
    /// 逐帧更新——内容字号/尺寸随卡片等比放大收缩，避免宽窗口下内容缩在角落（§45 用户要求）。
    private var layoutUnit: CGFloat { clampedUnit(pageWidth) }
    /// 系统「字体大小」(Dynamic Type) 档（§80）。**默认档以下恒为 1.0 → 乘 1.0 逐位不变，
    /// 观感像素级守恒**；只增不减（小字档不缩字），上限 1.25（横向宽度不随字体变，
    /// 封顶过高会把 `lineLimit(1)` 行推成省略号）。macOS 26 之前无系统文字大小设置，恒 1.0。
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var accessibilityScale: CGFloat = 1
    private var dynScale: CGFloat {
        #if os(macOS)
        if #unavailable(macOS 26) { return 1 }
        #endif
        let size = dynamicTypeSize
        if size < .xLarge { return 1 }
        if size == .xLarge { return 1.08 }
        if size == .xxLarge { return 1.15 }
        if size == .xxxLarge { return 1.2 }
        return accessibilityScale
    }
    /// 内容缩放 = 布局因子 × 字体因子。全文件 45 处消费点仍读这个名字。
    private var contentUnit: CGFloat { layoutUnit * dynScale }
    /// 随机游戏底图偏好（设置页「个性化」）：auto=横图优先（landscape→hero）、
    /// hero=仅背景图、landscape=仅横向封面（2026-09-05 用户拍板：mac 横向封面全幅
    /// 打底在 2.8:1 卡片里上下裁切影响观感，给选择权）。
    /// 宽画布沿用历史 iPad 横屏偏好键；紧凑画布使用通用偏好，不迁移或丢弃旧设置。
    @AppStorage(UserCustomization.spotlightBackdropPreferenceKey) private var spotlightBackdropRaw = UserCustomization.spotlightBackdropAuto
    @AppStorage(UserCustomization.spotlightBackdropPadLandscapeKey) private var spotlightBackdropPadLandscapeRaw = UserCustomization.spotlightBackdropAuto

    /// 当前画布足够宽时启用宽屏偏好。
    private var activeSpotlightBackdropRaw: String {
        AdaptiveLayout.usesWideBanner(expanded: usesExpandedLayout(width: pageWidth), width: pageWidth)
            ? spotlightBackdropPadLandscapeRaw
            : spotlightBackdropRaw
    }

    /// 宽画布采用扁横幅，窄画布保留较高卡片；只改变内容版式，不重建分页容器。
    private var aspectRatio: CGFloat {
        #if os(macOS)
        2.8
        #else
        // Short windows need room for the library below all five carousel pages.
        if verticalSizeClass == .compact { return 3.0 }
        if AdaptiveLayout.usesWideBanner(expanded: usesExpandedLayout(width: pageWidth), width: pageWidth) { return 3.0 }
        // Keep accessibility text at the established height.
        return dynamicTypeSize > .large ? 2.1 : 2.4
        #endif
    }

    var body: some View {
        VStack(spacing: dynamicTypeSize.isAccessibilitySize ? 8 : 4) {
            if dynamicTypeSize.isAccessibilitySize {
                Picker(L10n.tr("home.carousel", lang: language), selection: $page) {
                    ForEach(0..<Self.pageKeys.count, id: \.self) { index in
                        Text(verbatim: L10n.tr(Self.pageKeys[index], lang: language)).tag(index)
                    }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity, alignment: .leading)
                accessibilityPage(at: page)
                    .fixedSize(horizontal: false, vertical: true)
                    .background(Self.cardShape.fill(Color.semantic(.controlBackground)))
                    .clipShape(Self.cardShape)
            } else {
                pager
                    // 高度 = 实测列宽/比例，硬性定值（见 pageHeight）。
                    .frame(height: max(pageHeight, 80))
                carouselDots
            }
        }
        .frame(maxWidth: .infinity)
        // 测准内容列实际宽 → pageWidth（卡片宽高的唯一来源）与 contentUnit 都由此驱动；
        // 窗口缩放逐帧跟随，宽高同源同步（缩放时比例恒定）。
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear {
                        pageWidth = proxy.size.width
                    }
                    .onChange(of: proxy.size.width) { _, w in
                        pageWidth = w
                    }
            }
        )
        .onAppear {
            #if DEBUG
            // 临时走查钩子：-debugCarouselPage N 直接跳页（simctl 无手势，截图验证用）。
            if let i = ProcessInfo.processInfo.arguments.firstIndex(of: "-debugCarouselPage"),
               i + 1 < ProcessInfo.processInfo.arguments.count,
               let p = Int(ProcessInfo.processInfo.arguments[i + 1]), (0..<5).contains(p) {
                page = p
            }
            #endif
            ensureValidSelections()
            reloadUserImages()
        }
        .onChange(of: games.count) { _, _ in
            ensureValidSelections()
        }
        // 库首页重新出现（从设置/详情返回）时刷新用户图，套用设置页可能刚改的横幅/头像。
        .onReceive(NotificationCenter.default.publisher(for: UserCustomization.userImagesChangedNotification)) { _ in
            reloadUserImages()
        }
    }

    /// 横幅背景 + 头像：**载入一次进 @State**，不做每次 body 求值都读磁盘解码
    /// （bannerBackgroundImage() 是同步 Data(contentsOf:) + NSImage 解码，横幅图可达数 MB，
    /// 窗口缩放逐帧重算时会反复走磁盘——2026-09-05 审计发现）。设置页改图后发通知刷新。
    @State private var bannerImage: AppImage?
    @State private var avatarImage: AppImage?

    private func reloadUserImages() {
        bannerImage = UserCustomization.bannerBackgroundImage()
        avatarImage = UserCustomization.avatarImage()
    }

    /// 实测内容列宽 = 每页卡片的宽（也是高的唯一来源）。不用 aspectRatio（弹性高度下会被
    /// 页内大图的理想尺寸打败，§46 实证）也不用 containerRelativeFrame（在导航分栏内容列里
    /// 解析到比内容列更宽的容器，卡片钻到悬浮侧边栏下面，§46 用户实测三点问题）——
    /// 只信外层实测值：纯算术定尺寸，图片/容器都改变不了卡片盒子。
    @State private var pageWidth: CGFloat = 0
    /// 卡片盒高 = 基准高 × 字体因子：盒与盒内内容同源等比，任意字体档下的适配关系互同比。
    /// （版式判据不吃这一缩放，见 `usesCompactStatTiles`。）
    private var pageHeight: CGFloat {
        pageWidth / aspectRatio * dynScale
    }

    // MARK: - 随机对象解析（ID → Game，已删自愈）

    /// 还活着的游戏。本视图**所有**统计、榜单、最爱列表、计数都从这一个入口取 ——
    /// 批量删除（清空导入数据 / 整库替换）之后 SwiftUI 会拿旧 `@Query` 数组再渲染一帧，
    /// 那时读数组里那个已销毁模型的任何属性都是
    /// `Fatal error: This backing data was detached from a context`（见 `Game.isLive`）。
    private var liveGames: [Game] { games.filter(\.isLive) }

    private func ensureValidSelections() {
        let live = liveGames
        if spotlightID == nil || !live.contains(where: { $0.persistentModelID == spotlightID }) {
            spotlightID = Self.randomSpotlightID(games: live, avoiding: nil)
        }
        let favs = favorites
        if featuredFavoriteID == nil || !favs.contains(where: { $0.persistentModelID == featuredFavoriteID }) {
            featuredFavoriteID = Self.randomFavoriteID(games: favs, avoiding: nil)
        }
    }

    /// 随机游戏当前游戏：纯只读派生，禁止在 body 求值期间写 @State。
    private var spotlight: Game? {
        let live = liveGames
        if let spotlightID, let hit = live.first(where: { $0.persistentModelID == spotlightID }) {
            return hit
        }
        return live.first
    }

    /// 最爱置顶当前游戏：纯只读派生，禁止在 body 求值期间写 @State。
    private var featuredFavorite: Game? {
        let favs = favorites
        if let featuredFavoriteID,
           let hit = favs.first(where: { $0.persistentModelID == featuredFavoriteID }) {
            return hit
        }
        return favs.first
    }

    /// 设计基准宽（layoutUnit = 卡片宽 / 此值）。
    private static let referenceWidth: CGFloat = 720

    /// 宽屏限制字号放大；由实时宽度与 size class 派生，避免折叠后残留旧缩放值。
    private func clampedUnit(_ width: CGFloat) -> CGFloat {
        if AdaptiveLayout.usesWideBanner(expanded: usesExpandedLayout(width: width), width: width) {
            return min(max(width / Self.referenceWidth, 0.85), 1.15)
        }
        return min(max(width / Self.referenceWidth, 0.85), 2.0)
    }

    /// 分页容器。macOS 无 `PageTabViewStyle`（`@available(macOS, unavailable)`）——
    /// 用原生分页 `ScrollView` 实现同款横滑翻页；iOS 按用户指定走原生 `TabView` + `.page`。
    ///
    /// 「翻页/独立页」手感（2026-08-30 用户要求，区别于「连续滑动」）：
    /// - 页间 `spacing` 留缝：翻页时前一页尾与后一页头之间有呼吸间隙，页面彼此成片；
    /// - `.viewAligned(limitBehavior: .always)`：松手必吸附到整页（不可中途停靠），
    ///   且按**页面视图对齐**（支持页缝，`.paging` 只按视口倍数、会被页缝打乱）。
    /// - 每页卡片带轻投影（卡片 .shadow），翻页时更"浮起的纸片"。
    @ViewBuilder
    private var pager: some View {
        #if os(macOS)
        // 页宽 = 实测内容列宽（pageWidth），不用 containerRelativeFrame（越界根因，见 body 注）。
        // 高度链：外层 .frame(height: pageHeight) 定 ScrollView 高 → 行内显式 frame 定页宽高，
        // 卡片盒子与图/容器完全解耦。
        //
        // 指示条用 .never（永不显示）。⚠️ macOS 27 实测 .hidden 档对横向 ScrollView **失效**
        // （独立四组对照实验：无修饰符/.hidden 有条、.never 干净、死区裁切无效——条画在
        // NSScrollView 视口内部底部预留区，clipped 裁不到；NSScroller frame 位于内容正下方
        // 17pt，AppleShowScrollBars=Always 时常驻）。
        ScrollView(.horizontal) {
            HStack(spacing: 18) {
                ForEach(0..<5, id: \.self) { i in
                    pageView(at: i)
                        .frame(width: pageWidth, height: pageHeight)
                        .clipped()
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
        .scrollPosition(id: Binding<Int?>(get: { page }, set: { page = $0 ?? 0 }))
        .scrollIndicators(.never)
        #else
        // iOS：TabView 分页自身把每页钳到视口宽；高度用同一实测值，比例恒定。
        TabView(selection: $page) {
            ForEach(0..<5, id: \.self) { i in
                pageView(at: i)
                    .frame(height: max(pageHeight, 80))
                    .clipped()
                    .tag(i)
            }
        }
        .tabViewStyle(PageTabViewStyle(indexDisplayMode: .never))
        #endif
    }

    @ViewBuilder
    private func accessibilityPage(at index: Int) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            switch index {
            case 0:
                if let image = avatarImage {
                    Image(appImage: image).resizable().scaledToFill()
                        .frame(width: 64, height: 64).clipShape(Circle())
                }
                Text(verbatim: bannerTitle).font(.largeTitle.bold())
                Text(verbatim: bannerSubtitle).font(.body)
            case 1:
                LText("home.page.spotlight").font(.title.bold())
                if let game = spotlight, game.isLive {
                    accessibilityGame(game)
                    Button {
                        guard game.isLive else { return }
                        spotlightID = Self.randomSpotlightID(games: liveGames, avoiding: game.persistentModelID)
                    } label: {
                        Label(L10n.tr("home.shuffle", lang: language), systemImage: "shuffle")
                            #if os(iOS)
                            .frame(minHeight: 44)
                            #endif
                    }
                    .appStandardButton()
                    .disabled(liveGames.count <= 1)
                } else { LText("stats.noData") }
            case 2:
                LText("game.favorites").font(.title.bold())
                if favorites.isEmpty { LText("home.favoritesHint") }
                else { ForEach(favorites) { game in accessibilityGame(game) } }
            case 3:
                LText("home.statsTitle").font(.title.bold())
                accessibilityStat(L10n.tr("group.gameCount", lang: language), "\(liveGames.count)")
                accessibilityStat(L10n.tr("stats.avgScore", lang: language), averageScore.map { String(format: "%.1f", $0) } ?? "—")
                accessibilityStat(L10n.tr("stats.backlogCount", lang: language), "\(backlogCount)")
                accessibilityStat(L10n.tr(GameStatus.completed.labelKey, lang: language), "\(completedCount)")
                ForEach(GameStatus.allCases) { status in
                    accessibilityStat(L10n.tr(status.labelKey, lang: language), "\(liveGames.filter { $0.statusValue == status }.count)")
                }
            default:
                LText("home.holdingsTitle").font(.title.bold())
                let totals = LibraryStats.collectorTotals(liveGames.flatMap(\.copies), currency: currency)
                if totals.editionCount == 0 { LText("home.holdingsHint") }
                else {
                    accessibilityStat(L10n.tr("copy.overviewEditions", lang: language), "\(totals.editionCount)")
                    accessibilityStat(L10n.tr("copy.overviewQuantity", lang: language), "\(totals.totalQuantity)")
                    accessibilityStat("\(L10n.tr("copy.overviewSpent", lang: language)) (\(currency.rawValue), \(totals.pricedCount)/\(totals.editionCount))", PriceFormat.string(totals.totalSpent, currency: currency) ?? "—")
                    accessibilityStat("\(L10n.tr("copy.overviewEstimate", lang: language)) (\(currency.rawValue), \(totals.estimatedCount)/\(totals.editionCount))", PriceFormat.string(totals.totalEstimate, currency: currency) ?? "—")
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func accessibilityGame(_ game: Game) -> some View {
        if game.isLive {
            Button {
                guard game.isLive else { return }
                onSelect(game)
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: game.displayName(for: language)).font(.headline)
                    if !game.platformList.isEmpty {
                        Text(verbatim: game.platformList.map {
                            Presets.display($0, category: .platform, language: language)
                        }.joined(separator: ", ")).font(.body)
                    }
                    if !game.reviewTitle.isEmpty { Text(verbatim: game.reviewTitle).font(.body) }
                    if let score = game.libraryScore {
                        Text(verbatim: L10n.tr("score.average", lang: language) + ": " + GameCardView.formatScore(score)).font(.body)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Self.cardShape.fill(Color.semantic(.quaternarySystemFill)))
                .clipShape(Self.cardShape)
                .contentShape(Self.cardShape)
            }
            .buttonStyle(PressFeedbackButtonStyle(hoverStyle: .card))
        }
    }

    private func accessibilityStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: label).font(.body)
            Text(verbatim: value).font(.title2.bold()).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func pageView(at index: Int) -> some View {
        switch index {
        case 0: bannerPage
        case 1: spotlightPage
        case 2: favoritesPage
        case 3: statsPage
        case 4: holdingsPage
        default: EmptyView()
        }
    }

    // MARK: - 圆点指示器

    /// 分页圆点：当前页拉长高亮、其余灰点；**整块可点跳页**——macOS 在 `withAnimation` 里改
    /// `page` 会带动画滚动（`.scrollPosition` 绑定遵守动画事务），iOS TabView 选中变化自带动画。
    private static let pageKeys = ["home.page.banner", "home.page.spotlight", "home.page.favorites", "home.page.stats", "home.page.holdings"]

    private var carouselDots: some View {
        HStack(spacing: 0) {
            ForEach(0..<5, id: \.self) { i in
                Button { goToPage(i) } label: {
                    Capsule()
                        .fill(i == page ? Color.accentColor : Color.secondary.opacity(0.3))
                        .frame(width: i == page ? 18 : 6, height: 6)
                        #if os(macOS)
                        .frame(minWidth: 22, minHeight: 24)
                        #else
                        .frame(minWidth: 28, minHeight: 40)
                        #endif
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressFeedbackButtonStyle(pressedScale: 0.92))
                #if os(macOS)
                .help(L10n.tr(Self.pageKeys[i], lang: language))
                #endif
            }
        }
        #if os(macOS)
        .padding(.vertical, -4)
        #else
        .padding(.vertical, -8)
        #endif
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.tr("home.carousel", lang: language))
        .accessibilityValue(L10n.tr(Self.pageKeys[page], lang: language))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: goToPage(min(page + 1, 4))
            case .decrement: goToPage(max(page - 1, 0))
            @unknown default: break
            }
        }
        .animation(.easeInOut(duration: 0.2), value: page)
    }

    /// 跳页（圆点点击）：两端状态一致 + 动画。越界/同页忽略。
    private func goToPage(_ index: Int) {
        guard (0..<5).contains(index), index != page else { return }
        withAnimation(.easeInOut(duration: 0.28)) {
            page = index
        }
    }

    // MARK: - ① 主页横幅

    private var resolvedBannerImage: AppImage? {
        if let bannerImage { return bannerImage }
        guard let game = liveGames.first, game.isLive else { return nil }
        return game.heroImage ?? game.landscapeImage
    }

    private var bannerPage: some View {
        HomeBannerVisual(
            backgroundImage: resolvedBannerImage,
            avatarImage: avatarImage,
            title: bannerTitle,
            subtitle: bannerSubtitle,
            scaleUnit: contentUnit
        )
    }

    /// 横幅标题：用户自定义（空则回退 app 名）。
    private var bannerTitle: String {
        storedBannerTitle.isEmpty ? L10n.tr("app.menu", lang: language) : storedBannerTitle
    }

    /// 横幅副标题：用户自定义（空则回退「共 N 款游戏」）。
    private var bannerSubtitle: String {
        storedBannerSubtitle.isEmpty ? L10n.tr("home.bannerSubtitleDefault", [liveGames.count], lang: language) : storedBannerSubtitle
    }

    // MARK: - ③ 我的最爱

    /// 同一页签按当前画布选择聚光灯或列表，不改变选中的游戏与页码。
    @ViewBuilder
    private var favoritesPage: some View {
        #if os(iOS)
        if usesExpandedLayout(width: pageWidth) {
            favoritesListPage
        } else {
            favoritesSpotlightPage
        }
        #else
        favoritesListPage
        #endif
    }

    /// 宽画布版式：随机置顶一款 1:1 方卡 + 其余最爱列表在下。
    private var favoritesListPage: some View {
        carouselCard(icon: "heart.fill", titleKey: "game.favorites") {
            if favorites.isEmpty {
                emptyHint("home.favoritesHint")
            } else if let featured = featuredFavorite {
                GeometryReader { geo in
                    let rest = favorites.filter { $0.persistentModelID != featured.persistentModelID }
                    // Reserve enough vertical height for featuredFavoriteCard so title, metadata,
                    // and a 2-line review never crush on ~265pt tall Open Portrait cards.
                    let rowHeight = (Self.rowThumbSize.height + 8) * contentUnit
                    let dividerChrome: CGFloat = 13
                    let targetFeaturedHeight = max(geo.size.height * 0.50, min(geo.size.height, 128 * contentUnit))
                    let rowsBudget = max(0, geo.size.height - targetFeaturedHeight - dividerChrome)
                    let maxRestCount = max(0, Int((rowsBudget + 1) / (rowHeight + 1)))
                    let visibleRest = Array(rest.prefix(maxRestCount))
                    let usedRowsHeight = visibleRest.isEmpty
                        ? 0
                        : CGFloat(visibleRest.count) * rowHeight + CGFloat(max(0, visibleRest.count - 1))
                    let featuredHeight = visibleRest.isEmpty
                        ? geo.size.height
                        : max(targetFeaturedHeight, geo.size.height - usedRowsHeight - dividerChrome)
                    VStack(spacing: 6) {
                        if visibleRest.isEmpty {
                            // 只有一款最爱：置顶卡占满整页。
                            featuredFavoriteCard(featured)
                                .frame(height: geo.size.height)
                        } else {
                            featuredFavoriteCard(featured)
                                .frame(height: featuredHeight)
                            Divider().opacity(0.6)
                            gameRows(visibleRest) { game, _ in
                                gameRow(rank: nil, game) { onSelect(game) }
                            }
                        }
                    }
                }
            }
        }
    }

    /// 置顶的最爱卡：1:1 方形封面（占满行高）+ 信息 + 爱心角标。整卡点进详情。
    private func featuredFavoriteCard(_ game: Game) -> some View {
        let innerShape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button(action: { onSelect(game) }) {
            HStack(spacing: 14 * contentUnit) {
                squareCover(game)
                    .frame(maxHeight: .infinity)
                    .aspectRatio(1, contentMode: .fit)
                VStack(alignment: .leading, spacing: 4 * contentUnit) {
                    HStack(alignment: .firstTextBaseline, spacing: 6 * contentUnit) {
                        Text(verbatim: game.displayName(for: language))
                            .font(.system(size: 17 * contentUnit, weight: .semibold))
                            .lineLimit(2)
                            .minimumScaleFactor(0.9)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 4 * contentUnit)
                        Image(systemName: "heart.fill")
                            .font(.system(size: 12 * contentUnit))
                            .foregroundStyle(Color.pink)
                            .accessibilityHidden(true)
                    }
                    if !game.platformList.isEmpty || game.libraryScore != nil {
                        HStack(alignment: .center, spacing: 8 * contentUnit) {
                            if !game.platformList.isEmpty {
                                GamePlatformIcons(platforms: game.platformList, maxCount: 4, iconSize: 12 * contentUnit)
                            }
                            if let score = game.libraryScore {
                                Text(verbatim: GameCardView.formatScore(score))
                                    .font(.system(size: 15 * contentUnit, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    Spacer(minLength: 2 * contentUnit)
                    let review = game.reviewTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !review.isEmpty {
                        Text(verbatim: review)
                            .font(.system(size: 13.5 * contentUnit))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(9 * contentUnit)
            .background(innerShape.fill(Color.semantic(.quaternarySystemFill)))
            .clipShape(innerShape)
            .contentShape(innerShape)
        }
        .buttonStyle(PressFeedbackButtonStyle())
    }

    #if os(iOS)
    // MARK: ③ iPhone 版「横向封面」版式（与②逐项同构，②本身代码未改动）

    /// iPhone 版「我的最爱」：与②随机游戏**同一显示模式**——有横图/背景图 → 全幅打底 + 压底
    /// 文字块；否则 → 2:3 封面 + 右侧文字（同②的两种形态，判定口径也一致：复用 backdropImage）。
    /// **只展示随机选中的那一款**——不再有「置顶卡 + 其余列表 + 分割线」（原版式在矮卡上置顶卡
    /// 会与分割线重叠，2026-09-15 用户报告并要求改成②的样式）。
    @ViewBuilder
    private var favoritesSpotlightPage: some View {
        if let game = featuredFavorite {
            if backdropImage(for: game) != nil {
                favoritesFullBleed(game)
            } else {
                favoritesPortraitFallback(game)
            }
        } else {
            emptyHint("home.favoritesHint")
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Self.cardShape.fill(Color.semantic(.controlBackground)))
                .clipShape(Self.cardShape)
        }
    }

    /// 全幅版：底图铺满 + 压底文字块（评分小胶囊 / 名称+平台 / 评价标题），右上角爱心标。
    /// 高度走硬性定值（§51 口径：只有定值 frame 才钳制布局，否则内容撑破页面盒会连圆角一起被裁）。
    private func favoritesFullBleed(_ game: Game) -> some View {
        let compactCard = pageHeight < 180
        return Button(action: { onSelect(game) }) {
            ZStack(alignment: .bottom) {
                spotlightBackdrop(game)
                LinearGradient(
                    colors: [.clear, .black.opacity(0.42), .black.opacity(0.84)],
                    startPoint: .top, endPoint: .bottom
                )
                favoritesTextBlock(game, onPhoto: true, compactCard: compactCard)
                    .padding(.horizontal, 16 * contentUnit)
                    .padding(.bottom, (compactCard ? 12 : 16) * contentUnit)
                    .padding(.top, (compactCard ? 40 : 16) * contentUnit)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity)
            .frame(height: max(pageHeight, 80), alignment: .bottomLeading)
            .overlay(alignment: .topTrailing) { favoriteHeartBadge.padding(12 * contentUnit) }
            .clipShape(Self.cardShape)
            .overlay(Self.cardShape.strokeBorder(.white.opacity(0.1), lineWidth: 1))
            .contentShape(Self.cardShape)
            .shadow(color: .black.opacity(0.22), radius: 14, y: 4)
        }
        .buttonStyle(PressFeedbackButtonStyle())
    }

    /// 竖版回退版（该最爱没有横图/背景图）：左 2:3 封面 + 右文字列，版式对齐②的 iOS 回退分支。
    private func favoritesPortraitFallback(_ game: Game) -> some View {
        let compactCard = pageHeight < 180
        let compactPosterHeight = min(Self.posterSize.height * contentUnit,
                                      max(max(pageHeight, 80) - 32 * contentUnit, 40))
        let posterBox = CGSize(width: compactPosterHeight * Self.posterAspect,
                               height: compactPosterHeight)
        return Button(action: { onSelect(game) }) {
            HStack(spacing: 14 * contentUnit) {
                posterCover(game, box: posterBox)
                favoritesTextBlock(game, onPhoto: false, compactCard: compactCard)
                Spacer(minLength: 0)
            }
            .padding(16 * contentUnit)
            .frame(maxWidth: .infinity)
            .frame(height: max(pageHeight, 80), alignment: .leading)
            .background(Self.cardShape.fill(Color.semantic(.controlBackground)))
            .overlay(alignment: .topTrailing) { favoriteHeartBadge.padding(12 * contentUnit) }
            .overlay(Self.cardShape.strokeBorder(.quaternary, lineWidth: 0.5))
            .clipShape(Self.cardShape)
            .contentShape(Self.cardShape)
            .shadow(color: .black.opacity(0.09), radius: 9, y: 2)
        }
        .buttonStyle(PressFeedbackButtonStyle())
    }

    /// 文字块。`onPhoto` = 压在照片上：白字版、评价标题紧随（靠 ZStack 压底）；
    /// false = 普通卡上：主色字版、评价标题用 Spacer 推到文字列底部（与②回退版同款）。
    private func favoritesTextBlock(_ game: Game, onPhoto: Bool, compactCard: Bool) -> some View {
        VStack(alignment: .leading, spacing: (compactCard ? 4 : 6) * contentUnit) {
            spotlightScoreInline(game)
                .padding(.trailing, 36 * contentUnit)
            // 平台图标与标题中轴对齐（详情页 nameRow 统一口径）。
            HStack(alignment: .center, spacing: 8 * contentUnit) {
                Text(verbatim: game.displayName(for: language))
                    .font(.system(size: (compactCard ? 18 : 20) * contentUnit, weight: .bold))
                    .foregroundStyle(onPhoto ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .multilineTextAlignment(.leading)
                if !game.platformList.isEmpty {
                    GamePlatformIcons(platforms: game.platformList, maxCount: 4, iconSize: 13 * contentUnit)
                }
            }
            .padding(.trailing, 36 * contentUnit)
            let review = game.reviewTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !review.isEmpty {
                if !onPhoto { Spacer(minLength: 2 * contentUnit) }
                Text(verbatim: review)
                    .font(.system(size: (compactCard ? 13.5 : 15) * contentUnit, weight: .medium))
                    .foregroundStyle(onPhoto ? AnyShapeStyle(.white.opacity(0.92)) : AnyShapeStyle(.secondary))
                    .lineLimit(onPhoto && compactCard && game.libraryScore != nil ? 1 : 2)
                    .multilineTextAlignment(.leading)
            }
        }
    }

    /// 右上角爱心标：纯非交互标识（与卡片 `FavoriteHeartBadge` 一致），避免带描边胶囊误导为按钮。
    private var favoriteHeartBadge: some View {
        Image(systemName: "heart.fill")
            .font(.system(size: 15 * contentUnit, weight: .semibold))
            .foregroundStyle(Color.pink)
            .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
    #endif

    /// 我喜爱列表（源自 `liveGames`，同样自带 `isLive` 那层过滤）。
    private var favorites: [Game] {
        liveGames.filter(\.isFavorite)
    }

    /// 从我喜爱列表里随机挑一款置顶（每次进入首页换一轮，尽量不重复上一款）。
    private static func randomFavoriteID(games: [Game], avoiding avoid: PersistentIdentifier?) -> PersistentIdentifier? {
        guard !games.isEmpty else { return nil }
        if let avoid, games.count > 1,
           let next = games.filter({ $0.persistentModelID != avoid }).randomElement() {
            return next.persistentModelID
        }
        return games.randomElement()?.persistentModelID
    }

    // MARK: - ④ 库内速览

    private var statsPage: some View {
        carouselCard(icon: "chart.bar.fill", titleKey: "home.statsTitle") {
            statTiles([
                (value: "\(liveGames.count)",
                 label: L10n.tr("group.gameCount", lang: language)),
                (value: averageScore.map { String(format: "%.1f", $0) } ?? "—",
                 label: L10n.tr("stats.avgScore", lang: language)),
                (value: "\(backlogCount)",
                 label: L10n.tr("stats.backlogCount", lang: language)),
                (value: "\(completedCount)",
                 label: L10n.tr(GameStatus.completed.labelKey, lang: language)),
            ])
            statusDistribution
        }
    }

    private var averageScore: Double? { LibraryStats.averageScore(liveGames) }
    private var backlogCount: Int { LibraryStats.backlogCount(liveGames) }
    /// 已通关 + 长线游玩（详情页视为同一类）。
    private var completedCount: Int {
        liveGames.filter(\.isCompletedOrLongRunning).count
    }

    private static let statusDisplayOrder: [GameStatus] = [
        .completed, .playing, .backlog, .longRunning, .paused, .dropped
    ]

    /// 六状态计数分布行（按优先级排序；0 计数走中性灰；窄屏溢出行用全幅横滑 + 右缘柔和淡出避免腰斩文字）。
    private var statusDistribution: some View {
        ViewThatFits(in: .horizontal) {
            statusPillRow
            ScrollView(.horizontal, showsIndicators: false) {
                statusPillRow
                    .padding(.leading, 16)
                    .padding(.trailing, 28)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .padding(.horizontal, -16)
            .mask(
                LinearGradient(stops: [
                    .init(color: .black, location: 0),
                    .init(color: .black, location: 0.88),
                    .init(color: .clear, location: 1.0)
                ], startPoint: .leading, endPoint: .trailing)
            )
        }
    }

    private var statusPillRow: some View {
        HStack(spacing: 6) {
            ForEach(Self.statusDisplayOrder) { status in
                let n = liveGames.filter { $0.statusValue == status }.count
                HStack(spacing: 4) {
                    Text(verbatim: L10n.tr(status.labelKey, lang: language))
                        .foregroundStyle(n == 0 ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                        .lineLimit(1)
                    Text(verbatim: "\(n)")
                        .monospacedDigit()
                        .foregroundStyle(n == 0 ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.accentColor))
                }
                .font(.system(size: 10 * contentUnit, weight: .medium))
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 7 * contentUnit)
                .padding(.vertical, 3 * contentUnit)
                .background(
                    Capsule().fill(n == 0 ? Color.semantic(.quaternarySystemFill) : Color.accentColor.opacity(0.12))
                )
            }
        }
    }

    // MARK: - ⑤ 收藏家速览

    private var holdingsPage: some View {
        carouselCard(icon: "shippingbox.fill", titleKey: "home.holdingsTitle",
                     compactContents: usesTightHoldingsSpacing) {
            let totals = LibraryStats.collectorTotals(liveGames.flatMap(\.copies), currency: currency)
            if totals.editionCount == 0 {
                emptyHint("home.holdingsHint")
            } else {
                statTiles([
                    (value: "\(totals.editionCount)",
                     label: L10n.tr("copy.overviewEditions", lang: language)),
                    (value: "\(totals.totalQuantity)",
                     label: L10n.tr("copy.overviewQuantity", lang: language)),
                    (value: PriceFormat.string(totals.totalSpent, currency: currency, includeCode: false) ?? "—",
                     label: "\(L10n.tr("copy.overviewSpent", lang: language)) (\(currency.rawValue))"),
                    (value: PriceFormat.string(totals.totalEstimate, currency: currency, includeCode: false) ?? "—",
                     label: "\(L10n.tr("copy.overviewEstimate", lang: language)) (\(currency.rawValue))"),
                ], preferGrid: true)
            }
        }
    }

    // MARK: - ② 随机游戏（第 2 页；全库随机）

    /// 随机游戏底图按设置页偏好解析：auto=横向封面优先、无则背景图；hero=仅背景图；
    /// landscape=仅横向封面。都取不到返回 nil（调用点回退竖版版式/渐变）。
    private func backdropImage(for game: Game) -> AppImage? {
        switch activeSpotlightBackdropRaw {
        case UserCustomization.spotlightBackdropHero:
            return game.heroImage
        case UserCustomization.spotlightBackdropLandscape:
            return game.landscapeImage
        default:
            return game.landscapeImage ?? game.heroImage
        }
    }

    /// 随机游戏页：解析出底图（按偏好）→ 封面全幅打底（提亮）；否则（仅竖版封面/
    /// 无图）→ 网格同款 2:3 封面 + 文字右侧（2026-08-30 用户定稿：竖图不放大打底，避免特高观感）。
    private var spotlightPage: some View {
        Group {
            if let game = spotlight {
                if backdropImage(for: game) != nil {
                    spotlightFullBleed(game)
                } else {
                    spotlightPortraitFallback(game)
                }
            } else {
                emptyHint("stats.noData")
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Self.cardShape.fill(Color.semantic(.controlBackground)))
                    .clipShape(Self.cardShape)
            }
        }
    }

    /// 全幅打底版（有横图）：封面 scaledToFill 铺满 + 轻遮罩（封面比前景文字偏亮），
    /// 名称/平台/评价标题压底；右上角评分 + shuffle。
    /// iOS 小屏紧凑布局（§46 末，用户拍板）：平均分改**单行小胶囊**（「平均分 ★数字」）放标题
    /// 上方（文字块整体下移一行）、平台图标并入标题右侧一行——大屏胶囊 + 图标独立行太占纵向空间。
    private func spotlightFullBleed(_ game: Game) -> some View {
        let compactCard = pageHeight < 180
        return Button(action: { onSelect(game) }) {
            // ZStack 压底对齐：文字块钉在卡片底缘；底图/渐变吃满提案不受对齐影响。
            ZStack(alignment: .bottom) {
                spotlightBackdrop(game)
                LinearGradient(
                    colors: [.clear, .black.opacity(0.42), .black.opacity(0.84)],
                    startPoint: .top, endPoint: .bottom
                )
                #if os(iOS)
                VStack(alignment: .leading, spacing: (compactCard ? 4 : 6) * contentUnit) {
                    spotlightScoreInline(game)
                        .padding(.trailing, compactCard ? 36 * contentUnit : 0)
                    // 平台图标与标题中轴对齐（详情页 nameRow 统一口径；firstTextBaseline 对
                    // 图片等效底对齐，图标放大系数不同会顶部参差）。
                    HStack(alignment: .center, spacing: 8 * contentUnit) {
                        Text(verbatim: game.displayName(for: language))
                            .font(.system(size: (compactCard ? 18 : 20) * contentUnit, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)
                            .multilineTextAlignment(.leading)
                        if !game.platformList.isEmpty {
                            GamePlatformIcons(platforms: game.platformList, maxCount: 4, iconSize: 13 * contentUnit)
                        }
                    }
                    .padding(.trailing, compactCard ? 36 * contentUnit : 0)
                    let review = game.reviewTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !review.isEmpty {
                        Text(verbatim: review)
                            .font(.system(size: (compactCard ? 13.5 : 15) * contentUnit, weight: .medium))
                            .foregroundStyle(.white.opacity(0.92))
                            .lineLimit(compactCard && game.libraryScore != nil ? 1 : 2)
                            .multilineTextAlignment(.leading)
                    }
                }
                .padding(.horizontal, 16 * contentUnit)
                .padding(.bottom, (compactCard ? 12 : 16) * contentUnit)
                .padding(.top, (compactCard ? 40 : 16) * contentUnit)
                .frame(maxWidth: .infinity, alignment: .leading)
                #else
                VStack(alignment: .leading, spacing: 6 * contentUnit) {
                    Text(verbatim: game.displayName(for: language))
                        .font(.system(size: 22 * contentUnit, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if !game.platformList.isEmpty {
                        GamePlatformIcons(platforms: game.platformList, maxCount: 4, iconSize: 13 * contentUnit)
                    }
                    let review = game.reviewTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !review.isEmpty {
                        Text(verbatim: review)
                            .font(.system(size: 15 * contentUnit, weight: .medium))
                            .foregroundStyle(.white.opacity(0.92))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }
                .padding(18 * contentUnit)
                .frame(maxWidth: .infinity, alignment: .leading)
                #endif
            }
            #if os(iOS)
            .frame(maxWidth: .infinity)
            .frame(height: max(pageHeight, 80), alignment: .bottomLeading)
            #else
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            #endif
            .clipShape(Self.cardShape)
            .overlay(Self.cardShape.strokeBorder(.white.opacity(0.1), lineWidth: 1))
            .contentShape(Self.cardShape)
            .shadow(color: .black.opacity(0.22), radius: 14, y: 4)
        }
        .buttonStyle(PressFeedbackButtonStyle(hoverStyle: .card))
        #if os(macOS)
        .overlay(alignment: .topTrailing) { spotlightScoreOverlay(game).padding(12 * contentUnit) }
        #else
        // iOS：评分已并入文字块（标题上方小胶囊），右上角只留 shuffle。
        .overlay(alignment: .topTrailing) { spotlightShuffleButton(game).padding(spotlightShuffleOuterPadding) }
        #endif
    }

    /// iOS 单行小评分胶囊：「平均分 ★数字」一行排布（紧凑，放标题上方）。
    /// `scale` >1 仅 iPad 聚光灯回退版用（随标题同档放大）。
    @ViewBuilder
    private func spotlightScoreInline(_ game: Game, scale: CGFloat = 1) -> some View {
        if let score = game.libraryScore {
            HStack(spacing: 5 * contentUnit) {
                Text(verbatim: L10n.tr("group.avgScore", lang: language))
                    .font(.system(size: 11 * contentUnit * scale, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
                Image(systemName: "star.fill")
                    .font(.system(size: 11 * contentUnit * scale))
                    .foregroundStyle(BrandPalette.accent)
                Text(verbatim: GameCardView.formatScore(score))
                    .font(.system(size: 13 * contentUnit * scale, weight: .bold))
                    .monospacedDigit()
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 9 * contentUnit)
            .padding(.vertical, 4 * contentUnit)
            .background(Capsule().fill(.black.opacity(0.45)))
            .overlay(
                Capsule().strokeBorder(BrandPalette.accent.opacity(0.55),
                                      lineWidth: 1)
            )
        }
    }

    private var spotlightShuffleCircleSize: CGFloat {
        max(32, 32 * contentUnit)
    }

    #if os(iOS)
    /// Compensates for the 44pt touch envelope around the circular visual so the circle
    /// keeps the same `12 * contentUnit` visual inset from the card corner.
    private var spotlightShuffleOuterPadding: CGFloat {
        let hitEnvelopeInset = max(0, (44 - spotlightShuffleCircleSize) / 2)
        return max(0, 12 * contentUnit - hitEnvelopeInset)
    }
    #endif

    /// shuffle 再随机按钮（iOS 右上角单独用；macOS 与评分胶囊并排）。
    @ViewBuilder
    private func spotlightShuffleButton(_ game: Game) -> some View {
        if liveGames.count > 1 {
            Button {
                guard game.isLive else { return }
                spotlightID = Self.randomSpotlightID(games: liveGames, avoiding: game.persistentModelID)
            } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 13 * contentUnit, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: spotlightShuffleCircleSize, height: spotlightShuffleCircleSize)
                    .background(Circle().fill(.black.opacity(0.45)))
                    .overlay(Circle().strokeBorder(.white.opacity(0.3), lineWidth: 1))
                    #if os(iOS)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    #else
                    .contentShape(Circle())
                    #endif
            }
            .buttonStyle(PressFeedbackButtonStyle(pressedScale: 0.90, pressedOpacity: 0.65))
            .accessibilityLabel(L10n.tr("home.shuffle", lang: language))
            #if os(macOS)
            .help(L10n.tr("home.shuffle", lang: language))
            #endif
        }
    }

    /// 竖版回退版（仅 2:3 封面或无图）：左=网格同款 2:3 封面（完整不裁剪），右=文字信息。
    /// iOS 同样走紧凑口径：评分小胶囊在标题上方、平台图标并入标题右侧（与全幅版一致）。
    /// 宽画布无横图时放大封面与标题；紧凑画布保持横向聚光灯版式。
    @ViewBuilder
    private func spotlightPortraitFallback(_ game: Game) -> some View {
        let boost = spotlightExpandedLayout
        let tScale: CGFloat = boost ? 1.4 : 1
        let innerH = max(pageHeight - 32 * contentUnit, 150)
        let compactPosterHeight = min(Self.posterSize.height * contentUnit,
                                      max(max(pageHeight, 80) - 32 * contentUnit, 40))
        let posterBox: CGSize? = boost
            ? CGSize(width: innerH * Self.posterAspect, height: innerH)
            : (usesTightHoldingsSpacing ? CGSize(width: compactPosterHeight * Self.posterAspect, height: compactPosterHeight) : nil)
        Button(action: { onSelect(game) }) {
            HStack(spacing: (boost ? 28 : 16) * contentUnit) {
                posterCover(game, box: posterBox)
                VStack(alignment: .leading, spacing: (boost ? 10 : 6) * contentUnit) {
                    #if os(iOS)
                    spotlightScoreInline(game, scale: tScale)
                    #endif
                    // iOS 平台图标与标题中轴对齐（详情页 nameRow 口径）；macOS 保持基线对齐版式。
                    #if os(iOS)
                    HStack(alignment: .center, spacing: 8 * contentUnit) {
                        Text(verbatim: game.displayName(for: language))
                            .font(.system(size: 20 * contentUnit * tScale, weight: .bold))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if !game.platformList.isEmpty {
                            GamePlatformIcons(platforms: game.platformList, maxCount: 4, iconSize: 13 * contentUnit * tScale)
                        }
                    }
                    .padding(.trailing, usesTightHoldingsSpacing ? 36 * contentUnit : 0)
                    #else
                    Text(verbatim: game.displayName(for: language))
                        .font(.system(size: 20 * contentUnit, weight: .bold))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    #endif
                    #if os(macOS)
                    if !game.platformList.isEmpty {
                        GamePlatformIcons(platforms: game.platformList, maxCount: 4, iconSize: 13 * contentUnit)
                    }
                    #endif
                    let review = game.reviewTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !review.isEmpty {
                        // iPad 放大版式：文字块聚拢垂直居中，不再用 Spacer 顶/底拉伸。
                        if !boost { Spacer(minLength: 4 * contentUnit) }
                        Text(verbatim: review)
                            .font(.system(size: 15 * contentUnit * tScale, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }
                if !boost { Spacer(minLength: 0) }
            }
            .padding(16 * contentUnit)
            .frame(height: usesTightHoldingsSpacing ? max(pageHeight, 80) : nil)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: boost ? .center : .leading)
            .background(Self.cardShape.fill(Color.semantic(.controlBackground)))
            .overlay(Self.cardShape.strokeBorder(.quaternary, lineWidth: 0.5))
            .clipShape(Self.cardShape)
            .contentShape(Self.cardShape)
            .shadow(color: .black.opacity(0.09), radius: 9, y: 2)
        }
        .buttonStyle(PressFeedbackButtonStyle(hoverStyle: .card))
        #if os(macOS)
        .overlay(alignment: .topTrailing) { spotlightScoreOverlay(game).padding(12 * contentUnit) }
        #else
        // iOS：评分已并入文字块，右上角只留 shuffle。
        .overlay(alignment: .topTrailing) { spotlightShuffleButton(game).padding(spotlightShuffleOuterPadding) }
        #endif
    }

    /// 右上角：突出评分（琥珀星标胶囊）+ shuffle 再随机（macOS 用；iOS 拆成
    /// 文字块内 spotlightScoreInline + 独立 spotlightShuffleButton）。
    private func spotlightScoreOverlay(_ game: Game) -> some View {
        HStack(spacing: 8) {
            if let score = game.libraryScore {
                HStack(spacing: 6 * contentUnit) {
                    Image(systemName: "star.fill")
                        .font(.system(size: 13 * contentUnit))
                        .foregroundStyle(BrandPalette.accent)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: L10n.tr("group.avgScore", lang: language))
                            .font(.system(size: 9 * contentUnit, weight: .medium))
                            .foregroundStyle(.white.opacity(0.8))
                        Text(verbatim: GameCardView.formatScore(score))
                            .font(.system(size: 20 * contentUnit, weight: .bold))
                            .monospacedDigit()
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12 * contentUnit)
                .padding(.vertical, 6 * contentUnit)
                .background(Capsule().fill(.black.opacity(0.45)))
                .overlay(
                    Capsule().strokeBorder(BrandPalette.accent.opacity(0.55),
                                          lineWidth: 1)
                )
            }
            spotlightShuffleButton(game)
        }
    }

    /// 随机游戏全幅底色（仅在有横图时被调用）：横图 scaledToFill + 轻微提亮。
    /// 根治（§46 三点问题）：Color.clear 承接提案尺寸、图只做 overlay——overlay 内的图
    /// **永不参与布局定尺寸**；此前「scaledToFill + 弹性 frame」被图理想尺寸撑破
    /// （460:215 图按宽填充报 545pt 高 > 卡片盒 417pt），ZStack 溢出→上下内容被裁。
    @ViewBuilder
    private func spotlightBackdrop(_ game: Game) -> some View {
        Color.clear
            .overlay {
                if let image = backdropImage(for: game) {
                    Image(appImage: image)
                        .resizable()
                        .scaledToFill()
                        .brightness(0.06)
                } else {
                    LinearGradient(
                        colors: [BrandPalette.gradientTop, BrandPalette.background],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    )
                }
            }
            .clipped()
    }

    /// 竖版海报框的基准尺寸（110×165，实际尺寸乘 `contentUnit`）。
    /// 画图的判据与 `frame` **共用这一个数**，见 `GameRowView.thumbSize` 那条说明。
    private static let posterSize = CGSize(width: 110, height: 165)
    private static var posterAspect: CGFloat { posterSize.width / posterSize.height }

    /// 行内缩略图框的基准尺寸（34×46，实际尺寸乘 `contentUnit`）。同上：判据与 `frame` 共用。
    private static let rowThumbSize = CGSize(width: 34, height: 46)
    private static var rowThumbAspect: CGFloat { rowThumbSize.width / rowThumbSize.height }

    /// 网格同款 2:3 封面（竖版填满裁切；比这个框宽的图完整展示、上下留空；无图占位）。
    /// 宽 110 基准随卡片缩放。`box` 传入时改用该框（iPad 聚光灯回退版放大封面用），
    /// 判据与 `frame` 仍共用同一个数。
    @ViewBuilder
    private func posterCover(_ game: Game, box: CGSize? = nil) -> some View {
        let boxSize = box ?? CGSize(width: Self.posterSize.width * contentUnit,
                                    height: Self.posterSize.height * contentUnit)
        let letterboxed = game.coverImage?.letterboxes(inBoxAspect: boxSize.width / boxSize.height) ?? false
        Group {
            if let image = game.coverImage {
                Image(appImage: image)
                    .resizable()
                    // 判据是「这张图放进 110×165 会不会被裁」——方形来源的 1:1 图标与
                    // 导入的横图都会留白，竖版封面照旧填满裁切。外框不变，卡片尺寸与
                    // 相邻卡不错位。见 `AppImage.letterboxes(inBoxAspect:)`（判据只有那一处）。
                    .aspectRatio(contentMode: letterboxed ? .fit : .fill)
                    // fit 那一半够不到外框的角，要自己圆角（与网格卡同一处理）。
                    .clipShape(RoundedRectangle(cornerRadius: letterboxed ? 10 * contentUnit : 0))
            } else {
                ZStack {
                    Rectangle().fill(Color.semantic(.quaternarySystemFill))
                    Image(systemName: "gamecontroller")
                        .font(.system(size: 22 * contentUnit))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
        }
        .frame(width: boxSize.width, height: boxSize.height)
        .clipShape(RoundedRectangle(cornerRadius: 10 * contentUnit))
        // 「去掉线框」（2026-09-22）：封面槽位不描边，显示逻辑与旧版一致。
        .shadow(color: .black.opacity(0.10), radius: 6, y: 2)
    }

    /// 常规宽高画布启用放大封面；紧凑窗口保留原聚光灯比例。
    private var spotlightExpandedLayout: Bool {
        #if os(iOS)
        usesExpandedLayout(width: pageWidth)
        #else
        false
        #endif
    }

    /// 随机游戏入口：从库里随机挑一款（每次进入首页换一轮，尽量不重复上一款）。
    private static func randomSpotlightID(games: [Game], avoiding avoid: PersistentIdentifier?) -> PersistentIdentifier? {
        guard !games.isEmpty else { return nil }
        if let avoid, games.count > 1,
           let next = games.filter({ $0.persistentModelID != avoid }).randomElement() {
            return next.persistentModelID
        }
        return games.randomElement()?.persistentModelID
    }

    /// 1:1 方形封面：优先方形图，无则竖版封面正裁填满，再退占位。
    ///
    /// 框是 1:1（调用点 `featuredFavoriteCard` 给的比例），判据照样按「这张图放进 1:1 会不会被裁」：
    /// 方图与竖版封面都比 1:1 窄 → 正裁填满；**横图比 1:1 宽 → 完整显示、上下留空**。
    @ViewBuilder
    private func squareCover(_ game: Game) -> some View {
        let image = game.squareImage ?? game.coverImage
        let letterboxed = image?.letterboxes(inBoxAspect: 1) ?? false
        Group {
            if let image {
                Image(appImage: image)
                    .resizable()
                    .aspectRatio(contentMode: letterboxed ? .fit : .fill)
                    // fit 的那一半够不到外框的角，要自己圆角（与 `posterCover` 同一处理）。
                    .clipShape(RoundedRectangle(cornerRadius: letterboxed ? 12 : 0))
            } else {
                ZStack {
                    Rectangle()
                        .fill(Color.semantic(.quaternarySystemFill))
                    Image(systemName: "gamecontroller")
                        .font(.system(size: 26 * dynScale))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        // 「去掉线框」（2026-09-22）：封面槽位不描边。
    }

    // MARK: - 卡片骨架

    private static let cardShape = RoundedRectangle(cornerRadius: 16, style: .continuous)

    /// 通用卡片容器：图标 + 标题头 + 内容区（内容填满剩余高度，列表页内滚）。
    private func carouselCard<Content: View>(icon: String, titleKey: String,
                                             compactContents: Bool = false,
                                             @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: (compactContents ? 6 : 10) * contentUnit) {
            HStack(spacing: 6 * contentUnit) {
                Image(systemName: icon)
                    .font(.system(size: 14 * contentUnit))
                    .foregroundStyle(Color.accentColor)
                LText(titleKey)
                    .font(.system(size: 17 * contentUnit, weight: .semibold))
            }
            content()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, compactContents ? 10 : 16)
        // 宽度走弹性（内容本就撑满页面宽），**高度必须硬性定值**——§46 口径：只有定值 frame
        // 才钳制布局。用 `maxHeight: .infinity` 时，内容自然高超过页面盒的页（④⑤ 速览页：
        // 2×2 瓦片 + 六状态分布实测 ~145pt > 可用 ~119pt）会把卡片撑破页面盒，超出的部分被
        // TabView 页面居中后由 `.clipped()` 从上下裁掉——两端的圆角正好被切走，⑤ 页只剩一段弧、
        // ④ 页直接变直角，与 ①②③ 页的 16pt 圆角对不上（2026-09-15 用户报告实锤，§51）。
        // 定值高度让卡片盒子恒等于页面盒：内容再高也只在盒内溢出（由 clipShape 收边）。
        .frame(maxWidth: .infinity)
        .frame(height: max(pageHeight, 80), alignment: .topLeading)
        .background(Self.cardShape.fill(Color.semantic(.controlBackground)))
        .overlay(Self.cardShape.strokeBorder(.quaternary, lineWidth: 0.5))
        .clipShape(Self.cardShape)
        .shadow(color: .black.opacity(0.09), radius: 9, y: 2)
    }

    /// 速览页瓦片版式：卡片矮时（iPhone，2.1 比例 ≈176pt）2×2 网格的自然高放不进页面盒，
    /// 卡片会被撑破（圆角被裁，见 carouselCard 注释）——改**单行四列**（实测 ~80pt，宽裕）；
    /// 卡片够高（iPad / macOS / 宽窗）保持 2×2 观感不变。阈值 260pt：iPhone 全系（≈163–200pt）
    /// 走紧凑，iPad 竖 339 / 横 367、macOS 最窄窗 ~285 都走 2×2。
    /// §80：判据必须读**未缩放**基准高（盒与内容同乘 dynScale，放得下与否是同比关系、
    /// 与字体档无关；若拿缩放后高度比 260 定值，大字档会把 iPhone 误判成「够高」换 2×2，
    /// 恰好把 §51 修掉的撑破裁圆角 bug 放回来）。
    private var usesCompactStatTiles: Bool { pageWidth / aspectRatio < 260 }

    private var usesTightHoldingsSpacing: Bool {
        #if os(macOS)
        false
        #else
        usesCompactStatTiles
        #endif
    }

    /// 四个统计瓦片（版式按卡片高度自适应，见 usesCompactStatTiles）。
    private func statTiles(_ items: [(value: String, label: String)], preferGrid: Bool = false) -> some View {
        Group {
            if usesCompactStatTiles && !preferGrid {
                HStack(spacing: 8) {
                    ForEach(items.indices, id: \.self) { i in
                        statTile(value: items[i].value, label: items[i].label)
                    }
                }
            } else {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())],
                          spacing: preferGrid && usesTightHoldingsSpacing ? 6 : 10) {
                    ForEach(items.indices, id: \.self) { i in
                        statTile(value: items[i].value, label: items[i].label,
                                 compactVerticalPadding: preferGrid && usesTightHoldingsSpacing)
                    }
                }
            }
        }
    }

    /// 统计小瓦片：大数值 + 次要小标签（随卡片缩放）。
    private func statTile(value: String, label: String, compactVerticalPadding: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2 * contentUnit) {
            Text(verbatim: value)
                .font(.system(size: 24 * contentUnit, weight: .bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(verbatim: label)
                .font(.system(size: 12 * contentUnit))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10 * contentUnit)
        .padding(.vertical, (compactVerticalPadding ? 5 : 10) * contentUnit)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.semantic(.quaternarySystemFill))
        )
    }

    /// 空态提示（最爱为空 / 持有记录为空）。
    private func emptyHint(_ key: String) -> some View {
        LText(key)
            .font(.system(size: 15 * contentUnit))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .padding(.horizontal, 12 * contentUnit)
    }

    /// 游戏行列表（卡片剩余高度内滚动；`row` 的第二参 = 行下标，供计算名次）。
    private func gameRows(_ games: [Game], row: @escaping (Game, Int) -> some View) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(games.enumerated()), id: \.element.persistentModelID) { index, game in
                    row(game, index)
                    if index < games.count - 1 {
                        Divider().opacity(0.5)
                    }
                }
            }
        }
    }

    /// 单行：可带名次或缩略图。缩略图用封面（34×46 竖版，与库网格观感一致）；无封面用占位。
    @ViewBuilder
    private func gameRow(rank: Int?, _ game: Game, action: @escaping () -> Void) -> some View {
        let letterboxed = game.coverImage?.letterboxes(inBoxAspect: Self.rowThumbAspect) ?? false
        Button(action: action) {
            HStack(spacing: 10 * contentUnit) {
                if let rank {
                    Text(verbatim: "\(rank)")
                        .font(.system(size: 12 * contentUnit, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 24 * contentUnit, alignment: .trailing)
                }
                Group {
                    if let image = game.coverImage {
                        Image(appImage: image)
                            .resizable()
                            // 比 34×46 这个框宽的图（1:1 图标、导入的横图）完整显示、上下留空；
                            // 竖版封面同样宽 → 照旧填满裁切。外框不变，行高与相邻行不错位。
                            // 见 `AppImage.letterboxes(inBoxAspect:)`。
                            .aspectRatio(contentMode: letterboxed ? .fit : .fill)
                            // fit 那一半够不到外框的角，要自己圆角（与同文件 `posterCover` 同一处理）。
                            .clipShape(RoundedRectangle(cornerRadius: letterboxed ? 5 * contentUnit : 0))
                    } else {
                        Rectangle()
                            .fill(Color.semantic(.quaternarySystemFill))
                    }
                }
                .frame(width: Self.rowThumbSize.width * contentUnit,
                       height: Self.rowThumbSize.height * contentUnit)
                .clipShape(RoundedRectangle(cornerRadius: 5 * contentUnit))

                VStack(alignment: .leading, spacing: 2 * contentUnit) {
                    Text(verbatim: game.displayName(for: language))
                        .font(.system(size: 12 * contentUnit, weight: .medium))
                        .lineLimit(1)
                    if !game.platformList.isEmpty {
                        Text(verbatim: game.platformList
                            .prefix(2)
                            .map { Presets.display($0, category: .platform, language: language) }
                            .joined(separator: ", "))
                            .font(.system(size: 11 * contentUnit))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if let score = game.libraryScore {
                    Text(verbatim: GameCardView.formatScore(score))
                        .font(.system(size: 12 * contentUnit, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4 * contentUnit)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressFeedbackButtonStyle(allowsScaling: false))
    }
}

// MARK: - 共享主页横幅视觉（轮播第 1 页与设置实时微缩预览同源渲染）

/// True-to-aspect Home Banner visual shared between `HomeCarousel` and `SettingsView`.
/// Renders the resolved background image (or warm brand gradient), adaptive contrast scrims
/// for light artwork, an optional circular avatar (only when set), and live title/subtitle.
internal struct HomeBannerVisual: View {
    let backgroundImage: AppImage?
    let avatarImage: AppImage?
    let title: String
    let subtitle: String
    /// Explicit scaling factor supplied by `HomeCarousel` (`contentUnit`).
    /// When `nil` (Settings miniature preview), derives a proportional scale from rendered bounds.
    var scaleUnit: CGFloat? = nil
    var cornerRadius: CGFloat = 16
    var showsBorder: Bool = true
    var showsShadow: Bool = true

    @State private var needsLightContrast = false

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    var body: some View {
        ZStack {
            // Color.clear owns layout dimensions; overlay image never stretches the card box.
            Color.clear
                .overlay {
                    if let backgroundImage {
                        Image(appImage: backgroundImage)
                            .resizable()
                            .scaledToFill()
                    } else {
                        LinearGradient(
                            colors: [BrandPalette.gradientTop, BrandPalette.background],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        )
                    }
                }
                .clipped()

            LinearGradient(
                colors: [.black.opacity(0), .black.opacity(0.6)],
                startPoint: .top, endPoint: .bottom
            )

            // Protect the left-aligned identity against bright artwork while leaving
            // the rest of the banner visible.
            if needsLightContrast {
                LinearGradient(stops: [
                    .init(color: .black.opacity(0.62), location: 0),
                    .init(color: .black.opacity(0.62), location: 0.48),
                    .init(color: .clear, location: 0.85)
                ], startPoint: .leading, endPoint: .trailing)
                .allowsHitTesting(false)
            }

            if let scaleUnit {
                identityRow(unit: scaleUnit, isExplicitScale: true)
            } else {
                GeometryReader { geo in
                    let autoUnit = max(0.54, min(geo.size.width / 720, geo.size.height / 240))
                    identityRow(unit: autoUnit, isExplicitScale: false)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .clipShape(shape)
        .overlay {
            if showsBorder {
                shape.strokeBorder(.white.opacity(0.12), lineWidth: 1)
            }
        }
        .shadow(
            color: showsShadow ? .black.opacity(0.18) : .clear,
            radius: showsShadow ? 12 : 0,
            y: showsShadow ? 4 : 0
        )
        .task(id: backgroundImage.map { ObjectIdentifier($0) }) {
            needsLightContrast = backgroundImage.map(Self.isLightBanner) ?? false
        }
    }

    private func identityRow(unit: CGFloat, isExplicitScale: Bool) -> some View {
        let subtitleSize = isExplicitScale ? 18 * unit : max(11.5, 18 * unit)
        let strokeWidth = isExplicitScale ? 3 * unit.rounded(.up) : max(1.5, (3 * unit).rounded())
        return HStack(spacing: 26 * unit) {
            if let avatarImage {
                Image(appImage: avatarImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 96 * unit, height: 96 * unit)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: strokeWidth))
                    .shadow(color: .black.opacity(0.35), radius: 10 * unit, y: 4 * unit)
            }
            VStack(alignment: .leading, spacing: 8 * unit) {
                Text(verbatim: title)
                    .font(.system(size: 34 * unit, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(isExplicitScale ? 0.8 : 0.75)
                    .layoutPriority(1)
                Text(verbatim: subtitle)
                    .font(.system(size: subtitleSize))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            Spacer(minLength: 0)
        }
        .padding(30 * unit)
    }

    /// Sample a tiny thumbnail only when the resolved image changes, not on body updates.
    static func isLightBanner(_ image: AppImage) -> Bool {
        guard let cgImage = image.cgImageValue else { return false }
        let side = 16
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side,
                                          bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .low
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return false }
        let luminances = stride(from: 0, to: pixels.count, by: 4).map { i in
            0.2126 * Double(pixels[i]) + 0.7152 * Double(pixels[i + 1]) + 0.0722 * Double(pixels[i + 2])
        }.sorted()
        return luminances[luminances.count * 3 / 4] > 204
    }
}
