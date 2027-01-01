import SwiftUI
import SwiftData
#if canImport(UIKit)
import UIKit
#endif

/// 生活备忘录 v0.5：
/// 1. 透明亚克力球仓扭蛋机（摇晃彩球 + 360° 旋钮 + 出球弹开揭晓）
/// 2. 电影 = 真镂空左右锯齿 + 上下撕口横版电影票根 + 条形码可撕副券 + 3D 朱红火漆「已观影」盖章
/// 3. 游戏 = 透明亚克力收藏评级卡砖（PSA Slab）+ 双列/单列手动切换（@AppStorage 记忆）+ 180° 3D 翻背面备注
struct MediaMemoListView: View {
    var embeddedInHub: Bool = false

    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Query(sort: \MediaMemoItem.createdAt, order: .reverse) private var allItems: [MediaMemoItem]

    @AppStorage("gameSlabLayoutMode_v1") private var gameLayoutRaw: String = GameLayoutMode.grid.rawValue

    @State private var selectedKindFilter: MediaFilter = .all
    @State private var selectedStatusFilter: MemoStatus = .wishlist
    @State private var searchText: String = ""
    @State private var showingAddSheet: Bool = false
    @State private var editingItem: MediaMemoItem?
    @State private var pickedRandomItem: MediaMemoItem?
    @State private var randomPickTrigger: Int = 0
    @State private var gachaDialAngle: Double = 0
    @State private var gachaShakeOffset: CGFloat = 0
    @State private var droppedCapsuleColor: Color = .orange
    @State private var isDroppingCapsule: Bool = false

    enum MediaFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case movie = "电影"
        case game = "游戏"

