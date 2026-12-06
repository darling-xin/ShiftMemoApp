import SwiftUI
import SwiftData
import Observation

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

/// 想买清单：支持自由删除/管理分组标签、预计价格汇总统计、单主色占比条、已购/待购切换
struct WishBuyListView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \WishBuyItem.createdAt, order: .reverse) private var items: [WishBuyItem]

    @State private var groupManager = WishBuyGroupManager.shared
    @State private var selectedGroup: String = "全部"
    @State private var showPurchased: Bool = false
    @State private var showingAddSheet: Bool = false
    @State private var showingManageGroupsSheet: Bool = false
    @State private var editingItem: WishBuyItem?
    @State private var toggleFeedbackTrigger: Int = 0

    // 分组标签长按上下文菜单的删除/重命名状态
    @State private var groupPendingDelete: String?
    @State private var showingDeleteGroupConfirm: Bool = false
    @State private var groupPendingRename: String?
    @State private var renameGroupText: String = ""
    @State private var showingRenameGroupAlert: Bool = false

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

    /// 按金额降序排列分组占比：仅最高分组使用单主色，其余采用中性色阶梯（unslop 第 7 轮图表规则）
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
        List {
            Section {
                budgetSummaryCard
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }

            Section {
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
                                            cornerRadius: AppTheme.controlRadius,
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
                                .liquidGlassControl(cornerRadius: AppTheme.controlRadius)
                            }
                            .buttonStyle(.tactileControl)
                        }
                        .padding(.vertical, 4)
                    }
                }

                Picker("状态", selection: $showPurchased) {
                    Text("待买 (\(pendingItems.count))").tag(false)
                    Text("已买 (\(items.filter(\.isPurchased).count))").tag(true)
                }
                .pickerStyle(.segmented)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))

            if groupedVisibleSections.isEmpty {
                ContentUnavailableView {
                    Label(showPurchased ? "还没有已买记录" : "待买清单为空", systemImage: "bag")
                } description: {
                    Text("记下想买的物品与预计价格，长按或点“管理”可自由删改分组标签")
                } actions: {
                    Button("添加想买物品") { showingAddSheet = true }
                        .liquidGlassProminentAction()
                }
            } else {
                ForEach(groupedVisibleSections, id: \.group) { section in
                    Section {
                        ForEach(section.entries) { item in
                            buyRow(item)
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) {
                                        modelContext.delete(item)
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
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
        .background(AppTheme.bg)
        .onAppear {
            groupManager.bootstrapCustomGroupsIfNeeded(from: items)
            if !filterGroups.contains(selectedGroup) {
                selectedGroup = "全部"
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showingManageGroupsSheet = true
                } label: {
                    Label("管理分组", systemImage: "tag")
                }

                Button {
                    showingAddSheet = true
                } label: {
                    Image(systemName: "plus")
                        .font(.body.weight(.medium))
                }
            }
        }
        .sensoryFeedback(.selection, trigger: selectedGroup)
        .sensoryFeedback(.selection, trigger: showPurchased)
        .sensoryFeedback(.impact(weight: .light), trigger: toggleFeedbackTrigger)
        .sheet(isPresented: $showingAddSheet) {
            AddWishBuySheet(
                existingGroups: groupManager.groups,
                onCreateGroup: { newGroup in
                    groupManager.add(newGroup)
                }
            )
        }
        .sheet(item: $editingItem) { item in
            AddWishBuySheet(
                existingGroups: groupManager.groups,
                editingItem: item,
                onCreateGroup: { newGroup in
                    groupManager.add(newGroup)
                }
            )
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
        HStack(spacing: 6) {
            Button {
                withAnimation(AppMotion.responsive(AppMotion.selection, reduceMotion: reduceMotion)) {
                    item.isPurchased.toggle()
                    item.purchasedAt = item.isPurchased ? .now : nil
                }
                toggleFeedbackTrigger += 1
            } label: {
                Image(systemName: item.isPurchased ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(item.isPurchased ? AppTheme.accent : AppTheme.textMuted)
                    .symbolEffect(.bounce, value: item.isPurchased)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.tactileControl)

            Button {
                editingItem = item
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.body.weight(.medium))
                            .strikethrough(item.isPurchased, color: AppTheme.textMuted)
                            .foregroundStyle(item.isPurchased ? AppTheme.textMuted : AppTheme.textPrimary)
                        if !item.note.isEmpty {
                            Text(item.note)
                                .font(.caption)
                                .foregroundStyle(AppTheme.textMuted)
                        }
                    }

                    Spacer()

                    Text("¥\(Int(item.estimatedPrice.rounded()))")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(item.isPurchased ? AppTheme.textMuted : AppTheme.textPrimary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.tactileCard)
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
                                        .frame(width: 28, height: 28)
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

private struct AddWishBuySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let existingGroups: [String]
    var editingItem: WishBuyItem? = nil
    var onCreateGroup: (String) -> Void = { _ in }

    @State private var name = ""
    @State private var priceText = ""
    @State private var groupName = ""
    @State private var customGroupName = ""
    @State private var note = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("物品与预算") {
                    TextField("想买的东西（如：降噪耳机）", text: $name)
                    TextField("预计价格（元）", text: $priceText)
                        .keyboardType(.decimalPad)
                    TextField("备注（为什么想买 / 型号规格）", text: $note)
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
            }
            .navigationTitle(editingItem == nil ? "添加想买物品" : "编辑想买物品")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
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
                        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)

                        if let editingItem {
                            editingItem.name = trimmedName
                            editingItem.estimatedPrice = price
                            editingItem.groupName = resolvedGroup
                            editingItem.note = trimmedNote
                        } else {
                            let item = WishBuyItem(
                                name: trimmedName,
                                estimatedPrice: price,
                                groupName: resolvedGroup,
                                note: trimmedNote
                            )
                            modelContext.insert(item)
                        }
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                if let editingItem {
                    name = editingItem.name
                    priceText = editingItem.estimatedPrice > 0 ? String(format: "%.0f", editingItem.estimatedPrice) : ""
                    if existingGroups.contains(editingItem.groupName) || editingItem.groupName == "未分组" {
                        groupName = editingItem.groupName
                    } else {
                        groupName = "__CUSTOM__"
                        customGroupName = editingItem.groupName
                    }
                    note = editingItem.note
                } else {
                    groupName = existingGroups.first ?? "__CUSTOM__"
                }
            }
        }
    }
}
