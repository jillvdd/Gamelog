import CryptoKit
import Foundation
import SwiftData

// MARK: - 备份 DTO

struct BackupDTO: Codable {
    var history: TransferHistory? = nil
    var version: Int
    var exportedAt: Date
    var groups: [GroupDTO]
    /// 绑定的外部账号（**只有元数据，凭证一律不进备份**）。
    /// 旧版备份缺此字段 → nil，导入时保持现状。
    ///
    /// 为什么非要把账号放进备份：`localId` 是凭证在 Keychain 里的挂接键
    /// （`AccountCredentialStore.owner = "<provider>.<localId>"`）。整库替换把账号行抹掉之后，
    /// 钥匙串里那条 session token 就成了无主孤儿 —— 用户只能重新登录一次 Nintendo/PSN/Xbox。
    /// 2026-10-02 事故即此：store 被换成空库 → 自动备份救回 591 款游戏，账号却全没了。
    var accounts: [LinkedAccountDTO]?
    var games: [GameDTO]
    /// 来源记录（绑定 + 抓取数据）。旧版备份缺此字段 → nil，导入时保持现状。
    ///
    /// 为什么记录要进备份（2026-10-02 事故的第二道缺口，与账号段同源）：整库替换会先把
    /// 账号行删掉 → `.cascade` 把名下全部记录一起删；而**重新同步恢复不了绑定** ——
    /// 匹配线索（`conceptId` / 已存在记录的同名字段）本来就取自「已经绑上的记录」，
    /// 记录没了线索也就没了。用户重新绑定账号后 668 条记录与条目的绑定断掉的根因即此。
    /// 记录里同时带着抓取到的来源数据（时长/奖杯/成就/游玩时间），恢复后无需等一次同步。
    var records: [ExternalRecordDTO]?
    /// 三项自定义（旧版备份无此字段 → nil，导入时保持现状）。
    var username: String?
    var avatarBase64: String?
    var iconBase64: String?
    /// 主页横幅（旧版备份缺字段 → nil，导入时保持现状）。
    var bannerTitle: String?
    var bannerSubtitle: String?
    var bannerBackgroundBase64: String?
    /// 业务与内容级偏好（19 项，旧版备份缺字段 → nil，导入时保持现状）。
    var preferences: BackupPreferences? = nil
}

struct GroupDTO: Codable, Sendable {
    var localId: UUID? = nil
    var name: String
    /// 分组评价。旧版备份缺字段 → nil，导入时保持现状。
    var review: String?
    var createdAt: Date? = nil
}

/// 一个绑定账号的可恢复部分。
///
/// **刻意不含**：
/// - 凭证（session token / NPSSO / OpenXBL key）—— 从来只进 Keychain，见 `KeychainStore` 红线。
/// - `country` / `birthday` —— 任天堂 `users/me` 给的个人信息，下次同步原地取回，
///   没必要抄进一份能被 AirDrop 出去的明文 JSON。
/// - `lastSyncAt` / `lastSyncRecordCount` / `credentialStateRaw` / `credentialExpiresAt` ——
///   都是「上次同步的时刻」类快照值，恢复后必然失真；凭证是否可用改由首次同步时的
///   `AccountCredentialStore.refreshCredentialState` 实测判定。
/// - `suppressedTitleIds` —— 已废弃字段（见 `LinkedAccount.suppressedTitleIds`）。
struct LinkedAccountDTO: Codable, Sendable {
    /// 本机稳定 UUID = Keychain 条目挂接键，**必须原样往返**，否则凭证失联。
    var localId: UUID
    var providerRaw: String
    var externalAccountId: String
    var displayName: String
    var avatarURLString: String?
    /// 用户选的标题语言（`ExternalTitleLocale.rawValue`，空串 = 跟随 App）。
    var titleLocaleRaw: String?
    /// 上次实际用于取数的 locale（诊断用；下次同步刷新）。
    var sourceLocale: String?
    var autoSyncEnabled: Bool?
    var linkedAt: Date?
}