        var id: String { rawValue }
    }

    enum GameLayoutMode: String, CaseIterable, Identifiable {
        case grid = "双列卡砖"
        case row = "单列详情"

        var id: String { rawValue }
    }

    private var gameLayoutMode: GameLayoutMode {
        GameLayoutMode(rawValue: gameLayoutRaw) ?? .grid
    }

    private let slabGridColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    private var filteredItems: [MediaMemoItem] {
        allItems
            .filter { item in
                switch selectedKindFilter {
                case .all: return true
                case .movie: return item.kind == .movie
                case .game: return item.kind == .game
                }
            }
            .filter { $0.status == selectedStatusFilter }
            .filter { item in
                guard !searchText.isEmpty else { return true }
                return item.title.localizedCaseInsensitiveContains(searchText)
                    || item.reasonNote.localizedCaseInsensitiveContains(searchText)
                    || item.platform.localizedCaseInsensitiveContains(searchText)
                    || item.creatorCredit.localizedCaseInsensitiveContains(searchText)
                    || item.tags.contains { $0.localizedCaseInsensitiveContains(searchText) }
            }
            .sorted { lhs, rhs in
                if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
                return lhs.createdAt > rhs.createdAt
            }
    }

    private var movieItems: [MediaMemoItem] { filteredItems.filter { $0.kind == .movie } }
    private var gameItems: [MediaMemoItem] { filteredItems.filter { $0.kind == .game } }

    private var pendingMoviesCount: Int { allItems.filter { $0.kind == .movie && $0.status != .completed }.count }
    private var pendingGamesCount: Int { allItems.filter { $0.kind == .game && $0.status != .completed }.count }

    var body: some View {
        if embeddedInHub {
            contentView
        } else {
            NavigationStack {
                contentView
                    .navigationTitle("影游备忘")
            }
        }
    }

    private var contentView: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                gachaponBanner

                VStack(spacing: 8) {
                    Picker("类型", selection: $selectedKindFilter) {
                        ForEach(MediaFilter.allCases) { filter in
                            Text(filter.rawValue).tag(filter)
                        }
                    }
                    .pickerStyle(.segmented)

                    HStack(spacing: 8) {
                        Picker("状态", selection: $selectedStatusFilter) {
                            ForEach(MemoStatus.allCases) { status in
                                Text(status.rawValue).tag(status)
                            }
                        }
                        .pickerStyle(.segmented)

                        if selectedKindFilter != .movie {
                            gameLayoutToggleButton
                        }
                    }
                }

                if filteredItems.isEmpty {
                    ContentUnavailableView {
                        Label("还没有记录", systemImage: "film")
                    } description: {
                        Text("记下想看的电影或想玩的游戏，新建时自动联查豆瓣/Bangumi/Steam 候选封面")
                    } actions: {
                        Button("记一条") { showingAddSheet = true }
                            .liquidGlassProminentAction()
                    }
                    .padding(.top, 24)
                } else {
                    // 电影区：真镂空锯齿横版票根
                    if !movieItems.isEmpty {
                        if selectedKindFilter == .all {
                            sectionMiniTitle("电影票根", count: movieItems.count, icon: "ticket")
                        }
                        ForEach(movieItems) { item in
                            CinemaTicketStubView(
                                item: item,
                                onToggleComplete: { toggleCompletion(item) },
                                onEdit: { editingItem = item }
                            )
                            .contextMenu { memoContextMenu(for: item) }
                        }
                    }

                    // 游戏区：透明亚克力收藏评级卡砖（支持双列/单列手动切换）
                    if !gameItems.isEmpty {
                        if selectedKindFilter == .all {
                            sectionMiniTitle("游戏收藏卡砖", count: gameItems.count, icon: "square.stack.3d.up")
                                .padding(.top, movieItems.isEmpty ? 0 : 6)
                        }

                        if gameLayoutMode == .grid {
                            LazyVGrid(columns: slabGridColumns, spacing: 14) {
                                ForEach(gameItems) { item in
                                    PSAGameSlabCardView(
                                        item: item,
                                        layoutMode: .grid,
                                        onToggleComplete: { toggleCompletion(item) },
                                        onEdit: { editingItem = item }
                                    )
                                    .contextMenu { memoContextMenu(for: item) }
                                }
                            }
                        } else {
                            ForEach(gameItems) { item in
                                PSAGameSlabCardView(
                                    item: item,
                                    layoutMode: .row,
                                    onToggleComplete: { toggleCompletion(item) },
                                    onEdit: { editingItem = item }
                                )
                                .contextMenu { memoContextMenu(for: item) }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(LiquidDeskBackgroundView())
        .searchable(text: $searchText, prompt: "搜索名称、导演、平台")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showingAddSheet = true } label: {
                    Image(systemName: "plus").font(.body.weight(.medium))
                }
            }
        }
        .sheet(isPresented: $showingAddSheet) { AddMemoSheet() }
        .sheet(item: $editingItem) { item in AddMemoSheet(editingItem: item) }
        .sheet(item: $pickedRandomItem) { picked in
            GachaRevealSheet(
                item: picked,
                capsuleColor: droppedCapsuleColor,
                onStart: {
                    picked.status = .inProgress
                    pickedRandomItem = nil
                },
                onSpinAgain: {
                    let prev = picked.id
                    pickedRandomItem = nil
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        pickRandomWishlistItem(excluding: prev)
                    }
                }
            )
            .presentationDetents([.medium])
        }
        .sensoryFeedback(.success, trigger: randomPickTrigger)
        .sensoryFeedback(.selection, trigger: selectedKindFilter)
        .sensoryFeedback(.selection, trigger: selectedStatusFilter)
        .sensoryFeedback(.selection, trigger: gameLayoutRaw)
    }

    private var gameLayoutToggleButton: some View {
        Button {
            withAnimation(AppMotion.responsive(AppMotion.selection, reduceMotion: reduceMotion)) {
                gameLayoutRaw = (gameLayoutMode == .grid ? GameLayoutMode.row : GameLayoutMode.grid).rawValue
            }
        } label: {
            Image(systemName: gameLayoutMode == .grid ? "rectangle.grid.1x2" : "square.grid.2x2")
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.accent)
                .frame(width: 34, height: 32)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(AppTheme.paper))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(AppTheme.hairline, lineWidth: 1))
        }
        .buttonStyle(.tactileControl)
        .accessibilityLabel(gameLayoutMode == .grid ? "切换为单列卡砖详情" : "切换为双列收藏卡砖架")
    }

    private func sectionMiniTitle(_ title: String, count: Int, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.accent)
            Text(title)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(AppTheme.textPrimary)
            Text("\(count)")
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(AppTheme.textMuted)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(Capsule().fill(AppTheme.raised))
            Spacer()
            if title == "游戏收藏卡砖" {
                Text(gameLayoutMode.rawValue)
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textMuted)
            }
        }
        .padding(.horizontal, 2)
    }

    @ViewBuilder
    private func memoContextMenu(for item: MediaMemoItem) -> some View {
        if item.status != .completed {
            Button { markCompleted(item) } label: {
                Label(item.kind.actionDoneTitle, systemImage: "checkmark.circle")
            }
        } else {
            Button {
                item.status = .wishlist
                item.completedAt = nil
            } label: {
                Label("放回待体验", systemImage: "arrow.uturn.backward")
            }
        }
        Button { item.isPinned.toggle() } label: {
            Label(item.isPinned ? "取消置顶" : "置顶", systemImage: item.isPinned ? "pin.slash" : "pin")
        }
        Button { editingItem = item } label: {
            Label("编辑", systemImage: "pencil")
        }
        Divider()
        Button(role: .destructive) { modelContext.delete(item) } label: {
            Label("删除", systemImage: "trash")
        }
    }

    // MARK: - 1. 透明亚克力球仓扭蛋机

    private var gachaponBanner: some View {
        let canPick = !allItems.filter { $0.status == .wishlist }.isEmpty
        return HStack(spacing: 14) {
            GachaponMachineGraphic(
                shakeOffset: gachaShakeOffset,
                dialAngle: gachaDialAngle,
                droppedColor: droppedCapsuleColor,
                isDropping: isDroppingCapsule
            )
            .frame(width: 68, height: 78)

            VStack(alignment: .leading, spacing: 4) {
                Text("影游扭蛋机")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
                Text("待看 \(pendingMoviesCount) 部电影 · 待玩 \(pendingGamesCount) 款游戏")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppTheme.textSecondary)
                Text(canPick ? "拧动旋钮摇出今晚片单或卡砖" : "先记几条待体验作品吧")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textMuted)
            }

            Spacer(minLength: 4)

            Button {
                pickRandomWishlistItem()
            } label: {
                HStack(spacing: 6) {
                    ZStack {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [Color(white: 0.94), Color(white: 0.62)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .frame(width: 24, height: 24)
                        Capsule()
                            .fill(AppTheme.accentFill)
                            .frame(width: 3.5, height: 15)
                    }
                    .rotationEffect(.degrees(gachaDialAngle))

                    Text("扭一个")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(AppTheme.onAccent)
                }
                .padding(.leading, 5)
                .padding(.trailing, 11)
                .padding(.vertical, 6)
                .background(Capsule().fill(AppTheme.accentFill))
                .shadow(color: AppTheme.accent.opacity(0.28), radius: 5, y: 2)
            }
            .buttonStyle(.tactileControl)
            .disabled(!canPick)
            .opacity(canPick ? 1 : 0.45)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .tactilePaperCard(cornerRadius: AppTheme.cardRadius)
    }

    private func toggleCompletion(_ item: MediaMemoItem) {
        if item.status != .completed {
            markCompleted(item)
        } else {
            withAnimation(AppMotion.responsive(AppMotion.layout, reduceMotion: reduceMotion)) {
                item.status = .wishlist
                item.completedAt = nil
            }
        }
    }

    private func markCompleted(_ item: MediaMemoItem) {
        withAnimation(AppMotion.responsive(.spring(response: 0.36, dampingFraction: 0.64), reduceMotion: reduceMotion)) {
            item.status = .completed
            item.completedAt = .now
        }
    }

    private func pickRandomWishlistItem(excluding excludedId: UUID? = nil) {
        let colors: [Color] = [
            Color(red: 0.92, green: 0.36, blue: 0.30),
            Color(red: 0.24, green: 0.56, blue: 0.88),
            Color(red: 0.95, green: 0.72, blue: 0.18),
            Color(red: 0.26, green: 0.72, blue: 0.56),
            Color(red: 0.62, green: 0.42, blue: 0.86)
        ]
        droppedCapsuleColor = colors.randomElement() ?? AppTheme.accent

        let candidates = allItems.filter { item in
            item.status == .wishlist
                && (selectedKindFilter == .all || item.kind.rawValue == selectedKindFilter.rawValue)
                && item.id != excludedId
        }
        guard let picked = candidates.randomElement() ?? allItems.filter({ $0.status == .wishlist }).randomElement() else {
            return
        }

        if reduceMotion {
            pickedRandomItem = picked
            randomPickTrigger += 1
            return
        }

        withAnimation(.snappy(duration: 0.48, extraBounce: 0.14)) {
            gachaDialAngle += 360
        }
        withAnimation(.easeInOut(duration: 0.08).repeatCount(5, autoreverses: true)) {
            gachaShakeOffset = 4.5
        }
        withAnimation(.spring(response: 0.32, dampingFraction: 0.6).delay(0.20)) {
            isDroppingCapsule = true
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 480_000_000)
            gachaShakeOffset = 0
            pickedRandomItem = picked
            randomPickTrigger += 1
            isDroppingCapsule = false
        }
    }
}

