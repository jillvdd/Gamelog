import SwiftUI

/// 裁切目标：头像（圆形）或 app 图标（macOS 圆角矩形）。
enum CropKind {
    case avatar
    case icon

    /// 输出图边长（像素）。
    var targetSize: Int {
        switch self {
        case .avatar: 256
        case .icon: 1024
        }
    }

    var shape: CropShape {
        switch self {
        case .avatar: .circle
        case .icon: .roundedRect
        }
    }

    var titleKey: String {
        switch self {
        case .avatar: "crop.titleAvatar"
        case .icon: "crop.titleIcon"
        }
    }
}

enum CropShape {
    case circle
    case roundedRect
}

/// 上传图片的裁切面板：拖拽平移 + 缩放滑杆 + 遮罩实时预览。
/// 确定后把遮罩内的图像区域按目标形状裁出，输出指定尺寸的 PNG（avatar 256² / icon 1024²）。
struct ImageCropSheet: View {
    let kind: CropKind
    let sourceImage: AppImage
    var onCancel: () -> Void
    var onConfirm: (AppImage) -> Void

    @Environment(\.appLanguageCode) private var language
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var offset: CGSize = .zero
    /// 本次拖拽前的累计偏移基准（DragGesture.translation 相对每次手势起点，需自行累积）。
    @State private var dragBase: CGSize = .zero
    @State private var isDragging = false
    @State private var scale: CGFloat = 1.0
    @State private var pinchBaseScale: CGFloat? = nil
    @State private var canvasSide: CGFloat = 440

    /// 遮罩边长 = 画布边长 × 此比例。
    private let maskRatio: CGFloat = 0.85
    /// 最小缩放下限与 `maskRatio` 对齐（0.85），避免缩得过小时遮罩内露出空边。
    private static let minScale: CGFloat = 0.85
    private static let maxScale: CGFloat = 8.0

    private var isAtDefaultCrop: Bool {
        scale == 1.0 && offset == .zero
    }

