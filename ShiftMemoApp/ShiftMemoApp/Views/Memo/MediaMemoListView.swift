import SwiftUI
import SwiftData

/// 生活备忘录：电影 & 游戏灵感收集，防遗忘 + 随机抽签推荐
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
                    || item.tags.contains { $0.localizedCaseInsensitiveContains(searchText) }
            }
            .sorted { lhs, rhs in
                if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
                return lhs.createdAt > rhs.createdAt
            }
    }

    private var pendingMoviesCount: Int {
        allItems.filter { $0.kind == .movie && $0.status != .completed }.count
    }

    private var pendingGamesCount: Int {
        allItems.filter { $0.kind == .game && $0.status != .completed }.count
    }

    var body: some View {
        if embeddedInHub {
            listContent
        } else {
            NavigationStack {
                listContent
                    .navigationTitle("影游备忘")
            }
        }
    }

    private var listContent: some View {
        List {
            // 顶部待看/待玩统计与随机抽签卡片
            Section {
                inspirationBanner
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }

            // 类型与状态切换
            Section {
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
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))

            // 备忘列表
            if filteredItems.isEmpty {
                ContentUnavailableView {
                    Label("还没有记录", systemImage: "film")
                } description: {
                    Text("突然想看哪部电影或想玩哪款游戏，点右上角记下来")
                } actions: {
                    Button("记一条") {
                        showingAddSheet = true
                    }
                    .liquidGlassProminentAction()
                }
            } else {
                Section("\(selectedStatusFilter.rawValue) · \(filteredItems.count) 项") {
                    ForEach(filteredItems) { item in
                        Button {
                            editingItem = item
                        } label: {
                            memoRow(item)
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            if item.status != .completed {
                                Button {
                                    markCompleted(item)
                                } label: {
                                    Label(item.kind.actionDoneTitle, systemImage: "checkmark.circle")
                                }
                                .tint(AppTheme.positive)
                            } else {
                                Button {
                                    item.status = .wishlist
                                    item.completedAt = nil
                                } label: {
                                    Label("放回待体验", systemImage: "arrow.uturn.backward")
                                }
                                .tint(AppTheme.warning)
                            }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                modelContext.delete(item)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }

                            Button {
                                item.isPinned.toggle()
                            } label: {
                                Label(
                                    item.isPinned ? "取消置顶" : "置顶",
                                    systemImage: item.isPinned ? "pin.slash" : "pin"
                                )
                            }
                            .tint(AppTheme.accent)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(AppTheme.bg)
        .searchable(text: $searchText, prompt: "搜索名称、平台或备注")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingAddSheet = true
                } label: {
                    Image(systemName: "plus")
                        .font(.body.weight(.medium))
                }
            }
        }
        .sheet(isPresented: $showingAddSheet) {
            AddMemoSheet()
        }
        .sheet(item: $editingItem) { item in
            AddMemoSheet(editingItem: item)
        }
        .alert("抽签结果", isPresented: Binding(
            get: { pickedRandomItem != nil },
            set: { if !$0 { pickedRandomItem = nil } }
        )) {
            if let picked = pickedRandomItem {
                Button("标为进行中") {
                    picked.status = .inProgress
                    pickedRandomItem = nil
                }
                Button("再抽一次") {
                    pickRandomWishlistItem(excluding: picked.id)
                }
                Button("好的", role: .cancel) {
                    pickedRandomItem = nil
                }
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

    // MARK: - Subviews

    private var inspirationBanner: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("片单与游单")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Text("待看电影 \(pendingMoviesCount) 部 · 待玩游戏 \(pendingGamesCount) 款")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppTheme.textSecondary)
                    .contentTransition(.numericText())
            }

            Spacer()

            Button {
                pickRandomWishlistItem()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "die.face.5")
                        .symbolEffect(.bounce, value: randomPickTrigger)
                    Text("抽一个")
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(AppTheme.onAccent)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .liquidGlassControl(cornerRadius: AppTheme.controlRadius, tintColor: AppTheme.accentFill)
            }
            .buttonStyle(.tactileControl)
            .disabled(allItems.filter { $0.status == .wishlist }.isEmpty)
            .opacity(allItems.filter { $0.status == .wishlist }.isEmpty ? 0.45 : 1)
        }
        .padding(16)
        .solidCardSurface(cornerRadius: AppTheme.cardRadius)
    }

    private func memoRow(_ item: MediaMemoItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(AppTheme.raised)
                    .frame(width: 32, height: 32)
                Image(systemName: item.kind.systemImage)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.textSecondary)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    if item.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.accent)
                    }
                    Text(item.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    if !item.platform.isEmpty {
                        Text(item.platform)
                            .font(.caption2)
                            .foregroundStyle(AppTheme.textSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(
                                RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous)
                                    .fill(AppTheme.raised)
                            )
                    }
                }

                if !item.reasonNote.isEmpty {
                    Text(item.reasonNote)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(2)
                }

                HStack(spacing: 6) {
                    ForEach(item.tags, id: \.self) { tag in
                        Text("#\(tag)")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.textSecondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous)
                                    .fill(AppTheme.raised)
                            )
                    }
                    Spacer()
                    Text(item.createdAt, style: .date)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(AppTheme.textMuted)
                }
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    // MARK: - Actions

    private func markCompleted(_ item: MediaMemoItem) {
        withAnimation(AppMotion.responsive(AppMotion.layout, reduceMotion: reduceMotion)) {
            item.status = .completed
            item.completedAt = .now
        }
    }

    private func pickRandomWishlistItem(excluding excludedId: UUID? = nil) {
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