// MARK: - 1A. 透明亚克力球仓扭蛋机微缩图形

private struct GachaponMachineGraphic: View {
    let shakeOffset: CGFloat
    let dialAngle: Double
    let droppedColor: Color
    let isDropping: Bool

    private let capsules: [(x: CGFloat, y: CGFloat, color: Color)] = [
        (-13, 6, Color(red: 0.94, green: 0.36, blue: 0.28)),
        (1, 9, Color(red: 0.24, green: 0.58, blue: 0.88)),
        (13, 5, Color(red: 0.96, green: 0.72, blue: 0.18)),
        (-8, -6, Color(red: 0.24, green: 0.74, blue: 0.56)),
        (8, -6, Color(red: 0.66, green: 0.42, blue: 0.86)),
        (0, -14, Color(red: 0.96, green: 0.54, blue: 0.62)),
        (-14, -3, Color(red: 0.98, green: 0.84, blue: 0.40))
    ]

    var body: some View {
        ZStack(alignment: .top) {
            // 透明球仓（亚克力高光）
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color.white.opacity(0.65), Color(red: 0.84, green: 0.89, blue: 0.93).opacity(0.45)],
                            center: UnitPoint(x: 0.32, y: 0.25),
                            startRadius: 2,
                            endRadius: 30
                        )
                    )

                // 球仓内彩色双色扭蛋球
                ForEach(Array(capsules.enumerated()), id: \.offset) { idx, cap in
                    miniCapsule(color: cap.color)
                        .offset(
                            x: cap.x + (idx % 2 == 0 ? shakeOffset : -shakeOffset * 0.7),
                            y: cap.y - abs(shakeOffset) * (idx % 3 == 0 ? 0.9 : 0.4)
                        )
                }

                // 弧形玻璃高光反光条
                Circle()
                    .strokeBorder(Color.white.opacity(0.75), lineWidth: 1.4)

                Path { p in
                    p.addArc(center: CGPoint(x: 26, y: 26), radius: 19, startAngle: .degrees(200), endAngle: .degrees(260), clockwise: false)
                }
                .stroke(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            }
            .frame(width: 52, height: 52)
            .clipShape(Circle())
            .shadow(color: Color.black.opacity(0.14), radius: 3, y: 1)
            .zIndex(2)

            // 机座（主题色外壳 + 金属出球口 + 小旋钮）
            VStack(spacing: 3) {
                HStack(spacing: 6) {
                    // 出球口
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.black.opacity(0.72))
                        .frame(width: 18, height: 14)
                        .overlay(alignment: .center) {
                            if isDropping {
                                miniCapsule(color: droppedColor, size: 11)
                                    .offset(y: 4)
                            }
                        }

                    // 旋钮
                    ZStack {
                        Circle()
                            .fill(LinearGradient(colors: [Color(white: 0.94), Color(white: 0.58)], startPoint: .top, endPoint: .bottom))
                            .frame(width: 14, height: 14)
                        Capsule()
                            .fill(Color(white: 0.25))
                            .frame(width: 2.5, height: 10)
                    }
                    .rotationEffect(.degrees(dialAngle))
                }
                .padding(.top, 5)
            }
            .frame(width: 48, height: 28)
            .background(
                UnevenRoundedRectangle(topLeadingRadius: 5, bottomLeadingRadius: 9, bottomTrailingRadius: 9, topTrailingRadius: 5)
                    .fill(LinearGradient(colors: [AppTheme.accentFill, AppTheme.accentFill.opacity(0.78)], startPoint: .top, endPoint: .bottom))
            )
            .overlay(
                UnevenRoundedRectangle(topLeadingRadius: 5, bottomLeadingRadius: 9, bottomTrailingRadius: 9, topTrailingRadius: 5)
                    .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.9)
            )
            .shadow(color: Color.black.opacity(0.20), radius: 3, y: 2)
            .offset(y: 44)
            .zIndex(1)
        }
    }

    private func miniCapsule(color: Color, size: CGFloat = 13) -> some View {
        ZStack {
            Circle()
                .fill(Color.white.opacity(0.92))
            Circle()
                .trim(from: 0, to: 0.5)
                .fill(color)
                .rotationEffect(.degrees(180))
            Circle()
                .fill(Color.white.opacity(0.65))
                .frame(width: size * 0.28, height: size * 0.20)
                .offset(x: -size * 0.16, y: -size * 0.22)
        }
        .frame(width: size, height: size)
        .shadow(color: Color.black.opacity(0.18), radius: 1, y: 0.8)
    }
}

