import SwiftUI
import SwiftData
import Observation
import PhotosUI
import ImageIO
#if canImport(UIKit)
import UIKit
#endif
#if canImport(WebKit)
import WebKit
#endif

/// 心愿购物分组管理器（UserDefaults 持久化：支持自由新增、重命名与彻底删除任意默认/自定义分组）
@Observable
final class WishBuyGroupManager {
    static let shared = WishBuyGroupManager()

    private static let storageKey = "wishBuyManagedGroups"
    private var needsInitialCustomMerge: Bool

    var groups: [String] {
        didSet {
            save()
        }
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([String].self, from: data) {
            self.groups = decoded
            self.needsInitialCustomMerge = false
        } else {
            self.groups = WishBuyItem.defaultGroups
            self.needsInitialCustomMerge = true
            save()
        }
    }

    /// 仅在首次升级迁移时合并历史物品中的自定义分组；后续被删除的默认分组不会复活
    func bootstrapCustomGroupsIfNeeded(from items: [WishBuyItem]) {
        guard needsInitialCustomMerge else { return }
        needsInitialCustomMerge = false
        var merged = groups
        for item in items {
            let trimmed = item.groupName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, trimmed != "未分组", !merged.contains(trimmed) {
                merged.append(trimmed)
            }
        }
        if merged != groups {
            groups = merged
        }
    }

    func add(_ rawName: String) {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed != "全部",
              trimmed != "未分组",
              !groups.contains(trimmed) else {
            return
        }
        groups.append(trimmed)
    }

    func remove(_ name: String) {
        groups.removeAll { $0 == name }
    }

    func rename(from oldName: String, to rawNewName: String) {
        let newName = rawNewName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newName.isEmpty,
              newName != "全部",
              newName != "未分组",
              oldName != newName,
              let idx = groups.firstIndex(of: oldName) else {
            return
        }
        if groups.contains(newName) {
            groups.remove(at: idx)
        } else {
            groups[idx] = newName
        }
    }

    func resetDefaults(keepingCustomFrom items: [WishBuyItem] = []) {
        var next = WishBuyItem.defaultGroups
        for item in items {
            let trimmed = item.groupName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, trimmed != "未分组", !next.contains(trimmed) {
                next.append(trimmed)
            }
        }
        groups = next
    }

    private func save() {
        if let data = try? JSONEncoder().encode(groups) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}

/// 想买清单：电商链接导入比价 · 历史低价追踪 · Folia 风格可交互收藏磁贴墙 · 自由管理分组标签
struct WishBuyListView: View {
    private enum DisplayMode: String, CaseIterable, Identifiable {
        case tiles = "磁贴墙"
        case list = "清单列表"

        var id: String { rawValue }
    }

    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    @Query(sort: \WishBuyItem.createdAt, order: .reverse) private var items: [WishBuyItem]

    @State private var groupManager = WishBuyGroupManager.shared

    @State private var selectedGroup: String = "全部"
    @State private var showPurchased: Bool = false
    @State private var displayMode: DisplayMode = .tiles
    @State private var favoritesOnly: Bool = false
    @State private var cardStyleRaw: String = FoliaTileCardStyle.immersiveCover.rawValue
    @State private var focusedTileID: UUID?
    @State private var refreshingItemIDs = Set<UUID>()

    @State private var showingAddSheet: Bool = false
    @State private var initialImportText: String = ""
    @State private var showingManageGroupsSheet: Bool = false
    @State private var editingItem: WishBuyItem?
    @State private var comparingItem: WishBuyItem?
    @State private var toggleFeedbackTrigger: Int = 0
    @State private var statusToast: String?

    // 分组标签长按上下文菜单的删除/重命名状态
    @State private var groupPendingDelete: String?
    @State private var showingDeleteGroupConfirm: Bool = false
    @State private var groupPendingRename: String?
    @State private var renameGroupText: String = ""
    @State private var showingRenameGroupAlert: Bool = false

    private var cardStyle: FoliaTileCardStyle {
        FoliaTileCardStyle(rawValue: cardStyleRaw) ?? .immersiveCover
    }

    private var filterGroups: [String] {
        var list = ["全部"] + groupManager.groups
        if items.contains(where: { $0.groupName == "未分组" }) && !list.contains("未分组") {
            list.append("未分组")
        }
        return list
    }

    private var pendingItems: [WishBuyItem] {
        items.filter { !$0.isPurchased }
    }

    private var visibleItems: [WishBuyItem] {
        items
            .filter { showPurchased ? $0.isPurchased : !$0.isPurchased }
            .filter { selectedGroup == "全部" || $0.groupName == selectedGroup }
            .filter { displayMode == .list || !favoritesOnly || $0.isFavoriteTile }
    }

    private var favoriteCount: Int {
        items.filter { (showPurchased ? $0.isPurchased : !$0.isPurchased) && $0.isFavoriteTile }.count
    }

    private var pendingTotalPrice: Double {
        pendingItems.reduce(0) { $0 + $1.estimatedPrice }
    }

    private var currentViewTotalPrice: Double {
        visibleItems.reduce(0) { $0 + $1.estimatedPrice }
    }

    private var purchasedTotalPrice: Double {
        items.filter(\.isPurchased).reduce(0) { $0 + $1.estimatedPrice }
    }

    /// 按金额降序排列分组占比：仅最高分组使用单主色，其余采用中性色阶梯
    private var pendingGroupBreakdown: [(group: String, total: Double, color: Color)] {
        let steps: [Color] = [
            AppTheme.accent,
            AppTheme.textSecondary.opacity(0.55),
            AppTheme.textSecondary.opacity(0.32),
            AppTheme.textSecondary.opacity(0.18)
        ]
        let dict = Dictionary(grouping: pendingItems, by: \.groupName)
        let sorted = dict.map { key, list in
            (group: key, total: list.reduce(0) { $0 + $1.estimatedPrice })
        }.sorted { $0.total > $1.total }

        return sorted.enumerated().map { idx, item in
            (group: item.group, total: item.total, color: steps[min(idx, steps.count - 1)])
        }
    }

    private var groupedVisibleSections: [(group: String, entries: [WishBuyItem], subtotal: Double)] {
        let dict = Dictionary(grouping: visibleItems, by: \.groupName)
        return dict.keys.sorted().map { key in
            let groupEntries = dict[key] ?? []
            let subtotal = groupEntries.reduce(0) { $0 + $1.estimatedPrice }
            return (key, groupEntries, subtotal)
        }
    }

