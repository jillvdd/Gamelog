import SwiftUI

/// 跨平台原生日期选择器：macOS 与 iOS 均采用系统 `.compact` 样式，支持点击日历或键盘直接输入年份。
struct DateMenuPicker: View {
    let title: String
    @Binding var selection: Date
    var lowerBoundYear = 1960
    var showsLabel = true
    @Environment(\.appLanguageCode) private var language

    init(title: String, selection: Binding<Date>, lowerBoundYear: Int = 1960, showsLabel: Bool = true) {
        self.title = title
        _selection = selection
        self.lowerBoundYear = lowerBoundYear
        self.showsLabel = showsLabel
    }

    init(_ title: String, selection: Binding<Date>, lowerBoundYear: Int = 1960, showsLabel: Bool = true) {
        self.init(title: title, selection: selection, lowerBoundYear: lowerBoundYear, showsLabel: showsLabel)
    }

    private var lowerBoundDate: Date? {
        Calendar.current.date(from: DateComponents(year: lowerBoundYear, month: 1, day: 1))
    }

    var body: some View {
        picker
            .datePickerStyle(.compact)
            .environment(\.locale, Locale(identifier: language))
    }

    @ViewBuilder
    private var picker: some View {
        if let start = lowerBoundDate {
            let effectiveStart = min(start, selection)
            if showsLabel {
                DatePicker(title, selection: $selection, in: effectiveStart..., displayedComponents: [.date])
            } else {
                DatePicker(title, selection: $selection, in: effectiveStart..., displayedComponents: [.date])
                    .labelsHidden()
            }
        } else if showsLabel {
            DatePicker(title, selection: $selection, displayedComponents: [.date])
        } else {
            DatePicker(title, selection: $selection, displayedComponents: [.date])
                .labelsHidden()
        }
    }
}