// MARK: - 1B. 扭蛋揭晓弹窗

private struct GachaRevealSheet: View {
    @Environment(\.dismiss) private var dismiss
    let item: MediaMemoItem
    let capsuleColor: Color
    let onStart: () -> Void
    let onSpinAgain: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(capsuleColor.opacity(0.18))
                    .frame(width: 68, height: 68)
                Circle()
                    .fill(capsuleColor)
                    .frame(width: 44, height: 44)
                Image(systemName: item.kind.filledSystemImage)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
            }
            .padding(.top, 12)

            VStack(spacing: 4) {
                Text("今晚就它了 · \(item.kind.rawValue)")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(capsuleColor)
                Text(item.title)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .multilineTextAlignment(.center)
                if !item.platform.isEmpty || !item.ratingText.isEmpty {
                    Text([item.platform, item.ratingText, item.releaseYear].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }

            if !item.reasonNote.isEmpty || !item.summaryText.isEmpty {
                Text(item.reasonNote.isEmpty ? item.summaryText : item.reasonNote)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .lineLimit(3)
            }

            HStack(spacing: 10) {
                Button("再扭一次", action: onSpinAgain)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(AppTheme.raised))

                Button("标为进行中", action: onStart)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(AppTheme.onAccent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(AppTheme.accentFill))
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.paper)
    }
}

