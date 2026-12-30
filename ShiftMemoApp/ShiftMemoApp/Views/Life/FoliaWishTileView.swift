import SwiftUI
import SwiftData
import Observation
#if canImport(UIKit)
import UIKit
#endif
#if canImport(CoreMotion)
import CoreMotion
#endif

// MARK: - Folia 磁贴样式选项（对应 folia-major 的 grid3dCardStyle）

enum FoliaTileCardStyle: String, CaseIterable, Identifiable {
    case immersiveCover = "沉浸封面"
    case polaroid = "拍立得"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .immersiveCover: return "rectangle.portrait.fill"
        case .polaroid: return "photo.artframe"
        }
    }
}

// MARK: - 封面缓存与主色调提取（ExploreLight + fallbackTint）

@MainActor
@Observable
final class TileCoverImageStore {
    static let shared = TileCoverImageStore()

    private let imageCache = NSCache<NSString, UIImage>()
    private var tintCache: [String: Color] = [:]
    private var inflightKeys = Set<String>()

    private init() {
        imageCache.countLimit = 80
    }

    func cachedImage(for key: String) -> UIImage? {
        guard !key.isEmpty else { return nil }
        return imageCache.object(forKey: key as NSString)
    }

    func tint(for item: WishBuyItem) -> Color {
        let key = tintKey(for: item)
        if let cached = tintCache[key] {
            return cached
        }
        return Self.fallbackTint(for: item.id.uuidString)
    }

    func loadIfNeeded(for item: WishBuyItem) async -> (image: UIImage?, tint: Color) {
        if let customData = item.customCoverData {
            let key = "data:\(item.id.uuidString):\(customData.count)"
            if let cached = imageCache.object(forKey: key as NSString) {
                let color = tintCache[key] ?? Self.extractDominantColor(from: cached) ?? Self.fallbackTint(for: item.id.uuidString)
                tintCache[key] = color
                return (cached, color)
            }
            if let img = UIImage(data: customData) {
                imageCache.setObject(img, forKey: key as NSString)
                let color = Self.extractDominantColor(from: img) ?? Self.fallbackTint(for: item.id.uuidString)
                tintCache[key] = color
                return (img, color)
            }
        }

        let urlStr = item.coverImageURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !urlStr.isEmpty, let url = URL(string: urlStr) else {
            let fallback = Self.fallbackTint(for: item.id.uuidString)
            return (nil, fallback)
        }

        if let cached = imageCache.object(forKey: urlStr as NSString) {
            let color = tintCache[urlStr] ?? Self.extractDominantColor(from: cached) ?? Self.fallbackTint(for: item.id.uuidString)
            tintCache[urlStr] = color
            return (cached, color)
        }

        guard !inflightKeys.contains(urlStr) else {
            return (nil, tintCache[urlStr] ?? Self.fallbackTint(for: item.id.uuidString))
        }
        inflightKeys.insert(urlStr)
        defer { inflightKeys.remove(urlStr) }

        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 8
            request.setValue(
                "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148 Safari/604.1",
                forHTTPHeaderField: "User-Agent"
            )
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return (nil, Self.fallbackTint(for: item.id.uuidString))
            }
            if let img = UIImage(data: data) {
                imageCache.setObject(img, forKey: urlStr as NSString)
                let color = Self.extractDominantColor(from: img) ?? Self.fallbackTint(for: item.id.uuidString)
                tintCache[urlStr] = color
                return (img, color)
            }
        } catch {
            // 静默回退到 Folia 风格确定性色相底色
        }

        return (nil, Self.fallbackTint(for: item.id.uuidString))
    }

    private func tintKey(for item: WishBuyItem) -> String {
        if let customData = item.customCoverData {
            return "data:\(item.id.uuidString):\(customData.count)"
        }
        if !item.coverImageURL.isEmpty {
            return item.coverImageURL
        }
        return item.id.uuidString
    }

    /// 与 folia-major RadioCard.tsx 一致的确定性 HSL 兜底色相
    static func fallbackTint(for id: String) -> Color {
        var sum = 0
        for scalar in id.unicodeScalars {
            sum += Int(scalar.value)
        }
        let hue = Double(abs(sum) % 360) / 360.0
        return Color(hue: hue, saturation: 0.56, brightness: 0.58)
    }

    private static func extractDominantColor(from image: UIImage) -> Color? {
        guard let cgImage = image.cgImage else { return nil }
        let sampleSize = 8
        var pixels = [UInt8](repeating: 0, count: sampleSize * sampleSize * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: sampleSize,
            height: sampleSize,
            bitsPerComponent: 8,
            bytesPerRow: sampleSize * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: sampleSize, height: sampleSize))

        var weightedR = 0.0
        var weightedG = 0.0
        var weightedB = 0.0
        var totalWeight = 0.0

        for i in 0..<(sampleSize * sampleSize) {
            let p = i * 4
            let r = Double(pixels[p]) / 255.0
            let g = Double(pixels[p + 1]) / 255.0
            let b = Double(pixels[p + 2]) / 255.0
            let maxC = max(r, max(g, b))
            let minC = min(r, min(g, b))
            let sat = maxC > 0 ? (maxC - minC) / maxC : 0
            // 优先采样更有色相的像素，过滤纯白商品底和纯黑阴影
            let weight = (maxC > 0.94 && sat < 0.08) || maxC < 0.08 ? 0.15 : (0.5 + sat * 2.5)
            weightedR += r * weight
            weightedG += g * weight
            weightedB += b * weight
            totalWeight += weight
        }

        guard totalWeight > 0 else { return nil }
        let avgR = weightedR / totalWeight
        let avgG = weightedG / totalWeight
        let avgB = weightedB / totalWeight

        var h: CGFloat = 0
        var s: CGFloat = 0
        var v: CGFloat = 0
        var a: CGFloat = 0
        UIColor(red: avgR, green: avgG, blue: avgB, alpha: 1.0).getHue(&h, saturation: &s, brightness: &v, alpha: &a)
        return Color(hue: Double(h), saturation: min(max(Double(s) * 1.15, 0.36), 0.78), brightness: min(max(Double(v), 0.42), 0.76))
    }
}

