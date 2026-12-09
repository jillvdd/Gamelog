import Foundation
import SwiftData

// MARK: - 藏品档案枚举（各自 CaseIterable，标签平铺进 L10n；不在枚举内做子分组）

/// 介质（7 档）：实体三类 + 数字三类。
/// `isPhysical` 判定实体（物理光盘/卡带/兑换码）vs 数字。
/// 旧 schema 存的是 `physical`/`digital`/`code`（beta 1.x 三态），迁移到新细分见 `migrate`。
enum CopyMedia: String, CaseIterable, Identifiable, LabelKeyed {
    case physicalStandard  // 实体标准版
    case physicalSpecial   // 实体特别版（首发、封套、铁盒、幻彩…）
    case physicalLimited   // 实体限定版（限量版、收藏版…）
    case digitalStandard   // 数字标准版
    case digitalPremium    // 数字高级版（高级版、豪华版…）
    case digitalUpgrade    // 数字升级包（Game Pass、实体版… 的附加包）
    case physicalCode      // 实体版（内附游戏兑换码）
    case limitedMachine    // 限定版机器
    case limitedController // 限定版控制器
    case limitedAccessory  // 限定版配件
    case relatedMerch     // 相关周边
    var id: String { rawValue }
    var labelKey: String { "copy.media.\(rawValue)" }

    /// 实物类（含游戏光盘 / 卡带 / 兑换码，以及限定版机器 / 控制器 / 配件 / 周边）：true；
    /// 数字类（标准 / 高级 / 升级包）：false。实物才显示「品相」。
    var isPhysical: Bool {
        switch self {
        case .physicalStandard, .physicalSpecial, .physicalLimited, .physicalCode,
             .limitedMachine, .limitedController, .limitedAccessory, .relatedMerch: true
        default: false
        }
    }

    /// 旧三态 → 新细分（未知兜底标准版）。
    static func migrate(_ raw: String) -> CopyMedia {
        if let v = CopyMedia(rawValue: raw) { return v }
        switch raw {
        case "physical": return .physicalStandard
        case "digital":  return .digitalStandard
        case "code":     return .physicalCode
        default:         return .physicalStandard
        }
    }
}

/// 版本区分（地区维度，10 档），与介质正交。
enum CopyRegional: String, CaseIterable, Identifiable, LabelKeyed {
    case jp         // 日本（CERO）
    case us         // 北美（ESRB）
    case euPegi     // 欧版（PEGI）
    case euUsk      // 欧版（USK）
    case hkTw       // 港台版
    case kr         // 韩版
    case asiaEn     // 亚洲英文版
    case anz        // 纽澳版
    case cn         // 中国版
    case other      // 其他
    var id: String { rawValue }
    var labelKey: String { "copy.regional.\(rawValue)" }

    static func migrate(_ raw: String) -> CopyRegional {
        CopyRegional(rawValue: raw) ?? .jp
    }
}

/// 品相（7 档）：仅实体类有意义（`hasCondition = media.isPhysical`）。
/// ⚠️ §29 规格未列成员，按合理 zh 优先列表重建，待用户在验收时核对/调整。
enum CopyCondition: String, CaseIterable, Identifiable, LabelKeyed {
    case brandNew          // 全新
    case brandNewFlawed     // 全新（瑕疵）
    case used              // 二手
    case usedSoiled        // 二手（污损、损伤）
    case usedMissingParts  // 二手（附件缺失）
    case usedSoftwareOnly  // 二手（仅软件）
    case usedDamaged       // 二手（损坏）
    var id: String { rawValue }
    var labelKey: String { "copy.condition.\(rawValue)" }

    /// 旧七态 → 新六态（保留语义），未知兜底二手。
    static func migrate(_ raw: String) -> CopyCondition {
        if let v = CopyCondition(rawValue: raw) { return v }
        switch raw {
        case "sealed", "mint":        return .brandNew
        case "excellent", "good", "fair": return .used
        case "worn":                  return .usedSoiled
        case "damaged":               return .usedDamaged
        default:                      return .used
        }
    }
}

/// 来源（11 档）：去掉旧 `firstHand`(首发) / `secondHand`(二手)，二手拆三档，
/// 新增 5 档海淘类，保留数字商店 / 兑换 / 其他。
enum CopyAcquisition: String, CaseIterable, Identifiable, LabelKeyed {
    case officialChannelOverseas    // 官方渠道海淘
    case dealerChannelOverseas      // 经销商渠道海淘
    case overseasDirectShipping     // 境外直邮
    case proxy                      // 代购
    case thirdPartyStore            // 第三方店铺购入
    case secondHandStoreOverseas    // 二手店海淘
    case personalSecondHandOverseas // 个人二手海淘
    case personalSecondHand         // 个人二手
    case digitalStore               // 数字商店
    case redemption                 // 兑换
    case other                      // 其他
    var id: String { rawValue }
    var labelKey: String { "copy.acquisition.\(rawValue)" }

