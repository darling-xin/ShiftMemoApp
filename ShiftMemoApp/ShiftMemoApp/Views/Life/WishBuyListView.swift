import SwiftUI
import SwiftData

/// 想买清单：支持物品分组、预计价格汇总统计、单主色占比条、已购/待购切换
struct WishBuyListView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \WishBuyItem.createdAt, order: .reverse) private var items: [WishBuyItem]

    @State private var selectedGroup: String = "全部"
    @State private var showPurchased: Bool = false
    @State private var showingAddSheet: Bool = false
    @State private var editingItem: WishBuyItem?

    private var allGroups: [String] {
        let custom = Set(items.map(\.groupName)).filter { !WishBuyItem.defaultGroups.contains($0) }
        return ["全部"] + WishBuyItem.defaultGroups + custom.sorted()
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
                            ForEach(allGroups, id: \.self) { group in
                                let active = selectedGroup == group
                                Button {
                                    withAnimation(.snappy) { selectedGroup = group }
                                } label: {
                                    Text(group)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(active ? AppTheme.onAccent : AppTheme.textPrimary)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                }
                                .buttonStyle(.plain)
                                .liquidGlassControl(
                                    cornerRadius: AppTheme.controlRadius,
                                    tintColor: active ? AppTheme.accentFill : nil
                                )
                            }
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
                    Text("记下想买的物品与预计价格，按分组管理预算")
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
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(AppTheme.bg)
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
            AddWishBuySheet(existingGroups: Array(Set(WishBuyItem.defaultGroups + items.map(\.groupName))).sorted())
        }
        .sheet(item: $editingItem) { item in
            AddWishBuySheet(
                existingGroups: Array(Set(WishBuyItem.defaultGroups + items.map(\.groupName))).sorted(),
                editingItem: item
            )
        }
    }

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
        HStack(spacing: 12) {
            Button {
                withAnimation(.snappy) {
                    item.isPurchased.toggle()
                    item.purchasedAt = item.isPurchased ? .now : nil
                }
            } label: {
                Image(systemName: item.isPurchased ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(item.isPurchased ? AppTheme.accent : AppTheme.textMuted)
            }
            .buttonStyle(.plain)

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
            .buttonStyle(.plain)
        }
        .padding(.vertical, 4)
    }
}

private struct AddWishBuySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let existingGroups: [String]
    var editingItem: WishBuyItem? = nil

    @State private var name = ""
    @State private var priceText = ""
    @State private var groupName = "数码外设"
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
                        let resolvedGroup = groupName == "__CUSTOM__"
                            ? (customGroupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "其他" : customGroupName.trimmingCharacters(in: .whitespacesAndNewlines))
                            : groupName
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
                    if existingGroups.contains(editingItem.groupName) {
                        groupName = editingItem.groupName
                    } else {
                        groupName = "__CUSTOM__"
                        customGroupName = editingItem.groupName
                    }
                    note = editingItem.note
                }
            }
        }
    }
}
