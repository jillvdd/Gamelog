import SwiftUI

// 图像类型枚举 ArtworkKind 已深化为 Models/Artwork.swift（端点/比例/L10n key/门控/存储接口全表驱动）。

/// 图像搜索面板：SteamGridDB 按名字搜游戏 → 选游戏 → 选一张图。
/// 按 `kind` 服务五类图（2:3 封面/方形/横向/背景图/Logo），下载结果写进 `imageData`。
struct CoverSearchSheet: View {
    let kind: ArtworkKind
    @Binding var imageData: Data?
    /// 打开时预填的搜索词（编辑页传当前游戏英文名，免手动重输）。
    var initialTerm: String = ""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguageCode) private var language
    @ObservedObject private var artworkCredentials = ArtworkCredentials.shared
    private var apiKey: String { artworkCredentials.value }

    @State private var searchText = ""
    @State private var results: [SteamGridDBGameHit] = []
    @State private var selectedGame: SteamGridDBGameHit?
    @State private var grids: [SteamGridDBGrid] = []
    /// 封面浏览分页状态(API 每页 50;热门游戏数百张,渐进加载)。
    @State private var gridTotal = 0
    @State private var gridPage = 0
    @State private var isLoadingMoreGrids = false
    @State private var isLoading = false
    @State private var downloadingGrid: Int?
    private enum RetryAction {
        case search, list(SteamGridDBGameHit), download(SteamGridDBGrid), page
    }
    @State private var retryAction: RetryAction?
    @State private var errorMessage: String?
    @State private var hasSearched = false
    @State private var searchGeneration = 0
    @State private var searchTask: Task<Void, Never>?
    /// 搜索结果各命中抓到的第一条封面缩略图 URL（key = 游戏 id）；抓取中为占位。
    @State private var thumbURLs: [Int: String] = [:]
    @State private var thumbTask: Task<Void, Never>?
    /// 封面下载代际：返回/关闭/换游戏时 +1，使在途下载结果失效（防下载完成后仍应用封面或关面板）。
    @State private var downloadGeneration = 0

    private var client: SteamGridDBClient { SteamGridDBClient(apiKey: apiKey) }

    var body: some View {
        Group {
            #if os(macOS)
            macOSBody
            #else
            iOSBody
            #endif
        }
        // iOS 下滑手势关闭不经过 Close 按钮：在这里兜底失效在途请求/下载，
        // 否则慢网下载完成后仍会把封面写进已关闭面板背后的表单。
        .onDisappear {
            downloadGeneration += 1
            searchGeneration += 1
            searchTask?.cancel()
            thumbTask?.cancel()
        }
        // 打开面板时预填编辑页传来的游戏英文名（不覆盖用户已输入的内容），赋值即触发
        // searchText onChange 的既有防抖自动搜索。挂根视图：面板一打开就生效（此前挂在
        // gridsSection 上，面板刚打开时该分支不渲染，预填从未执行过）。
        .onAppear {
            if searchText.isEmpty && !initialTerm.isEmpty {
                searchText = initialTerm
            }
        }
    }

    #if os(macOS)
    private var macOSBody: some View {
        VStack(spacing: 14) {
            HStack {
                LText(kind.searchTitleKey)
                    .font(.headline)
                Spacer()
                Button(L10n.tr("common.close", lang: language)) { closeSheet() }
                    .keyboardShortcut(.cancelAction)
            }

            searchBar

            if let errorMessage {
                HStack(spacing: 10) {
                    Text(verbatim: errorMessage)
                        .font(.callout)
                        .foregroundStyle(.red)
                    Spacer(minLength: 8)
                    Button(L10n.tr("common.retry", lang: language)) { retry() }
                        .appStandardButton()
                        .controlSize(.small)
                }
            }

            if isLoading {
                Spacer()
                ProgressView()
                Spacer()
            } else if let selectedGame {
                gridsSection(selectedGame)
            } else if hasSearched {
                if results.isEmpty {
                    LText("library.noResult")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    resultsList
                }
            }
        }
        .padding(16)
        .frame(width: 620, height: 500, alignment: .top)
    }
    #else
    private var iOSBody: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(spacing: 10) {
                    searchBar

                    if let errorMessage {
                        HStack(spacing: 10) {
                            Text(verbatim: errorMessage)
                                .font(.callout)
                                .foregroundStyle(.red)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button {
                                retry()
                            } label: {
                                Text(verbatim: L10n.tr("common.retry", lang: language))
                                    .frame(minWidth: 44, minHeight: 32)
                                    .contentShape(Rectangle())
                            }
                            .appStandardButton()
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 10)

                if isLoading {
                    Spacer()
                    ProgressView()
                    Spacer()
                } else if let selectedGame {
                    gridsSection(selectedGame)
                } else if hasSearched {
                    if results.isEmpty {
                        LText("library.noResult")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        resultsList
                    }
                } else {
                    Spacer()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .navigationTitle(selectedGame?.name ?? L10n.tr(kind.searchTitleKey, lang: language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if selectedGame != nil {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            goBackToResults()
                        } label: {
                            Label(L10n.tr("common.back", lang: language), systemImage: "chevron.backward")
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.tr("common.close", lang: language)) {
                        closeSheet()
                    }
                    .keyboardShortcut(.cancelAction)
                }
            }
        }
    }
    #endif

    private var searchBar: some View {
        #if os(macOS)
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            BorderedTextField(
                text: $searchText,
                placeholder: L10n.tr("library.search", lang: language),
                onSubmit: { searchNow() }
            )
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help(L10n.tr("library.clearSearch", lang: language))
                .accessibilityLabel(L10n.tr("library.clearSearch", lang: language))
            }
        }
        .onChange(of: searchText) { _, newValue in
            scheduleSearch(newValue)
        }
        #else
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(L10n.tr("library.search", lang: language), text: $searchText)
                .submitLabel(.search)
                .onSubmit { searchNow() }
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressFeedbackButtonStyle(pressedScale: 0.9))
                .accessibilityLabel(L10n.tr("library.clearSearch", lang: language))
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, searchText.isEmpty ? 10 : 0)
        .frame(minHeight: 44)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.semantic(.controlBackground))
        )
        .onChange(of: searchText) { _, newValue in
            scheduleSearch(newValue)
        }
        #endif
    }

    private func closeSheet() {
        downloadGeneration += 1
        searchGeneration += 1
        searchTask?.cancel()
        thumbTask?.cancel()
        dismiss()
    }

    private func goBackToResults() {
        downloadGeneration += 1
        downloadingGrid = nil
        selectedGame = nil
        grids = []
        isLoadingMoreGrids = false
        errorMessage = nil
        retryAction = nil
    }

    // MARK: - 搜索结果

    private var resultsList: some View {
        List(results) { hit in
            Button {
                loadGrids(for: hit)
            } label: {
                HStack(spacing: 12) {
                    resultThumb(hit)
                    VStack(alignment: .leading) {
                        Text(verbatim: hit.name)
                        if let types = hit.types, !types.isEmpty {
                            Text(verbatim: types.joined(separator: ", "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressFeedbackButtonStyle(pressedOpacity: 0.55, allowsScaling: false))
        }
        .listStyle(.plain)
        .scrollDismissesKeyboard(.interactively)
    }

    /// 搜索结果行的封面缩略图：已抓到的显示，未抓到的显示占位。
    private func resultThumb(_ hit: SteamGridDBGameHit) -> some View {
        Group {
            if let urlString = thumbURLs[hit.id], let url = URL(string: urlString) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    case .failure:
                        resultThumbPlaceholder
                    default:
                        resultThumbPlaceholder
                    }
                }
            } else {
                resultThumbPlaceholder
            }
        }
        .frame(width: 48, height: 64)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private var resultThumbPlaceholder: some View {
        Rectangle()
            .fill(Color.semantic(.quaternarySystemFill))
            .overlay(Image(systemName: "photo").foregroundStyle(.tertiary))
    }

    // MARK: - 封面网格

    private func gridsSection(_ game: SteamGridDBGameHit) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            #if os(macOS)
            HStack(spacing: 8) {
                Button {
                    goBackToResults()
                } label: {
                    Label(L10n.tr("common.back", lang: language), systemImage: "chevron.backward")
                }
                .appStandardButton()
                .controlSize(.small)
                Spacer(minLength: 8)
                Text(verbatim: game.name)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 8)
                Button {} label: {
                    Label(L10n.tr("common.back", lang: language), systemImage: "chevron.backward")
                }
                .appStandardButton()
                .controlSize(.small)
                .hidden()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            #endif

            if grids.isEmpty {
                if errorMessage == nil {
                    LText(kind.noResultKey)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(grids) { grid in
                            gridCell(grid, gameName: game.name)
                        }
                    }
                    // 分页加载（尺寸过滤查询；heroes/logos 一次全量返回）。
                    if kind.supportsPaging && grids.count < gridTotal {
                        HStack(spacing: 8) {
                            Button {
                                loadMoreGrids()
                            } label: {
                                HStack(spacing: 6) {
                                    if isLoadingMoreGrids {
                                        ProgressView()
                                            .controlSize(.small)
                                    }
                                    Text(verbatim: L10n.tr("cover.loadMore", lang: language))
                                }
                                #if os(iOS)
                                .frame(minHeight: 32)
                                .contentShape(Rectangle())
                                #endif
                            }
                            .appStandardButton()
                            #if os(macOS)
                            .controlSize(.small)
                            #endif
                            .disabled(isLoadingMoreGrids || downloadingGrid != nil)
                            Text(verbatim: "\(grids.count) / \(gridTotal)")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 4)
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                #if os(iOS)
                .contentMargins(.horizontal, 16, for: .scrollContent)
                .contentMargins(.bottom, 16, for: .scrollContent)
                #endif
            }
        }
    }

    /// 网格列布局按类型（表驱动：kind.searchColumnRange；Logo 透明图垫浅灰衬底见 gridCell）。
    private var columns: [GridItem] {
        #if os(macOS)
        [GridItem(.adaptive(minimum: kind.searchColumnRange.lowerBound,
                            maximum: kind.searchColumnRange.upperBound), spacing: 10)]
        #else
        // iOS 去掉 280pt 上限，避免窄屏 1 列横向封面/背景图两侧出现多余留白。
        [GridItem(.adaptive(minimum: kind.searchColumnRange.lowerBound), spacing: 10)]
        #endif
    }

    private func gridCell(_ grid: SteamGridDBGrid, gameName: String) -> some View {
        // 封面格按钮化：按压缩放反馈（原 onTapGesture 无视觉响应）。
        // 浏览用 thumb 缩略图（全尺寸图数百 KB/张，数百张会拖垮带宽），点选下载才取 url 全图；
        // 宽高比用图片真实比例，同时保底 48pt 触控高度防止扁平 Logo 过矮。
        let ratio = CGFloat(grid.width) / max(CGFloat(grid.height), 1)
        return Button {
            download(grid)
        } label: {
            ZStack(alignment: .bottomTrailing) {
                Group {
                    if kind == .logo {
                        // 透明 PNG 垫固定浅灰衬底（纯白衬底上白 logo 隐形；浅灰深浅色下都衬托白/彩色 logo）。
                        AsyncImage(url: grid.thumb.flatMap(URL.init(string:)) ?? URL(string: grid.url)) { phase in
                            switch phase {
                            case .success(let image):
                                image.resizable().scaledToFit()
                            case .failure:
                                Rectangle().fill(Color.semantic(.quaternarySystemFill))
                                    .overlay(Image(systemName: "photo").foregroundStyle(.tertiary))
                            default:
                                Rectangle().fill(Color.semantic(.quaternarySystemFill))
                                    .overlay(ProgressView())
                            }
                        }
                        .aspectRatio(ratio, contentMode: .fit)
                        .padding(6)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Rectangle().fill(Color(red: 0.88, green: 0.88, blue: 0.90)))
                        .overlay(Rectangle().strokeBorder(Color.semantic(.separator), lineWidth: 0.5))
                    } else {
                        AsyncImage(url: grid.thumb.flatMap(URL.init(string:)) ?? URL(string: grid.url)) { phase in
                            switch phase {
                            case .success(let image):
                                image.resizable().scaledToFill()
                            case .failure:
                                Rectangle().fill(Color.semantic(.quaternarySystemFill))
                                    .overlay(Image(systemName: "photo").foregroundStyle(.tertiary))
                            default:
                                Rectangle().fill(Color.semantic(.quaternarySystemFill))
                                    .overlay(ProgressView())
                            }
                        }
                        .aspectRatio(ratio, contentMode: .fit)
                        .frame(minHeight: 48)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))

                if downloadingGrid == grid.id {
                    ProgressView()
                        .tint(.white)
                        .padding(4)
                        .background(.black.opacity(0.5), in: Circle())
                }
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressFeedbackButtonStyle(pressedScale: 0.94))
        .disabled(downloadingGrid == grid.id)
        .accessibilityLabel("\(gameName) \(grid.width)×\(grid.height)")
    }

    // MARK: - 逻辑

    /// 即时搜索（点按钮 / 回车）。
    private func searchNow() {
        scheduleSearch(searchText, debounce: false)
    }

    /// 输入防抖：停止输入约 300ms 后才真正搜索；连发请求只保留最后一个生效。
    private func scheduleSearch(_ newValue: String, debounce: Bool = true) {
        searchTask?.cancel()
        thumbTask?.cancel()
        searchGeneration += 1
        downloadGeneration += 1
        downloadingGrid = nil
        isLoadingMoreGrids = false
        errorMessage = nil
        retryAction = nil
        isLoading = false
        // 改动搜索词说明要重新搜索，退回结果视图
        selectedGame = nil
        grids = []
        let term = newValue.trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty else {
            hasSearched = false
            results = []
            thumbURLs = [:]
            errorMessage = nil
            return
        }
        let gen = searchGeneration
        let task = Task {
            if debounce { try? await Task.sleep(nanoseconds: 300_000_000) }
            guard !Task.isCancelled, gen == searchGeneration else { return }
            await performSearch(term: term, generation: gen)
        }
        searchTask = task
    }

    private func performSearch(term: String, generation: Int) async {
        errorMessage = nil
        retryAction = nil
        isLoading = true
        do {
            let hits = try await client.search(term: term)
            guard generation == searchGeneration else { return }
            isLoading = false
            hasSearched = true
            thumbURLs = [:]
            results = hits
            fetchThumbnails(for: hits)
            // 主结果先渲染（不增加常见路径延迟），后台追加变体查询扩容。
            await appendVariantResults(base: term, generation: generation)
        } catch {
            guard generation == searchGeneration else { return }
            isLoading = false
            // 清掉上一轮结果：失败提示与旧结果同屏会被误认成新关键词的命中。
            results = []
            thumbURLs = [:]
            hasSearched = false
            errorMessage = L10n.tr("artwork.searchFailed", lang: language)
            retryAction = .search
        }
    }

    /// 变体查询扩容：autocomplete 端点单次硬上限 10 条，实测无 limit/分页参数。
    /// 多词查询时按「去尾词 → 首词」各再查一次，按 id 去重后追加（主查询命中优先排序）；
    /// 单词查询无变体，维持 10 条上限。变体失败静默（主结果不受影响）。
    private func appendVariantResults(base: String, generation: Int) async {
        let words = base.split(separator: " ").map(String.init)
        guard words.count >= 2 else { return }
        var variants: [String] = []
        if words.count >= 3 {
            variants.append(words.dropLast().joined(separator: " "))
        }
        variants.append(words[0])
        for variant in variants {
            guard !Task.isCancelled, generation == searchGeneration else { return }
            do {
                let hits = try await client.search(term: variant)
                guard !Task.isCancelled, generation == searchGeneration else { return }
                var appended = false
                for hit in hits where !results.contains(where: { $0.id == hit.id }) {
                    results.append(hit)
                    appended = true
                }
                if appended {
                    fetchThumbnails(for: results)
                }
            } catch {
                // 变体查询失败静默：主结果已足够可用。
            }
        }
    }

    /// 渐进抓取每个搜索结果的第一条封面 URL 作缩略图：按序（依赖 client 的 ~2 次/秒节流），
    /// 每抓到一条就更新一次 UI；最多 15 条，避免大批请求拖慢。搜索代际变化时放弃在途结果。
    private func fetchThumbnails(for hits: [SteamGridDBGameHit]) {
        thumbTask?.cancel()
        let gen = searchGeneration
        thumbTask = Task {
            for hit in hits.prefix(15) {
                if Task.isCancelled || gen != searchGeneration { return }
                if thumbURLs[hit.id] != nil { continue }
                do {
                    let all = try await client.grids(for: hit.id)
                    guard !Task.isCancelled, gen == searchGeneration else { return }
                    if let first = SteamGridDBClient.sorted(all).first {
                        thumbURLs[hit.id] = first.url
                    }
                } catch {
                    // 单个失败静默，保持占位。
                }
            }
        }
    }

    private func loadGrids(for game: SteamGridDBGameHit) {
        searchTask?.cancel()
        thumbTask?.cancel()
        searchGeneration += 1
        downloadGeneration += 1
        let gen = downloadGeneration
        selectedGame = game
        grids = []
        gridTotal = 0
        gridPage = 0
        isLoadingMoreGrids = false
        downloadingGrid = nil
        errorMessage = nil
        retryAction = nil
        isLoading = true
        Task {
            do {
                // kind→端点的唯一分派在 SteamGridDBClient.artworkResults。
                let candidates = try await client.artworkResults(for: game.id, kind: kind)
                guard gen == downloadGeneration else { return }
                grids = candidates
                // gridTotal 必须取服务器 total（全部页数），不能取第 0 页 count——否则
                // `grids.count < gridTotal` 永假，「加载更多」永不出现（2026-09-05 审计实锤）。
                let total = await client.artworkTotal(for: game.id, kind: kind, firstPageCount: candidates.count)
                guard gen == downloadGeneration else { return }
                gridTotal = total
                gridPage = 0
                isLoading = false
            } catch {
                guard gen == downloadGeneration else { return }
                isLoading = false
                errorMessage = L10n.tr("artwork.listFailed", lang: language)
                retryAction = .list(game)
            }
        }
    }

    /// 加载下一页封面(热门游戏数百张,分页渐进浏览)。
    private func loadMoreGrids() {
        guard kind.supportsPaging, !isLoadingMoreGrids, downloadingGrid == nil, grids.count < gridTotal else { return }
        guard let game = selectedGame else { return }
        isLoadingMoreGrids = true
        errorMessage = nil
        retryAction = nil
        let gen = downloadGeneration
        let nextPage = gridPage + 1
        Task {
            do {
                guard let page = try await client.artworkPage(for: game.id, kind: kind, page: nextPage) else {
                    if gen == downloadGeneration { isLoadingMoreGrids = false }
                    return // 不分页的类型不会走到这里（supportsPaging 已挡）。
                }
                guard gen == downloadGeneration else { return }
                grids.append(contentsOf: page.grids)
                gridPage = nextPage
                isLoadingMoreGrids = false
            } catch {
                guard gen == downloadGeneration else { return }
                isLoadingMoreGrids = false
                errorMessage = L10n.tr("artwork.listFailed", lang: language)
                retryAction = .page
            }
        }
    }

    private func download(_ grid: SteamGridDBGrid) {
        guard downloadingGrid != grid.id else { return }
        downloadingGrid = grid.id
        isLoadingMoreGrids = false
        errorMessage = nil
        retryAction = nil
        downloadGeneration += 1
        let gen = downloadGeneration
        Task {
            do {
                let data = try await client.fetchImage(urlString: grid.url)
                guard gen == downloadGeneration else { return }
                downloadingGrid = nil
                imageData = data
                // 停止在途搜索/缩略图请求：面板即将关闭，避免其在后台空跑。
                searchTask?.cancel()
                thumbTask?.cancel()
                dismiss()
            } catch {
                guard gen == downloadGeneration else { return }
                downloadingGrid = nil
                errorMessage = L10n.tr("artwork.imageFailed", lang: language)
                retryAction = .download(grid)
            }
        }
    }

    private func retry() {
        switch retryAction {
        case .search: searchNow()
        case .list(let game): loadGrids(for: game)
        case .download(let grid): download(grid)
        case .page: loadMoreGrids()
        case nil: break
        }
    }
}