    /// 旧两态 → 新值（未知兜底 other）。
    static func migrate(_ raw: String) -> CopyAcquisition {
        if let v = CopyAcquisition(rawValue: raw) { return v }
        switch raw {
        case "firstHand":  return .officialChannelOverseas
        case "secondHand": return .personalSecondHand
        default:           return .other
        }
    }
}

/// 持有记录（收藏家模式）：一个版本 + 数量 + 收藏照片 + 藏品档案。
@Model
final class PhysicalCopy {
    var localId: UUID? = nil
    /// 版本名（必填，如「日版初版」「美版」）。
    var version: String
    /// 该版本持有数量（≥1）。
    var count: Int
    /// 收藏照片（界面最多新增至 6 张；备份保留全部历史照片）。「保存原图」关时存压缩 JPEG，开时存原图数据。
    /// .externalStorage 同 Game 五类图——照片是持有页 BLOB 大头，内联会拖垮整表查询。
    @Attribute(.externalStorage) var images: [Data]
    /// 内容寻址藏品照片哈希列表（优先于旧版内联 Data 数组）。
    var imageHashes: [String] = []
    /// 添加先后（持有列表排序用）。
    var createdAt: Date

    /// 所属游戏（inverse 在 Game.copies 上声明）。
    var game: Game?

    // MARK: - 藏品档案（枚举存 rawValue，声明处给默认值以兼容 SwiftData 轻量迁移）

    /// 介质（7 档）。
    var mediaRaw: String = CopyMedia.physicalStandard.rawValue
    /// 版本区分（10 档，地区 / 版本维度，与介质正交）。
    var regionalRaw: String = CopyRegional.jp.rawValue
    /// 品相（7 档，仅实体类有意义）。
    var conditionRaw: String = CopyCondition.used.rawValue
    /// 来源（11 档）。
    var acquisitionRaw: String = CopyAcquisition.officialChannelOverseas.rawValue
    /// 平台（canonical 值，如 "PS5"；空 = 未指定，与游戏级平台口径一致）。
    var platform: String = ""

    /// 三语价格各自独立槽位（按当前语言取单一槽位，未填 nil，不跨语言回退）。
    var priceZh: Double?
    var priceJa: Double?
    var priceEn: Double?
    /// 三语估值各自独立槽位。
    var estValueZh: Double?
    var estValueJa: Double?
    var estValueEn: Double?

    /// 购买日期（nil = 无）。
    var purchaseDate: Date?
    /// 备注。
    var notes: String = ""

    /// 持有照片的**唯一性不变式**：同一份照片（逐字节相同）在一个 copy 里只出现一次。
    ///
    /// 为什么是数据层不变式而不是视图层补丁：持有页的照片网格是
    /// `ForEach(copy.images, id: \.self)`（用 Data 自身当身份，为了删除时不迁移 hover 态，
    /// 见 `HoldingsView` 那条注释）。SwiftUI 的 ForEach **见到重复 ID 直接崩溃**
    /// （`Fatal error: Duplicate IDs found in ForEach`），而「两张一模一样的截图」恰恰是
    /// 用户最容易同时选中的组合。2026-09-29 审计 P5：把去重放在写入的唯一入口，
    /// 视图层就不需要（也不应该）再兜一次。
    /// 统一读取藏品照片：优先从 MediaStore 按哈希加载，回退旧版内联数组。
    var resolvedImages: [Data] {
        if !imageHashes.isEmpty {
            let loaded = imageHashes.compactMap { MediaStore.data(for: $0) }
            if !loaded.isEmpty { return loaded }
        }
        return images
    }

    var imageCount: Int {
        imageHashes.isEmpty ? images.count : imageHashes.count
    }

    var firstResolvedImage: Data? {
        if let firstHash = imageHashes.first, let data = MediaStore.data(for: firstHash) {
            return data
        }
        return images.first
    }

    /// 统一写入藏品照片：按原顺序去重 → 写入 MediaStore → 清空旧版内联数组。
    func setImages(_ datas: [Data]) {
        let deduped = Self.deduplicated(datas)
        var hashes: [String] = []
        var fallback: [Data] = []
        for data in deduped {
            if let hash = try? MediaStore.put(data) {
                if !hashes.contains(hash) { hashes.append(hash) }
            } else {
                fallback.append(data)
            }
        }
        if fallback.isEmpty {
            imageHashes = hashes
            images = []
        } else {
            imageHashes = []
            images = deduped
        }
    }

