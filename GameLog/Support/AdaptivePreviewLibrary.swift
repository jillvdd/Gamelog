#if DEBUG
import SwiftData
#if os(macOS)
import AppKit
import ImageIO
import UniformTypeIdentifiers
#else
import UIKit
#endif

/// Explicit Debug fixture for macOS and iOS Simulator. Never opens a user library.
@MainActor
enum AdaptivePreviewLibrary {
    static var isEnabled: Bool {
        #if os(macOS)
        (ProcessInfo.processInfo.arguments.contains("--gamelog-preview-demo") || ProcessInfo.processInfo.arguments.contains("-gamelog-preview-demo")) &&
        (ProcessInfo.processInfo.arguments.contains("--gamelog-test-root") || ProcessInfo.processInfo.arguments.contains("-gamelog-test-root"))
        #elseif targetEnvironment(simulator)
        ProcessInfo.processInfo.arguments.contains("--gamelog-preview-demo")
        #else
        false
        #endif
    }

    static func argument(_ name: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard isEnabled, let index = args.firstIndex(where: { $0 == name || $0 == String(name.dropFirst()) }), index + 1 < args.count else { return nil }
        return args[index + 1]
    }

    static var page: String { argument("--gamelog-preview-page") ?? "library" }
    static var language: String { UserDefaults.standard.string(forKey: "appLanguage") ?? "zh-Hans" }