/// 一条来源记录（绑定 + 抓取到的来源数据）的可恢复部分。
///
/// **绑定键的设计**（2026-10-02 决策①）：`gameLocalId` → `GameDTO.localId`（本机稳定 UUID）。
/// 不用 `persistentModelID`（整库替换后全部重编）、不用「归一化游戏名」（同名游戏有歧义）、
/// 不用 titleId（那是来源侧的去重键，本来就不唯一对应一个游戏）。账号侧解析用
/// `(providerRaw, externalAccountId)` 两个来源侧事实 —— 在库里创建后即不变，
/// 且账号段允许缺省（保持现状）时仍然解析得到。
///
/// **字段白名单 = 记录模型里全部用户可见 + 影响行为的字段**（对齐 `LinkedAccountDTO` 的纪律）：
/// - 不抄 `matchStateRaw` / `hasBeenLinked` —— 已废弃字段（见模型内注释），不读写。
/// - `skipReasonRaw` 抄（规则判决是行为判据）；体验版/试玩版那两个派生 case 不抄
///   （由 `versionTypeRaw` 派生，同一事实不存两处）。
/// - 时刻类快照抄（`firstSeenAt`/`lastSeenAt`/`presentInLastSync`）：它们是**来源侧事实**
///   （「这条还在不在来源响应里」），不是本机状态，恢复后仍然为真。
struct ExternalRecordDTO: Codable, Sendable {
    var providerRaw: String
    var externalAccountId: String
    var titleId: String
    var conceptId: String?
    var titleName: String
    var platform: String
    var platformRaw: String?
    var versionTypeRaw: String
    /// 规则判决落库值（只有 `xboxPCWithoutPlaytime` 一档；nil = 没被规则跳过）。
    var skipReasonRaw: String?
    var firstPlayedAt: Date?
    var lastPlayedAt: Date?
    var playedSeconds: Int?
    var playCount: Int?
    /// 奖杯/成就进度按值类型整体往返（模型侧唯一读写口，见 `ExternalGameRecord.trophies`）。
    var trophies: TrophyProgress?
    var achievements: AchievementProgress?
    var imageURLString: String?
    var firstSeenAt: Date?
    var lastSeenAt: Date?
    var presentInLastSync: Bool?
    var isIgnored: Bool?
    /// 绑定的库条目（`GameDTO.localId`）；nil = 未绑定（保持未绑定）。
    var gameLocalId: UUID?
}

struct GameDTO: Codable {
    var name: String
    /// 多语言名（旧版备份缺字段 → nil）。
    var nameZh: String?
    var nameJa: String?
    var aliases: [String]
    /// 游戏主平台（旧版备份缺字段 → nil，导入默认空）。
    var platform: String?
    var releaseDate: Date?
    /// 厂商/发行商/游戏类型（旧版备份缺字段 → nil，导入保持现状）。
    var developer: String?
    var publisher: String?
    var genre: String?
    var coverBase64: String?
    /// 1:1 方形封面/横向封面/背景图/Logo（旧版备份缺字段 → nil，导入保持现状）。
    var squareBase64: String?
    var landscapeBase64: String?
    var heroBase64: String?
    var logoBase64: String?
    /// Logo 横幅展示三档（旧版备份缺字段 → nil，导入保持默认档）。
    var logoSizeRaw: String?
    var logoVerticalRaw: String?
    var logoHorizontalRaw: String?
    var reviewTitle: String
    var reviewBody: String
    var groupLocalIds: [UUID]? = nil
    var groupNames: [String]
    var completions: [CompletionDTO]
    /// 持有记录（收藏家模式；旧版备份缺字段 → nil，导入保持现状）。
    var copies: [CopyDTO]?
    /// 状态机状态（旧版备份缺字段 → nil，导入默认已通关）。
    var status: String?
    /// 我的最爱（旧版备份缺字段 → nil，导入保持未收藏）。
    var isFavorite: Bool?
    /// 创建/最近编辑时间（旧版备份缺字段 → nil，导入回落 .now）。
    /// 备份往返不保时间戳的话，导入后 @Query(sort: \Game.createdAt) 顺序漂移、
    /// 「最近编辑」排序失真（2026-09-05 审计）。
    var createdAt: Date?
    var updatedAt: Date?
    /// 本机稳定条目 ID：**记录绑定（`ExternalRecordDTO.gameLocalId`）挂接它**
    /// （旧版备份缺字段 → nil，导入补新 UUID）。理由见 `Game.localId`。
    var localId: UUID?
    /// 是否外部账号导入自动建库（旧版备份缺字段 → nil，导入默认 false）。
    /// 不进备份的话，恢复后「清空该账号的导入数据」再也认不出哪些是同步替用户建的
    ///（`ExternalAccountBinder.purgeImportedData` 的来路标记，2026-09-05 起就漏了）。
    var isAutoCreated: Bool?
    /// 版本类型 raw（`GameVersion`；旧版备份缺字段 → nil，导入无标记）。
    /// 不进备份的话，恢复后试玩版标记静默消失（体验版白名单的判定依赖它）。
    var versionTypeRaw: String?
    /// v2 归档内容寻址媒体哈希（v1 JSON 为 nil，不影响旧备份解码）。
    var coverHash: String? = nil
    var squareHash: String? = nil
    var landscapeHash: String? = nil
    var heroHash: String? = nil
    var logoHash: String? = nil
}