    var body: some View {
        #if os(macOS)
        sheetContent(side: 440, controlWidth: 440, spacing: 16)
            .padding(24)
        #else
        NavigationStack {
            GeometryReader { geo in
                let isCompactHeight = geo.size.height < 440
                let verticalPadding: CGFloat = isCompactHeight ? 12 : 16
                let horizontalPadding: CGFloat = 16
                let spacing: CGFloat = isCompactHeight ? 10 : 16
                let axExtra: CGFloat = dynamicTypeSize.isAccessibilitySize ? 28 : 0
                // 标题与取消/保存位于顶部 inline 导航栏，视口内仅预留上下边距、间距与 44pt 缩放栏。
                let reservedHeight: CGFloat = verticalPadding * 2 + spacing + 48 + axExtra
                let availableWidth = max(140, geo.size.width - horizontalPadding * 2)
                let availableHeight = max(120, geo.size.height - reservedHeight)
                let side = min(440, availableWidth, availableHeight)
                let controlWidth = min(440, availableWidth)

                sheetContent(side: side, controlWidth: controlWidth, spacing: spacing)
                    .padding(.horizontal, horizontalPadding)
                    .padding(.vertical, verticalPadding)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
            }
            .navigationTitle(L10n.tr(kind.titleKey, lang: language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.tr("common.cancel", lang: language)) { onCancel() }
                        .keyboardShortcut(.cancelAction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.tr("common.save", lang: language)) { confirm() }
                        .keyboardShortcut("s", modifiers: .command)
                }
            }
        }
        #endif
    }

    private func sheetContent(side: CGFloat, controlWidth: CGFloat, spacing: CGFloat) -> some View {
        VStack(spacing: spacing) {
            #if os(macOS)
            LText(kind.titleKey)
                .font(.headline)
            #endif

            canvas(side: side)

            HStack(spacing: 12) {
                LText("crop.zoom")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Slider(value: $scale, in: Self.minScale...Self.maxScale)
                    .accessibilityLabel(L10n.tr("crop.zoom", lang: language))
                    .accessibilityValue(String(format: "%.1f×", scale))
                    .onChange(of: scale) { _, newScale in
                        offset = clampedOffset(offset, side: canvasSide, scale: newScale)
                        if !isDragging {
                            dragBase = offset
                        }
                    }
                Button {
                    offset = .zero
                    dragBase = .zero
                    scale = 1.0
                    pinchBaseScale = nil
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        #if os(macOS)
                        .frame(width: 28, height: 28)
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        #else
                        // 触控目标补足 44×44（HIG），与同族 `BannerCropSheet` 的重置按钮同一口径。
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                        #endif
                }
                #if os(macOS)
                .appStandardButton()
                .controlSize(.small)
                #else
                .buttonStyle(.borderless)
                #endif
                .disabled(isAtDefaultCrop)
                .help(L10n.tr("crop.reset", lang: language))
                .accessibilityLabel(L10n.tr("crop.reset", lang: language))
            }
            .frame(width: controlWidth)

            #if os(macOS)
            HStack(spacing: 12) {
                Spacer()
                Button(L10n.tr("common.cancel", lang: language)) { onCancel() }
                    .keyboardShortcut(.cancelAction)
                Button(L10n.tr("common.save", lang: language)) { confirm() }
                    .appPrimaryButton()
                    .keyboardShortcut(.defaultAction)
            }
            .frame(width: controlWidth)
            #endif
        }
    }

    // MARK: - 画布

    private func canvas(side: CGFloat) -> some View {
        let maskSide = side * maskRatio
        return ZStack {
            Rectangle()
                .fill(Color.semantic(.textBackground))

            Image(appImage: sourceImage)
                .resizable()
                .scaledToFill()
                .frame(width: side, height: side)
                // 先以自身中心缩放，再整体平移 → 图片中心 = 画布中心 + offset（与输出几何一致）
                .scaleEffect(scale, anchor: .center)
                .offset(offset)

            // 遮罩外暗化：黑底 + destinationOut 挖洞
            ZStack {
                Color.black.opacity(0.5)
                maskShape(maskSide)
                    .fill(Color.black)
                    .frame(width: maskSide, height: maskSide)
                    .blendMode(.destinationOut)
            }
            .compositingGroup()
            .frame(width: side, height: side)

            // 遮罩边框
            maskShape(maskSide)
                .stroke(Color.white.opacity(0.95), lineWidth: 2)
                .frame(width: maskSide, height: maskSide)
                .shadow(color: .black.opacity(0.4), radius: 1)
        }
        .frame(width: side, height: side)
        .clipped()
        .contentShape(Rectangle())
        .accessibilityLabel(L10n.tr(kind.titleKey, lang: language))
        .gesture(
            DragGesture()
                // translation 相对每次手势起点：以 dragBase 累积，否则第二次拖动会把图片拉回中心附近。
                .onChanged { value in
                    isDragging = true
                    let proposed = CGSize(
                        width: dragBase.width + value.translation.width,
                        height: dragBase.height + value.translation.height
                    )
                    offset = clampedOffset(proposed, side: side, scale: scale)
                }
                .onEnded { _ in
                    isDragging = false
                    dragBase = offset
                }
        )
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { value in
                    let base = pinchBaseScale ?? scale
                    if pinchBaseScale == nil { pinchBaseScale = base }
                    scale = min(max(base * value.magnification, Self.minScale), Self.maxScale)
                }
                .onEnded { _ in
                    pinchBaseScale = nil
                }
        )
        .onAppear {
            canvasSide = side
            offset = clampedOffset(offset, side: side, scale: scale)
            dragBase = offset
        }
        // iOS 画布随开合/旋转变化：按比例换算并重新钳制 offset 与 dragBase，保证裁区连续且不漂移。
        .onChange(of: side) { oldValue, newValue in
            guard newValue > 0 else { return }
            let rescaled: CGSize
            if oldValue > 0 {
                let ratio = newValue / oldValue
                rescaled = CGSize(width: offset.width * ratio, height: offset.height * ratio)
            } else {
                rescaled = offset
            }
            canvasSide = newValue
            offset = clampedOffset(rescaled, side: newValue, scale: scale)
            dragBase = offset
        }
    }

    /// 每轴允许的最大平移量（用已按显示方向归一化的 `sourceImage.size`，零位图开销且与 `renderCropped` 几何一致）。
    private func maxOffset(for side: CGFloat, scale: CGFloat) -> CGSize {
        let pw = sourceImage.size.width
        let ph = sourceImage.size.height
        guard side > 0, pw > 0, ph > 0 else { return .zero }
        let fitted = max(side / pw, side / ph)
        let displayScale = fitted * scale
        let maskSide = side * maskRatio
        return CGSize(
            width: max(0, (pw * displayScale - maskSide) / 2),
            height: max(0, (ph * displayScale - maskSide) / 2)
        )
    }

    private func clampedOffset(_ proposed: CGSize, side: CGFloat, scale: CGFloat) -> CGSize {
        let limit = maxOffset(for: side, scale: scale)
        return CGSize(
            width: min(max(proposed.width, -limit.width), limit.width),
            height: min(max(proposed.height, -limit.height), limit.height)
        )
    }

    private func maskShape(_ side: CGFloat) -> AnyShape {
        switch kind.shape {
        case .circle:
            return AnyShape(Circle())
        case .roundedRect:
            return AnyShape(RoundedRectangle(cornerRadius: side * 0.2237))
        }
    }

    // MARK: - 确认出图

    private func confirm() {
        guard let cg = Self.cgImage(from: sourceImage),
              let result = Self.renderCropped(
                  cg,
                  canvasSide: canvasSide,
                  offset: offset,
                  scale: scale,
                  maskSide: canvasSide * maskRatio,
                  kind: kind
              ) else { return }
        onConfirm(result)
    }

    // MARK: - 几何映射与渲染

    private static func cgImage(from image: AppImage) -> CGImage? {
        image.normalizedCGImage
    }

    /// 把「遮罩框在画布中的区域」映射回源图像素，按目标形状裁出并放大到目标尺寸。
    /// 坐标系：SwiftUI 画布 y 向下，CGImage y 向上；offset 为 SwiftUI 平移量。
    static func renderCropped(
        _ source: CGImage,
        canvasSide: CGFloat,
        offset: CGSize,
        scale: CGFloat,
        maskSide: CGFloat,
        kind: CropKind
    ) -> AppImage? {
        let pw = CGFloat(source.width)
        let ph = CGFloat(source.height)
        // Match the aspect-fill preview so non-square sources cover the crop mask.
        let fitted = max(canvasSide / pw, canvasSide / ph)
        let displayScale = fitted * scale

        // 遮罩中心相对图片中心 = -offset（SwiftUI）；转源像素时 y 需翻转
        let half = (maskSide / 2) / displayScale
        let cx = pw / 2 + (-offset.width) / displayScale
        let cy = ph / 2 + (offset.height) / displayScale
        let cropRect = CGRect(x: cx - half, y: cy - half, width: half * 2, height: half * 2)

        let t = kind.targetSize
        guard let ctx = CGContext(
            data: nil, width: t, height: t, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.clear(CGRect(x: 0, y: 0, width: t, height: t))
        ctx.saveGState()

        let full = CGRect(x: 0, y: 0, width: t, height: t)
        switch kind.shape {
        case .circle:
            ctx.addEllipse(in: full)
        case .roundedRect:
            ctx.addPath(CGPath(roundedRect: full, cornerWidth: CGFloat(t) * 0.2237, cornerHeight: CGFloat(t) * 0.2237, transform: nil))
        }
        ctx.clip()

        let s = CGFloat(t) / cropRect.width
        ctx.scaleBy(x: s, y: s)
        ctx.translateBy(x: -cropRect.minX, y: -cropRect.minY)
        ctx.draw(source, in: CGRect(x: 0, y: 0, width: pw, height: ph))
        ctx.restoreGState()

        guard let outCG = ctx.makeImage() else { return nil }
        return AppImage.fromCGImage(outCG, pixelSize: CGSize(width: t, height: t))
    }
}
