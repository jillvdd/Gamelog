import SwiftUI

/// 「游戏账号」这一批界面共用的行组件。
///
/// 放在一处是因为它们表达的是同一件事、必须长得一样：
/// 候选游戏行（绑定面板 / 合并面板）、账号行（关联设置页）与外部记录行（账号详情）。
///
/// 三行的标题都 `lineLimit(1)`：一条外部记录 / 游戏名 / 账号名可以很长
/// （「Ghost of Tsushima Director's Cut」），而同一行还挂着状态标签或按钮，
/// 不截断就会把右侧的东西挤出屏幕。

// MARK: - 候选游戏行

/// 候选游戏行（绑定面板 / 合并面板共用）。
///
/// 两处要表达的是同一件事「这是哪个游戏」，只是次要信息不同：绑定看平台与中文名，
/// 合并看搬过去多少条数据。所以次要行做成一个可选补充，而不是两个近乎相同的视图。
struct GameChoiceRow: View {
    let game: Game
    /// 次要行里跟在平台后面的补充信息（合并面板传条数摘要，绑定面板传 nil）。
    var trailing: String?

    @Environment(\.appLanguageCode) private var language

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: game.displayName(for: language))
                .foregroundStyle(.primary)
                .lineLimit(1)
                // 名字可能很长（「Ghost of Tsushima Director's Cut」的中日文名更甚），
                // 缩一点再截，比直接砍掉尾字强（与 `RootView` 侧边栏平台名同口径）。
                .minimumScaleFactor(0.7)
            HStack(spacing: 8) {
                // 与全项目另外 29 处同口径读平台名：裸 `game.platform` 存的是 canonical 值，
                // 非中文用户会看到「其他」（英文 canonical 是 "Other"），旧数据还会露出改名前的老值。
                Text(verbatim: Presets.display(game.platform, category: .platform, language: language))
                if let trailing {
                    Text(verbatim: trailing)
                } else {
                    let disp = game.displayName(for: language)
                    let english = game.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !english.isEmpty && english != disp {
                        Text(verbatim: english)
                    } else if let zh = game.nameZh, zh != disp {
                        Text(verbatim: zh)
                    }
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

// MARK: - 账号行

/// 账号行：展示名 + 品牌 + 上次同步状态 + 凭证状态徽章 + 行内同步按钮。
///
/// 原先是 `ExternalAccountsView` 里的 `private` 行。「关联设置」页把账号列表**直接铺在页面上**
/// （不再是一层 sheet 跳转）之后，它就跟上面两行住在同一个列表体系里，于是搬到这里 ——
/// 三行的字号与截断规矩从此一处可查。
///
/// ⚠️ 徽章与同步按钮/转圈**同时在**（2026-09-18）：此前的写法是「同步中转圈 **或** 徽章」，
/// 于是同步一开始徽章就消失——而那恰恰是用户最需要看它的时刻（凭证失效时更要盯着同步结果）。
/// 所以转圈改成与徽章并列，占的是同步按钮那一格。
/// 账号行主体（展示名 + 品牌 + 上次同步状态 + 凭证状态徽章），不含尾部同步按钮。
/// 与 `ExternalAccountSyncButton` 分离后，列表页可把 `NavigationLink` 只包在主体上、
/// 把同步按钮作为同级 sibling 放在 `NavigationLink` 之外，避免点同步误触发详情页跳转。
struct ExternalAccountRowContent: View {
    let account: LinkedAccount

    @Environment(\.appLanguageCode) private var language
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    identity
                    CredentialBadge(state: account.credentialState)
                }
            } else {
                HStack(spacing: 10) {
                    identity
                    CredentialBadge(state: account.credentialState)
                        .fixedSize()
                        .layoutPriority(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: account.displayName)
                .foregroundStyle(.primary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
            Text(verbatim: subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 副标题**一律以平台打头**：一个任天堂账号和一个 PSN 账号的账号名可能长得很像，
    /// 「上次同步是三天前」不说明问题，「凭证已失效」才说明问题，而平台决定了这条记录归谁。
    /// 所以三种情况下都带上品牌，只有中间那句话在换。
    ///
    /// 成功那一档**只放日期，不放时刻与条数**：iPhone 上「Nintendo Account · 15 Sep 2026
    /// at 11:12 PM · 12 条记录」一准被截断，而截掉的正是最后那段。行里给到「哪个平台、
    /// 哪天同步过」就够判断了；精确时刻与条数在详情页有完整的一份。
    private var subtitle: String {
        let brand = account.provider.brandName
        if let error = account.lastSyncError {
            return "\(brand) · \(L10n.tr(error.labelKey, lang: language))"
        }
        if account.lastSyncPartial {
            return "\(brand) · \(L10n.tr("account.partial", lang: language))"
        }
        guard let last = account.lastSyncAt else {
            return "\(brand) · \(L10n.tr("account.neverSynced", lang: language))"
        }
        return "\(brand) · \(L10n.date(last, date: .abbreviated, time: .omitted, language: language))"
    }
}

/// 账号行尾部同步按钮（或同步中的转圈指示器）。
/// 与 `CredentialBadge` 并列、独立于 `NavigationLink` 命中区域之外。
struct ExternalAccountSyncButton: View {
    let account: LinkedAccount
    let syncing: Bool
    var onSync: () -> Void

    @Environment(\.appLanguageCode) private var language

    var body: some View {
        if syncing {
            ProgressView()
                .controlSize(.small)
                #if os(macOS)
                .frame(width: 28, height: 28)
                #else
                .frame(minWidth: 44, minHeight: 44)
                #endif
                .accessibilityLabel(L10n.tr("account.syncing", lang: language))
        } else {
            let syncLabel = L10n.tr("account.detail.syncAccount", [account.displayName], lang: language)
            Button(action: onSync) {
                Image(systemName: AccountUI.syncIcon)
                    #if os(macOS)
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    #else
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    #endif
            }
            #if os(macOS)
            .buttonStyle(PressFeedbackButtonStyle(pressedScale: 0.92))
            #else
            .buttonStyle(.borderless)
            #endif
            .help(syncLabel)
            .accessibilityLabel(syncLabel)
        }
    }
}

struct ExternalAccountRow: View {
    let account: LinkedAccount
    let syncing: Bool
    /// 行内同步按钮的动作。由列表页给；结果照旧写回列表页那一行 banner（不做每行独立回执）。
    var onSync: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            ExternalAccountRowContent(account: account)
            ExternalAccountSyncButton(account: account, syncing: syncing, onSync: onSync)
        }
    }
}

// MARK: - 外部记录行

/// 一条外部游玩记录（账号详情页的列表）。三行：标题 + 状态标签 / 平台·首次·最近·时长 / 关联结果，
/// 中间按来源插入一行摘要（PSN → 奖杯四色点，Xbox → 成就与游戏分数，两家都没有就不插）。
struct ExternalRecordRow: View {
    let record: ExternalGameRecord

    @Environment(\.appLanguageCode) private var language
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if !record.isLive {
            Color.clear
        } else {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    // 标题截断、标签靠右钉住：标签是这条记录唯一的状态说明，被长标题挤掉就白做了。
                    HStack(spacing: 6) {
                        Text(verbatim: record.titleName)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 6)
                        statusTags
                    }
                    metaLine
                    trophyLine
                    achievementLine
                    linkStatusLine
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
    }

    // MARK: - 第二行（平台 · 首次 · 最近 · 时长）

    /// 窄屏优先保住「平台 + 最近游玩」；`ViewThatFits` 挑第一条放得下的，而不是靠截断硬砍。
    ///
    /// 为什么不是一串 `Text` 拼 `HStack`：那样每条各自截断，出现「Nintendo Switc… · 2026…」
    /// 这种半截字符串；一个 `Text` 里的 `·` 连接则整行末尾截断，读起来清楚。
    private var metaLine: some View {
        ViewThatFits(in: .horizontal) {
            Text(verbatim: metaText(includingFirst: true))
            Text(verbatim: metaText(includingFirst: false))
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    /// 第二行（平台 · 首次 · 最近 · 时长）与奖杯摘要之间。
    ///
    /// ⚠️ 这一行**只在这条记录真有奖杯数据时出现**（PSN 上没匹配到奖杯套的记录、
    /// 以及全部 Nintendo / Xbox 记录都是 `nil` —— 成就走下面那条 `achievementLine`，
    /// 两个体系不互相折算，见 `AchievementProgress`）。不要加一行「无奖杯数据」占位 ——
    /// 那是绝大多数行的状态，等于给每条记录都多添一行噪音。
    ///
    /// 用四色小圆点而不是 `TrophyIcon`：这一行只有 `caption2` 的高度，20pt 的图标会把行高
    /// 撑开、在长列表里连成一片彩色块。颜色仍从 `TrophyGrade.tint` 取（唯一归属）。
    @ViewBuilder
    private var trophyLine: some View {
        if let trophies = record.trophies {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    WrappingLayout(spacing: 8, lineSpacing: 4) {
                        trophyItems(trophies)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack(spacing: 8) {
                        trophyItems(trophies)
                    }
                    .lineLimit(1)
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            // 四个色点对读屏用户毫无意义，换成一句话（等级名与顺序由 `TrophyGrade.allCases` 定）。
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: L10n.tr(
                "game.trophies.summary",
                [trophies.earned(.platinum), trophies.earned(.gold),
                 trophies.earned(.silver), trophies.earned(.bronze)],
                lang: language)))
        }
    }

    private func trophyItems(_ trophies: TrophyProgress) -> some View {
        let dotSize: CGFloat = dynamicTypeSize.isAccessibilitySize ? 8 : 6
        return ForEach(TrophyGrade.allCases) { grade in
            HStack(spacing: 3) {
                Circle()
                    .fill(grade.tint)
                    .frame(width: dotSize, height: dotSize)
                Text(verbatim: "\(trophies.earned(grade))/\(trophies.defined(grade))")
                    .monospacedDigit()
            }
            .fixedSize()
        }
    }

    /// Xbox 的成就摘要，与 `trophyLine` 同一个位置。
    ///
    /// 为什么要有它：这是**同一个界面上的两家 provider**。账号页的记录列表里 PSN 行行都带奖杯摘要、
    /// Xbox 行却什么都不显示的话，用户扫一眼只能得出「Xbox 的成就没导进来」这个结论 ——
    /// 而数据其实在（详情页那张成就卡上有），只是没在这一行露面（2026-09-18 对等审计 GAP 2）。
    ///
    /// 与 `trophyLine` 的**唯一形状差别**：不画色点。成就**没有分级**（`AchievementProgress`
    /// 就是四个计数），画四个点出来等于凭空造一个来源里不存在的分级。
    ///
    /// 判据是**数据**不是 provider（与 `trophyLine` 对位）：成就不论谁写的都只有 Xbox 一家。
    /// 入场判据用 `hasDisplayableValue` 而不是 `!= nil` —— `totalAchievements = 0` 的条目
    /// 有 `achievement` 对象、两格却都印 `—`（同 `showsXboxAchievementCard` 那条纪律）。
    @ViewBuilder
    private var achievementLine: some View {
        if let achievements = record.achievements, achievements.hasDisplayableValue {
            // 窄屏优先保住没有标签的那版；与 `metaLine` 同一套办法，不靠截断硬砍。
            ViewThatFits(in: .horizontal) {
                Text(verbatim: achievementText(achievements, labeled: true))
                Text(verbatim: achievementText(achievements, labeled: false))
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: achievementText(achievements, labeled: true)))
        }
    }

    /// `成就 25/52 · 游戏分数 1240/2000`；`labeled: false` 是窄屏那一版（只留数字）。
    ///
    /// 两格各自可能缺（总数 0 → 那格为 nil，见 `AchievementProgress`），缺的那格**整段不出现**
    /// 而不是印 `—`：这一行是**摘要**不是卡片，`—` 放在这里只是噪音（卡片上才需要它来占位对齐）。
    private func achievementText(_ achievements: AchievementProgress, labeled: Bool) -> String {
        var parts: [String] = []
        if let text = achievements.achievementsText {
            parts.append(labeled
                ? "\(L10n.tr("game.xbox.achievements", lang: language)) \(text)"
                : text)
        }
        if let text = achievements.gamerscoreText {
            parts.append(labeled
                ? "\(L10n.tr("game.xbox.gamerscore", lang: language)) \(text)"
                : text)
        }
        return parts.joined(separator: " · ")
    }

    private func metaText(includingFirst: Bool) -> String {
        var parts = [Presets.display(record.platform, category: .platform, language: language)]
        // 版本标签（体验版/试玩版）紧跟平台：它是「这条为什么没进库」的直接解释。
        if record.versionType == .demo || record.versionType == .trial {
            parts.append(L10n.tr(record.versionType.labelKey, lang: language))
        }
        if includingFirst, let first = record.firstPlayedAt {
            parts.append(L10n.tr("account.detail.firstPlayed",
                                 [L10n.date(first, date: .abbreviated, time: .omitted, language: language)], lang: language))
        }
        if let last = record.lastPlayedAt {
            parts.append(L10n.tr("account.detail.lastPlayed",
                                 [L10n.date(last, date: .abbreviated, time: .omitted, language: language)], lang: language))
        }
        if let hours = record.displayHours {
            parts.append(L10n.tr("account.detail.hours", [hours], lang: language))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - 状态标签

    /// 三个标签**并列**，不是 `else if`：一条记录可以同时「已忽略」且「来源已无」，
    /// 后者只说明来源侧没了，前者才是「以后别再自动导入」。
    ///
    /// 第三个是**跳过原因**（2026-09-18）：规则判掉的记录现在也进「已忽略」档，光说
    /// 「已忽略」用户没法判断这是规则判错了还是自己点过 —— 说清原因他才好决定要不要
    /// 手动绑回来（绑定入口就在这一行的处置面板里）。
    ///
    /// ⚠️ 体验版 / 试玩版**不走这个标签**：它们的原因已经印在上面那行
    /// （`metaText` 的版本文案）里了，同一句话在一行里印两遍是噪音。
    /// ⚠️ 已经绑到某个游戏上的记录也不印（`game == nil` 那道门）：它已经进库了，
    /// 「本条被跳过」不再是对当前状态的描述。
    @ViewBuilder
    private var statusTags: some View {
        let ruleReason = record.liveGame == nil ? record.storedSkipReason : nil
        let tags = (
            absent: !record.presentInLastSync,
            ignored: record.isShownAsIgnored,
            rule: ruleReason
        )
        if tags.absent || tags.ignored || tags.rule != nil {
            HStack(spacing: 6) {
                if tags.absent {
                    TagLabel(text: L10n.tr("account.detail.absent", lang: language), tint: .orange)
                }
                if tags.ignored {
                    TagLabel(text: L10n.tr("account.detail.ignored", lang: language), tint: .secondary)
                }
                if let rule = tags.rule {
                    TagLabel(text: L10n.tr(rule.labelKey, lang: language), tint: .secondary)
                }
            }
            .fixedSize()
        }
    }

    // MARK: - 第四行（关联结果）

    /// 关联状态行：已关联展示降噪胶囊徽章（平台 + 主名 + 英文原名），未关联展示温和提示。
    @ViewBuilder
    private var linkStatusLine: some View {
        if let game = record.liveGame {
            linkedGameBadge(game: game)
        } else if !record.isShownAsIgnored {
            HStack(spacing: 4) {
                Image(systemName: "link.badge.plus")
                    .font(.system(size: 10))
                Text(verbatim: L10n.tr("account.detail.unmatchedHint", lang: language))
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
    }

    /// 已关联游戏的降噪胶囊徽章：弱化高亮颜色，整合平台、主名与英文名。
    private func linkedGameBadge(game: Game) -> some View {
        let disp = game.displayName(for: language)
        let english = game.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasEnglish = !english.isEmpty && english != disp
        let platformName = Presets.display(game.platform, category: .platform, language: language)
        let isAX = dynamicTypeSize.isAccessibilitySize

        return Group {
            if isAX {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Image(systemName: "link")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)

                        Text(verbatim: platformName)
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 3))
                            .foregroundStyle(.secondary)
                    }

                    Text(verbatim: disp)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)

                    if hasEnglish {
                        Text(verbatim: english)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                HStack(spacing: 5) {
                    Image(systemName: "link")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)

                    Text(verbatim: platformName)
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 3))
                        .foregroundStyle(.secondary)

                    Text(verbatim: disp)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if hasEnglish {
                        Text(verbatim: english)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .padding(.leading, 2)
                    }
                }
                .lineLimit(1)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, isAX ? 5 : 2.5)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
    }
}

extension ExternalSyncResult {
    func message(name: String, language: String) -> String {
        let detail: String
        if let error {
            detail = L10n.tr(error.messageKey, lang: language)
        } else if skipped {
            detail = L10n.tr(skippedBecauseInFlight ? "account.syncBusy" : "account.skipped", lang: language)
        } else if partial {
            var parts = [L10n.tr("account.partial", lang: language)]
            if titlesIncomplete { parts.append(L10n.tr("account.titlesIncomplete", lang: language)) }
            if trophyUnavailable { parts.append(L10n.tr("account.detail.trophyUnavailable", lang: language)) }
            if playtimeUnavailable { parts.append(L10n.tr("account.detail.playtimeUnavailable", lang: language)) }
            detail = parts.joined(separator: " · ")
        } else {
            return L10n.tr("account.syncDone", [name, summary.processed], lang: language)
        }
        return "\(name) · \(detail)"
    }
}