/// 一条持有记录（版本 + 数量 + 按原顺序保存的照片 base64 + 藏品档案全字段）。
/// 旧版备份缺字段 → 全部 Optional，导入时用默认值兜底，不覆盖现状（§24 不变量）。
struct CopyDTO: Codable {
    var localId: UUID? = nil
    var version: String
    var count: Int
    var images: [String]
    // 藏品档案（旧备份缺字段 → nil）。
    var mediaRaw: String?
    var regionalRaw: String?
    var conditionRaw: String?
    var acquisitionRaw: String?
    var platform: String?
    var priceZh: Double?
    var priceJa: Double?
    var priceEn: Double?
    var estValueZh: Double?
    var estValueJa: Double?
    var estValueEn: Double?
    var purchaseDate: Date?
    var notes: String?
    var createdAt: Date? = nil
    /// v2 归档内容寻址图片哈希（v1 JSON 为 nil）。
    var imageHashes: [String]? = nil
}

struct CompletionDTO: Codable {
    var localId: UUID? = nil
    var platform: String
    /// 通关日期。nil = 无（None）。旧版备份有日期，照常兼容。
    var date: Date?
    var degree: String
    var playtime: Double?
    var notes: String
    var scoreGameplay: Double?
    var scoreDesign: Double?
    var scoreStory: Double?
    var scoreArt: Double?
    var scoreMusic: Double?
    var scorePerformance: Double?
    var createdAt: Date? = nil
}

// MARK: - 导出 / 导入

/// 把整个库序列化成单个 JSON 文件（封面以 base64 内嵌），可整体导回。
enum BackupManager {