    var body: some View {
        ZStack {
            LiquidDeskBackgroundView()

            if displayMode == .tiles {
                tileWallScrollView
            } else {
                classicListView
            }
        }
        .overlay(alignment: .top) {
            if let statusToast {
                Text(statusToast)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.onAccent)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(AppTheme.accentFill))
                    .shadow(color: Color.black.opacity(0.18), radius: 8, y: 4)
                    .padding(.top, 12)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .onAppear {
            groupManager.bootstrapCustomGroupsIfNeeded(from: items)
            if !filterGroups.contains(selectedGroup) {
                selectedGroup = "全部"
            }
            if focusedTileID == nil {
                focusedTileID = visibleItems.first?.id
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    triggerClipboardLinkImport()
                } label: {
                    Label("粘贴链接导入", systemImage: "link.badge.plus")
                }

                Button {
                    showingManageGroupsSheet = true
                } label: {
                    Label("管理分组", systemImage: "tag")
                }

                Button {
                    initialImportText = ""
                    showingAddSheet = true
                } label: {
                    Image(systemName: "plus")
                        .font(.body.weight(.medium))
                }
            }
        }
        .sensoryFeedback(.selection, trigger: selectedGroup)
        .sensoryFeedback(.selection, trigger: showPurchased)
        .sensoryFeedback(.selection, trigger: displayMode)
        .sensoryFeedback(.impact(weight: .light), trigger: toggleFeedbackTrigger)
        .sheet(isPresented: $showingAddSheet) {
            AddWishBuySheet(
                existingGroups: groupManager.groups,
                initialShareText: initialImportText,
                onCreateGroup: { newGroup in
                    groupManager.add(newGroup)
                },
                onOpenCompare: { created in
                    comparingItem = created
                }
            )
        }
        .sheet(item: $editingItem) { item in
            AddWishBuySheet(
                existingGroups: groupManager.groups,
                editingItem: item,
                onCreateGroup: { newGroup in
                    groupManager.add(newGroup)
                },
                onOpenCompare: { target in
                    comparingItem = target
                }
            )
        }
        .sheet(item: $comparingItem) { item in
            PriceCompareBrowserSheet(item: item)
        }
        .sheet(isPresented: $showingManageGroupsSheet) {
            ManageWishGroupsSheet(
                items: items,
                selectedGroup: $selectedGroup
            )
        }
        .confirmationDialog(
            "删除分组「\(groupPendingDelete ?? "")」",
            isPresented: $showingDeleteGroupConfirm,
            titleVisibility: .visible
        ) {
            if let group = groupPendingDelete {
                let count = items.filter { $0.groupName == group }.count
                Button("仅删除分组（\(count) 件物品移至未分组）") {
                    deleteGroupOnly(group)
                }
                Button("删除分组及全部 \(count) 件物品", role: .destructive) {
                    deleteGroupAndItems(group)
                }
                Button("取消", role: .cancel) {
                    groupPendingDelete = nil
                }
            }
        } message: {
            Text("请选择如何处理该分组下已有的想买物品。")
        }
        .alert("重命名分组", isPresented: $showingRenameGroupAlert) {
            TextField("分组名称", text: $renameGroupText)
            Button("取消", role: .cancel) {
                groupPendingRename = nil
            }
            Button("保存") {
                if let oldName = groupPendingRename {
                    applyGroupRename(from: oldName, to: renameGroupText)
                }
                groupPendingRename = nil
            }
        } message: {
            Text("该分组下的所有物品将同步更新为新名称。")
        }
    }

    // MARK: - 磁贴墙视图（60fps 交互磁贴墙）

