import SwiftUI
import SwiftData
import Observation
import ImageIO
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Folia 磁贴样式选项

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

// MARK: - 封面缓存与后台下采样（<=360px，保障 60fps 滑动）

@MainActor
@Observable
final class TileCoverImageStore {
    static let shared = TileCoverImageStore()

    private let imageCache = NSCache<NSString, UIImage>()
    private var tintCache: [String: Color] = [:]
    private var inflightKeys = Set<String>()

    private init() {
        imageCache.countLimit = 80
        imageCache.totalCostLimit = 32 * 1024 * 1024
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
                let color = tintCache[key] ?? Self.fallbackTint(for: item.id.uuidString)
                return (cached, color)
            }
            let decoded = await Self.downsampleAndTint(data: customData, maxPixel: 360)
            if let img = decoded.image {
                let cost = Int(img.size.width * img.size.height * 4)
                imageCache.setObject(img, forKey: key as NSString, cost: cost)
                let color = decoded.tint ?? Self.fallbackTint(for: item.id.uuidString)
                tintCache[key] = color
                return (img, color)
            }
        }

        let urlStr = item.coverImageURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !urlStr.isEmpty, let url = URL(string: urlStr) else {
            return (nil, Self.fallbackTint(for: item.id.uuidString))
        }

        if let cached = imageCache.object(forKey: urlStr as NSString) {
            let color = tintCache[urlStr] ?? Self.fallbackTint(for: item.id.uuidString)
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
            let lower = urlStr.lowercased()
            if lower.contains("360buyimg") || lower.contains("jd.com") {
                request.setValue("https://item.jd.com/", forHTTPHeaderField: "Referer")
            } else if lower.contains("alicdn") || lower.contains("taobao") || lower.contains("tmall") {
                request.setValue("https://item.taobao.com/", forHTTPHeaderField: "Referer")
            }
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return (nil, Self.fallbackTint(for: item.id.uuidString))
            }
            let decoded = await Self.downsampleAndTint(data: data, maxPixel: 360)
            if let img = decoded.image {
                let cost = Int(img.size.width * img.size.height * 4)
                imageCache.setObject(img, forKey: urlStr as NSString, cost: cost)
                let color = decoded.tint ?? Self.fallbackTint(for: item.id.uuidString)
                tintCache[urlStr] = color
                return (img, color)
            }
        } catch {
            // 静默回退到确定性色相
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

    static func fallbackTint(for id: String) -> Color {
        var sum = 0
        for scalar in id.unicodeScalars {
            sum += Int(scalar.value)
        }
        let hue = Double(abs(sum) % 360) / 360.0
        return Color(hue: hue, saturation: 0.44, brightness: 0.56)
    }

    private static func downsampleAndTint(data: Data, maxPixel: Int) async -> (image: UIImage?, tint: Color?) {
        await Task.detached(priority: .userInitiated) { () -> (UIImage?, Color?) in
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                return (nil, nil)
            }
            let uiImage = UIImage(cgImage: cgImage)
            let tint = extractDominantColor(from: cgImage)
            return (uiImage, tint)
        }.value
    }

    nonisolated private static func extractDominantColor(from cgImage: CGImage) -> Color? {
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
            let weight = (maxC > 0.94 && sat < 0.08) || maxC < 0.08 ? 0.15 : (0.5 + sat * 2.5)
            weightedR += r * weight
            weightedG += g * weight
            weightedB += b * weight
            totalWeight += weight
        }

        guard totalWeight > 0 else { return nil }
        var h: CGFloat = 0
        var s: CGFloat = 0
        var v: CGFloat = 0
        var a: CGFloat = 0
        UIColor(red: weightedR / totalWeight, green: weightedG / totalWeight, blue: weightedB / totalWeight, alpha: 1.0)
            .getHue(&h, saturation: &s, brightness: &v, alpha: &a)
        return Color(hue: Double(h), saturation: min(max(Double(s) * 1.05, 0.30), 0.66), brightness: min(max(Double(v), 0.40), 0.72))
    }
}

// MARK: - 无闪烁 180° 3D 翻牌修饰器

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
                perspective: 0.48
            )
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(visible)
    }
}

// MARK: - 60fps 拟物挂钩收藏磁贴（按需挂载背面 + 缓存 JSON 解码 + 零 30Hz 重绘）

