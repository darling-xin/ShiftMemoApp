import SwiftUI
import SwiftData
#if canImport(UIKit)
import UIKit
#endif

/// 生活备忘录：扭蛋机随机抽签 + 锯齿电影票根 + 立体游戏卡带 + 火漆印章
struct MediaMemoListView: View {
    var embeddedInHub: Bool = false

    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \MediaMemoItem.createdAt, order: .reverse) private var allItems: [MediaMemoItem]

    @State private var selectedKindFilter: MediaFilter = .all
    @State private var selectedStatusFilter: MemoStatus = .wishlist
    @State private var searchText: String = ""
    @State private var showingAddSheet: Bool = false
    @State private var editingItem: MediaMemoItem?
    @State private var pickedRandomItem: MediaMemoItem?
    @State private var randomPickTrigger: Int = 0
    @State private var gachaDialAngle: Double = 0

    enum MediaFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case movie = "电影"
        case game = "游戏"

        var id: String { rawValue }
    }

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
            LazyVStack(spacing: 14) {
                gachaponBanner

                VStack(spacing: 8) {
                    Picker("类型", selection: $selectedKindFilter) {
                        ForEach(MediaFilter.allCases) { filter in
                            Text(filter.rawValue).tag(filter)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker("状态", selection: $selectedStatusFilter) {
                        ForEach(MemoStatus.allCases) { status in
                            Text(status.rawValue).tag(status)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                if filteredItems.isEmpty {
                    ContentUnavailableView {
                        Label("还没有记录", systemImage: "film")
                    } description: {
                        Text("记下想看的电影或想玩的游戏，新建时可自动匹配封面与简介")
                    } actions: {
                        Button("记一条") { showingAddSheet = true }
                            .liquidGlassProminentAction()
                    }
                    .padding(.top, 24)
                } else {
                    ForEach(filteredItems) { item in
                        Group {
                            if item.kind == .movie {
                                movieTicketStub(item)
                            } else {
                                gameCartridgeCard(item)
                            }
                        }
                        .onTapGesture { editingItem = item }
                        .contextMenu {
                            if item.status != .completed {
                                Button {
                                    markCompleted(item)
                                } label: {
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
        .alert("扭蛋抽签结果", isPresented: Binding(
            get: { pickedRandomItem != nil },
            set: { if !$0 { pickedRandomItem = nil } }
        )) {
            if let picked = pickedRandomItem {
                Button("标为进行中") {
                    picked.status = .inProgress
                    pickedRandomItem = nil
                }
                Button("再扭一次") { pickRandomWishlistItem(excluding: picked.id) }
                Button("好的", role: .cancel) { pickedRandomItem = nil }
            }
        } message: {
            if let picked = pickedRandomItem {
                let platformInfo = picked.platform.isEmpty ? "" : "（\(picked.platform)）"
                let note = picked.reasonNote.isEmpty ? "之前收藏的待体验条目" : "\n备注：\(picked.reasonNote)"
                Text("[\(picked.kind.rawValue)] \(picked.title)\(platformInfo)\(note)")
            }
        }
        .sensoryFeedback(.success, trigger: randomPickTrigger)
        .sensoryFeedback(.selection, trigger: selectedKindFilter)
        .sensoryFeedback(.selection, trigger: selectedStatusFilter)
    }

    // MARK: - 1. 扭蛋机随机抽签横幅

    private var gachaponBanner: some View {
        let canPick = !allItems.filter { $0.status == .wishlist }.isEmpty
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("影游扭蛋机")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Text("待看电影 \(pendingMoviesCount) 部 · 待玩游戏 \(pendingGamesCount) 款")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppTheme.textSecondary)
            }

            Spacer()

            Button {
                pickRandomWishlistItem()
            } label: {
                HStack(spacing: 8) {
                    // 物理旋转旋钮
                    ZStack {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [AppTheme.metalLight, AppTheme.metalDark],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .frame(width: 28, height: 28)
                        Capsule()
                            .fill(AppTheme.accentFill)
                            .frame(width: 4, height: 18)
                    }
                    .rotationEffect(.degrees(gachaDialAngle))

                    Text("扭一个")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.onAccent)
                }
                .padding(.leading, 6)
                .padding(.trailing, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(AppTheme.accentFill))
            }
            .buttonStyle(.tactileControl)
            .disabled(!canPick)
            .opacity(canPick ? 1 : 0.45)
        }
        .padding(14)
        .tactilePaperCard(cornerRadius: AppTheme.cardRadius)
    }

    // MARK: - 2. 电影票根（左侧海报 + 垂直撕线 + 火漆章）

    private func movieTicketStub(_ item: MediaMemoItem) -> some View {
        ZStack(alignment: .topTrailing) {
            HStack(spacing: 0) {
                // 海报封面区
                posterThumbnail(for: item, width: 72, height: 102)
                    .padding(10)

                VerticalPerforatedLine()
                    .padding(.vertical, 10)

                // 票根信息区
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        if item.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.accent)
                        }
                        Text("CINEMA TICKET")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(AppTheme.textMuted)
                        if !item.releaseYear.isEmpty {
                            Text(item.releaseYear)
                                .font(.system(size: 9, weight: .medium).monospacedDigit())
                                .foregroundStyle(AppTheme.textMuted)
                        }
                        Spacer()
                        if !item.ratingText.isEmpty {
                            Text(item.ratingText)
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(AppTheme.accent)
                        }
                    }

                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)

                    if !item.creatorCredit.isEmpty {
                        Text(item.creatorCredit)
                            .font(.caption2)
                            .foregroundStyle(AppTheme.textMuted)
                            .lineLimit(1)
                    }

                    Text(item.reasonNote.isEmpty ? item.summaryText : item.reasonNote)
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(2)

                    Spacer(minLength: 2)

                    HStack(spacing: 6) {
                        if !item.platform.isEmpty {
                            tagPill(item.platform)
                        }
                        ForEach(item.tags.prefix(2), id: \.self) { tag in
                            tagPill("#\(tag)")
                        }
                        Spacer()
                        quickStatusButton(for: item)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
            .tactilePaperCard(cornerRadius: AppTheme.cardRadius)

            if item.status == .completed {
                WaxSealStampView(text: "已观影", color: AppTheme.waxRed, size: 54, angleDegrees: -14)
                    .padding(.top, 12)
                    .padding(.trailing, 18)
            }
        }
    }

    // MARK: - 3. 立体游戏卡带（顶部防滑棱条 + 卡槽封面 + 火漆章）

    private func gameCartridgeCard(_ item: MediaMemoItem) -> some View {
        ZStack(alignment: .topTrailing) {
            VStack(spacing: 0) {
                // 卡带顶部防滑握棱
                HStack(spacing: 6) {
                    ForEach(0..<10, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 1)
                            .fill(AppTheme.hairline)
                            .frame(width: 14, height: 3)
                    }
                    Spacer()
                    if !item.platform.isEmpty {
                        Text(item.platform)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 8)
                .padding(.bottom, 6)
                .background(AppTheme.raised.opacity(0.65))

                HStack(spacing: 12) {
                    posterThumbnail(for: item, width: 78, height: 78)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            if item.isPinned {
                                Image(systemName: "pin.fill")
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.accent)
                            }
                            Text(item.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                                .lineLimit(1)
                            Spacer()
                            if !item.ratingText.isEmpty {
                                Text(item.ratingText)
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(AppTheme.accent)
                            }
                        }

                        if !item.creatorCredit.isEmpty || !item.releaseYear.isEmpty {
                            Text([item.releaseYear, item.creatorCredit].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption2)
                                .foregroundStyle(AppTheme.textMuted)
                                .lineLimit(1)
                        }

                        Text(item.reasonNote.isEmpty ? item.summaryText : item.reasonNote)
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(2)

                        HStack(spacing: 6) {
                            ForEach(item.tags.prefix(3), id: \.self) { tag in
                                tagPill("#\(tag)")
                            }
                            Spacer()
                            quickStatusButton(for: item)
                        }
                    }
                }
                .padding(12)
            }
            .clipShape(RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous))
            .background(
                RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
                    .fill(AppTheme.metalLight.opacity(0.45))
            )
            .tactilePaperCard(cornerRadius: AppTheme.cardRadius)

            if item.status == .completed {
                WaxSealStampView(text: "已通关", color: AppTheme.waxRed, size: 54, angleDegrees: 12)
                    .padding(.top, 16)
                    .padding(.trailing, 18)
            }
        }
    }

    // MARK: - Helpers

    @ViewBuilder
    private func posterThumbnail(for item: MediaMemoItem, width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(AppTheme.raised)
            #if canImport(UIKit)
            if let data = item.customCoverData, let uiImage = UIImage(data: data) {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else if !item.coverImageURL.isEmpty, let url = URL(string: item.coverImageURL) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().aspectRatio(contentMode: .fill)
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
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(AppTheme.hairline, lineWidth: 1))
    }

    private func tagPill(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(AppTheme.textSecondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous).fill(AppTheme.raised))
    }

    private func quickStatusButton(for item: MediaMemoItem) -> some View {
        Button {
            if item.status != .completed {
                markCompleted(item)
            } else {
                item.status = .wishlist
                item.completedAt = nil
            }
        } label: {
            Text(item.status == .completed ? "重温" : item.kind.actionDoneTitle)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(item.status == .completed ? AppTheme.textSecondary : AppTheme.accent)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous).fill(AppTheme.raised))
        }
        .buttonStyle(.tactileControl)
    }

    private func markCompleted(_ item: MediaMemoItem) {
        withAnimation(AppMotion.responsive(AppMotion.layout, reduceMotion: reduceMotion)) {
            item.status = .completed
            item.completedAt = .now
        }
    }

    private func pickRandomWishlistItem(excluding excludedId: UUID? = nil) {
        if !reduceMotion {
            withAnimation(.snappy(duration: 0.45, extraBounce: 0.12)) {
                gachaDialAngle += 360
            }
        }
        let candidates = allItems.filter { item in
            item.status == .wishlist
                && (selectedKindFilter == .all || item.kind.rawValue == selectedKindFilter.rawValue)
                && item.id != excludedId
        }
        if let picked = candidates.randomElement() ?? allItems.filter({ $0.status == .wishlist }).randomElement() {
            pickedRandomItem = picked
            randomPickTrigger += 1
        }
    }
}