    private var tileWallScrollView: some View {
        ScrollView {
            VStack(spacing: 16) {
                quickLinkImportBanner
                budgetSummaryCard
                controlsHeader

                if visibleItems.isEmpty {
                    emptyStateView
                        .padding(.top, 24)
                } else {
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 12),
                            GridItem(.flexible(), spacing: 12)
                        ],
                        spacing: 16
                    ) {
                        ForEach(visibleItems) { item in
                            FoliaWishTileView(
                                item: item,
                                cardStyle: cardStyle,
                                isFocused: focusedTileID == item.id,
                                isRefreshingPrice: refreshingItemIDs.contains(item.id),
                                onFocus: {
                                    focusedTileID = item.id
                                },
                                onOpenCompare: {
                                    comparingItem = item
                                },
                                onRefreshPrice: {
                                    refreshPrice(for: item)
                                },
                                onOpenOriginalLink: {
                                    if let url = item.preferredLinkURL {
                                        openURL(url)
                                    } else {
                                        comparingItem = item
                                    }
                                },
                                onToggleFavorite: {
                                    toggleFavorite(item)
                                },
                                onTogglePurchased: {
                                    togglePurchased(item)
                                },
                                onEdit: {
                                    editingItem = item
                                },
                                onDelete: {
                                    deleteItem(item)
                                }
                            )
                            .scrollTransition(.interactive, axis: .vertical) { content, phase in
                                content
                                    .scaleEffect(reduceMotion || phase.isIdentity ? 1.0 : 0.96)
                                    .opacity(reduceMotion || phase.isIdentity ? 1.0 : 0.88)
                            }
                        }
                    }

                    Text("轻点磁贴翻转查看历史走势 · 双击打开全网比价曲线")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textMuted)
                        .multilineTextAlignment(.center)
                        .padding(.top, 4)
                        .padding(.bottom, 16)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
    }

    // MARK: - 传统清单列表视图

    private var classicListView: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    quickLinkImportBanner
                    budgetSummaryCard
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }

            Section {
                controlsHeader
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))

            if groupedVisibleSections.isEmpty {
                emptyStateView
                    .listRowBackground(Color.clear)
            } else {
                ForEach(groupedVisibleSections, id: \.group) { section in
                    Section {
                        ForEach(section.entries) { item in
                            buyRow(item)
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) {
                                        deleteItem(item)
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                    Button {
                                        comparingItem = item
                                    } label: {
                                        Label("比价", systemImage: "chart.xyaxis.line")
                                    }
                                    .tint(AppTheme.positive)
                                }
                        }
                    } header: {
                        HStack {
                            Text(section.group)
                                .foregroundStyle(AppTheme.textSecondary)
                            Spacer()
                            Text("小计 ¥\(Int(section.subtotal.rounded()))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(AppTheme.textMuted)
                                .contentTransition(.numericText())
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }

    // MARK: - 顶部链接导入横幅与筛选栏

    private var quickLinkImportBanner: some View {
        Button {
            triggerClipboardLinkImport()
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(AppTheme.accentFill)
                        .frame(width: 40, height: 40)
                    Image(systemName: "link.badge.plus")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(AppTheme.onAccent)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("粘贴京东 / 淘宝链接自动比价导入")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("自动识别商品名、封面、平台与参考历史低价")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textSecondary)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.textMuted)
            }
            .padding(12)
            .solidCardSurface(cornerRadius: AppTheme.cardRadius)
        }
        .buttonStyle(.tactileCard)
    }

    private var controlsHeader: some View {
        VStack(spacing: 10) {
            // 第一行：磁贴墙 / 清单列表切换 + 收藏过滤 + 风格切换
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    ForEach(DisplayMode.allCases) { mode in
                        let active = displayMode == mode
                        Button {
                            withAnimation(AppMotion.responsive(AppMotion.selection, reduceMotion: reduceMotion)) {
                                displayMode = mode
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: mode == .tiles ? "square.grid.2x2.fill" : "list.bullet")
                                    .font(.caption2)
                                Text(mode.rawValue)
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(active ? AppTheme.onAccent : AppTheme.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                Capsule().fill(active ? AppTheme.accentFill : Color.clear)
                            )
                        }
                        .buttonStyle(.tactileControl)
                    }
                }
                .padding(3)
                .liquidGlassControl(cornerRadius: 999, interactive: false)

                Spacer()

                if displayMode == .tiles {
                    Button {
                        withAnimation(AppMotion.responsive(AppMotion.selection, reduceMotion: reduceMotion)) {
                            favoritesOnly.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: favoritesOnly ? "star.fill" : "star")
                                .font(.caption2)
                                .foregroundStyle(favoritesOnly ? Color.yellow : AppTheme.textSecondary)
                            Text("收藏 \(favoriteCount)")
                                .font(.caption.weight(.medium).monospacedDigit())
                        }
                        .foregroundStyle(favoritesOnly ? AppTheme.textPrimary : AppTheme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .liquidGlassControl(cornerRadius: 999)
                    }
                    .buttonStyle(.tactileControl)

                    Button {
                        withAnimation(AppMotion.responsive(AppMotion.selection, reduceMotion: reduceMotion)) {
                            let next: FoliaTileCardStyle = cardStyle == .immersiveCover ? .polaroid : .immersiveCover
                            cardStyleRaw = next.rawValue
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: cardStyle.systemImage)
                                .font(.caption2)
                            Text(cardStyle.rawValue)
                                .font(.caption.weight(.medium))
                        }
                        .foregroundStyle(AppTheme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .liquidGlassControl(cornerRadius: 999)
                    }
                    .buttonStyle(.tactileControl)
                }
            }

            // 第二行：可自由增删的分组标签条
            LiquidGlassBarContainer(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(filterGroups, id: \.self) { group in
                            let active = selectedGroup == group
                            let isManaged = group != "全部" && group != "未分组"

                            Button {
                                withAnimation(AppMotion.responsive(AppMotion.selection, reduceMotion: reduceMotion)) {
                                    selectedGroup = group
                                }
                            } label: {
                                Text(group)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(active ? AppTheme.onAccent : AppTheme.textPrimary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .liquidGlassControl(
                                        cornerRadius: 999,
                                        tintColor: active ? AppTheme.accentFill : nil
                                    )
                            }
                            .buttonStyle(.tactileControl)
                            .contextMenu {
                                if isManaged {
                                    Button {
                                        groupPendingRename = group
                                        renameGroupText = group
                                        showingRenameGroupAlert = true
                                    } label: {
                                        Label("重命名分组", systemImage: "pencil")
                                    }

                                    Button(role: .destructive) {
                                        requestDeleteGroup(group)
                                    } label: {
                                        Label("删除分组", systemImage: "trash")
                                    }
                                }
                            }
                        }

                        Button {
                            showingManageGroupsSheet = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "slider.horizontal.3")
                                    .font(.caption2)
                                Text("管理")
                                    .font(.caption.weight(.medium))
                            }
                            .foregroundStyle(AppTheme.textSecondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .liquidGlassControl(cornerRadius: 999)
                        }
                        .buttonStyle(.tactileControl)
                    }
                    .padding(.vertical, 2)
                }
            }

            // 第三行：待买 / 已买切换
            Picker("状态", selection: $showPurchased) {
                Text("待买 (\(pendingItems.count))").tag(false)
                Text("已买 (\(items.filter(\.isPurchased).count))").tag(true)
            }
            .pickerStyle(.segmented)
        }
    }

    private var emptyStateView: some View {
        ContentUnavailableView {
            Label(
                showPurchased ? "还没有已买记录" : (favoritesOnly ? "还没有收藏磁贴" : "待买清单为空"),
                systemImage: favoritesOnly ? "star" : "bag"
            )
        } description: {
            Text(favoritesOnly ? "点任意商品右上角的星星即可加入 Folia 可交互收藏磁贴墙" : "粘贴京东 / 淘宝分享链接可自动抓取信息、对比好价并记录历史低价")
        } actions: {
            if favoritesOnly {
                Button("显示全部物品") { favoritesOnly = false }
                    .liquidGlassProminentAction()
            } else {
                Button("粘贴链接 / 添加物品") { triggerClipboardLinkImport() }
                    .liquidGlassProminentAction()
            }
        }
    }

    // MARK: - Actions

    private func triggerClipboardLinkImport() {
        #if canImport(UIKit)
        if let clip = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
           !clip.isEmpty,
           (clip.contains("http") || clip.contains("淘宝") || clip.contains("京东") || clip.contains("拼多多") || clip.contains("天猫")) {
            initialImportText = clip
        } else {
            initialImportText = ""
        }
        #else
        initialImportText = ""
        #endif
        showingAddSheet = true
    }

    private func refreshPrice(for item: WishBuyItem) {
        guard !refreshingItemIDs.contains(item.id) else { return }
        refreshingItemIDs.insert(item.id)
        Task {
            let result = await ProductLinkCompareService.refreshPriceAndCompare(for: item)
            await MainActor.run {
                refreshingItemIDs.remove(item.id)
                showToast(result)
            }
        }
    }

    private func toggleFavorite(_ item: WishBuyItem) {
        withAnimation(AppMotion.responsive(AppMotion.selection, reduceMotion: reduceMotion)) {
            item.isFavoriteTile.toggle()
        }
        toggleFeedbackTrigger += 1
        showToast(item.isFavoriteTile ? "已加入收藏交互磁贴" : "已移出收藏磁贴")
    }

    private func togglePurchased(_ item: WishBuyItem) {
        withAnimation(AppMotion.responsive(AppMotion.selection, reduceMotion: reduceMotion)) {
            item.isPurchased.toggle()
            item.purchasedAt = item.isPurchased ? .now : nil
        }
        toggleFeedbackTrigger += 1
    }

    private func deleteItem(_ item: WishBuyItem) {
        withAnimation(AppMotion.responsive(AppMotion.layout, reduceMotion: reduceMotion)) {
            if focusedTileID == item.id {
                focusedTileID = nil
            }
            modelContext.delete(item)
        }
    }

    private func showToast(_ text: String) {
        withAnimation(.snappy) {
            statusToast = text
        }
        Task {
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            await MainActor.run {
                withAnimation(.easeOut) {
                    if statusToast == text { statusToast = nil }
                }
            }
        }
    }

    // MARK: - Group Actions

    private func requestDeleteGroup(_ group: String) {
        let count = items.filter { $0.groupName == group }.count
        if count == 0 {
            withAnimation(AppMotion.responsive(AppMotion.layout, reduceMotion: reduceMotion)) {
                groupManager.remove(group)
                if selectedGroup == group {
                    selectedGroup = "全部"
                }
            }
        } else {
            groupPendingDelete = group
            showingDeleteGroupConfirm = true
        }
    }

    private func deleteGroupOnly(_ group: String) {
        withAnimation(AppMotion.responsive(AppMotion.layout, reduceMotion: reduceMotion)) {
            for item in items where item.groupName == group {
                item.groupName = "未分组"
            }
            groupManager.remove(group)
            if selectedGroup == group {
                selectedGroup = "全部"
            }
            groupPendingDelete = nil
        }
    }

    private func deleteGroupAndItems(_ group: String) {
        withAnimation(AppMotion.responsive(AppMotion.layout, reduceMotion: reduceMotion)) {
            for item in items where item.groupName == group {
                modelContext.delete(item)
            }
            groupManager.remove(group)
            if selectedGroup == group {
                selectedGroup = "全部"
            }
            groupPendingDelete = nil
        }
    }

    private func applyGroupRename(from oldName: String, to rawNewName: String) {
        let trimmed = rawNewName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "全部", trimmed != "未分组" else { return }
        withAnimation(AppMotion.responsive(AppMotion.layout, reduceMotion: reduceMotion)) {
            groupManager.rename(from: oldName, to: trimmed)
            for item in items where item.groupName == oldName {
                item.groupName = trimmed
            }
            if selectedGroup == oldName {
                selectedGroup = trimmed
            }
        }
    }

    // MARK: - Subviews

    private var budgetSummaryCard: some View {
        VStack(spacing: 12) {
            HStack(spacing: 0) {
                VStack(spacing: 4) {
                    Text("待买预计")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textMuted)
                    Text("¥\(Int(pendingTotalPrice.rounded()))")
                        .font(.headline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(AppTheme.accent)
                        .contentTransition(.numericText())
                }
                .frame(maxWidth: .infinity)

                Divider()
                    .overlay(AppTheme.hairline)
                    .frame(height: 32)

                VStack(spacing: 4) {
                    Text(selectedGroup == "全部" ? "当前列表" : selectedGroup)
                        .font(.caption)
                        .foregroundStyle(AppTheme.textMuted)
                    Text("¥\(Int(currentViewTotalPrice.rounded()))")
                        .font(.headline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(AppTheme.textPrimary)
                        .contentTransition(.numericText())
                }
                .frame(maxWidth: .infinity)

                Divider()
                    .overlay(AppTheme.hairline)
                    .frame(height: 32)

                VStack(spacing: 4) {
                    Text("已买累计")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textMuted)
                    Text("¥\(Int(purchasedTotalPrice.rounded()))")
                        .font(.headline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(AppTheme.textPrimary)
                        .contentTransition(.numericText())
                }
                .frame(maxWidth: .infinity)
            }

            if pendingTotalPrice > 0 && !pendingGroupBreakdown.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    GeometryReader { geo in
                        let spacing: CGFloat = 2
                        let count = pendingGroupBreakdown.count
                        let usableWidth = max(geo.size.width - CGFloat(max(count - 1, 0)) * spacing, 0)
                        HStack(spacing: spacing) {
                            ForEach(pendingGroupBreakdown, id: \.group) { seg in
                                let ratio = seg.total / pendingTotalPrice
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(seg.color)
                                    .frame(width: max(usableWidth * ratio, 4), height: 8)
                            }
                        }
                        .animation(AppMotion.responsive(AppMotion.layout, reduceMotion: reduceMotion), value: pendingTotalPrice)
                    }
                    .frame(height: 8)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(pendingGroupBreakdown, id: \.group) { seg in
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(seg.color)
                                        .frame(width: 6, height: 6)
                                    Text("\(seg.group) ¥\(Int(seg.total.rounded()))")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        .padding(.vertical, 16)
        .solidCardSurface(cornerRadius: AppTheme.cardRadius)
    }

    private func buyRow(_ item: WishBuyItem) -> some View {
        HStack(spacing: 8) {
            Button {
                togglePurchased(item)
            } label: {
                Image(systemName: item.isPurchased ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(item.isPurchased ? AppTheme.accent : AppTheme.textMuted)
                    .symbolEffect(.bounce, value: item.isPurchased)
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.tactileControl)

            Button {
                editingItem = item
            } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(item.platform.shortLabel)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(item.platform.brandColor))

                            Text(item.name)
                                .font(.subheadline.weight(.medium))
                                .strikethrough(item.isPurchased, color: AppTheme.textMuted)
                                .foregroundStyle(item.isPurchased ? AppTheme.textMuted : AppTheme.textPrimary)
                                .lineLimit(1)
                        }

                        HStack(spacing: 8) {
                            if let low = item.effectiveHistoricalLow, low > 0 {
                                Text("史低 ¥\(Int(low.rounded()))")
                                    .font(.caption2.weight(.medium).monospacedDigit())
                                    .foregroundStyle(AppTheme.positive)
                            }
                            if !item.note.isEmpty {
                                Text(item.note)
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.textMuted)
                                    .lineLimit(1)
                            }
                        }
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: 2) {
                        Text("¥\(Int(item.estimatedPrice.rounded()))")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(item.isPurchased ? AppTheme.textMuted : AppTheme.textPrimary)
                        if item.isFavoriteTile {
                            Image(systemName: "star.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(Color.yellow)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.tactileCard)

            Button {
                comparingItem = item
            } label: {
                Image(systemName: "chart.xyaxis.line")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.accent)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(AppTheme.raised))
            }
            .buttonStyle(.tactileControl)
            .accessibilityLabel("比价与查看历史低价")
        }
        .padding(.vertical, 4)
    }
}

