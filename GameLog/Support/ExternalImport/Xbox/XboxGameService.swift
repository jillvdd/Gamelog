import Foundation

/// 拉取并解析 Xbox Live 的已玩游戏列表（经 OpenXBL），产出 provider 无关的 `ExternalGameRecordDTO`。
///
/// 职责边界与 `PSNGameService` / `NintendoPlayHistoryClient` 完全一致：**只做「取回来 + 解析」**，
/// 不碰 SwiftData、不判断要不要建库。入库策略（幂等、墓碑、匹配）全在 `ImportCoordinator`。
///
/// ⚠️ 端点是**第三方中转发来的、且没有公开文档**（见 `XboxAPI` 文件头）。
/// 解析一律宽松。
///
/// ## 两次请求，不是一个
///
/// 游玩记录（`/v2/titles`，一次给全 330 条）与**游玩时长**在两个端点上，而时长只能**批量 POST**
/// 问（逐游戏 GET 要 330 次请求，免费档 150 次/小时，那是可行性问题不是耐心问题）。
/// 所以这里编排两次调用，把结果合成一份 DTO 列表 —— 编排收在本服务内，
/// 是因为「怎么分批问」是这个 provider 的实现细节，不该漏到同步驱动里。
struct XboxGameService {
    private let http: ExternalHTTPClient
    private let auth: XboxAuthService
    /// 要查的 xuid。**不传 `"me"`**：入库的唯一键需要真实 ID。
    private let xuid: String
    /// 影响标题语言的 `Accept-Language`。**实测生效**：同一批 330 条标题里
    /// zh-CN 与 en-US 有 115 条不同、en-US 与 ja-JP 有 127 条不同（2026-09-17）。
    private let acceptLanguage: String?

    init(auth: XboxAuthService, xuid: String, acceptLanguage: String? = nil,
         http: ExternalHTTPClient? = nil) {
        self.auth = auth
        self.xuid = xuid
        self.acceptLanguage = acceptLanguage
        self.http = http ?? ExternalHTTPClient(
            defaultHeaders: ["Accept": "application/json"],
            timeout: XboxAPI.timeout)
    }

    /// 一次取数的结果。
    struct Fetched {
        var records: [ExternalGameRecordDTO]
        var titlesComplete: Bool
        /// **时长那一路没取到**（游玩记录本身是拿到的）。
        ///
        /// 单独立一个标志而不是让整次同步失败，与 PSN 侧对奖杯的处理同一条理由：
        /// 为一条辅助数据把 330 条游玩记录一起丢掉是更糟的结果。但**必须说出来** ——
        /// 不说的话用户看到的是满屏「—」，会以为 Xbox 根本不给时长（其实是这次没取到）。
        var playtimeUnavailable: Bool
    }

    // MARK: - 取数据

    func fetch() async throws -> Fetched {
        let apiKey = try await auth.apiKey()

        let titles = try await fetchTitles(apiKey: apiKey)
        let titleIds = titles.compactMap { Self.usableTitleId($0) }

        // 时长取失败**不牵连整次同步**（见 `Fetched.playtimeUnavailable`）。
        // 空字典 = 一条时长都没有，界面显示「—」—— 与「来源不提供」长得一样，
        // 所以那个标志必须一路传到回执里。
        var minutes: [String: Int] = [:]
        var checked = Set<String>()
        for start in stride(from: 0, to: titleIds.count, by: XboxAPI.statsBatchSize) {
            let batch = Array(titleIds[start..<min(start + XboxAPI.statsBatchSize, titleIds.count)])
            do {
                minutes.merge(try await fetchMinutes(titleIds: batch, apiKey: apiKey)) { _, new in new }
                checked.formUnion(batch)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                break
            }
        }
        let playtimeUnavailable = !Set(titleIds).isSubset(of: checked)

        return Fetched(
            records: Self.records(from: titles, minutes: minutes,
                                  fallbackPlatform: AccountProvider.xbox.fallbackPlatform,
                                  playtimeFetched: !playtimeUnavailable, checkedTitleIds: checked),
            titlesComplete: titleIds.count == titles.count,
            playtimeUnavailable: playtimeUnavailable)
    }