    /// 导出：所有游戏 + 分组 + 绑定账号 + 来源记录 → JSON。
    /// 字段映射唯一入口 = GameDTO(from:) / LinkedAccountDTO(from:) / ExternalRecordDTO(from:)
    ///（Support/Game+Backup.swift）。
    static func encode(games: [Game], groups: [GameGroup],
                       accounts: [LinkedAccount] = [],
                       records: [ExternalGameRecord] = []) throws -> Data {
        let customization = UserCustomization.encodedCustomization()
        let context = games.first?.modelContext ?? groups.first?.modelContext
            ?? accounts.first?.modelContext ?? records.first?.modelContext
        let dto = BackupDTO(
            history: try context.flatMap { try TransferHistory.load(in: $0) },
            version: 1,
            exportedAt: .now,
            groups: groups.map { GroupDTO(localId: $0.localId, name: $0.name, review: $0.review, createdAt: $0.createdAt) },
            accounts: accounts.map { LinkedAccountDTO(from: $0) },
            games: try games.map { try GameDTO(from: $0) },
            records: records.map { ExternalRecordDTO(from: $0) },
            username: customization.username,
            avatarBase64: customization.avatarBase64,
            iconBase64: customization.iconBase64,
            bannerTitle: customization.bannerTitle,
            bannerSubtitle: customization.bannerSubtitle,
            bannerBackgroundBase64: customization.bannerBackgroundBase64,
            preferences: UserCustomization.capturePreferences()
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(dto)
    }

    /// 导入：清空现有数据，按 JSON 重建。
    /// 兼容入口：行为与旧实现一致（decode → 定制回写 → apply → 清缓存 → 广播），
    /// 供 DataSmokeTest 与过渡期调用方使用；新异步导入链走 decode + apply（见下）。
    static func decodeAndReplace(_ data: Data, into context: ModelContext) throws {
        let dto = try decode(data)

        // 自定义项：写序不变量（文件先、用户名最后）在 UserCustomization.applyCustomization 内。
        try UserCustomization.applyCustomization(
            username: dto.username,
            avatarBase64: dto.avatarBase64,
            iconBase64: dto.iconBase64,
            bannerTitle: dto.bannerTitle,
            bannerSubtitle: dto.bannerSubtitle,
            bannerBackgroundBase64: dto.bannerBackgroundBase64
        )
        UserCustomization.applyPreferences(dto.preferences)

        try apply(dto, into: context)

        // 全库重建：解码缓存按 persistentModelID 做 key，全部失效（旧 ID 的旧图不再命中）。
        ImageDecodeCache.bump()
        // 广播整库替换：导航栈里的旧 Game/Group 引用已全部 detached，持有方（iOS selectedGame、
        // macOS path、轮播 spotlight 等）收到后重置，防悬空访问 SwiftData fatal。
        NotificationCenter.default.post(name: UserCustomization.libraryReplacedNotification, object: nil)
    }

    /// 纯解码：JSON → BackupDTO（无副作用，可在后台线程调用）。
    static func decode(_ data: Data) throws -> BackupDTO {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var dto = try decoder.decode(BackupDTO.self, from: data)
        guard dto.version == 1 else { throw BackupValidation.fail("version") }
        for game in dto.games { try BackupValidation.game(game) }
        var identities = TransferIdentity(scope: MediaStore.sha256Hex(data))
        identities.normalize(&dto.groups)
        for i in dto.games.indices { try identities.normalize(&dto.games[i]) }
        return dto
    }

    /// 按 DTO 重建全库：清空现有 + 逐游戏重建（不含定制回写/清缓存/广播——
    /// 新定序要求这三者在 DB 落盘成功后由调用方在主线程执行，见 AutoBackup.importBackup）。
    /// 不 save（批量路径由 BackupImporter.applyDTO 收尾 save，语义与历史一致）。
    /// - Parameters:
    ///   - onProgress: 已处理游戏数/总数回调（约每 50 个游戏一次 + 末尾一次），nil = 不上报。
    static func apply(_ dto: BackupDTO, into context: ModelContext,
                      onProgress: ((Int, Int) -> Void)? = nil) throws {
        let session = try beginReplace(groups: dto.groups, into: context, batching: false, history: dto.history)
        try session.applyAccounts(dto.accounts)
        let total = dto.games.count
        for (index, gameDTO) in dto.games.enumerated() {
            // 进度上报（后台导入链用；每 50 个游戏一次 + 末尾一次，主线程节流见调用方）。
            if let onProgress, index % 50 == 0 || index + 1 == total {
                onProgress(index + 1, total)
            }
            try session.applyGame(gameDTO)
        }
        // 记录段在游戏段之后应用：绑定按 `gameLocalId` 查 `applyGame` 建好的映射。
        try session.applyRecords(dto.records)
    }

    /// 增量替换入口：清空现有 + 分组重建。整库替换（bulk / 流式）两条路径共用，防口径漂移。
    /// `batching` = 流式路径专用：每 25 款 save + reset，压住驻留内存
    /// （externalStorage 的图字节被上下文持有，不清会随库体积线性膨胀）。
    static func beginReplace(groups: [GroupDTO], into context: ModelContext,
                             batching: Bool, history: TransferHistory? = nil, archiveScope: String? = nil) throws -> BackupApplySession {
        try TransferHistory.replace(history, in: context)
        BackupDirty.mark()
        // 再清空现有（删除游戏会级联删除通关记录与持有记录；以下重建均不抛错，不会中途失败）
        do {
            let existingGames = try context.fetch(FetchDescriptor<Game>())
            existingGames.forEach { context.delete($0) }
        }
        do {
            let existingGroups = try context.fetch(FetchDescriptor<GameGroup>())
            existingGroups.forEach { context.delete($0) }
        }
        return try BackupApplySession(context: context, groups: groups, batching: batching, archiveScope: archiveScope)
    }
}

/// 整库替换增量会话：分组一次建好，游戏逐个 `applyGame` 落库。
final class BackupApplySession {
    private var context: ModelContext
    private let container: ModelContainer
    private let batching: Bool
    private var createdGroups = 0
    private var legacyIdentities: TransferIdentity
    private var groupNameById: [UUID: String] = [:]
    private var pendingGroups: [String: GameGroup] = [:]
    private var groupIDs: [String: PersistentIdentifier] = [:]
    private var processed = 0
    private var pendingBatchImageBytes = 0
    /// 本次导入已用过的条目 localId（重号只留第一个）。绑定键必须唯一，记录才能可靠解析。
    private var seenGameLocalIds: Set<UUID> = []
    /// 本次导入的 localId → Game 映射（`applyRecords` 解析 `gameLocalId` 用）。
    /// 分批 `save()` 后只保留 `PersistentIdentifier` 并轮换全新 `ModelContext`，避免强持有全部对象触发 OOM。
    private var pendingGames: [UUID: Game] = [:]
    private var gameIDByLocalId: [UUID: PersistentIdentifier] = [:]
    private var appliedAccountCount = 0
    private var appliedRecordCount = 0

    /// 本次会话实际建出的行数 —— 导入收尾对账用（DB 里的数必须与这里一致）。
    var appliedGameCount: Int { processed }
    var appliedAccountsCount: Int { appliedAccountCount }
    var appliedRecordsCount: Int { appliedRecordCount }
    var createdGroupCount: Int { createdGroups }