/// 分组标签管理弹窗：自由新增、重命名、左滑或点击垃圾桶彻底删除任意分组
private struct ManageWishGroupsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let items: [WishBuyItem]
    @Binding var selectedGroup: String

    @State private var groupManager = WishBuyGroupManager.shared
    @State private var newGroupName: String = ""
    @State private var pendingDeleteGroup: String?
    @State private var showingDeleteConfirm: Bool = false
    @State private var pendingRenameGroup: String?
    @State private var renameText: String = ""
    @State private var showingRenameAlert: Bool = false

    var body: some View {
        NavigationStack {
            List {
                Section("新增分组标签") {
                    HStack(spacing: 8) {
                        TextField("输入新分组名称", text: $newGroupName)
                        Button("添加") {
                            let trimmed = newGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmed.isEmpty else { return }
                            withAnimation(.snappy) {
                                groupManager.add(trimmed)
                                newGroupName = ""
                            }
                        }
                        .disabled(newGroupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                Section {
                    if groupManager.groups.isEmpty {
                        Text("暂无分组标签，可在上方添加，或点击下方恢复默认分组。")
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.textMuted)
                    } else {
                        ForEach(groupManager.groups, id: \.self) { group in
                            let count = items.filter { $0.groupName == group }.count
                            HStack(spacing: 12) {
                                Button {
                                    pendingRenameGroup = group
                                    renameText = group
                                    showingRenameAlert = true
                                } label: {
                                    HStack {
                                        Text(group)
                                            .foregroundStyle(AppTheme.textPrimary)
                                        Spacer()
                                        Text("\(count) 件")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(AppTheme.textMuted)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Button(role: .destructive) {
                                    requestDelete(group)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.subheadline)
                                        .foregroundStyle(AppTheme.danger)
                                        .frame(width: 44, height: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .onDelete { offsets in
                            let targets = offsets.compactMap { idx in
                                groupManager.groups.indices.contains(idx) ? groupManager.groups[idx] : nil
                            }
                            if let first = targets.first {
                                requestDelete(first)
                            }
                        }
                    }
                } header: {
                    Text("已有分组（点名称重命名 · 左滑或点图标删除）")
                } footer: {
                    Text("所有预设及自定义分组均可自由删除；删除含物品的分组时可选择保留物品到“未分组”或一并删除。")
                }

                Section {
                    Button("恢复默认分组") {
                        withAnimation(.snappy) {
                            groupManager.resetDefaults(keepingCustomFrom: items)
                        }
                    }
                    .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .navigationTitle("管理物品分组")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .confirmationDialog(
                "删除分组「\(pendingDeleteGroup ?? "")」",
                isPresented: $showingDeleteConfirm,
                titleVisibility: .visible
            ) {
                if let group = pendingDeleteGroup {
                    let count = items.filter { $0.groupName == group }.count
                    Button("仅删除分组（\(count) 件物品移至未分组）") {
                        deleteGroupOnly(group)
                    }
                    Button("删除分组及全部 \(count) 件物品", role: .destructive) {
                        deleteGroupAndItems(group)
                    }
                    Button("取消", role: .cancel) {
                        pendingDeleteGroup = nil
                    }
                }
            } message: {
                Text("请选择如何处理该分组下已有的想买物品。")
            }
            .alert("重命名分组", isPresented: $showingRenameAlert) {
                TextField("分组名称", text: $renameText)
                Button("取消", role: .cancel) {
                    pendingRenameGroup = nil
                }
                Button("保存") {
                    if let oldName = pendingRenameGroup {
                        applyRename(from: oldName, to: renameText)
                    }
                    pendingRenameGroup = nil
                }
            } message: {
                Text("该分组下的所有物品将同步更新为新名称。")
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func requestDelete(_ group: String) {
        let count = items.filter { $0.groupName == group }.count
        if count == 0 {
            withAnimation(.snappy) {
                groupManager.remove(group)
                if selectedGroup == group {
                    selectedGroup = "全部"
                }
            }
        } else {
            pendingDeleteGroup = group
            showingDeleteConfirm = true
        }
    }

    private func deleteGroupOnly(_ group: String) {
        withAnimation(.snappy) {
            for item in items where item.groupName == group {
                item.groupName = "未分组"
            }
            groupManager.remove(group)
            if selectedGroup == group {
                selectedGroup = "全部"
            }
            pendingDeleteGroup = nil
        }
    }

    private func deleteGroupAndItems(_ group: String) {
        withAnimation(.snappy) {
            for item in items where item.groupName == group {
                modelContext.delete(item)
            }
            groupManager.remove(group)
            if selectedGroup == group {
                selectedGroup = "全部"
            }
            pendingDeleteGroup = nil
        }
    }

    private func applyRename(from oldName: String, to rawNewName: String) {
        let trimmed = rawNewName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "全部", trimmed != "未分组" else { return }
        withAnimation(.snappy) {
            groupManager.rename(from: oldName, to: trimmed)
            for item in items where item.groupName == oldName {
                item.groupName = trimmed
            }
            if selectedGroup == oldName {
                selectedGroup = trimmed
            }
        }
    }
}

/// 添加 / 编辑想买物品：支持粘贴京东/淘宝/天猫/拼多多分享口令一键解析比价、自定义封面、史低价与目标价设置
private struct AddWishBuySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let existingGroups: [String]
    var editingItem: WishBuyItem? = nil
    var initialShareText: String = ""
    var onCreateGroup: (String) -> Void = { _ in }
    var onOpenCompare: (WishBuyItem) -> Void = { _ in }

    @State private var rawLinkInput = ""
    @State private var isParsingLink = false
    @State private var parseStatusMessage: String?

    @State private var name = ""
    @State private var priceText = ""
    @State private var historicalLowText = ""
    @State private var targetPriceText = ""
    @State private var platform: EcommercePlatform = .manual
    @State private var sourceURL = ""
    @State private var canonicalURL = ""
    @State private var productSKU = ""
    @State private var coverImageURL = ""
    @State private var customCoverData: Data? = nil
    @State private var candidateImageURLs: [String] = []
    @State private var candidateImageDatas: [String: Data] = [:]
    @State private var showingWebImagePicker = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var historicalLowNote = ""
    @State private var parsedHistory: [WishPricePoint] = []
    @State private var parsedQuotes: [PlatformPriceQuote] = []
    @State private var isFavoriteTile = true

    @State private var groupName = ""
    @State private var customGroupName = ""
    @State private var note = ""
    @State private var didAutoParseInitial = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("粘贴京东 / 淘宝 / 天猫 / 拼多多链接或口令", text: $rawLinkInput, axis: .vertical)
                        .lineLimit(2...4)
                        .font(.subheadline)

                    HStack(spacing: 12) {
                        Button {
                            #if canImport(UIKit)
                            if let clip = UIPasteboard.general.string {
                                rawLinkInput = clip
                            }
                            #endif
                            Task { await runLinkParse() }
                        } label: {
                            HStack(spacing: 6) {
                                if isParsingLink {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Image(systemName: "wand.and.stars")
                                }
                                Text(isParsingLink ? "正在解析与抓取首图..." : "粘贴并解析比价")
                            }
                        }
                        .liquidGlassProminentAction()
                        .disabled(isParsingLink)

                        if !rawLinkInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isParsingLink {
                            Button("重新解析") {
                                Task { await runLinkParse() }
                            }
                            .font(.caption)
                        }
                    }

                    if let parseStatusMessage {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.seal.fill")
                                .foregroundStyle(AppTheme.positive)
                            Text(parseStatusMessage)
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                    }

                    if !parsedQuotes.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("抓取到的跨平台好价参考")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(AppTheme.textMuted)
                            ForEach(parsedQuotes.prefix(4)) { quote in
                                HStack {
                                    Text(quote.platform.shortLabel)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(Color.white)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(quote.platform.brandColor))
                                    Text(quote.title)
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .lineLimit(1)
                                    Spacer()
                                    Text("¥\(Int(quote.price.rounded()))")
                                        .font(.caption.weight(.bold).monospacedDigit())
                                        .foregroundStyle(AppTheme.positive)
                                }
                            }
                        }
                        .padding(.top, 4)
                    }
                } header: {
                    Text("商品链接 / 淘口令智能解析")
                } footer: {
                    Text("内置网页渲染提取商品主图（默认选中第 1 张），若淘宝提示登录可点下方「网页点选主图」手动轻点选取。")
                }

                Section("物品与价格") {
                    TextField("想买的东西（如：降噪耳机）", text: $name)

                    Picker("购买平台", selection: $platform) {
                        ForEach(EcommercePlatform.allCases) { p in
                            Text(p.rawValue).tag(p)
                        }
                    }

                    HStack {
                        Text("当前/预计价")
                        Spacer()
                        TextField("元", text: $priceText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }

                    HStack {
                        Text("历史低价")
                        Spacer()
                        TextField("可自动识别或手动填", text: $historicalLowText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .foregroundStyle(AppTheme.positive)
                    }

                    HStack {
                        Text("心理目标价")
                        Spacer()
                        TextField("达到时高亮提醒", text: $targetPriceText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }

                    TextField("备注（型号规格 / 优惠凑单提示）", text: $note)
                }

                Section("Folia 磁贴与封面") {
                    Toggle("加入收藏可交互磁贴墙", isOn: $isFavoriteTile)

                    if !candidateImageURLs.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("商品主图候选（默认选第 1 张，点选切换）")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(AppTheme.textMuted)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(Array(candidateImageURLs.prefix(4).enumerated()), id: \.offset) { idx, imgURL in
                                        let isPicked = coverImageURL == imgURL
                                        Button {
                                            coverImageURL = imgURL
                                            if let cached = candidateImageDatas[imgURL] {
                                                customCoverData = cached
                                            } else {
                                                Task {
                                                    let dlPlat: EcommercePlatform = imgURL.contains("360buyimg") ? .jd : (imgURL.contains("alicdn") ? .taobao : platform)
                                                    if let d = await ProductLinkCompareService.downloadCoverThumbnail(urlString: imgURL, platform: dlPlat) {
                                                        candidateImageDatas[imgURL] = d
                                                        if coverImageURL == imgURL {
                                                            customCoverData = d
                                                        }
                                                    }
                                                }
                                            }
                                        } label: {
                                            ZStack(alignment: .topTrailing) {
                                                Color.clear
                                                    .frame(width: 58, height: 58)
                                                    .background(AppTheme.raised)
                                                    .overlay {
                                                        if let data = candidateImageDatas[imgURL], let uiImg = UIImage(data: data) {
                                                            Image(uiImage: uiImg).resizable().scaledToFill()
                                                        } else if let url = URL(string: imgURL) {
                                                            AsyncImage(url: url) { phase in
                                                                if case .success(let image) = phase {
                                                                    image.resizable().scaledToFill()
                                                                } else {
                                                                    ProgressView().controlSize(.mini)
                                                                }
                                                            }
                                                        }
                                                    }
                                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                            .strokeBorder(isPicked ? AppTheme.accent : AppTheme.hairline, lineWidth: isPicked ? 2.2 : 0.8)
                                                    )

                                                Text("\(idx + 1)")
                                                    .font(.system(size: 8.5, weight: .bold))
                                                    .foregroundStyle(.white)
                                                    .padding(.horizontal, 4)
                                                    .padding(.vertical, 1)
                                                    .background(Capsule().fill(isPicked ? AppTheme.accentFill : Color.black.opacity(0.6)))
                                                    .padding(3)
                                            }
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }

                    HStack(spacing: 12) {
                        Color.clear
                            .frame(width: 54, height: 54)
                            .background(AppTheme.raised)
                            .overlay {
                                if let customCoverData, let uiImg = UIImage(data: customCoverData) {
                                    Image(uiImage: uiImg)
                                        .resizable()
                                        .scaledToFill()
                                } else if !coverImageURL.isEmpty, let url = URL(string: coverImageURL) {
                                    AsyncImage(url: url) { phase in
                                        switch phase {
                                        case .success(let image):
                                            image.resizable().scaledToFill()
                                        default:
                                            Image(systemName: "photo").foregroundStyle(AppTheme.textMuted)
                                        }
                                    }
                                } else {
                                    Image(systemName: "photo").foregroundStyle(AppTheme.textMuted)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(AppTheme.hairline, lineWidth: 0.8))

                        VStack(alignment: .leading, spacing: 6) {
                            PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                                Label("从相册选择磁贴封面", systemImage: "photo")
                                    .font(.subheadline)
                            }

                            if !canonicalURL.isEmpty || !sourceURL.isEmpty || !name.isEmpty {
                                Button {
                                    showingWebImagePicker = true
                                } label: {
                                    Label("网页点选主图（登录页兜底）", systemImage: "safari")
                                        .font(.caption)
                                }
                            }

                            if customCoverData != nil {
                                Button("移除当前封面", role: .destructive) {
                                    customCoverData = nil
                                }
                                .font(.caption)
                            }
                        }
                    }

                    TextField("或粘贴封面图片 URL (https://...)", text: $coverImageURL)
                        .font(.caption)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }

                Section("物品分组") {
                    Picker("选择分组", selection: $groupName) {
                        ForEach(existingGroups, id: \.self) { g in
                            Text(g).tag(g)
                        }
                        if editingItem?.groupName == "未分组" && !existingGroups.contains("未分组") {
                            Text("未分组").tag("未分组")
                        }
                        Text("+ 新建分组").tag("__CUSTOM__")
                    }
                    if groupName == "__CUSTOM__" {
                        TextField("输入新分组名称", text: $customGroupName)
                    }
                }

                if let editingItem {
                    Section {
                        Button {
                            dismiss()
                            Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 250_000_000)
                                onOpenCompare(editingItem)
                            }
                        } label: {
                            Label("查看实况比价与历史低价曲线", systemImage: "chart.xyaxis.line")
                        }
                    }
                }
            }
            .navigationTitle(editingItem == nil ? "导入/添加想买商品" : "编辑想买商品")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        saveItem()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onChange(of: selectedPhotoItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self) {
                        let downsampled = await Task.detached(priority: .userInitiated) { () -> Data? in
                            let opts: [CFString: Any] = [
                                kCGImageSourceCreateThumbnailFromImageAlways: true,
                                kCGImageSourceThumbnailMaxPixelSize: 720,
                                kCGImageSourceCreateThumbnailWithTransform: true,
                                kCGImageSourceShouldCacheImmediately: false
                            ]
                            guard let src = CGImageSourceCreateWithData(data as CFData, nil),
                                  let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
                                return nil
                            }
                            #if canImport(UIKit)
                            return UIImage(cgImage: cg).jpegData(compressionQuality: 0.78)
                            #else
                            return data
                            #endif
                        }.value
                        if let downsampled {
                            customCoverData = downsampled
                        } else if let uiImg = UIImage(data: data),
                                  let jpeg = uiImg.jpegData(compressionQuality: 0.72) {
                            customCoverData = jpeg
                        } else {
                            customCoverData = data
                        }
                    }
                }
            }
            .sheet(isPresented: $showingWebImagePicker) {
                let targetURL = URL(string: !canonicalURL.isEmpty ? canonicalURL : sourceURL)
                    ?? EcommercePlatform.jd.searchURL(for: name)
                WebProductImagePickerSheet(
                    initialURL: targetURL,
                    platform: platform
                ) { pickedURL, pickedData in
                    coverImageURL = pickedURL
                    if let pickedData {
                        customCoverData = pickedData
                        candidateImageDatas[pickedURL] = pickedData
                    }
                    if !candidateImageURLs.contains(pickedURL) {
                        candidateImageURLs.insert(pickedURL, at: 0)
                    }
                    showingWebImagePicker = false
                }
            }
            .onAppear {
                if let editingItem {
                    name = editingItem.name
                    priceText = editingItem.estimatedPrice > 0 ? String(format: "%.0f", editingItem.estimatedPrice) : ""
                    if let low = editingItem.historicalLowPrice, low > 0 {
                        historicalLowText = String(format: "%.0f", low)
                    }
                    if let target = editingItem.targetPrice, target > 0 {
                        targetPriceText = String(format: "%.0f", target)
                    }
                    platform = editingItem.platform
                    sourceURL = editingItem.sourceURL
                    canonicalURL = editingItem.canonicalURL
                    productSKU = editingItem.productSKU
                    rawLinkInput = editingItem.sourceURL.isEmpty ? editingItem.canonicalURL : editingItem.sourceURL
                    coverImageURL = editingItem.coverImageURL
                    customCoverData = editingItem.customCoverData
                    historicalLowNote = editingItem.historicalLowNote
                    parsedHistory = editingItem.priceHistory
                    parsedQuotes = editingItem.platformQuotes
                    isFavoriteTile = editingItem.isFavoriteTile
                    if existingGroups.contains(editingItem.groupName) || editingItem.groupName == "未分组" {
                        groupName = editingItem.groupName
                    } else {
                        groupName = "__CUSTOM__"
                        customGroupName = editingItem.groupName
                    }
                    note = editingItem.note
                } else {
                    groupName = existingGroups.first ?? "__CUSTOM__"
                    if !didAutoParseInitial && !initialShareText.isEmpty {
                        didAutoParseInitial = true
                        rawLinkInput = initialShareText
                        Task { await runLinkParse() }
                    }
                }
            }
        }
    }

    private func runLinkParse() async {
        let input = rawLinkInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return }
        isParsingLink = true
        let draft = await ProductLinkCompareService.parseAndCompare(
            rawInput: input,
            availableGroups: existingGroups
        )
        isParsingLink = false

        if !draft.title.isEmpty {
            name = draft.title
        }
        platform = draft.platform
        sourceURL = draft.sourceURL
        canonicalURL = draft.canonicalURL
        productSKU = draft.sku

        candidateImageURLs = Array(draft.galleryImageURLs.prefix(4))
        candidateImageDatas = [:]
        if !draft.coverImageURL.isEmpty {
            coverImageURL = draft.coverImageURL
            if let imgData = draft.coverImageData {
                customCoverData = imgData
                candidateImageDatas[draft.coverImageURL] = imgData
            }
        } else if let imgData = draft.coverImageData {
            customCoverData = imgData
        }

        // 后台预取其余候选主图缩略图，方便用户一键切换
        let urlsToPrefetch = candidateImageURLs.filter { $0 != draft.coverImageURL }
        let fallbackPlatform = draft.platform
        if !urlsToPrefetch.isEmpty {
            Task {
                for urlStr in urlsToPrefetch {
                    let dlPlat: EcommercePlatform = urlStr.contains("360buyimg") ? .jd : (urlStr.contains("alicdn") ? .taobao : fallbackPlatform)
                    if let d = await ProductLinkCompareService.downloadCoverThumbnail(urlString: urlStr, platform: dlPlat) {
                        await MainActor.run {
                            candidateImageDatas[urlStr] = d
                        }
                    }
                }
            }
        }

        if let price = draft.currentPrice, price > 0 {
            priceText = price.truncatingRemainder(dividingBy: 1) == 0 ? String(format: "%.0f", price) : String(format: "%.2f", price)
        }
        if let low = draft.historicalLowPrice, low > 0 {
            historicalLowText = low.truncatingRemainder(dividingBy: 1) == 0 ? String(format: "%.0f", low) : String(format: "%.2f", low)
        }
        historicalLowNote = draft.historicalLowNote
        parsedHistory = draft.priceHistory
        parsedQuotes = draft.platformQuotes
        if editingItem == nil && existingGroups.contains(draft.suggestedGroup) {
            groupName = draft.suggestedGroup
        }
        parseStatusMessage = draft.statusSummary
    }

    private func saveItem() {
        let resolvedGroup: String
        if groupName == "__CUSTOM__" {
            let custom = customGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
            if custom.isEmpty {
                resolvedGroup = "未分组"
            } else {
                resolvedGroup = custom
                onCreateGroup(custom)
            }
        } else {
            resolvedGroup = groupName.isEmpty ? "未分组" : groupName
        }

        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let price = Double(priceText) ?? 0
        let lowPrice = Double(historicalLowText).flatMap { $0 > 0 ? $0 : nil }
        let targetPrice = Double(targetPriceText).flatMap { $0 > 0 ? $0 : nil }
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)

        if let editingItem {
            editingItem.name = trimmedName
            editingItem.estimatedPrice = price
            editingItem.groupName = resolvedGroup
            editingItem.note = trimmedNote
            editingItem.platform = platform
            editingItem.sourceURL = sourceURL
            editingItem.canonicalURL = canonicalURL
            editingItem.productSKU = productSKU
            editingItem.coverImageURL = coverImageURL.trimmingCharacters(in: .whitespacesAndNewlines)
            editingItem.customCoverData = customCoverData
            editingItem.historicalLowPrice = lowPrice
            editingItem.historicalLowNote = historicalLowNote
            editingItem.targetPrice = targetPrice
            editingItem.isFavoriteTile = isFavoriteTile
            if !parsedQuotes.isEmpty {
                editingItem.platformQuotes = parsedQuotes
            }
            if !parsedHistory.isEmpty {
                editingItem.priceHistory = parsedHistory
            } else if price > 0 {
                editingItem.recordPriceSnapshot(price, tag: "更新", date: .now)
            }
        } else {
            let item = WishBuyItem(
                name: trimmedName,
                estimatedPrice: price,
                groupName: resolvedGroup,
                note: trimmedNote,
                sourceURL: sourceURL,
                canonicalURL: canonicalURL,
                platformRaw: platform.rawValue,
                productSKU: productSKU,
                coverImageURL: coverImageURL.trimmingCharacters(in: .whitespacesAndNewlines),
                customCoverData: customCoverData,
                historicalLowPrice: lowPrice,
                historicalLowNote: historicalLowNote,
                targetPrice: targetPrice,
                isFavoriteTile: isFavoriteTile,
                lastPriceCheckAt: parsedQuotes.isEmpty ? nil : .now
            )
            item.platformQuotes = parsedQuotes
            if !parsedHistory.isEmpty {
                item.priceHistory = parsedHistory
            } else if price > 0 {
                item.recordPriceSnapshot(price, tag: "导入", date: .now)
            }
            if let lowPrice, lowPrice > 0 && !item.priceHistory.contains(where: { abs($0.price - lowPrice) < 0.5 }) {
                item.recordPriceSnapshot(lowPrice, tag: "史低", date: Calendar.current.date(byAdding: .day, value: -14, to: .now) ?? .now)
            }
            modelContext.insert(item)
        }
        dismiss()
    }
}