    static func deduplicated(_ images: [Data]) -> [Data] {
        var seen = Set<Data>()
        return images.filter { seen.insert($0).inserted }
    }

    init(version: String, count: Int = 1, images: [Data] = [], createdAt: Date = .now,
         media: CopyMedia = .physicalStandard, regional: CopyRegional = .jp,
         condition: CopyCondition = .used, acquisition: CopyAcquisition = .officialChannelOverseas,
         platform: String = "",
         priceZh: Double? = nil, priceJa: Double? = nil, priceEn: Double? = nil,
         estValueZh: Double? = nil, estValueJa: Double? = nil, estValueEn: Double? = nil,
         purchaseDate: Date? = nil, notes: String = "") {
        self.localId = UUID()
        self.version = version
        self.count = count
        self.images = Self.deduplicated(images)
        self.createdAt = createdAt
        self.game = nil
        self.mediaRaw = media.rawValue
        self.regionalRaw = regional.rawValue
        self.conditionRaw = condition.rawValue
        self.acquisitionRaw = acquisition.rawValue
        self.platform = platform
        self.priceZh = priceZh
        self.priceJa = priceJa
        self.priceEn = priceEn
        self.estValueZh = estValueZh
        self.estValueJa = estValueJa
        self.estValueEn = estValueEn
        self.purchaseDate = purchaseDate
        self.notes = notes
    }
}

// MARK: - 藏品档案派生访问

extension PhysicalCopy {
    /// 介质（读取走 migrate 兜底未知值，写入存 rawValue）。
    var media: CopyMedia {
        get { CopyMedia.migrate(mediaRaw) }
        set { mediaRaw = newValue.rawValue }
    }

    /// 版本区分。
    var regional: CopyRegional {
        get { CopyRegional.migrate(regionalRaw) }
        set { regionalRaw = newValue.rawValue }
    }

    /// 品相。
    var condition: CopyCondition {
        get { CopyCondition.migrate(conditionRaw) }
        set { conditionRaw = newValue.rawValue }
    }

    /// 来源。
    var acquisition: CopyAcquisition {
        get { CopyAcquisition.migrate(acquisitionRaw) }
        set { acquisitionRaw = newValue.rawValue }
    }

    /// 品相是否有意义：仅实体类（光盘 / 卡带 / 兑换码）。
    var hasCondition: Bool { media.isPhysical }

    /// 按当前语言取价格（严格单槽位，未填 nil，不跨语言回退）。
    func price(for language: String) -> Double? {
        switch language {
        case "zh-Hans": return priceZh
        case "ja":       return priceJa
        default:         return priceEn
        }
    }

    /// 按当前语言取估值（严格单槽位，未填 nil，不跨语言回退）。
    func estValue(for language: String) -> Double? {
        switch language {
        case "zh-Hans": return estValueZh
        case "ja":       return estValueJa
        default:         return estValueEn
        }
    }

    /// 把当前语言的价格写入对应槽位（其余槽位不动）。
    func setPrice(_ value: Double?, for language: String) {
        switch language {
        case "zh-Hans": priceZh = value
        case "ja":       priceJa = value
        default:         priceEn = value
        }
    }

    /// 把当前语言的估值写入对应槽位。
    func setEstValue(_ value: Double?, for language: String) {
        switch language {
        case "zh-Hans": estValueZh = value
        case "ja":       estValueJa = value
        default:         estValueEn = value
        }
    }

    func price(for currency: CollectorCurrency) -> Double? { price(for: currency.legacyLanguage) }
    func estValue(for currency: CollectorCurrency) -> Double? { estValue(for: currency.legacyLanguage) }
    func setPrice(_ value: Double?, for currency: CollectorCurrency) { setPrice(value, for: currency.legacyLanguage) }
    func setEstValue(_ value: Double?, for currency: CollectorCurrency) { setEstValue(value, for: currency.legacyLanguage) }

    /// 这份持有记录是不是**还挂在某个 context 上**（判据与理由见 `Game.isLive`）。
    ///
    /// 「清空账号导入数据」/整库替换会**级联删掉** Game 名下的全部 copies，而持有页的
    /// 编辑 sheet 与删除确认可能正开着 —— 那时它攥着的就是已销毁对象。
    var isLive: Bool { modelContext != nil }
}