struct FoliaWishTileView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    let item: WishBuyItem
    let cardStyle: FoliaTileCardStyle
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
    @State private var isAnimatingFlip: Bool = false
    @State private var loadedImage: UIImage?
    @State private var dominantTint: Color
    @State private var flipHapticTrigger: Int = 0
    @State private var cachedHistory: [WishPricePoint] = []
    @State private var cachedQuotes: [PlatformPriceQuote] = []

    init(
        item: WishBuyItem,
        cardStyle: FoliaTileCardStyle,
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

    private var cardHeight: CGFloat { cardStyle == .polaroid ? 252 : 232 }
    private var cardCornerRadius: CGFloat { cardStyle == .polaroid ? 16 : 18 }

    private var effectiveHistoricalLow: Double? {
        var vals: [Double] = []
        if let low = item.historicalLowPrice, low > 0 { vals.append(low) }
        for pt in cachedHistory where pt.price > 0 { vals.append(pt.price) }
        for q in cachedQuotes where q.price > 0 { vals.append(q.price) }
        return vals.min()
    }

    private var computedVerdict: WishPriceVerdict {
        guard item.estimatedPrice > 0 else { return .tracking }
        if let target = item.targetPrice, target > 0, item.estimatedPrice <= target {
            return .targetReached
        }
        guard let low = effectiveHistoricalLow, low > 0 else { return .tracking }
        if item.estimatedPrice <= low * 1.005 { return .historicalLow }
        if item.estimatedPrice <= low * 1.12 { return .nearLow }
        return .waitPromo
    }

    var body: some View {
        let verdict = computedVerdict
        let isHistLow = verdict == .historicalLow || verdict == .targetReached

        VStack(spacing: 0) {
            // 顶部 3D 拉丝金属挂钩夹具
            metalHangingClip
                .zIndex(3)

            ZStack(alignment: .trailing) {
                if item.isFavoriteTile && !isFlipped {
                    // 唱片严格保持在当前网格列宽内部，绝不向右伸出覆盖相邻磁贴
                    peekingVinylDisc
                        .offset(y: cardStyle == .polaroid ? -12 : 0)
                        .allowsHitTesting(false)
                }

                ZStack {
                    frontFace(verdict: verdict)
                        .modifier(FlipFaceModifier(angle: isFlipped ? 180 : 0, isBack: false))

                    // 仅在翻转或翻转动画期间挂载背面，保障 60fps
                    if isFlipped || isAnimatingFlip {
                        backFace
                            .modifier(FlipFaceModifier(angle: isFlipped ? 180 : 0, isBack: true))
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: cardHeight)
                .padding(.trailing, item.isFavoriteTile && !isFlipped ? 12 : 0)
                .shadow(
                    color: isHistLow
                        ? AppTheme.positive.opacity(colorScheme == .dark ? 0.34 : 0.24)
                        : Color.black.opacity(colorScheme == .dark ? 0.30 : 0.10),
                    radius: isFocused ? 10 : 6,
                    x: 0,
                    y: isFocused ? 5 : 3
                )
                .opacity(item.isPurchased ? 0.72 : 1.0)
            }
            .frame(maxWidth: .infinity)
            .frame(height: cardHeight)
            .offset(y: -4)
        }
        .frame(maxWidth: .infinity)
        .clipped()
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
            Button { onOpenCompare() } label: {
                Label("全网比价与查史低", systemImage: "chart.xyaxis.line")
            }
            Button { onRefreshPrice() } label: {
                Label("刷新最新价格", systemImage: "arrow.clockwise")
            }
            if item.preferredLinkURL != nil {
                Button { onOpenOriginalLink() } label: {
                    Label("打开商品链接", systemImage: "safari")
                }
            }
            Button { onToggleFavorite() } label: {
                Label(item.isFavoriteTile ? "移出收藏磁贴" : "加入收藏磁贴", systemImage: item.isFavoriteTile ? "star.slash" : "star.fill")
            }
            Button { onTogglePurchased() } label: {
                Label(item.isPurchased ? "移回待买" : "标记已买", systemImage: item.isPurchased ? "arrow.uturn.backward.circle" : "checkmark.circle")
            }
            Button { onEdit() } label: {
                Label("编辑商品与封面", systemImage: "pencil")
            }
            Divider()
            Button(role: .destructive) { onDelete() } label: {
                Label("删除", systemImage: "trash")
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: flipHapticTrigger)
        .onAppear {
            decodeCachedJSON()
        }
        .onChange(of: item.priceHistoryJSON) { _, _ in
            decodeCachedJSON()
        }
        .onChange(of: item.platformQuotesJSON) { _, _ in
            decodeCachedJSON()
        }
        .task(id: "\(item.coverImageURL)-\(item.customCoverData?.count ?? 0)") {
            let loaded = await TileCoverImageStore.shared.loadIfNeeded(for: item)
            loadedImage = loaded.image
            dominantTint = loaded.tint
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.name)，\(item.platform.rawValue)，当前价 \(Int(item.estimatedPrice.rounded())) 元，\(verdict.label)")
        .accessibilityHint("轻点翻转查看价格走势与比价操作，双击打开历史低价曲线")
    }

    private func decodeCachedJSON() {
        cachedHistory = item.priceHistory
        cachedQuotes = item.platformQuotes
    }

    private func toggleFlip() {
        flipHapticTrigger += 1
        isAnimatingFlip = true
        if reduceMotion {
            withAnimation(AppMotion.reduced) {
                isFlipped.toggle()
            }
            isAnimatingFlip = false
        } else {
            withAnimation(.snappy(duration: 0.42, extraBounce: 0.04)) {
                isFlipped.toggle()
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 460_000_000)
                isAnimatingFlip = false
            }
        }
    }

    // MARK: - 顶部 3D 拉丝金属挂钩夹具

    private var metalHangingClip: some View {
        ZStack {
            Capsule()
                .fill(
                    LinearGradient(
                        colors: [
                            Color(white: colorScheme == .dark ? 0.56 : 0.96),
                            Color(white: colorScheme == .dark ? 0.30 : 0.72),
                            Color(white: colorScheme == .dark ? 0.44 : 0.88)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 32, height: 12)
                .overlay(
                    Capsule()
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(colorScheme == .dark ? 0.38 : 0.92), Color.black.opacity(0.22)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.9
                        )
                )

            // 内凹铆钉挂孔
            Circle()
                .fill(
                    LinearGradient(
                        colors: [Color.black.opacity(0.38), AppTheme.bg],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 5, height: 5)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.55), lineWidth: 0.5))
        }
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.44 : 0.24), radius: 2.5, x: 0, y: 2)
    }

    // MARK: - 露边黑胶唱片（严格限定 108pt 宽度与角向光泽，零常驻旋转）

    private var peekingVinylDisc: some View {
        ZStack {
            Circle()
                .fill(Color(white: 0.07))

            // 唱片角向镜面反光楔形
            Circle()
                .fill(
                    AngularGradient(
                        gradient: Gradient(colors: [
                            Color.clear,
                            Color.white.opacity(0.18),
                            Color.clear,
                            Color.clear,
                            Color.white.opacity(0.14),
                            Color.clear
                        ]),
                        center: .center
                    )
                )
                .blendMode(.screen)

            // 精密音轨微槽
            ForEach([8.0, 15.0, 22.0, 29.0], id: \.self) { inset in
                Circle()
                    .strokeBorder(Color.white.opacity(inset == 15.0 ? 0.11 : 0.06), lineWidth: 0.7)
                    .padding(inset)
            }

            Circle()
                .fill(dominantTint.opacity(0.90))
                .frame(width: 30, height: 30)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.7))

            Circle()
                .fill(Color.black.opacity(0.88))
                .frame(width: 8, height: 8)

            Circle()
                .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8)
        }
        .frame(width: 108, height: 108)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    // MARK: - 正面（沉浸封面 / 拍立得 + 史低翡翠发光边 + 锁死单行价格）

    private func frontFace(verdict: WishPriceVerdict) -> some View {
        let isHistLow = verdict == .historicalLow || verdict == .targetReached
        return Group {
            if cardStyle == .polaroid {
                polaroidFront(verdict: verdict, isHistLow: isHistLow)
            } else {
                immersiveFront(verdict: verdict, isHistLow: isHistLow)
            }
        }
    }

    private func immersiveFront(verdict: WishPriceVerdict, isHistLow: Bool) -> some View {
        ZStack(alignment: .bottomLeading) {
            coverArtwork
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()

            LinearGradient(
                colors: [
                    Color.black.opacity(0.02),
                    Color.black.opacity(0.20),
                    Color.black.opacity(0.80)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 4) {
                    platformPill
                    Spacer(minLength: 4)
                    favoriteButton
                }
                .padding(10)

                Spacer()

                VStack(alignment: .leading, spacing: 5) {
                    // 状态角标与史低提示置于独立行，腾出整行宽度给价格防串行
                    HStack(spacing: 6) {
                        verdictPill(verdict: verdict)
                        if let lowText = historicalLowCaption {
                            Text(lowText)
                                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                .foregroundStyle(Color.white.opacity(0.90))
                                .lineLimit(1)
                                .minimumScaleFactor(0.78)
                        }
                    }

                    Text(item.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    HStack(alignment: .center, spacing: 6) {
                        // 全息/牛皮纸质感单行价格标签
                        Text("¥\(formatPrice(item.estimatedPrice))")
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(isHistLow ? Color(red: 0.04, green: 0.24, blue: 0.14) : Color(red: 0.12, green: 0.11, blue: 0.09))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .minimumScaleFactor(0.78)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(
                                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: isHistLow
                                                ? [Color(red: 0.72, green: 0.96, blue: 0.84), Color(red: 0.56, green: 0.90, blue: 0.75)]
                                                : [Color(red: 0.99, green: 0.97, blue: 0.93), Color(red: 0.93, green: 0.89, blue: 0.82)],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                            )
                            .contentTransition(.numericText())

                        Spacer(minLength: 4)

                        flipIconButton(tint: Color.white.opacity(0.92), bg: Color.white.opacity(0.22))
                    }
                }
                .padding(11)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
                .strokeBorder(
                    isHistLow
                        ? AppTheme.positive.opacity(0.84)
                        : Color.white.opacity(isFocused ? 0.62 : 0.28),
                    lineWidth: isHistLow ? 2.0 : 1.0
                )
        )
    }

    private func polaroidFront(verdict: WishPriceVerdict, isHistLow: Bool) -> some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                coverArtwork
                    .frame(maxWidth: .infinity)
                    .frame(height: 146)
                    .clipped()

                HStack {
                    platformPill
                    Spacer(minLength: 4)
                    favoriteButton
                }
                .padding(8)

                VStack {
                    Spacer()
                    HStack(spacing: 5) {
                        verdictPill(verdict: verdict)
                        if let low = effectiveHistoricalLow, low > 0 {
                            Text("史低¥\(formatPrice(low))")
                                .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(Color.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.black.opacity(0.55)))
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(7)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(8)

            VStack(alignment: .leading, spacing: 4) {
                Text(item.name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(2)

                Spacer(minLength: 0)

                HStack(alignment: .center, spacing: 4) {
                    Text("¥\(formatPrice(item.estimatedPrice))")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(isHistLow ? AppTheme.positive : AppTheme.accent)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .minimumScaleFactor(0.78)
                        .contentTransition(.numericText())

                    Spacer(minLength: 4)

                    flipIconButton(tint: AppTheme.textPrimary, bg: AppTheme.raised)
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(
            RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
                .fill(AppTheme.paper)
        )
        .overlay(
            RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
                .strokeBorder(
                    isHistLow ? AppTheme.positive.opacity(0.78) : (isFocused ? AppTheme.accent.opacity(0.55) : AppTheme.hairline),
                    lineWidth: isHistLow ? 2.0 : 1.0
                )
        )
    }

    // MARK: - 背面（轻量化单层棱纹 Canvas + 历史走势 + 快捷按钮）

    private var backFace: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
                .fill(AppTheme.paperBack)

            // 单次绘制极淡纵向棱纹（替代 18 个 LinearGradient 视图 + 24pt 动态 Blur）
            Canvas { ctx, size in
                let step: CGFloat = 10
                var x: CGFloat = 0
                let ribColor = (colorScheme == .dark ? Color.white : Color.black).opacity(0.035)
                while x < size.width {
                    ctx.fill(Path(CGRect(x: x, y: 0, width: 2, height: size.height)), with: .color(ribColor))
                    x += step
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous))
            .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)
                        Text(item.historicalLowNote.isEmpty ? "点比价查看完整曲线" : item.historicalLowNote)
                            .font(.system(size: 10))
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 2)
                    flipIconButton(tint: AppTheme.textPrimary, bg: AppTheme.card)
                }

                WishPriceSparklineView(
                    points: cachedHistory,
                    currentPrice: item.estimatedPrice,
                    historicalLow: effectiveHistoricalLow,
                    tint: dominantTint
                )
                .frame(height: 68)

                if !cachedQuotes.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(cachedQuotes.prefix(3)) { quote in
                                HStack(spacing: 3) {
                                    Circle()
                                        .fill(quote.platform.brandColor)
                                        .frame(width: 5, height: 5)
                                    Text("\(quote.platform.shortLabel) ¥\(formatPrice(quote.price))")
                                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(AppTheme.textPrimary)
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(AppTheme.card))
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

                HStack(spacing: 6) {
                    backActionButton(title: "比价", icon: "chart.xyaxis.line", highlight: true, action: onOpenCompare)
                    backActionButton(title: isRefreshingPrice ? "…" : "刷新", icon: "arrow.clockwise", highlight: false, action: onRefreshPrice)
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
                .strokeBorder(AppTheme.hairline, lineWidth: 1)
        )
    }

    // MARK: - 子组件

    private var coverArtwork: some View {
        Color.clear
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                LinearGradient(
                    colors: [
                        dominantTint.opacity(0.92),
                        dominantTint.opacity(0.62),
                        Color(red: 0.14, green: 0.13, blue: 0.12)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay {
                if let loadedImage {
                    Image(uiImage: loadedImage)
                        .resizable()
                        .scaledToFill()
                } else {
                    ZStack {
                        Circle()
                            .fill(Color.white.opacity(0.12))
                            .frame(width: 88, height: 88)
                            .offset(x: 20, y: -20)
                        Image(systemName: groupSymbol(for: item.groupName))
                            .font(.system(size: 42, weight: .light))
                            .foregroundStyle(Color.white.opacity(0.86))
                            .offset(y: -14)
                    }
                }
            }
            .clipped()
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
        .padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.black.opacity(0.55)))
    }

    private func verdictPill(verdict: WishPriceVerdict) -> some View {
        HStack(spacing: 3) {
            Image(systemName: verdict.systemImage)
                .font(.system(size: 9, weight: .bold))
            Text(verdict.label)
                .font(.system(size: 10, weight: .semibold))
        }
        .foregroundStyle(Color.white)
        .padding(.horizontal, 6)
        .padding(.vertical, 2.5)
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(verdict.badgeColor.opacity(0.92)))
    }

    private var favoriteButton: some View {
        Button {
            onToggleFavorite()
        } label: {
            Image(systemName: item.isFavoriteTile ? "star.fill" : "star")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(item.isFavoriteTile ? Color(red: 0.98, green: 0.80, blue: 0.18) : Color.white.opacity(0.85))
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.black.opacity(0.45)))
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
            .foregroundStyle(highlight ? AppTheme.onAccent : AppTheme.textPrimary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(highlight ? AppTheme.accentFill : AppTheme.card)
            )
        }
        .buttonStyle(.tactileControl)
    }

    private var historicalLowCaption: String? {
        guard let low = effectiveHistoricalLow, low > 0 else { return nil }
        if item.estimatedPrice > low * 1.005 {
            return "史低¥\(formatPrice(low))"
        }
        return "已至史低"
    }

    private func formatPrice(_ value: Double) -> String {
        if value.truncatingRemainder(dividingBy: 1) == 0 {
            return String(Int(value.rounded()))
        }
        return String(format: "%.2f", value)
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
                        if let low = historicalLow, low > 0 {
                            let lowY = h - CGFloat((low - minP) / range) * h + 3
                            Path { path in
                                path.move(to: CGPoint(x: 0, y: lowY))
                                path.addLine(to: CGPoint(x: w, y: lowY))
                            }
                            .stroke(AppTheme.positive.opacity(0.75), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        }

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
                                colors: [tint.opacity(0.28), tint.opacity(0.02)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                        Path { path in
                            guard let first = coords.first else { return }
                            path.move(to: first)
                            for c in coords.dropFirst() {
                                path.addLine(to: c)
                            }
                        }
                        .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

                        if let last = coords.last {
                            Circle()
                                .fill(Color.white)
                                .frame(width: 6, height: 6)
                                .overlay(Circle().stroke(tint, lineWidth: 2))
                                .position(last)
                        }
                    }
                }
            } else {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(AppTheme.card)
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
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(AppTheme.card)
        )
    }
}