// MARK: - 2. 真镂空锯齿横版电影票根（对标参考图方案 A）

private struct CinemaTicketShape: Shape {
    var stubRatio: CGFloat = 0.77
    var toothRadius: CGFloat = 3.6
    var notchRadius: CGFloat = 7.0

    func path(in rect: CGRect) -> Path {
        let minX = rect.minX
        let maxX = rect.maxX
        let minY = rect.minY
        let maxY = rect.maxY
        let h = rect.height
        let splitX = minX + rect.width * stubRatio

        let toothCount = max(4, Int(h / 18))
        let stepY = h / CGFloat(toothCount)
        let rTooth = min(toothRadius, stepY * 0.34)

        var p = Path()
        // 顶边（左 -> 右，中间在 splitX 镂空半圆撕口）
        p.move(to: CGPoint(x: minX, y: minY))
        p.addLine(to: CGPoint(x: splitX - notchRadius, y: minY))
        p.addArc(center: CGPoint(x: splitX, y: minY), radius: notchRadius, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: true)
        p.addLine(to: CGPoint(x: maxX, y: minY))

        // 右锯齿边（上 -> 下）
        for i in 0..<toothCount {
            let cy = minY + (CGFloat(i) + 0.5) * stepY
            p.addLine(to: CGPoint(x: maxX, y: cy - rTooth))
            p.addArc(center: CGPoint(x: maxX, y: cy), radius: rTooth, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: true)
        }
        p.addLine(to: CGPoint(x: maxX, y: maxY))

        // 底边（右 -> 左，中间在 splitX 镂空半圆撕口）
        p.addLine(to: CGPoint(x: splitX + notchRadius, y: maxY))
        p.addArc(center: CGPoint(x: splitX, y: maxY), radius: notchRadius, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: true)
        p.addLine(to: CGPoint(x: minX, y: maxY))

        // 左锯齿边（下 -> 上）
        for i in stride(from: toothCount - 1, through: 0, by: -1) {
            let cy = minY + (CGFloat(i) + 0.5) * stepY
            p.addLine(to: CGPoint(x: minX, y: cy + rTooth))
            p.addArc(center: CGPoint(x: minX, y: cy), radius: rTooth, startAngle: .degrees(90), endAngle: .degrees(-90), clockwise: true)
        }
        p.closeSubpath()
        return p
    }
}

private struct CinemaTicketStubView: View {
    @Environment(\.colorScheme) private var colorScheme
    let item: MediaMemoItem
    let onToggleComplete: () -> Void
    let onEdit: () -> Void

    private var isCompleted: Bool { item.status == .completed }