// MARK: - 陀螺仪 3D 视差倾斜引擎（仅在磁贴墙可见且未开启 Reduce Motion 时运行）

@MainActor
@Observable
final class FoliaMotionTiltManager {
    var tiltX: Double = 0 // -1...1 左右
    var tiltY: Double = 0 // -1...1 上下

    #if canImport(CoreMotion)
    private let motionManager = CMMotionManager()
    private var baseRoll: Double?
    private var basePitch: Double?
    #endif
    private var isActive = false

    func start(reduceMotion: Bool) {
        guard !reduceMotion, !isActive else { return }
        #if canImport(CoreMotion)
        guard motionManager.isDeviceMotionAvailable else { return }
        isActive = true
        baseRoll = nil
        basePitch = nil
        motionManager.deviceMotionUpdateInterval = 1.0 / 30.0
        motionManager.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let self, let data else { return }
            let roll = data.attitude.roll
            let pitch = data.attitude.pitch
            if self.baseRoll == nil || self.basePitch == nil {
                self.baseRoll = roll
                self.basePitch = pitch
            }
            let dRoll = roll - (self.baseRoll ?? 0)
            let dPitch = pitch - (self.basePitch ?? 0)
            // 慢慢回正基准姿态，避免改变握持姿势后磁贴一直偏向一侧
            self.baseRoll = (self.baseRoll ?? roll) * 0.985 + roll * 0.015
            self.basePitch = (self.basePitch ?? pitch) * 0.985 + pitch * 0.015

            let nx = max(-1.0, min(1.0, dRoll / 0.38))
            let ny = max(-1.0, min(1.0, dPitch / 0.38))
            self.tiltX = self.tiltX * 0.75 + nx * 0.25
            self.tiltY = self.tiltY * 0.75 + ny * 0.25
        }
        #endif
    }

    func stop() {
        guard isActive else { return }
        isActive = false
        #if canImport(CoreMotion)
        motionManager.stopDeviceMotionUpdates()
        baseRoll = nil
        basePitch = nil
        #endif
        tiltX = 0
        tiltY = 0
    }
}