    static func makeContainer(schema: Schema) throws -> ModelContainer {
        let container = try ModelContainer(for: schema,
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let context = container.mainContext
        context.autosaveEnabled = false
        let missingArt = argument("--gamelog-preview-scenario") == "missing-art"
        let names = ["The Legend of Zelda: Tears of the Kingdom", "Hollow Knight",
                     "Persona 5 Royal", "Outer Wilds", "Hades", "Stardew Valley"]
        let chineseNames = ["塞尔达传说：王国之泪", "空洞骑士", "女神异闻录５ 皇家版",
                            "星际拓荒", "哈迪斯", "星露谷物语"]
        if argument("--gamelog-preview-scenario") == "empty" { return container }
        let japaneseNames = ["ゼルダの伝説 ティアーズ オブ ザ キングダム", "ホロウナイト", "ペルソナ５ ザ・ロイヤル",
                             "Outer Wilds", "HADES", "Stardew Valley"]
        let title = language == "en" ? "An adventure worth remembering" : language == "ja" ? "心に残る冒険の記録" : "一场值得珍藏的冒险"
        let review = language == "en" ? "Exploration, combat and music make this a memorable adventure.\n\nA longer review helps check wrapping, readable line lengths and scrolling while the display opens and closes." : language == "ja" ? "探索、戦闘、音楽が心に残る冒険でした。\n\n長い評価文で改行、読みやすさ、画面の開閉時のスクロールを確認します。" : "探索、战斗与音乐留下了深刻的印象。\n\n这段较长的评价用于检查换行、阅读宽度和开合屏幕后的滚动效果。"
        let date = Date(timeIntervalSince1970: 1_780_272_000)
        for (index, name) in names.enumerated() {
            let game = Game(name: name, nameZh: chineseNames[index], nameJa: japaneseNames[index], platform: index == 2 ? "PS5" : "Nintendo Switch",
                releaseDate: date, developer: "Preview Studio", publisher: "Preview Publisher",
                genre: "Adventure / RPG",
                coverData: missingArt ? nil : artwork(index: index, size: CGSize(width: 320, height: 480)),
                squareData: missingArt ? nil : artwork(index: index, size: CGSize(width: 360, height: 360)),
                landscapeData: missingArt || index == 4 ? nil : artwork(index: index, size: CGSize(width: 800, height: 400)),
                heroData: missingArt || index == 4 ? nil : artwork(index: index, size: CGSize(width: 1200, height: 400)),
                reviewTitle: title, reviewBody: review,
                createdAt: date.addingTimeInterval(Double(-index)),
                status: index == 5 ? .playing : .completed, isFavorite: index < 3)
            context.insert(game)
            let copy = PhysicalCopy(version: language == "en" ? "Collector’s Edition — limited launch release" : language == "ja" ? "初回生産限定コレクターズエディション" : "首发收藏限定版",
                images: artwork(index: index, size: CGSize(width: 360, height: 360)).map { [$0] } ?? [],
                media: .physicalLimited, platform: game.platform,
                priceZh: 699, priceJa: 12980, priceEn: 149.99,
                estValueZh: 899, estValueJa: 15980, estValueEn: 189.99,
                purchaseDate: date, notes: title)
            context.insert(copy)
            copy.game = game
            game.copies.append(copy)
            if index != 5 {
                let completion = Completion(platform: "Nintendo Switch", date: date, degree: Presets.degrees[0],
                    playtime: Double(20 + index * 12), scoreGameplay: 9.2, scoreDesign: 9.0,
                    scoreStory: 8.5, scoreArt: 9.4, scoreMusic: 9.6, scorePerformance: 8.1)
                context.insert(completion)
                completion.game = game
                game.completions.append(completion)
            }
        }
        let group = GameGroup(name: language == "en" ? "Adventures & memorable journeys" : language == "ja" ? "心に残る冒険と物語" : "难忘的冒险与故事", review: review)
        context.insert(group)
        let games = try context.fetch(FetchDescriptor<Game>())
        group.games = games
        for game in games { game.groups.append(group) }
        for provider in AccountProvider.allCases {
            let account = LinkedAccount(provider: provider, externalAccountId: "preview-" + provider.rawValue,
                displayName: "GameLog Preview · " + provider.shortBrandName, credentialState: .missing)
            context.insert(account)
            account.lastSyncAt = date
            account.lastSyncRecordCount = 12
            if argument("--gamelog-preview-scenario") == "linked-records" {
                for (index, game) in games.enumerated() {
                    let record = ExternalGameRecord(provider: provider, externalAccountId: account.externalAccountId,
                        titleId: "preview-\(index)", titleName: game.displayName(for: language), platform: game.platform,
                        firstPlayedAt: date.addingTimeInterval(-86400 * 30), lastPlayedAt: date,
                        playedSeconds: 189 * 3600,
                        trophies: provider == .playstation ? TrophyProgress(platinumEarned: 1, goldEarned: 5,
                            silverEarned: 12, bronzeEarned: 28, platinumDefined: 1, goldDefined: 5,
                            silverDefined: 12, bronzeDefined: 28, percent: 100) : nil,
                        achievements: provider == .xbox ? AchievementProgress(earned: 24, total: 50,
                            gamerscoreEarned: 480, gamerscoreTotal: 1000) : nil)
                    context.insert(record)
                    record.account = account
                    record.game = game
                }
                account.lastSyncRecordCount = games.count
            }
        }
        try context.save()
        return container
    }

    private static func artwork(index: Int, size: CGSize) -> Data? {
        #if os(macOS)
        // Avoid creating NSApplication while SwiftUI is still initializing its App.
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 0.12 + Double(index) * 0.055, green: 0.38, blue: 0.36 + Double(index) * 0.06, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        context.setFillColor(CGColor(gray: 1, alpha: 0.12))
        context.fillEllipse(in: CGRect(x: size.width * 0.35, y: size.height * 0.35,
                                      width: size.width * 0.8, height: size.width * 0.8))
        guard let image = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
        #else
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).pngData { renderer in
            let context = renderer.cgContext
            let color = UIColor(hue: CGFloat(index) / 7 + 0.35, saturation: 0.55, brightness: 0.5, alpha: 1)
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.white.withAlphaComponent(0.12).setFill()
            context.fillEllipse(in: CGRect(x: size.width * 0.35, y: -size.height * 0.15,
                                           width: size.width * 0.8, height: size.width * 0.8))
            let text = "GAME\n0\(index + 1)"
            text.draw(in: CGRect(x: 26, y: size.height * 0.4, width: size.width - 52, height: size.height * 0.6),
                withAttributes: [.font: UIFont.systemFont(ofSize: min(58, size.height * 0.16), weight: .black),
                                 .foregroundColor: UIColor.white])
        }
        #endif
    }
}
#endif