    private func fetchTitles(apiKey: String) async throws -> [XboxAPI.TitleEntry] {
        let response = try await http.send(
            method: "GET",
            url: try XboxAPI.url(XboxAPI.titlesEndpoint),
            headers: XboxAPI.headers(apiKey: apiKey, acceptLanguage: acceptLanguage))
        let content = try XboxAPI.decode(XboxAPI.TitlesResponse.self, from: response.data)
        guard let titles = content.titles else { throw ExternalAPIError.apiChanged("missing titles") }
        return titles
    }

    // MARK: - 游玩时长（批量）

    /// 分批问时长，返回 `titleId → 分钟`。
    ///
    /// **只收服务端真的回了 `value` 的那些**：请求里给了的 titleId 若没回、或回了但没有
    /// `value` 键，就是「这条没有时长数据」（实测确认过：把没回的单独再问一次仍然不回，
    /// 所以不是响应条数上限）。落进字典之外 = 那条记录的 `playedSeconds` 是 nil，
    /// **不补 0** —— 「没玩过」与「来源不提供」在界面上必须长得不一样。
    private func fetchMinutes(titleIds: [String], apiKey: String) async throws -> [String: Int] {
        var out: [String: Int] = [:]
        let body = XboxAPI.PlayerStatsRequest(
            xuids: [xuid],
            stats: titleIds.map { .init(name: Self.minutesPlayedStat, titleId: $0) })
        let encoded: Data
        do {
            encoded = try JSONEncoder().encode(body)
        } catch {
            throw ExternalAPIError.internalFailure("failed to encode xbl stats request")
        }

        let response = try await http.send(
            method: "POST",
            url: try XboxAPI.url(XboxAPI.playerStatsEndpoint),
            headers: XboxAPI.headers(apiKey: apiKey),
            body: encoded,
            contentType: "application/json")
        let content = try XboxAPI.decode(XboxAPI.PlayerStatsResponse.self, from: response.data)

        guard let collections = content.statlistscollection else { throw ExternalAPIError.apiChanged("missing statlistscollection") }
        for collection in collections {
            guard let stats = collection.stats else { throw ExternalAPIError.apiChanged("missing stats") }
            for stat in stats {
                guard stat.name == Self.minutesPlayedStat,
                      let titleId = stat.titleid,
                      let minutes = stat.value?.value else { continue }
                out[titleId] = minutes
            }
        }
        return out
    }

    /// 统计项名。**实测就是这个字面量**（响应里原样回显），不是猜的。
    private static let minutesPlayedStat = "MinutesPlayed"

    // MARK: - 解析

    /// 这条条目能不能变成一条记录；能就返回它的 titleId。
    ///
    /// 与 PSN 侧同名函数同一条纪律：**翻页/批量与解析必须用同一个判定** ——
    /// 两边判得不一样的话，「有 titleId 的有几条」就会被数错。
    static func usableTitleId(_ entry: XboxAPI.TitleEntry) -> String? {
        guard let titleId = entry.titleId?.trimmingCharacters(in: .whitespacesAndNewlines),
              !titleId.isEmpty,
              let name = entry.name?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty else { return nil }
        return titleId
    }