// MARK: - 无闪烁 180° 3D 翻牌修饰器（精确在 90° 处切换正/背面）

private struct FlipFaceModifier: ViewModifier, Animatable {
    var angle: Double
    let isBack: Bool

    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    func body(content: Content) -> some View {
        let normalized = angle.truncatingRemainder(dividingBy: 360)
        let absAngle = normalized < 0 ? normalized + 360 : normalized
        let showingBack = absAngle >= 90 && absAngle <= 270
        let visible = isBack ? showingBack : !showingBack

        return content
            .rotation3DEffect(
                .degrees(isBack ? angle + 180 : angle),
                axis: (x: 0, y: 1, z: 0),
                perspective: 0.46
            )
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(visible)
    }
}

// MARK: - Folia 风格可交互收藏商品磁贴

struct FoliaWishTileView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    let item: WishBuyItem
    let cardStyle: FoliaTileCardStyle
    let tiltManager: FoliaMotionTiltManager
    let isFocused: Bool
    let isRefreshingPrice: Bool

    let onFocus: () -> Void
    let onOpenCompare: () -> Void
    let onRefreshPrice: () -> Void
    let onOpenOriginalLink: () -> Void
    let onToggleFavorite: () -> Void
    let onTogglePurchased: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State private var isFlipped: Bool = false
    @State private var loadedImage: UIImage?
    @State private var dominantTint: Color
    @State private var discRotation: Double = 0
    @State private var flipHapticTrigger: Int = 0

    init(
        item: WishBuyItem,
        cardStyle: FoliaTileCardStyle,
        tiltManager: FoliaMotionTiltManager,
        isFocused: Bool,
        isRefreshingPrice: Bool,
        onFocus: @escaping () -> Void,
        onOpenCompare: @escaping () -> Void,
        onRefreshPrice: @escaping () -> Void,
        onOpenOriginalLink: @escaping () -> Void,
        onToggleFavorite: @escaping () -> Void,
        onTogglePurchased: @escaping () -> Void,
        onEdit: @escaping () -> Void,
        onDelete: @escaping () -> Void
    ) {
        self.item = item
        self.cardStyle = cardStyle
        self.tiltManager = tiltManager
        self.isFocused = isFocused
        self.isRefreshingPrice = isRefreshingPrice
        self.onFocus = onFocus
        self.onOpenCompare = onOpenCompare
        self.onRefreshPrice = onRefreshPrice
        self.onOpenOriginalLink = onOpenOriginalLink
        self.onToggleFavorite = onToggleFavorite
        self.onTogglePurchased = onTogglePurchased
        self.onEdit = onEdit
        self.onDelete = onDelete
        self._dominantTint = State(initialValue: TileCoverImageStore.shared.tint(for: item))
    }

    private var nx: Double { reduceMotion ? 0 : tiltManager.tiltX }
    private var ny: Double { reduceMotion ? 0 : tiltManager.tiltY }
    private var cardHeight: CGFloat { cardStyle == .polaroid ? 248 : 226 }
    private var cardCornerRadius: CGFloat { cardStyle == .polaroid ? 18 : 20 }

    var body: some View {
        ZStack(alignment: .center) {
            // Folia 标志性露边黑胶唱片 / 价格雷达盘（.explore-record）
            if item.isFavoriteTile && !isFlipped {
                peekingVinylDisc
                    .offset(x: isFocused ? 18 : 13, y: cardStyle == .polaroid ? -18 : -4)
                    .rotation3DEffect(
                        .degrees(ny * -6),
                        axis: (x: 1, y: 0, z: 0),
                        perspective: 0.45
                    )
                    .allowsHitTesting(false)
            }

            // 正背面 3D 双面翻牌主体（RadioCard 机制）
            ZStack {
                frontFace
                    .modifier(FlipFaceModifier(angle: isFlipped ? 180 : 0, isBack: false))

                backFace
                    .modifier(FlipFaceModifier(angle: isFlipped ? 180 : 0, isBack: true))
            }
            .frame(height: cardHeight)
            .shadow(
                color: dominantTint.opacity(isFocused ? (colorScheme == .dark ? 0.48 : 0.34) : (colorScheme == .dark ? 0.30 : 0.16)),
                radius: isFocused ? 18 : 10,
                x: CGFloat(-nx * 6),
                y: CGFloat(8 - ny * 4)
            )
            // 随陀螺仪 3D 透视倾斜（perspective: 0.45，最大 ~9°）
            .rotation3DEffect(
                .degrees(nx * 9.0),
                axis: (x: 0, y: 1, z: 0),
                perspective: 0.45
            )
            .rotation3DEffect(
                .degrees(-ny * 9.0),
                axis: (x: 1, y: 0, z: 0),
                perspective: 0.45
            )
            .scaleEffect(item.isPurchased ? 0.98 : 1.0)
            .opacity(item.isPurchased ? 0.72 : 1.0)
        }
        .padding(.trailing, item.isFavoriteTile ? 10 : 0)
        .contentShape(RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous))
        .onTapGesture(count: 2) {
            onFocus()
            onOpenCompare()
        }
        .onTapGesture(count: 1) {
            onFocus()
            toggleFlip()
        }
        .contextMenu {
            Button {
                onOpenCompare()
            } label: {
                Label("全网比价与查史低", systemImage: "chart.xyaxis.line")
            }

            Button {
                onRefreshPrice()
            } label: {
                Label("刷新最新价格", systemImage: "arrow.clockwise")
            }

            if item.preferredLinkURL != nil {
                Button {
                    onOpenOriginalLink()
                } label: {
                    Label("打开商品链接", systemImage: "safari")
                }
            }

            Button {
                onToggleFavorite()
            } label: {
                Label(item.isFavoriteTile ? "移出收藏磁贴" : "加入收藏磁贴", systemImage: item.isFavoriteTile ? "star.slash" : "star.fill")
            }

            Button {
                onTogglePurchased()
            } label: {
                Label(item.isPurchased ? "移回待买" : "标记已买", systemImage: item.isPurchased ? "arrow.uturn.backward.circle" : "checkmark.circle")
            }

            Button {
                onEdit()
            } label: {
                Label("编辑商品与封面", systemImage: "pencil")
            }

            Divider()

            Button(role: .destructive) {
                onDelete()
            } label: {
                Label("删除", systemImage: "trash")
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: flipHapticTrigger)
        .task(id: "\(item.coverImageURL)-\(item.customCoverData?.count ?? 0)") {
            let loaded = await TileCoverImageStore.shared.loadIfNeeded(for: item)
            loadedImage = loaded.image
            dominantTint = loaded.tint
        }
        .onChange(of: isRefreshingPrice) { _, refreshing in
            if refreshing && !reduceMotion {
                withAnimation(.linear(duration: 2.2).repeatForever(autoreverses: false)) {
                    discRotation = 360
                }
            } else {
                withAnimation(.easeOut(duration: 0.4)) {
                    discRotation = 0
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.name)，\(item.platform.rawValue)，当前价 \(Int(item.estimatedPrice.rounded())) 元，\(item.priceVerdict.label)")
        .accessibilityHint("轻点翻转查看价格走势与比价操作，双击打开历史低价曲线浏览器")
    }

    private func toggleFlip() {
        flipHapticTrigger += 1
        if reduceMotion {
            withAnimation(AppMotion.reduced) {
                isFlipped.toggle()
            }
        } else {
            withAnimation(.spring(duration: 0.52, bounce: 0.14)) {
                isFlipped.toggle()
            }
        }
    }

    // MARK: - 露边唱片 / 价格雷达盘（Folia .explore-record）

    private var peekingVinylDisc: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color(white: 0.10),
                            Color(white: 0.06),
                            Color(white: 0.13),
                            Color(white: 0.05),
                            Color(white: 0.12),
                            Color(white: 0.04)
                        ],
                        center: .center,
                        startRadius: 12,
                        endRadius: 68
                    )
                )
            // 唱片纹路细环
            Circle()
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                .padding(14)
            Circle()
                .strokeBorder(Color.white.opacity(0.06), lineWidth: 1)
                .padding(24)
            Circle()
                .strokeBorder(Color.white.opacity(0.05), lineWidth: 1)
                .padding(34)

            // 锥形双反光高光
            Circle()
                .fill(
                    AngularGradient(
                        colors: [
                            .clear,
                            Color.white.opacity(0.18),
                            .clear,
                            .clear,
                            Color.white.opacity(0.16),
                            .clear
                        ],
                        center: .center,
                        angle: .degrees(25)
                    )
                )
            // 中心主题色圆心标签
            Circle()
                .fill(dominantTint.opacity(0.88))
                .frame(width: 34, height: 34)
            Circle()
                .fill(Color.black.opacity(0.82))
                .frame(width: 8, height: 8)
            Circle()
                .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8)
        }
        .frame(width: 128, height: 128)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .rotationEffect(.degrees(discRotation))
    }

    // MARK: - 正面（沉浸封面 / 拍立得）

    private var frontFace: some View {
        Group {
            if cardStyle == .polaroid {
                polaroidFront
            } else {
                immersiveFront
            }
        }
    }

    private var immersiveFront: some View {
        ZStack(alignment: .bottomLeading) {
            coverArtwork
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()

            // 底部可读性渐变遮罩
            LinearGradient(
                colors: [
                    Color.black.opacity(0.05),
                    Color.black.opacity(0.22),
                    Color.black.opacity(0.76)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            // 动态追光玻璃高光（Folia .explore-sheen）
            sheenOverlay

            // 悬浮顶部徽章层（.explore-float +6pt 视差浮动）
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 4) {
                    platformPill
                    Spacer(minLength: 4)
                    favoriteButton
                }
                .padding(10)
                .offset(x: CGFloat(nx * 5), y: CGFloat(ny * 5))

                Spacer()

                // 底部标题 + 价格 + 史低差价
                VStack(alignment: .leading, spacing: 4) {
                    verdictPill
                        .offset(x: CGFloat(nx * 3.5), y: CGFloat(ny * 3.5))

                    Text(item.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    HStack(alignment: .lastTextBaseline, spacing: 6) {
                        Text("¥\(Int(item.estimatedPrice.rounded()))")
                            .font(.headline.weight(.bold).monospacedDigit())
                            .foregroundStyle(Color.white)
                            .contentTransition(.numericText())

                        if let lowText = historicalLowCaption {
                            Text(lowText)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(Color.white.opacity(0.80))
                                .lineLimit(1)
                        }

                        Spacer(minLength: 0)

                        flipIconButton(tint: Color.white.opacity(0.92), bg: Color.white.opacity(0.20))
                    }
                }
                .padding(12)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isFocused ? 0.65 : 0.34),
                            dominantTint.opacity(isFocused ? 0.55 : 0.16),
                            Color.white.opacity(0.12)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: isFocused ? 1.5 : 1.0
                )
        )
    }

    private var polaroidFront: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                coverArtwork
                    .frame(maxWidth: .infinity)
                    .frame(height: 148)
                    .clipped()

                sheenOverlay

                HStack {
                    platformPill
                    Spacer(minLength: 4)
                    favoriteButton
                }
                .padding(8)
                .offset(x: CGFloat(nx * 4.5), y: CGFloat(ny * 4.5))

                VStack {
                    Spacer()
                    HStack {
                        verdictPill
                        Spacer()
                    }
                    .padding(8)
                }
                .offset(x: CGFloat(nx * 3), y: CGFloat(ny * 3))
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(8)

            VStack(alignment: .leading, spacing: 4) {
                Text(item.name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(colorScheme == .dark ? Color.white : Color(red: 0.10, green: 0.10, blue: 0.12))
                    .lineLimit(2)

                Spacer(minLength: 0)

                HStack(alignment: .lastTextBaseline, spacing: 4) {
                    Text("¥\(Int(item.estimatedPrice.rounded()))")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(dominantTint)
                        .contentTransition(.numericText())

                    if let low = item.effectiveHistoricalLow, low > 0 {
                        Text("史低¥\(Int(low.rounded()))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Color.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 0)

                    flipIconButton(tint: AppTheme.textPrimary, bg: AppTheme.raised)
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(
            RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
                .fill(colorScheme == .dark ? Color(red: 0.14, green: 0.14, blue: 0.16) : Color(red: 0.99, green: 0.985, blue: 0.975))
        )
        .overlay(
            RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
                .strokeBorder(
                    isFocused ? dominantTint.opacity(0.65) : AppTheme.hairline,
                    lineWidth: isFocused ? 1.5 : 1.0
                )
        )
    }

    // MARK: - 背面（棱纹毛玻璃 + 历史价格走势图 + 跨平台报价 + 快捷操作）

    private var backFace: some View {
        ZStack {
            // 模糊封面底色
            coverArtwork
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .blur(radius: 24)
                .scaleEffect(1.25)

            // 毛玻璃 + 纵向棱纹玻璃质感（参考 RadioCard 背面）
            Rectangle()
                .fill(.ultraThinMaterial)

            HStack(spacing: 5) {
                ForEach(0..<18, id: \.self) { _ in
                    LinearGradient(
                        colors: [Color.white.opacity(0.08), Color.clear, Color.black.opacity(0.06)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                }
            }
            .allowsHitTesting(false)

            // 内容区
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)
                        Text(item.historicalLowNote.isEmpty ? "点比价按钮查看全历史曲线" : item.historicalLowNote)
                            .font(.system(size: 10))
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 2)
                    flipIconButton(tint: AppTheme.textPrimary, bg: AppTheme.card.opacity(0.65))
                }

                // 历史价格折线 Sparkline
                WishPriceSparklineView(
                    points: item.priceHistory,
                    currentPrice: item.estimatedPrice,
                    historicalLow: item.effectiveHistoricalLow,
                    tint: dominantTint
                )
                .frame(height: 68)

                // 跨平台比价参考标签
                if !item.platformQuotes.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(item.platformQuotes.prefix(3)) { quote in
                                HStack(spacing: 3) {
                                    Circle()
                                        .fill(quote.platform.brandColor)
                                        .frame(width: 5, height: 5)
                                    Text("\(quote.platform.shortLabel) ¥\(Int(quote.price.rounded()))")
                                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(AppTheme.textPrimary)
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(AppTheme.card.opacity(0.75)))
                            }
                        }
                    }
                } else {
                    HStack(spacing: 4) {
                        Image(systemName: "chart.bar.xaxis")
                            .font(.system(size: 10))
                        Text("暂无多平台报价，点「比价」查全网")
                            .font(.system(size: 10))
                    }
                    .foregroundStyle(AppTheme.textMuted)
                }

                Spacer(minLength: 0)

                // 4 枚快捷触控按钮
                HStack(spacing: 6) {
                    backActionButton(title: "比价", icon: "chart.xyaxis.line", highlight: true, action: onOpenCompare)
                    backActionButton(title: isRefreshingPrice ? "..." : "刷新", icon: "arrow.clockwise", highlight: false, action: onRefreshPrice)
                    backActionButton(title: "直达", icon: "safari", highlight: false, action: {
                        if item.preferredLinkURL != nil {
                            onOpenOriginalLink()
                        } else {
                            onOpenCompare()
                        }
                    })
                    backActionButton(title: "编辑", icon: "pencil", highlight: false, action: onEdit)
                }
            }
            .padding(10)
        }
        .clipShape(RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
                .strokeBorder(dominantTint.opacity(0.45), lineWidth: 1.2)
        )
    }

    // MARK: - 子组件

    private var coverArtwork: some View {
        ZStack {
            LinearGradient(
                colors: [
                    dominantTint.opacity(0.95),
                    dominantTint.opacity(0.62),
                    Color(red: 0.10, green: 0.11, blue: 0.16)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            if let loadedImage {
                Image(uiImage: loadedImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                // 无封面图时的精致符号海报构图
                ZStack {
                    Circle()
                        .fill(Color.white.opacity(0.14))
                        .frame(width: 96, height: 96)
                        .offset(x: 24, y: -22)

                    Circle()
                        .strokeBorder(Color.white.opacity(0.20), lineWidth: 1)
                        .frame(width: 120, height: 120)
                        .offset(x: -36, y: 18)

                    Image(systemName: groupSymbol(for: item.groupName))
                        .font(.system(size: 46, weight: .light))
                        .foregroundStyle(Color.white.opacity(0.88))
                        .offset(x: CGFloat(nx * 4), y: CGFloat(ny * 4 - 16))
                }
            }
        }
    }

    private var sheenOverlay: some View {
        RadialGradient(
            colors: [
                Color.white.opacity(0.28),
                Color.white.opacity(0.06),
                Color.clear
            ],
            center: UnitPoint(x: 0.5 + nx * 0.45, y: 0.35 + ny * 0.45),
            startRadius: 4,
            endRadius: 150
        )
        .blendMode(.plusLighter)
        .allowsHitTesting(false)
    }

    private var platformPill: some View {
        HStack(spacing: 3) {
            Circle()
                .fill(item.platform.brandColor)
                .frame(width: 5, height: 5)
            Text(item.platform.shortLabel)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.white)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3.5)
        .background(Capsule().fill(Color.black.opacity(0.50)))
    }

    private var verdictPill: some View {
        let verdict = item.priceVerdict
        return HStack(spacing: 3) {
            Image(systemName: verdict.systemImage)
                .font(.system(size: 9, weight: .bold))
            Text(verdict.label)
                .font(.system(size: 10, weight: .semibold))
        }
        .foregroundStyle(Color.white)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(verdict.badgeColor.opacity(0.92)))
    }

    private var favoriteButton: some View {
        Button {
            onToggleFavorite()
        } label: {
            Image(systemName: item.isFavoriteTile ? "star.fill" : "star")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(item.isFavoriteTile ? Color.yellow : Color.white.opacity(0.85))
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.black.opacity(0.40)))
        }
        .buttonStyle(.tactileControl)
        .accessibilityLabel(item.isFavoriteTile ? "移出收藏磁贴" : "加入收藏磁贴")
    }

    private func flipIconButton(tint: Color, bg: Color) -> some View {
        Button {
            onFocus()
            toggleFlip()
        } label: {
            Image(systemName: isFlipped ? "arrow.uturn.left" : "chart.line.uptrend.xyaxis")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .background(Circle().fill(bg))
        }
        .buttonStyle(.tactileControl)
        .accessibilityLabel(isFlipped ? "翻回商品封面" : "翻转查看价格走势")
    }

    private func backActionButton(
        title: String,
        icon: String,
        highlight: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(highlight ? Color.white : AppTheme.textPrimary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(highlight ? dominantTint : AppTheme.card.opacity(0.72))
            )
        }
        .buttonStyle(.tactileControl)
    }

    private var historicalLowCaption: String? {
        guard let low = item.effectiveHistoricalLow, low > 0 else {
            return nil
        }
        if let diff = item.diffFromHistoricalLow, diff > 1 {
            return "史低¥\(Int(low.rounded()))"
        }
        return "已至史低"
    }

    private func groupSymbol(for group: String) -> String {
        if group.contains("数码") || group.contains("外设") { return "headphones" }
        if group.contains("游戏") || group.contains("周边") { return "gamecontroller.fill" }
        if group.contains("居家") || group.contains("生活") { return "lamp.desk.fill" }
        if group.contains("服饰") || group.contains("鞋") || group.contains("包") { return "bag.fill" }
        return "gift.fill"
    }
}