    var body: some View {
        let ticketShape = CinemaTicketShape(stubRatio: 0.76, toothRadius: 3.6, notchRadius: 7.0)
        let paperBase = colorScheme == .dark
            ? Color(red: 0.16, green: 0.15, blue: 0.13)
            : Color(red: 0.978, green: 0.955, blue: 0.908)

        ZStack {
            GeometryReader { geo in
                let mainWidth = geo.size.width * 0.76
                let stubWidth = geo.size.width * 0.24

                HStack(spacing: 0) {
                    // 主票区（海报 + 影片排片信息）
                    HStack(spacing: 11) {
                        fixedMediaPoster(item: item, width: 68, height: 96)

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 4) {
                                if item.isPinned {
                                    Image(systemName: "pin.fill")
                                        .font(.system(size: 9))
                                        .foregroundStyle(AppTheme.accent)
                                }
                                Text([item.releaseYear, item.ratingText].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                                    .foregroundStyle(AppTheme.accent)
                                    .lineLimit(1)
                            }

                            Text(item.title)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(AppTheme.textPrimary)
                                .lineLimit(1)

                            Divider().overlay(AppTheme.hairline)

                            ticketMetaRow(label: "渠道", value: item.platform.isEmpty ? "待定影厅" : item.platform)
                            if !item.creatorCredit.isEmpty {
                                ticketMetaRow(label: "主创", value: item.creatorCredit)
                            }
                            Text(item.reasonNote.isEmpty ? item.summaryText : item.reasonNote)
                                .font(.system(size: 10.5))
                                .foregroundStyle(AppTheme.textSecondary)
                                .lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.leading, 14)
                    .padding(.trailing, 10)
                    .frame(width: mainWidth, height: geo.size.height)

                    // 垂直打孔虚线
                    VerticalPerforatedLine(lineColor: AppTheme.textMuted.opacity(0.38))
                        .padding(.vertical, 9)

                    // 右侧可撕副券（竖向条形码 + 核销按钮，已观影时微撕倾斜）
                    VStack(spacing: 6) {
                        BarcodeStripView(
                            seed: "CINE-\(item.id.uuidString)-\(item.title)",
                            vertical: true,
                            color: AppTheme.textPrimary.opacity(0.80)
                        )
                        .frame(width: 26, height: 50)

                        Text(String(item.id.uuidString.prefix(6)).uppercased())
                            .font(.system(size: 7, weight: .semibold).monospacedDigit())
                            .foregroundStyle(AppTheme.textMuted)
                            .lineLimit(1)

                        Button(action: onToggleComplete) {
                            Text(isCompleted ? "重温" : "已看")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(isCompleted ? AppTheme.textSecondary : AppTheme.onAccent)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(isCompleted ? AppTheme.raised : AppTheme.accentFill))
                        }
                        .buttonStyle(.tactileControl)
                    }
                    .frame(width: stubWidth, height: geo.size.height)
                    .rotationEffect(.degrees(isCompleted ? 6.0 : 0), anchor: .topLeading)
                    .offset(x: isCompleted ? 2 : 0, y: isCompleted ? 2 : 0)
                }
                .overlay {
                    if isCompleted {
                        WaxSealStampView(
                            text: "已观影",
                            color: AppTheme.waxRed,
                            size: 56,
                            angleDegrees: -14,
                            style: .waxSeal
                        )
                        .id("cine-wax-\(item.id.uuidString)-\(isCompleted)")
                        .position(x: mainWidth, y: geo.size.height * 0.64)
                    }
                }
            }
            .frame(height: 124)
            .background {
                ZStack {
                    ticketShape.fill(paperBase)
                    Image("tex_cotton_paper")
                        .resizable(resizingMode: .tile)
                        .opacity(colorScheme == .dark ? 0.06 : 0.24)
                }
                .clipShape(ticketShape)
            }
            .clipShape(ticketShape)
            .overlay(ticketShape.stroke(AppTheme.textMuted.opacity(colorScheme == .dark ? 0.28 : 0.18), lineWidth: 0.9))
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.42 : 0.13), radius: 7, x: 0, y: 3)
            .contentShape(ticketShape)
            .onTapGesture(perform: onEdit)
        }
        .frame(height: 124)
    }

    private func ticketMetaRow(label: String, value: String) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(AppTheme.textMuted)
            Text(value)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(1)
        }
    }
}

// MARK: - 3. 透明亚克力收藏评级卡砖（PSA Slab，对标参考图方案 B）