    /// `titles[]` → DTO。**一条 titleId 对应一条 DTO。**
    ///
    /// ⚠️ `conceptId` **留 nil**。Xbox 侧有一个 `modernTitleId`，从命名上像是
    /// 「跨世代共用的商品 ID」（PSN 的 `concept.id` 的对位物），但**它的语义没有实测确认过**
    /// —— 而 `conceptId` 是 `GameLinker` 自动把两条记录并到同一个游戏的依据，
    /// 猜错会静默合并两个不同的游戏。所以先不填，等能验证时再说（§63 待验证项）。
    ///
    /// ⚠️ `playCount` 恒为 nil：来源不给这个字段（不是解析失败）。
    ///
    /// - Parameter playtimeFetched: **这一轮的时长取数成功了**（`!playtimeUnavailable`）。
    ///   它是「跳过 PC 记录」的**第三道闸门，且必须有** —— 失败时所有 `playedSeconds` 都是 nil，
    ///   与「时长真的是 0」在库里长得一模一样。少了这道门，一次网络抖动就会把用户
    ///   整个 PC 端的库当成「没玩过」删掉。**没取到时长 → 这一轮的判决是 `.unknown`**
    ///   （库里已有的判决原样保留，既不清也不写，见 `ExternalSkipVerdict`）。
    ///
    ///   参数**刻意不给默认值**：这道门是安全判据，不是可选配置，加默认值等于让下一个
    ///   调用点可以在不自知的情况下把它关掉。
    static func records(from titles: [XboxAPI.TitleEntry],
                        minutes: [String: Int],
                        fallbackPlatform: String,
                        playtimeFetched: Bool, checkedTitleIds: Set<String> = []) -> [ExternalGameRecordDTO] {
        let records = titles.compactMap { entry -> ExternalGameRecordDTO? in
            guard let titleId = Self.usableTitleId(entry),
                  let titleName = entry.name?
                      .trimmingCharacters(in: .whitespacesAndNewlines),
                  !titleName.isEmpty else { return nil }

            // 「这条要不要」的判决 —— **三条件同时成立**（用户 2026-09-18 拍板的判据）：
            // ① 设备里一台主机都没有（只有 `PC` / `Win32`）；② 游玩时长是 0；③ 这一轮取数成功。
            //
            // ⚠️ 判据**不是**「平台 == PC」：真库里有 41 个条目带 PC 底色，其中
            // `FINAL FANTASY XV WINDOWS EDITION`（53h）与 `Halo: 士官長合輯`（234h）
            // 的 `devices` 也只有 PC —— 用户明确说了那两个他就是在 Xbox 上玩的。
            // 只有「PC-only 且一分钟都没玩过」才是「他不用 Windows 玩游戏」这条事实的表述。
            //
            // ⚠️ 判决结果**必须落进 DTO、再落盘**（见 `ExternalSkipReason`）：`playedSeconds == nil`
            // 与「取数失败」在库里分不开，事后重算会把那一轮没取到时长的记录误判成跳过。
            // 三条判据合完是**三态**：取数失败 → `.unknown`（库里已有的判决一个字不动），
            // 取数成功 → `.decided(原因或 nil)`。
            let playedMinutes = minutes[titleId] ?? 0
            let skipVerdict: ExternalSkipVerdict = (playtimeFetched || checkedTitleIds.contains(titleId))
                ? .decided(playedMinutes == 0 && XboxAPI.isPCOnly(devices: entry.devices)
                           ? .xboxPCWithoutPlaytime : nil)
                : .unknown

            return ExternalGameRecordDTO(
                titleId: titleId,
                titleName: titleName,
                platform: XboxAPI.platform(forMediaItemType: entry.mediaItemType,
                                           devices: entry.devices) ?? fallbackPlatform,
                platformRaw: XboxAPI.platformRaw(forDevices: entry.devices),
                skipVerdict: skipVerdict,
                // 来源不给首次游玩时间（实测 330 条里一个字都没有）—— 留 nil，**不编**。
                firstPlayedAt: nil,
                lastPlayedAt: XboxAPI.parseTimestamp(entry.titleHistory?.lastTimePlayed),
                // 来源给的是**整分钟**，统一换算成秒（与 Nintendo 的 `totalPlayedMinutes` 同一处理）。
                playedSeconds: minutes[titleId].map { $0 * 60 },
                // 成就与 Gamerscore 走**自己的**字段，不是 `trophies`：那是 PSN 的奖杯体系，
                // 两个东西的计数口径完全不同（奖杯分级 vs 成就点数），不能互相折算。
                // 四项都缺 → `AchievementProgress.init?` 返回 nil（= 这条没有成就数据）。
                achievements: AchievementProgress(earned: entry.achievement?.currentAchievements,
                                                  total: entry.achievement?.totalAchievements,
                                                  gamerscoreEarned: entry.achievement?.currentGamerscore,
                                                  gamerscoreTotal: entry.achievement?.totalGamerscore),
                imageURLString: XboxAPI.secureImageURL(entry.displayImage))
        }
        return ExternalGameRecordDTO.sortedByRecency(records)
    }

    /// 最近玩过的排前面，其次按时长 —— 与 Nintendo / PSN 同一套排序，输出稳定可断言。
    ///
    /// 实体在 `ExternalGameRecordDTO.sortedByRecency`（三个 provider 共用一处）。
    /// 这里只留 provider 侧的入口名。
    static func sortedByRecency(_ records: [ExternalGameRecordDTO]) -> [ExternalGameRecordDTO] {
        ExternalGameRecordDTO.sortedByRecency(records)
    }
}
