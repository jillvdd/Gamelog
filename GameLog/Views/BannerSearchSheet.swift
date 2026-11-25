import SwiftUI

/// 主页横幅背景图搜索面板（beta 2.8）：SteamGridDB 按名字搜游戏 → 选游戏 →
/// 列出该游戏的 **hero + 342×482 + 660×930** 背景候选 → 点一张下载 → 弹 `BannerCropSheet`
/// 小窗自行裁切要作为背景的区域 → 保存为横幅背景并关闭。
struct BannerSearchSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguageCode) private var language
    @ObservedObject private var artworkCredentials = ArtworkCredentials.shared
    private var apiKey: String { artworkCredentials.value }

    @State private var searchText = ""
    @State private var results: [SteamGridDBGameHit] = []
    @State private var selectedGame: SteamGridDBGameHit?
    @State private var candidates: [SteamGridDBGrid] = []
    @State private var isLoading = false
    @State private var downloadingURL: String?
    private enum RetryAction {
        case search, list(SteamGridDBGameHit), download(SteamGridDBGrid)
    }
    @State private var retryAction: RetryAction?
    @State private var errorMessage: String?
    @State private var hasSearched = false
    @State private var generation = 0
    @State private var searchTask: Task<Void, Never>?
    /// 选中的候选图（下载后进裁切小窗；nil = 无）。
    @State private var pendingCrop: AppImage?

    private var client: SteamGridDBClient { SteamGridDBClient(apiKey: apiKey) }

    var body: some View {
        VStack(spacing: 12) {
            #if os(macOS)
            HStack {
                LText("cover.titleHero")
                    .font(.headline)
                Spacer()
                Button(L10n.tr("cover.close", lang: language)) {
                    closeSheet()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16)
            #endif

            BorderedTextField(text: $searchText, placeholder: L10n.tr("library.search", lang: language), onSubmit: { searchNow() })
                .onChange(of: searchText) { _, newValue in
                    scheduleSearch(newValue)
                }
                .padding(.horizontal, 16)

            if let errorMessage {
                HStack {
                    Text(verbatim: errorMessage)
                        .font(.callout)
                        .foregroundStyle(.red)
                    Button(L10n.tr("common.retry", lang: language)) { retry() }
                }
                .padding(.horizontal, 16)
            }

            if isLoading {
                Spacer()
                ProgressView()
                Spacer()
            } else if let selectedGame {
                candidatesSection(selectedGame)
                    .padding(.horizontal, 16)
            } else if hasSearched {
                if results.isEmpty {
                    LText("library.noResult")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.horizontal, 16)
                } else {
                    resultsList
                }
            } else {
                Spacer(minLength: 0)
            }
        }
        #if os(macOS)
        .padding(.vertical, 16)
        .frame(width: 640, height: 520, alignment: .top)
        #else
        .padding(.top, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .navigationTitle(L10n.tr("cover.titleHero", lang: language))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(L10n.tr("common.cancel", lang: language)) {
                    closeSheet()
                }
            }
        }
        #endif
        .onDisappear {
            generation += 1
            searchTask?.cancel()
        }
        .sheet(isPresented: Binding(
            get: { pendingCrop != nil },
            set: { if !$0 { pendingCrop = nil } }
        )) {
            if let image = pendingCrop {
                BannerCropSheet(
                    sourceImage: image,
                    onCancel: { pendingCrop = nil },
                    onConfirm: { cropped in
                        pendingCrop = nil
                        if let data = cropped.pngData() {
                            do { try UserCustomization.saveBannerBackgroundPNG(data) } catch { AppErrors.shared.report(error) }
                        }
                        generation += 1
                        searchTask?.cancel()
                        dismiss()
                    }
                )
            }
        }
    }

    private func closeSheet() {
        generation += 1
        searchTask?.cancel()
        pendingCrop = nil
        dismiss()
    }

    // MARK: - 搜索结果（名 + 类型）

    private var resultsList: some View {
        List(results) { hit in
            Button {
                loadCandidates(for: hit)
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading) {
                        Text(verbatim: hit.name)
                        if let types = hit.types, !types.isEmpty {
                            Text(verbatim: types.joined(separator: " / "))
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
            .buttonStyle(PressFeedbackButtonStyle(pressedOpacity: 0.55))
        }
        .listStyle(.plain)
    }

    // MARK: - 背景候选（hero / 342×482 / 660×930，混排网格）

    private func candidatesSection(_ game: SteamGridDBGameHit) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button {
                    generation += 1
                    downloadingURL = nil
                    selectedGame = nil
                    candidates = []
                    errorMessage = nil
                    retryAction = nil
                } label: {
                    LText("common.back")
                        .font(.callout)
                        .foregroundStyle(Color.accentColor)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressFeedbackButtonStyle())
                Spacer()
                Text(verbatim: game.name)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
            }

            if candidates.isEmpty {
                if errorMessage == nil {
                    Spacer()
                    LText("cover.noHero")
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 10)], spacing: 10) {
                        ForEach(candidates) { grid in
                            candidateCell(grid)
                        }
                    }
                    .padding(.bottom, 16)
                }
            }
        }
    }

    private func candidateCell(_ grid: SteamGridDBGrid) -> some View {
        let ratio = CGFloat(grid.width) / max(CGFloat(grid.height), 1)
        return Button {
            download(grid)
        } label: {
            ZStack(alignment: .bottomTrailing) {
                Color.clear
                    .aspectRatio(ratio, contentMode: .fit)
                    .overlay {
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
                    }
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 6))

                if downloadingURL == grid.url {
                    ProgressView()
                        .padding(4)
                        .background(.black.opacity(0.5), in: Circle())
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressFeedbackButtonStyle(pressedScale: 0.94))
    }

    // MARK: - 逻辑（防抖即时搜索 + 代际守卫）

    private func searchNow() {
        scheduleSearch(searchText, debounce: false)
    }

    private func scheduleSearch(_ newValue: String, debounce: Bool = true) {
        searchTask?.cancel()
        generation += 1
        downloadingURL = nil
        errorMessage = nil
        retryAction = nil
        isLoading = false
        selectedGame = nil
        candidates = []
        let term = newValue.trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty else {
            hasSearched = false
            results = []
            errorMessage = nil
            return
        }
        let gen = generation
        let task = Task {
            if debounce { try? await Task.sleep(nanoseconds: 300_000_000) }
            guard !Task.isCancelled, gen == generation else { return }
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
            guard generation == self.generation else { return }
            isLoading = false
            hasSearched = true
            results = hits
        } catch {
            guard generation == self.generation else { return }
            isLoading = false
            results = []
            hasSearched = false
            errorMessage = L10n.tr("artwork.searchFailed", lang: language)
            retryAction = .search
        }
    }

    private func loadCandidates(for game: SteamGridDBGameHit) {
        searchTask?.cancel()
        generation += 1
        let gen = generation
        selectedGame = game
        candidates = []
        downloadingURL = nil
        errorMessage = nil
        retryAction = nil
        isLoading = true
        Task {
            do {
                let list = try await client.bannerCandidates(for: game.id)
                guard gen == generation else { return }
                candidates = SteamGridDBClient.sorted(list)
                isLoading = false
            } catch {
                guard gen == generation else { return }
                isLoading = false
                errorMessage = L10n.tr("artwork.listFailed", lang: language)
                retryAction = .list(game)
            }
        }
    }

    /// 下载选中图 → 进裁切小窗（不直接存：让用户自选背景区域，裁完比例才与横幅一致）。
    private func download(_ grid: SteamGridDBGrid) {
        downloadingURL = grid.url
        errorMessage = nil
        retryAction = nil
        generation += 1
        let gen = generation
        Task {
            do {
                let data = try await client.fetchImage(urlString: grid.url)
                guard gen == generation else { return }
                downloadingURL = nil
                guard let image = AppImage(data: data) else {
                    errorMessage = L10n.tr("artwork.imageFailed", lang: language)
                    retryAction = .download(grid)
                    return
                }
                pendingCrop = image
            } catch {
                guard gen == generation else { return }
                downloadingURL = nil
                errorMessage = L10n.tr("artwork.imageFailed", lang: language)
                retryAction = .download(grid)
            }
        }
    }

    private func retry() {
        switch retryAction {
        case .search: searchNow()
        case .list(let game): loadCandidates(for: game)
        case .download(let grid): download(grid)
        case nil: break
        }
    }
}
