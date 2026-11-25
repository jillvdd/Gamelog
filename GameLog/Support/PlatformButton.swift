import SwiftUI

extension View {
    /// 跨平台次级操作按钮：双平台统一系统标准 bordered 按钮（圆角胶囊/圆角矩形边框）。
    /// 历史上 macOS 分支「保持原样」导致按钮渲染成可点文字（2026-08-24 按钮视觉审计后废弃该策略）。
    ///
    /// ⚠️ 标准交互控件不要用 `.buttonStyle(.plain)`——它会剥离按压高亮、悬停反馈与焦点外观。
    /// 工具栏图标按钮请用系统默认或 `.borderless`；自定义卡片、可点行与分段控件请用 `PressFeedbackButtonStyle`。
    func appStandardButton() -> some View {
        buttonStyle(.bordered)
    }

    /// 跨平台主操作按钮：双平台统一系统标准 `.borderedProminent`（主题色实心填充）。
    /// 用于弹窗或页面内的单一主要推进动作（如保存、导入、立即恢复）；同一视觉区域内最多放一个主按钮。
    func appPrimaryButton() -> some View {
        buttonStyle(.borderedProminent)
    }
}