    fileprivate init(context: ModelContext, groups: [GroupDTO], batching: Bool, archiveScope: String?) throws {
        self.legacyIdentities = TransferIdentity(scope: archiveScope ?? UUID().uuidString)
        self.context = context
        self.container = context.container
        self.batching = batching
        for groupDTO in groups {
            // 分组名 trim：与新建/改名弹窗的存储口径一致，避免备份里带空格的分组名造成视觉重名
            // 或与游戏 groupNames 引用错位（如导出 "ABC "、游戏引用 "ABC"）。
            let groupName = groupDTO.name.trimmingCharacters(in: .whitespaces)
            guard !groupName.isEmpty else { continue }
            // 重名只建第一个（手工编辑过的备份可能出现重复名，否则会产生重复的孤儿分组）。
            guard pendingGroups[groupName] == nil else { continue }
            let group = GameGroup(name: groupName, createdAt: groupDTO.createdAt ?? .now)
            group.localId = groupDTO.localId ?? legacyIdentities.group(named: groupName)
            if let id = group.localId { groupNameById[id] = groupName }
            // 旧版备份缺 review → 保持现状（默认空串）
            if let review = groupDTO.review {
                group.review = review
            }
            context.insert(group)
            pendingGroups[groupName] = group
            createdGroups += 1
        }
    }

    private func resolveGroup(named name: String) -> GameGroup? {
        if let pending = pendingGroups[name] { return pending }
        guard let id = groupIDs[name] else { return nil }
        return context.model(for: id) as? GameGroup
    }

    private func flushBatchIfNeeded(force: Bool = false) throws {
        guard batching, (force || processed % 25 == 0 || pendingBatchImageBytes >= 32_000_000) else { return }
        pendingBatchImageBytes = 0
        try context.save()
        for (name, group) in pendingGroups {
            groupIDs[name] = group.persistentModelID
        }
        pendingGroups.removeAll(keepingCapacity: true)
        for (localId, game) in pendingGames {
            gameIDByLocalId[localId] = game.persistentModelID
        }
        pendingGames.removeAll(keepingCapacity: true)
        context.rollback()
        context = ModelContext(container)
    }

    /// 账号段重建（整库替换专用）。
    ///
    /// `nil` = 旧版备份不含账号段 → **一概不动现有账号**（§24「缺字段保持现状」不变量）。
    /// 非 nil（含空数组）= 以备份为准整段替换。
    ///
    /// ⚠️ 删账号行会经 `.cascade` 连带删掉它名下的 `ExternalGameRecord` —— 这正是
    /// 2026-10-02 事故里 668 条记录消失的路径。记录现在随备份一起恢复
    ///（`applyRecords` 在游戏段之后重建，账号段替换过的照样按来源侧键解析回来）。
    /// ⚠️ 这里**绝不**碰 Keychain：`AccountCredentialStore.deleteAll` 只属于用户显式解绑
    /// （见 `ExternalAccountBinder.unbind`）。整库替换保留 `localId`，凭证原地续用。
    func applyAccounts(_ dtos: [LinkedAccountDTO]?, preserveDeviceAccounts: Bool = false) throws {
        guard let dtos else { return }
        let existing = try context.fetch(FetchDescriptor<LinkedAccount>())
        var retained: [UUID: LinkedAccount] = [:]
        let ids = Set(dtos.map(\.localId))
        for account in existing {
            if preserveDeviceAccounts && ids.contains(account.localId), retained[account.localId] == nil {
                retained[account.localId] = account
            } else {
                context.delete(account)
            }
        }
        var seenLocalIds: Set<UUID> = []
        for accountDTO in dtos {
            // 认不出的 provider（未来版本新增）→ 跳过，不兜底成 Nintendo 那种假账号。
            guard let provider = AccountProvider(rawValue: accountDTO.providerRaw) else { continue }
            // 同 localId 只建第一个：手工编辑过的备份可能重复，否则一个凭证会挂出两个账号行。
            guard seenLocalIds.insert(accountDTO.localId).inserted else { continue }
            if let account = retained[accountDTO.localId] {
                guard account.providerRaw == provider.rawValue,
                      account.externalAccountId == accountDTO.externalAccountId else {
                    throw CocoaError(.coderReadCorrupt)
                }
                account.displayName = accountDTO.displayName
                account.avatarURLString = accountDTO.avatarURLString
                account.sourceLocale = accountDTO.sourceLocale ?? ""
                account.titleLocaleRaw = accountDTO.titleLocaleRaw ?? ""
                account.autoSyncEnabled = accountDTO.autoSyncEnabled ?? false
                appliedAccountCount += 1
                continue
            }
            let account = LinkedAccount(
                localId: accountDTO.localId,
                provider: provider,
                externalAccountId: accountDTO.externalAccountId,
                displayName: accountDTO.displayName,
                avatarURLString: accountDTO.avatarURLString,
                sourceLocale: accountDTO.sourceLocale ?? "",
                titleLocaleRaw: accountDTO.titleLocaleRaw ?? "",
                linkedAt: accountDTO.linkedAt ?? .now
            )
            account.autoSyncEnabled = accountDTO.autoSyncEnabled ?? false
            context.insert(account)
            appliedAccountCount += 1
        }
    }