// MARK: - 历史价格走势微图（背面 Sparkline）

struct WishPriceSparklineView: View {
    let points: [WishPricePoint]
    let currentPrice: Double
    let historicalLow: Double?
    let tint: Color

    private var displayPoints: [WishPricePoint] {
        if points.count >= 2 { return points }
        var out = points
        if let low = historicalLow, low > 0, !out.contains(where: { abs($0.price - low) < 0.5 }) {
            out.insert(
                WishPricePoint(
                    date: Calendar.current.date(byAdding: .day, value: -14, to: .now) ?? .now,
                    price: low,
                    tag: "史低"
                ),
                at: 0
            )
        }
        if currentPrice > 0, out.isEmpty || (out.count == 1 && abs((out.first?.price ?? 0) - currentPrice) >= 0.5) {
            out.append(WishPricePoint(date: .now, price: currentPrice, tag: "当前"))
        }
        return out.sorted { $0.date < $1.date }
    }

    var body: some View {
        let pts = displayPoints
        return VStack(spacing: 4) {
            if pts.count >= 2 {
                GeometryReader { geo in
                    let w = geo.size.width
                    let h = max(geo.size.height - 6, 20)
                    let prices = pts.map(\.price) + (historicalLow.map { [$0] } ?? [])
                    let minP = (prices.min() ?? 0) * 0.96
                    let maxP = max((prices.max() ?? 1) * 1.04, minP + 1)
                    let range = max(maxP - minP, 1)

                    let coords: [CGPoint] = pts.enumerated().map { idx, pt in
                        let x = w * CGFloat(idx) / CGFloat(max(pts.count - 1, 1))
                        let y = h - CGFloat((pt.price - minP) / range) * h + 3
                        return CGPoint(x: x, y: y)
                    }

                    ZStack {
                        // 历史低价虚线参考
                        if let low = historicalLow, low > 0 {
                            let lowY = h - CGFloat((low - minP) / range) * h + 3
                            Path { path in
                                path.move(to: CGPoint(x: 0, y: lowY))
                                path.addLine(to: CGPoint(x: w, y: lowY))
                            }
                            .stroke(AppTheme.positive.opacity(0.75), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        }

                        // 渐变面积
                        Path { path in
                            guard let first = coords.first, let last = coords.last else { return }
                            path.move(to: CGPoint(x: first.x, y: h + 3))
                            path.addLine(to: first)
                            for c in coords.dropFirst() {
                                path.addLine(to: c)
                            }
                            path.addLine(to: CGPoint(x: last.x, y: h + 3))
                            path.closeSubpath()
                        }
                        .fill(
                            LinearGradient(
                                colors: [tint.opacity(0.32), tint.opacity(0.02)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                        // 主折线
                        Path { path in
                            guard let first = coords.first else { return }
                            path.move(to: first)
                            for c in coords.dropFirst() {
                                path.addLine(to: c)
                            }
                        }
                        .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

                        // 端点圆点
                        if let last = coords.last {
                            Circle()
                                .fill(Color.white)
                                .frame(width: 7, height: 7)
                                .overlay(Circle().stroke(tint, lineWidth: 2))
                                .position(last)
                        }
                    }
                }
            } else {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(AppTheme.card.opacity(0.35))
                    .overlay(
                        Text("点「比价」或「刷新」积累走势")
                            .font(.system(size: 10))
                            .foregroundStyle(AppTheme.textMuted)
                    )
            }

            HStack {
                if let low = historicalLow, low > 0 {
                    Text("史低 ¥\(Int(low.rounded()))")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(AppTheme.positive)
                } else {
                    Text("史低待录入")
                        .font(.system(size: 10))
                        .foregroundStyle(AppTheme.textMuted)
                }
                Spacer()
                Text("现价 ¥\(Int(currentPrice.rounded()))")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(AppTheme.textPrimary)
            }
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(AppTheme.card.opacity(0.45))
        )
    }
}
