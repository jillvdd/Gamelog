#if DEBUG && os(iOS)
import SwiftData
import UIKit

/// Explicit simulator-only fixture. Never opens a disk store or reads a user's library.
@MainActor
enum AdaptivePreviewLibrary {
    static var isEnabled: Bool {
        #if targetEnvironment(simulator)
        ProcessInfo.processInfo.arguments.contains("--gamelog-preview-demo")
        #else
        false
        #endif
    }

    static func makeContainer(schema: Schema) throws -> ModelContainer {
        let container = try ModelContainer(for: schema,
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let context = container.mainContext
        context.autosaveEnabled = false
        let names = ["The Legend of Zelda: Tears of the Kingdom", "Hollow Knight",
                     "Persona 5 Royal", "Outer Wilds", "Hades", "Stardew Valley"]
        let chineseNames = ["塞尔达传说：王国之泪", "空洞骑士", "女神异闻录５ 皇家版",
                            "星际拓荒", "哈迪斯", "星露谷物语"]
        let date = Date(timeIntervalSince1970: 1_780_272_000)
        for (index, name) in names.enumerated() {
            let game = Game(name: name, nameZh: chineseNames[index], platform: "Nintendo Switch",
                releaseDate: date, developer: "Preview Studio", publisher: "Preview Publisher",
                genre: "Adventure / RPG",
                coverData: artwork(index: index, size: CGSize(width: 320, height: 480)),
                squareData: artwork(index: index, size: CGSize(width: 360, height: 360)),
                landscapeData: artwork(index: index, size: CGSize(width: 800, height: 400)),
                heroData: artwork(index: index, size: CGSize(width: 1200, height: 400)),
                reviewTitle: "一场值得珍藏的冒险",
                reviewBody: "这是一份用于检查布局的示例评价。探索、战斗与音乐留下了深刻的印象。\n\n打开详情、调整窗口大小，再回到编辑页面，检查文字和操作按钮是否清晰可用。",
                createdAt: date.addingTimeInterval(Double(-index)),
                status: index == 5 ? .playing : .completed, isFavorite: index < 3)
            context.insert(game)
            if index != 5 {
                let completion = Completion(platform: "Nintendo Switch", date: date, degree: "Main Story",
                    playtime: Double(20 + index * 12), scoreGameplay: 9.2, scoreDesign: 9.0,
                    scoreStory: 8.5, scoreArt: 9.4, scoreMusic: 9.6, scorePerformance: 8.1)
                context.insert(completion)
                completion.game = game
                game.completions.append(completion)
            }
        }
        try context.save()
        return container
    }

    private static func artwork(index: Int, size: CGSize) -> Data? {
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
    }
}
#endif