// MARK: - 可视化内置网页选图弹窗（用于登录墙兜底，用户自行浏览后一键提取当前页商品图）

private struct WebProductImagePickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let initialURL: URL?
    let platform: EcommercePlatform
    let onPicked: (String, Data?) -> Void

    @State private var webViewRef: WKWebView?
    @State private var extractedImages: [String] = []
    @State private var isExtracting: Bool = false
    @State private var isDownloadingPick: Bool = false
    @State private var hintText: String = "打开商品页后，点下方「提取当前页图片」再轻点缩略图"

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                #if canImport(WebKit) && canImport(UIKit)
                if let initialURL {
                    PickerWKWebViewRepresentable(url: initialURL, webViewRef: $webViewRef)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView("暂无有效网页链接", systemImage: "safari")
                }
                #else
                ContentUnavailableView("当前平台不支持内置浏览器", systemImage: "safari")
                #endif

                VStack(spacing: 10) {
                    Text(hintText)
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)

                    if !extractedImages.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(extractedImages, id: \.self) { urlStr in
                                    Button {
                                        pickImage(urlStr)
                                    } label: {
                                        Color.clear
                                            .frame(width: 68, height: 68)
                                            .background(AppTheme.raised)
                                            .overlay {
                                                if let u = URL(string: urlStr) {
                                                    AsyncImage(url: u) { phase in
                                                        if case .success(let img) = phase {
                                                            img.resizable().scaledToFill()
                                                        } else {
                                                            ProgressView().controlSize(.mini)
                                                        }
                                                    }
                                                }
                                            }
                                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                    .strokeBorder(AppTheme.accent.opacity(0.6), lineWidth: 1)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(isDownloadingPick)
                                }
                            }
                            .padding(.horizontal, 14)
                        }
                        .frame(height: 74)
                    }

                    Button {
                        Task { await extractImagesFromVisiblePage() }
                    } label: {
                        HStack(spacing: 6) {
                            if isExtracting || isDownloadingPick {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "photo.on.rectangle.angled")
                            }
                            Text(isExtracting ? "正在扫描页面图片…" : (isDownloadingPick ? "正在下载选中图片…" : "提取当前页商品图"))
                                .font(.subheadline.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .liquidGlassProminentAction()
                    .disabled(isExtracting || isDownloadingPick)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                }
                .padding(.top, 10)
                .background(AppTheme.paper)
                .overlay(alignment: .top) { Divider().overlay(AppTheme.hairline) }
            }
            .navigationTitle("网页点选商品主图")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    @MainActor
    private func extractImagesFromVisiblePage() async {
        #if canImport(WebKit) && canImport(UIKit)
        guard let wv = webViewRef else {
            hintText = "网页尚未加载完成，请稍候再试"
            return
        }
        isExtracting = true
        defer { isExtracting = false }

        let js = """
        (function() {
            var black = ['sprite', 'favicon', 'avatar', 'icon', 'logo', 'blank.', 'loading', '1x1', 'placeholder', 'badge', 'btn', '.gif', 'base64'];
            var out = [];
            var seen = {};
            var imgs = document.querySelectorAll('img');
            for (var i = 0; i < imgs.length; i++) {
                var el = imgs[i];
                var u = el.currentSrc || el.getAttribute('src') || el.getAttribute('data-src') || el.getAttribute('data-original') || '';
                if (!u || typeof u !== 'string') continue;
                u = u.trim();
                if (u.indexOf('//') === 0) u = 'https:' + u;
                if (u.indexOf('http://') === 0) u = 'https://' + u.slice(7);
                if (u.indexOf('https://') !== 0) continue;
                var l = u.toLowerCase();
                var skip = false;
                for (var k = 0; k < black.length; k++) {
                    if (l.indexOf(black[k]) !== -1) { skip = true; break; }
                }
                if (skip) continue;
                var rect = el.getBoundingClientRect ? el.getBoundingClientRect() : { width: 0, height: 0 };
                var natW = el.naturalWidth || 0;
                if (natW >= 120 || rect.width >= 90) {
                    if (!seen[u]) { seen[u] = true; out.push(u); }
                }
                if (out.length >= 16) break;
            }
            return JSON.stringify(out);
        })();
        """

        let raw: Any? = try? await wv.evaluateJavaScript(js)
        guard let str = raw as? String,
              let data = str.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [String] else {
            hintText = "未检测到商品大图，可向下滚动页面后再试"
            return
        }
        let upgraded = arr.map { ProductLinkCompareService.upgradeProductImageResolution($0) }
        extractedImages = upgraded
        hintText = upgraded.isEmpty ? "当前视图暂无清晰大图，请先滚动加载商品主图" : "找到 \(upgraded.count) 张图片，轻点任意一张设为磁贴封面"
        #endif
    }

    private func pickImage(_ urlStr: String) {
        isDownloadingPick = true
        Task {
            let dlPlat: EcommercePlatform = urlStr.contains("360buyimg") ? .jd : (urlStr.contains("alicdn") ? .taobao : platform)
            let data = await ProductLinkCompareService.downloadCoverThumbnail(urlString: urlStr, platform: dlPlat)
            await MainActor.run {
                isDownloadingPick = false
                onPicked(urlStr, data)
            }
        }
    }
}

#if canImport(WebKit) && canImport(UIKit)
private struct PickerWKWebViewRepresentable: UIViewRepresentable {
    let url: URL
    @Binding var webViewRef: WKWebView?

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        let wv = WKWebView(frame: .zero, configuration: config)
        wv.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1"
        wv.load(URLRequest(url: url))
        DispatchQueue.main.async {
            webViewRef = wv
        }
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
#endif