    /// 单款游戏重建（与整库替换共用：通关记录 / 持有记录 / 分组关系）。
    func applyGame(_ original: GameDTO) throws {
        var gameDTO = original
        try legacyIdentities.normalize(&gameDTO)
        // base64 解码/枚举解析拆出局部变量：Game init 参数 20+，全内联会超出编译器
        // 类型检查预算（2026-09-05 实测 unable to type-check in reasonable time）。
        let logoSize = gameDTO.logoSizeRaw.flatMap(LogoBannerSize.init(rawValue:)) ?? LogoBannerSize.medium
        let logoVertical = gameDTO.logoVerticalRaw.flatMap(LogoBannerVertical.init(rawValue:)) ?? LogoBannerVertical.bottom
        let logoHorizontal = gameDTO.logoHorizontalRaw.flatMap(LogoBannerHorizontal.init(rawValue:)) ?? LogoBannerHorizontal.leading
        let importedStatus = gameDTO.status.flatMap(GameStatus.init(rawValue:)) ?? GameStatus.completed
        let importedCreatedAt = gameDTO.createdAt ?? Date.now
        let importedVersion = gameDTO.versionTypeRaw.flatMap(GameVersion.init(rawValue:))
        let importedAutoCreated = gameDTO.isAutoCreated ?? false
        let game = Game(
            name: gameDTO.name,
            nameZh: gameDTO.nameZh,
            nameJa: gameDTO.nameJa,
            aliases: gameDTO.aliases,
            platform: gameDTO.platform ?? "",
            releaseDate: gameDTO.releaseDate,
            developer: gameDTO.developer,
            publisher: gameDTO.publisher,
            genre: gameDTO.genre,
            logoSize: logoSize,
            logoVertical: logoVertical,
            logoHorizontal: logoHorizontal,
            reviewTitle: gameDTO.reviewTitle,
            reviewBody: gameDTO.reviewBody,
            // 旧版备份缺 createdAt → .now（模型默认）；缺 status → 默认已通关。
            createdAt: importedCreatedAt,
            status: importedStatus,
            isFavorite: gameDTO.isFavorite ?? false,
            isAutoCreated: importedAutoCreated,
            version: importedVersion
        )
        var batchImageBytes = 0
        func applyArtworkSlot(_ kind: ArtworkKind, hash: String?, base64: String?) {
            if let hash, MediaStore.exists(hash) {
                game.setArtworkHash(kind, hash)
            } else if let raw = base64, let decoded = Data(base64Encoded: raw) {
                batchImageBytes += decoded.count
                game.setArtwork(kind, decoded)
            }
        }
        applyArtworkSlot(.poster, hash: gameDTO.coverHash, base64: gameDTO.coverBase64)
        applyArtworkSlot(.square, hash: gameDTO.squareHash, base64: gameDTO.squareBase64)
        applyArtworkSlot(.landscape, hash: gameDTO.landscapeHash, base64: gameDTO.landscapeBase64)
        applyArtworkSlot(.hero, hash: gameDTO.heroHash, base64: gameDTO.heroBase64)
        applyArtworkSlot(.logo, hash: gameDTO.logoHash, base64: gameDTO.logoBase64)
        // updatedAt 单独恢复：init 把 updatedAt 钉成 createdAt，而导入的 updatedAt 可能更早/更晚。
        game.updatedAt = gameDTO.updatedAt ?? game.createdAt
        // localId：备份带的照用；重号（手工编辑过的备份）只留第一个，后来的换新 UUID ——
        // 绑定键必须唯一，否则记录会挂到不知道哪一个上（applyRecords 按首个解析）。
        if let raw = gameDTO.localId, seenGameLocalIds.insert(raw).inserted {
            game.localId = raw
        } else {
            game.localId = UUID()
        }
        if let resolved = game.localId {
            pendingGames[resolved] = game
        }
        let membershipNames = gameDTO.groupLocalIds?.compactMap { groupNameById[$0] } ?? gameDTO.groupNames
        game.groups = membershipNames.compactMap { resolveGroup(named: $0.trimmingCharacters(in: .whitespaces)) }
        context.insert(game)

        for completionDTO in gameDTO.completions {
            let completion = Completion(
                platform: completionDTO.platform,
                date: completionDTO.date,
                degree: completionDTO.degree,
                playtime: completionDTO.playtime,
                notes: completionDTO.notes,
                scoreGameplay: completionDTO.scoreGameplay,
                scoreDesign: completionDTO.scoreDesign,
                scoreStory: completionDTO.scoreStory,
                scoreArt: completionDTO.scoreArt,
                scoreMusic: completionDTO.scoreMusic,
                scorePerformance: completionDTO.scorePerformance,
                createdAt: completionDTO.createdAt ?? .now
            )
            completion.localId = completionDTO.localId ?? completion.localId
            completion.game = game
            context.insert(completion)
        }

        // 持有记录（旧版备份缺字段 → 默认值兜底；枚举走 migrate 而非 flatMap(rawValue)）
        if let copies = gameDTO.copies {
            for copyDTO in copies {
                let copy = PhysicalCopy(
                    version: copyDTO.version,
                    count: max(1, copyDTO.count),
                    createdAt: copyDTO.createdAt ?? .now
                )
                if let hashes = copyDTO.imageHashes {
                    var seen = Set<String>()
                    copy.imageHashes = hashes.filter { MediaStore.exists($0) && seen.insert($0).inserted }
                    copy.images = []
                } else {
                    let decodedImages = copyDTO.images.compactMap { Data(base64Encoded: $0) }
                    batchImageBytes += decodedImages.reduce(0) { $0 + $1.count }
                    copy.setImages(decodedImages)
                }
                copy.media = CopyMedia.migrate(copyDTO.mediaRaw ?? "")
                copy.regional = CopyRegional.migrate(copyDTO.regionalRaw ?? "")
                copy.condition = CopyCondition.migrate(copyDTO.conditionRaw ?? "")
                copy.acquisition = CopyAcquisition.migrate(copyDTO.acquisitionRaw ?? "")
                copy.platform = copyDTO.platform ?? ""
                copy.priceZh = copyDTO.priceZh
                copy.priceJa = copyDTO.priceJa
                copy.priceEn = copyDTO.priceEn
                copy.estValueZh = copyDTO.estValueZh
                copy.estValueJa = copyDTO.estValueJa
                copy.estValueEn = copyDTO.estValueEn
                copy.purchaseDate = copyDTO.purchaseDate
                copy.notes = copyDTO.notes ?? ""
                copy.localId = copyDTO.localId ?? copy.localId
                copy.game = game
                context.insert(copy)
            }
        }
        processed += 1
        pendingBatchImageBytes += batchImageBytes
        try flushBatchIfNeeded()
    }