private struct PSAGameSlabCardView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let item: MediaMemoItem
    let layoutMode: MediaMemoListView.GameLayoutMode
    let onToggleComplete: () -> Void
    let onEdit: () -> Void

    @State private var isFlipped: Bool = false

    private var isCompleted: Bool { item.status == .completed }

    private var compactScore: String {
        if let m = item.ratingText.range(of: #"\d+(?:\.\d+)?"#, options: .regularExpression) {
            return String(item.ratingText[m])
        }
        return item.isPinned ? "TOP" : "★"
    }

    var body: some View {
        if layoutMode == .grid {
            ZStack {
                slabShell
                    .modifier(SlabFlipModifier(angle: isFlipped ? 180 : 0, isBack: false))

                slabBackFace
                    .modifier(SlabFlipModifier(angle: isFlipped ? 180 : 0, isBack: true))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 238)
            .onTapGesture {
                withAnimation(AppMotion.responsive(.spring(response: 0.42, dampingFraction: 0.78), reduceMotion: reduceMotion)) {
                    isFlipped.toggle()
                }
            }
        } else {
            HStack(spacing: 12) {
                slabShell
                    .frame(width: 122, height: 174)
                    .onTapGesture(perform: onEdit)

                // 右侧手账便签卡片（单列模式直接露出心动备注与标签）
                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .top, spacing: 6) {
                        Text(item.title)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(2)
                        Spacer()
                        if !item.ratingText.isEmpty {
                            Text(item.ratingText)
                                .font(.caption2.weight(.bold).monospacedDigit())
                                .foregroundStyle(AppTheme.accent)
                                .lineLimit(1)
                        }
                    }

                    if !item.creatorCredit.isEmpty || !item.releaseYear.isEmpty {
                        Text([item.releaseYear, item.creatorCredit].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption2)
                            .foregroundStyle(AppTheme.textMuted)
                            .lineLimit(1)
                    }

                    Text(item.reasonNote.isEmpty ? (item.summaryText.isEmpty ? "暂无备注，点击编辑补充" : item.summaryText) : item.reasonNote)
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(3)

                    Spacer(minLength: 2)

                    if !item.tags.isEmpty {
                        HStack(spacing: 4) {
                            ForEach(item.tags.prefix(3), id: \.self) { tag in
                                Text("#\(tag)")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(RoundedRectangle(cornerRadius: 4).fill(AppTheme.raised))
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        Button(action: onToggleComplete) {
                            Text(isCompleted ? "放回待玩" : "标记已玩")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(isCompleted ? AppTheme.textSecondary : AppTheme.onAccent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(isCompleted ? AppTheme.raised : AppTheme.accentFill))
                        }
                        .buttonStyle(.tactileControl)

                        Button("编辑", action: onEdit)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(AppTheme.textSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(AppTheme.raised))
                            .buttonStyle(.tactileControl)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, minHeight: 174, alignment: .topLeading)
                .tactilePaperCard(cornerRadius: 14)
            }
        }
    }

    private var slabShell: some View {
        let outerShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let innerShape = RoundedRectangle(cornerRadius: 8, style: .continuous)

        return ZStack(alignment: .topTrailing) {
            VStack(spacing: 6) {
                // 顶部 PSA 拉丝金属评级铭牌
                VStack(spacing: 2) {
                    HStack(spacing: 3) {
                        Text("GAME · \(item.platform.isEmpty ? "PLAY" : item.platform.uppercased())")
                            .font(.system(size: 8.2, weight: .heavy))
                            .foregroundStyle(Color(red: 0.14, green: 0.15, blue: 0.18))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Spacer(minLength: 2)
                        Text(compactScore)
                            .font(.system(size: 11, weight: .black, design: .rounded).monospacedDigit())
                            .foregroundStyle(Color(red: 0.72, green: 0.18, blue: 0.16))
                            .lineLimit(1)
                    }
                    HStack(spacing: 4) {
                        BarcodeStripView(seed: "PSA-\(item.id.uuidString)-\(item.title)", color: Color(white: 0.18))
                            .frame(height: 6)
                        if !item.releaseYear.isEmpty {
                            Text(item.releaseYear)
                                .font(.system(size: 7.5, weight: .bold).monospacedDigit())
                                .foregroundStyle(Color(white: 0.25))
                        }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(LinearGradient(colors: [Color(white: 0.96), Color(white: 0.87)], startPoint: .top, endPoint: .bottom))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color(white: 0.55), lineWidth: 0.8))
                )

                // 内封高清游戏封面腔
                ZStack(alignment: .bottomLeading) {
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(white: 0.14))
                        .overlay {
                            #if canImport(UIKit)
                            if let data = item.customCoverData, let uiImage = UIImage(data: data) {
                                Image(uiImage: uiImage)
                                    .resizable()
                                    .scaledToFill()
                            } else if !item.coverImageURL.isEmpty, let url = URL(string: item.coverImageURL) {
                                AsyncImage(url: url) { phase in
                                    if case .success(let image) = phase {
                                        image.resizable().scaledToFill()
                                    } else {
                                        Image(systemName: "gamecontroller.fill")
                                            .font(.title2)
                                            .foregroundStyle(Color.white.opacity(0.65))
                                    }
                                }
                            } else {
                                Image(systemName: "gamecontroller.fill")
                                    .font(.title2)
                                    .foregroundStyle(Color.white.opacity(0.65))
                            }
                            #endif
                        }
                        .clipped()

                    LinearGradient(
                        colors: [.clear, Color.black.opacity(0.76)],
                        startPoint: .center,
                        endPoint: .bottom
                    )

                    Text(item.title)
                        .font(.system(size: layoutMode == .grid ? 12 : 10, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .padding(.horizontal, 7)
                        .padding(.bottom, 7)
                }
                .clipShape(innerShape)
                .overlay(innerShape.strokeBorder(Color.white.opacity(0.65), lineWidth: 0.9))
            }
            .padding(8)
            .background {
                ZStack {
                    // 透明厚实亚克力外壳
                    outerShape.fill(
                        LinearGradient(
                            colors: colorScheme == .dark
                                ? [Color.white.opacity(0.20), Color.white.opacity(0.06), Color.white.opacity(0.14)]
                                : [Color.white.opacity(0.92), Color(red: 0.88, green: 0.91, blue: 0.94).opacity(0.86), Color.white.opacity(0.88)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    // 亚克力斜向折射高光带
                    outerShape.fill(
                        LinearGradient(
                            colors: [Color.clear, Color.white.opacity(colorScheme == .dark ? 0.14 : 0.42), Color.clear],
                            startPoint: UnitPoint(x: 0.0, y: 0.15),
                            endPoint: UnitPoint(x: 0.95, y: 0.72)
                        )
                    )
                    .allowsHitTesting(false)
                }
            }
            .overlay(
                outerShape.strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.92), Color.black.opacity(0.18), Color.white.opacity(0.65)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.5
                )
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.42 : 0.15), radius: 7, x: 0, y: 4)

            if isCompleted {
                WaxSealStampView(
                    text: "已通关",
                    color: AppTheme.waxRed,
                    size: layoutMode == .grid ? 48 : 40,
                    angleDegrees: 12,
                    style: .waxSeal
                )
                .id("slab-wax-\(item.id.uuidString)-\(isCompleted)")
                .padding(.top, 36)
                .padding(.trailing, 4)
            }
        }
    }

    private var slabBackFace: some View {
        let outerShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(item.title)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                Spacer()
                Image(systemName: "arrow.uturn.left")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textMuted)
            }

            if !item.creatorCredit.isEmpty || !item.platform.isEmpty {
                Text([item.platform, item.creatorCredit].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 10))
                    .foregroundStyle(AppTheme.textMuted)
                    .lineLimit(1)
            }

            Divider().overlay(AppTheme.hairline)

            Text(item.reasonNote.isEmpty ? (item.summaryText.isEmpty ? "轻点「编辑」记下心动理由" : item.summaryText) : item.reasonNote)
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(5)

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                Button(action: onToggleComplete) {
                    Text(isCompleted ? "待玩" : "已玩")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(isCompleted ? AppTheme.textSecondary : AppTheme.onAccent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(isCompleted ? AppTheme.raised : AppTheme.accentFill))
                }
                .buttonStyle(.tactileControl)

                Button(action: onEdit) {
                    Text("编辑")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(AppTheme.raised))
                }
                .buttonStyle(.tactileControl)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(outerShape.fill(AppTheme.paperBack))
        .overlay(outerShape.strokeBorder(AppTheme.hairline, lineWidth: 1.2))
        .shadow(color: Color.black.opacity(0.14), radius: 6, x: 0, y: 3)
    }
}

