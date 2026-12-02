import Foundation

/// 预设值的类别，决定展示翻译用哪张词表。
enum PresetCategory {
    case platform
    case degree
}

/// 平台与通关程度的预设选项。UI 里提供"预设 + 自定义"：自定义时用户可直接输入任意字符串。
/// 存储始终使用 canonical 值（预设即中文词条，兼容历史数据）；展示层按当前语言翻译预设值，
/// 自定义值原样返回。这样筛选/统计按 canonical 分组，切换语言不会产生混杂数据。
enum Presets {
    /// 主机预设，按游戏机世代倒序（Gen9 → FC/NES → 其他）。
    /// 存储即 canonical，展示层按语言翻译；语言中性的条目（PC、Nintendo Switch、FC/NES 等）三语原样显示。
    static let platforms = [
        "Xbox Series X|S", "Nintendo Switch 2", "PS5",
        "PC", "iOS",
        "Xbox One", "Wii U", "Nintendo Switch", "PS4",
        "3DS", "PS Vita",
        "Xbox 360", "Wii", "PS3",
        "NDS", "PSP",
        "Xbox", "GameCube", "PS2",
        "GBA",
        "N64", "PS1",
        "Game Boy Color",
        "SFC/SNES", "Game Boy",
        "FC/NES",
        "其他"
    ]

    static let platformRenames = ["Switch": "Nintendo Switch", "Switch 2": "Nintendo Switch 2"]
    private static let knownPlatformNames = Set(platforms + Array(platformRenames.keys) + ["手机", "掌机"])

    static func canonicalPlatform(_ value: String) -> String { platformRenames[value] ?? value }

    /// 游戏主平台允许自定义名称。仅当逗号分隔的每一项都是已知平台时，才作为多平台处理。
    static func gamePlatforms(from value: String) -> [String] {
        guard !value.isEmpty else { return [] }
        let names = value.components(separatedBy: ",").map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard names.count > 1, names.allSatisfy(knownPlatformNames.contains) else { return [value] }
        return names
    }

    static let degrees = [
        "主线通关", "全支线", "全结局", "全收集/白金", "多周目", "速通", "其他"
    ]

    private struct LocalizedPreset {
        let zh: String
        let ja: String
        let en: String
    }

    /// 仅收录需要翻译的词条；语言中性的预设（PC、Nintendo Switch、FC/NES 等）不在表里，直接原样显示。
    /// 「手机」「掌机」已从预设选项移除，但保留词条用于翻译历史数据，且自动化测试断言依赖它们。
    private static let localized: [PresetCategory: [String: LocalizedPreset]] = [
        .platform: [
            "手机": .init(zh: "手机", ja: "スマホ", en: "Mobile"),
            "掌机": .init(zh: "掌机", ja: "携帯機", en: "Handheld"),
            "其他": .init(zh: "其他", ja: "その他", en: "Other"),
        ],
        .degree: [
            "主线通关": .init(zh: "主线通关", ja: "メインクリア", en: "Main Story"),
            "全支线": .init(zh: "全支线", ja: "全サブクエスト", en: "All Side Quests"),
            "全结局": .init(zh: "全结局", ja: "全エンディング", en: "All Endings"),
            "全收集/白金": .init(zh: "全收集/白金", ja: "全収集/プラチナ", en: "All Collectibles / Platinum"),
            "多周目": .init(zh: "多周目", ja: "周回", en: "Multiple Playthroughs"),
            "速通": .init(zh: "速通", ja: "スピードラン", en: "Speedrun"),
            "其他": .init(zh: "其他", ja: "その他", en: "Other"),
        ],
    ]

    /// 平台展示排序唯一源：预设按世代倒序（即 `platforms` 数组顺序），预设外的自定义值按 canonical 字典序排在最后。
    /// 旧平台名先归入现行平台，再过滤空值和去重。
    static func ordered(_ platforms: [String]) -> [String] {
        let order = Dictionary(
            uniqueKeysWithValues: Self.platforms.enumerated().map { ($0.element, $0.offset) }
        )
        let unique = Set(platforms.filter { !$0.isEmpty }.map(canonicalPlatform))
        return unique.sorted { a, b in
            switch (order[a], order[b]) {
            case (nil, nil): return a < b
            case (nil, _): return false
            case (_, nil): return true
            case (let ia?, let ib?): return ia < ib
            }
        }
    }

    /// 展示本地化：预设值返回当前语言文案；自定义值原样返回。
    static func display(_ value: String, category: PresetCategory, language: String) -> String {
        let name = category == .platform ? canonicalPlatform(value) : value
        guard let entry = localized[category]?[name] else { return name }
        switch language {
        case "ja": return entry.ja
        case "en": return entry.en
        default: return entry.zh
        }
    }

    /// 平台 → 图标文件名（资源在 Resources/PlatformIcons/，文件名即此表的值）。
    /// 未列出的预设（PC/其他）与自定义平台没有 PNG 图标，回退 SF Symbol。
    private static let platformIconFiles: [String: String] = [
        "Xbox Series X|S": "Xbox-Series-X-S",
        "Nintendo Switch 2": "Nintendo-Switch-2",
        "PS5": "PS5",
        "iOS": "iOS",
        "Xbox One": "Xbox-One",
        "Wii U": "Wii-U",
        "Nintendo Switch": "Nintendo-Switch",
        "PS4": "PS4",
        "3DS": "3DS",
        "PS Vita": "PS-Vita",
        "Xbox 360": "Xbox-360",
        "Wii": "Wii",
        "PS3": "PS3",
        "NDS": "NDS",
        "PSP": "PSP",
        "Xbox": "Xbox",
        "GameCube": "GameCube",
        "PS2": "PS2",
        "GBA": "GBA",
        "N64": "N64",
        "PS1": "PS1",
        "Game Boy Color": "Game-Boy-Color",
        "SFC/SNES": "SFC-SNES",
        "Game Boy": "Game-Boy",
        "FC/NES": "FC-NES",
    ]

    /// 平台图标文件名（无则 nil）。
    static func platformIconFile(for platform: String) -> String? {
        platformIconFiles[platform]
    }

    /// 无 PNG 图标时的 SF Symbol 兜底（PC / 其他 / 自定义平台）。
    static func platformIconSymbol(for platform: String) -> String? {
        platformIconFiles[platform] == nil ? "gamecontroller" : nil
    }
}