    /// 记录段重建（整库替换专用）。
    ///
    /// `nil` = 旧版备份不含记录段 → **一概不动现有记录**（§24 不变量：游戏刚被整体替换，
    /// 现有记录与旧游戏的关系已被摘掉，这本来就是旧备份的行为）。非 nil（含空数组）=
    /// 以备份为准整段替换：先删现存全部记录（游戏段已重建完），再按 DTO 逐条重插。
    ///
    /// 解析规则（缺一个就按缺的那个的降级走，不整条失败）：
    /// - **账号**按 `(providerRaw, externalAccountId)` 在**当前库里**解析 —— 账号段已应用过
    ///   （替换过或保持现状都行），认不出 provider / 找不着账号的记录跳过：没有宿主账号的记录
    ///   是孤儿，插进去只会显示成一条谁都不认识的数据。
    /// - **条目**按 `gameLocalId` 查 `applyGame` 建好的映射；查不到（备份里没这款游戏 /
    ///   绑的条目被裁掉）→ 保持未绑定。未绑定是正典状态（等待用户或下一次同步），不是错误。
    /// - **重号**（手工编辑过的备份）按 `provider|accountId|titleId` 只留第一个 —— 那是记录
    ///   的唯一键（见 `ExternalGameRecord` 头注）。
    func applyRecords(_ dtos: [ExternalRecordDTO]?) throws {
        guard let dtos else { return }
        try flushBatchIfNeeded(force: true)
        do {
            let existing = try context.fetch(FetchDescriptor<ExternalGameRecord>())
            existing.forEach { context.delete($0) }
        }
        let accounts = try context.fetch(FetchDescriptor<LinkedAccount>())
        var accountMap: [String: LinkedAccount] = [:]
        for account in accounts {
            accountMap["\(account.providerRaw)|\(account.externalAccountId)"] = account
        }
        var seenKeys: Set<String> = []
        for dto in dtos {
            guard let provider = AccountProvider(rawValue: dto.providerRaw) else { continue }
            guard let account = accountMap["\(dto.providerRaw)|\(dto.externalAccountId)"] else { continue }
            guard seenKeys.insert("\(dto.providerRaw)|\(dto.externalAccountId)|\(dto.titleId)").inserted
            else { continue }
            let record = ExternalGameRecord(
                provider: provider,
                externalAccountId: dto.externalAccountId,
                titleId: dto.titleId,
                conceptId: dto.conceptId,
                titleName: dto.titleName,
                platform: dto.platform,
                platformRaw: dto.platformRaw,
                versionType: ExternalVersionType(rawValue: dto.versionTypeRaw) ?? .unknown,
                skipReason: dto.skipReasonRaw.flatMap(ExternalSkipReason.init(rawValue:)),
                firstPlayedAt: dto.firstPlayedAt,
                lastPlayedAt: dto.lastPlayedAt,
                playedSeconds: dto.playedSeconds,
                playCount: dto.playCount,
                trophies: dto.trophies,
                achievements: dto.achievements,
                imageURLString: dto.imageURLString,
                firstSeenAt: dto.firstSeenAt ?? .now
            )
            // init 把 lastSeenAt 钉成 firstSeenAt、presentInLastSync 钉 true —— 快照值单独还原。
            record.lastSeenAt = dto.lastSeenAt ?? record.firstSeenAt
            record.presentInLastSync = dto.presentInLastSync ?? true
            record.isIgnored = dto.isIgnored ?? false
            record.account = account
            if let gameLocalId = dto.gameLocalId {
                if let pending = pendingGames[gameLocalId] {
                    record.game = pending
                } else if let gameID = gameIDByLocalId[gameLocalId] {
                    record.game = context.model(for: gameID) as? Game
                }
            }
            context.insert(record)
            appliedRecordCount += 1
        }
    }

