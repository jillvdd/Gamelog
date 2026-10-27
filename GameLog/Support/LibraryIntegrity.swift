import Foundation
import SwiftData

/// 库可读性三态：把「真的空」与「读失败」分开。
///
/// 旧代码到处用 `try? context.fetch(...)`，失败一律当成空库：启动时会误弹
/// 「库为空，是否从备份恢复」；更危险的是恢复前快照把读失败当成「空库无可快照」
/// 返回 nil，接着整库替换时就没有回滚锚点。所有「探测库是否为空」的调用点
/// 都必须走这里，拿 `.unreadable` 做保守处理（不弹恢复、不写盘、不替换）。
enum LibraryReadState: Equatable {
    case empty
    case nonEmpty(gameCount: Int, groupCount: Int)
    case unreadable(String)
}

enum LibraryIntegrity {

    /// 只读探测（fetchCount 不物化对象，不碰外置封面）。
    static func probe(_ context: ModelContext) -> LibraryReadState {
        do {
            let games = try context.fetchCount(FetchDescriptor<Game>())
            let groups = try context.fetchCount(FetchDescriptor<GameGroup>())
            let accounts = try context.fetchCount(FetchDescriptor<LinkedAccount>())
            let records = try context.fetchCount(FetchDescriptor<ExternalGameRecord>())
            return games == 0 && groups == 0 && accounts == 0 && records == 0
                ? .empty
                : .nonEmpty(gameCount: games, groupCount: groups)
        } catch {
            return .unreadable(String(describing: error))
        }
    }
}