private struct SlabFlipModifier: ViewModifier, Animatable {
    var angle: Double
    let isBack: Bool

    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    func body(content: Content) -> some View {
        let norm = angle.truncatingRemainder(dividingBy: 360)
        let absAngle = norm < 0 ? norm + 360 : norm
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

// MARK: - 固定尺寸海报缩略图

@ViewBuilder
private func fixedMediaPoster(item: MediaMemoItem, width: CGFloat, height: CGFloat) -> some View {
    Color.clear
        .frame(width: width, height: height)
        .background(AppTheme.raised)
        .overlay {
            #if canImport(UIKit)
            if let data = item.customCoverData, let uiImage = UIImage(data: data) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
            } else if !item.coverImageURL.isEmpty, let url = URL(string: item.coverImageURL) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    default:
                        Image(systemName: item.kind.systemImage)
                            .font(.title3)
                            .foregroundStyle(AppTheme.textMuted)
                    }
                }
            } else {
                Image(systemName: item.kind.systemImage)
                    .font(.title3)
                    .foregroundStyle(AppTheme.textMuted)
            }
            #else
            Image(systemName: item.kind.systemImage)
                .font(.title3)
                .foregroundStyle(AppTheme.textMuted)
            #endif
        }
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(AppTheme.hairline, lineWidth: 0.8))
        .shadow(color: Color.black.opacity(0.14), radius: 2, y: 1)
}