    /// 收尾。流式路径 `save: true` 原子落盘最后一批；bulk 路径由调用方 save（历史语义）。
    func finish(save: Bool) throws {
        if save { try context.save() }
    }
}

/// Identify historical rows by their position within one immutable archive.
struct TransferIdentity {
    let scope: String
    private var gameIndex = 0

    init(scope: String) { self.scope = scope }

    static func uuid(_ text: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data(text.utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0f) | 0x80
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    func group(named name: String) -> UUID {
        Self.uuid("gamelog/legacy/" + scope + "/group/" + name.trimmingCharacters(in: .whitespaces))
    }

    func normalize(_ groups: inout [GroupDTO]) {
        for i in groups.indices where groups[i].localId == nil {
            groups[i].localId = group(named: groups[i].name)
        }
    }

    mutating func normalize(_ game: inout GameDTO) throws {
        // An ordinal identifies one row only within the exact immutable source.
        let path = "gamelog/legacy/" + scope + "/game/" + String(gameIndex)
        gameIndex += 1
        if game.localId == nil { game.localId = Self.uuid(path) }
        for i in game.completions.indices where game.completions[i].localId == nil {
            game.completions[i].localId = Self.uuid(path + "/completion/" + String(i))
        }
        if var copies = game.copies {
            for i in copies.indices where copies[i].localId == nil {
                copies[i].localId = Self.uuid(path + "/copy/" + String(i))
            }
            game.copies = copies
        }
    }

}

extension TransferIdentity {
    /// The same legacy SQLite row gets the same ID when projected from a read
    /// snapshot or repaired later in its live store. New rows already have UUIDs.
    static func assignStoreIDs(in context: ModelContext) throws {
        func assign<T: PersistentModel>(_ key: ReferenceWritableKeyPath<T, UUID?>) throws {
            var descriptor = FetchDescriptor<T>()
            descriptor.propertiesToFetch = [key]
            var seen = Set<UUID>()
            for row in try context.fetch(descriptor) {
                if let existing = row[keyPath: key], seen.insert(existing).inserted { continue }
                let encoder = JSONEncoder()
                encoder.outputFormatting = .sortedKeys
                let encoded = try encoder.encode(row.persistentModelID)
                let id = uuid("gamelog/store/" + encoded.base64EncodedString())
                row[keyPath: key] = id
                seen.insert(id)
            }
        }
        try assign(\Game.localId)
        try assign(\GameGroup.localId)
        try assign(\Completion.localId)
        try assign(\PhysicalCopy.localId)
    }
}
