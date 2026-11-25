import SwiftUI

/// 行内小标签（「来源已无此记录」「实验性」这类静态状态说明）。
///
/// 使用连续小圆角矩形（cornerRadius 5）与 iOS 26/27 液态玻璃胶囊按钮区分，明确其非交互语义；
/// 浅色模式下 `.orange` 使用深琥珀前景色以保障文字可读对比度。
/// 新调用点照用，别在调用处另起一套数值（同 `AppToolbar` / `PlatformIcon` 的集中口径）。
struct TagLabel: View {
    let text: String
    var tint: Color = .secondary

    @Environment(\.colorScheme) private var colorScheme

    init(text: String, tint: Color = .secondary) {
        self.text = text
        self.tint = tint
    }

    private var foregroundColor: Color {
        if tint == .orange && colorScheme == .light {
            return Color(red: 0.72, green: 0.35, blue: 0.03)
        }
        return tint
    }

    var body: some View {
        Text(verbatim: text)
            .font(.caption2)
            .fontWeight(.medium)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                tint.opacity(0.15),
                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
            )
            .foregroundStyle(foregroundColor)
    }
}
