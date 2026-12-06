import SwiftUI
import SwiftData

/// 订阅统计（方形卡片 + 到期提醒）与生日/自定义图标倒计时视图
struct SubscriptionAndCountdownView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \SubscriptionItem.nextBillingDate) private var subscriptions: [SubscriptionItem]
    @Query(sort: \CountdownEvent.targetDate) private var countdowns: [CountdownEvent]

    @State private var showingAddSubscription = false
    @State private var showingAddCountdown = false
    @State private var selectedSubscription: SubscriptionItem?
    @State private var editingSubscription: SubscriptionItem?
    @State private var editingCountdown: CountdownEvent?
    @State private var renewFeedbackTrigger: Int = 0

    private let twoColumnGrid = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    private var monthlyTotal: Double {
        subscriptions.reduce(0) { $0 + $1.monthlyCost }
    }

    private var yearlyTotal: Double {
        subscriptions.reduce(0) { $0 + $1.yearlyCost }
    }

    private var expiringSoonCount: Int {
        subscriptions.filter(\.isExpiringSoon).count
    }

    private var sortedCountdowns: [CountdownEvent] {
        countdowns.sorted { $0.daysRemaining < $1.daysRemaining }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    subscriptionSummaryCard

                    // 订阅方形卡片区
                    sectionHeader(
                        title: "我的订阅",
                        subtitle: expiringSoonCount > 0 ? "\(expiringSoonCount) 项即将到期" : "全部正常",
                        actionTitle: "新增订阅"
                    ) {
                        showingAddSubscription = true
                    }

                    if subscriptions.isEmpty {
                        emptyTile(text: "暂无订阅项目，点击右上角添加")
                    } else {
                        LazyVGrid(columns: twoColumnGrid, spacing: 12) {
                            ForEach(subscriptions) { sub in
                                Button {
                                    selectedSubscription = sub
                                } label: {
                                    subscriptionSquareCard(sub)
                                }
                                .buttonStyle(.tactileCard)
                            }
                        }
                    }

                    // 生日 & 自定义倒计时方形卡片区
                    sectionHeader(
                        title: "生日与重要倒计时",
                        subtitle: "生日每年自动循环",
                        actionTitle: "新增倒计时"
                    ) {
                        showingAddCountdown = true
                    }

                    if sortedCountdowns.isEmpty {
                        emptyTile(text: "暂无倒计时，可添加亲友生日或自定义事件")
                    } else {
                        LazyVGrid(columns: twoColumnGrid, spacing: 12) {
                            ForEach(sortedCountdowns) { event in
                                Button {
                                    editingCountdown = event
                                } label: {
                                    countdownSquareCard(event)
                                }
                                .buttonStyle(.tactileCard)
                                .contextMenu {
                                    Button {
                                        editingCountdown = event
                                    } label: {
                                        Label("编辑倒计时", systemImage: "pencil")
                                    }
                                    Button(role: .destructive) {
                                        ReminderScheduler.cancelCountdown(id: event.id)
                                        modelContext.delete(event)
                                    } label: {
                                        Label("删除倒计时", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(AppTheme.bg)
            .navigationTitle("订阅与倒数")
            .task {
                // 首次进入请求通知权限，并按最新日期重排所有提醒（生日每年自动滚动）
                await ReminderScheduler.requestAuthorization()
                ReminderScheduler.rescheduleAll(subscriptions: subscriptions, countdowns: countdowns)
            }
            .sheet(isPresented: $showingAddSubscription) {
                AddSubscriptionSheet()
            }
            .sheet(item: $editingSubscription) { sub in
                AddSubscriptionSheet(editingItem: sub)
            }
            .sheet(isPresented: $showingAddCountdown) {
                AddCountdownSheet()
            }
            .sheet(item: $editingCountdown) { event in
                AddCountdownSheet(editingEvent: event)
            }
            .confirmationDialog(
                selectedSubscription?.name ?? "订阅操作",
                isPresented: Binding(
                    get: { selectedSubscription != nil },
                    set: { if !$0 { selectedSubscription = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let sub = selectedSubscription {
                    Button("已续费（顺延下一周期）") {
                        withAnimation(AppMotion.responsive(AppMotion.layout, reduceMotion: reduceMotion)) {
                            sub.advanceToNextCycle()
                        }
                        ReminderScheduler.schedule(sub)
                        renewFeedbackTrigger += 1
                        selectedSubscription = nil
                    }
                    Button("编辑订阅") {
                        editingSubscription = sub
                        selectedSubscription = nil
                    }
                    Button(sub.remindEnabled ? "关闭到期提醒" : "开启到期提醒") {
                        sub.remindEnabled.toggle()
                        ReminderScheduler.schedule(sub)
                        selectedSubscription = nil
                    }
                    Button("删除订阅", role: .destructive) {
                        ReminderScheduler.cancelSubscription(id: sub.id)
                        modelContext.delete(sub)
                        selectedSubscription = nil
                    }
                    Button("取消", role: .cancel) {
                        selectedSubscription = nil
                    }
                }
            } message: {
                if let sub = selectedSubscription {
                    Text("¥\(Int(sub.price.rounded())) / \(sub.cycle.rawValue) · 下次扣费 \(sub.nextBillingDate.formatted(date: .abbreviated, time: .omitted))")
                }
            }
            .sensoryFeedback(.success, trigger: renewFeedbackTrigger)
        }
    }

    // MARK: - Subviews

    private var subscriptionSummaryCard: some View {
        HStack(spacing: 0) {
            summaryMetric(
                title: "月均折合",
                value: "¥\(Int(monthlyTotal.rounded()))",
                accent: AppTheme.textPrimary
            )
            Divider()
                .overlay(AppTheme.hairline)
                .frame(height: 32)
            summaryMetric(
                title: "年度预计",
                value: "¥\(Int(yearlyTotal.rounded()))",
                accent: AppTheme.textPrimary
            )
            Divider()
                .overlay(AppTheme.hairline)
                .frame(height: 32)
            summaryMetric(
                title: "即将到期",
                value: "\(expiringSoonCount) 项",
                accent: expiringSoonCount > 0 ? AppTheme.warning : AppTheme.textSecondary
            )
        }
        .padding(.vertical, 16)
        .solidCardSurface(cornerRadius: AppTheme.cardRadius)
    }

    private func summaryMetric(title: String, value: String, accent: Color) -> some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(AppTheme.textMuted)
            Text(value)
                .font(.headline.weight(.semibold).monospacedDigit())
                .foregroundStyle(accent)
                .contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity)
    }

    private func sectionHeader(title: String, subtitle: String, actionTitle: String, action: @escaping () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(AppTheme.textMuted)
            }
            Spacer()
            Button(action: action) {
                Text(actionTitle)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .liquidGlassControl(cornerRadius: AppTheme.controlRadius)
            }
            .buttonStyle(.tactileControl)
        }
    }

    /// 方形订阅卡片（内容层使用 Ink 实心表面，仅临期/超期项点亮语义边框与角标）
    private func subscriptionSquareCard(_ sub: SubscriptionItem) -> some View {
        let days = sub.daysUntilRenewal
        let urgent = sub.remindEnabled && sub.isExpiringSoon
        let highlightAlert = urgent || days < 0
        let alertColor: Color = (days < 0 || days <= 1) ? AppTheme.danger : AppTheme.warning

        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(sub.palette.color.opacity(0.14))
                        .frame(width: 32, height: 32)
                    Image(systemName: sub.iconName)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(sub.palette.color)
                }
                Spacer()
                Text(days < 0 ? "超期 \(-days) 天" : (days == 0 ? "今日到期" : "剩 \(days) 天"))
                    .font(.caption2.weight(.medium).monospacedDigit())
                    .foregroundStyle(highlightAlert ? AppTheme.onSemanticFill : AppTheme.textMuted)
                    .contentTransition(.numericText())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous)
                            .fill(highlightAlert ? alertColor : AppTheme.raised)
                    )
            }

            Spacer(minLength: 8)

            Text(sub.name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(1)

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("¥\(Int(sub.price.rounded()))")
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .foregroundStyle(AppTheme.textPrimary)
                Text("/ \(sub.cycle.rawValue)")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textMuted)
            }
            .padding(.top, 4)

            HStack(spacing: 4) {
                if sub.remindEnabled {
                    Image(systemName: "bell")
                        .font(.caption2)
                        .foregroundStyle(highlightAlert ? alertColor : AppTheme.textMuted)
                }
                Text(sub.nextBillingDate, format: .dateTime.month().day())
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(AppTheme.textMuted)
                Text("扣费")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textMuted)
            }
            .padding(.top, 4)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .aspectRatio(1, contentMode: .fit)
        .solidCardSurface(
            cornerRadius: AppTheme.cardRadius,
            highlightedBorder: highlightAlert ? alertColor.opacity(0.55) : nil
        )
    }

    /// 方形倒计时卡片（支持生日 & 自定义图标）
    private func countdownSquareCard(_ event: CountdownEvent) -> some View {
        let days = event.daysRemaining
        let isNear = days <= 3

        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(event.palette.color.opacity(0.14))
                        .frame(width: 32, height: 32)
                    Image(systemName: event.iconName)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(event.palette.color)
                }
                Spacer()
                Text(event.category == .birthday ? event.relation.rawValue : "自定义")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textMuted)
            }

            Spacer(minLength: 8)

            Text(event.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(1)

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if days == 0 {
                    Text("今天")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(AppTheme.accent)
                } else {
                    Text("\(days)")
                        .font(.title2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(isNear ? AppTheme.accent : AppTheme.textPrimary)
                        .contentTransition(.numericText())
                    Text("天")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textMuted)
                }
            }
            .padding(.top, 4)

            Text(event.nextOccurrenceDate, format: .dateTime.year().month().day())
                .font(.caption2.monospacedDigit())
                .foregroundStyle(AppTheme.textMuted)
                .padding(.top, 4)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .aspectRatio(1, contentMode: .fit)
        .solidCardSurface(cornerRadius: AppTheme.cardRadius)
    }

    private func emptyTile(text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(AppTheme.textMuted)
            .frame(maxWidth: .infinity)
            .padding(24)
            .solidCardSurface(cornerRadius: AppTheme.cardRadius)
    }
}

// MARK: - Add / Edit Sheets

private struct AddSubscriptionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let editingItem: SubscriptionItem?

    @State private var name: String
    @State private var priceText: String
    @State private var cycle: BillingCycle
    @State private var nextBillingDate: Date
    @State private var remindDaysBefore: Int
    @State private var remindEnabled: Bool
    @State private var iconName: String
    @State private var palette: AccentPalette

    private let subIcons = ["icloud", "music.note", "gamecontroller", "play.tv", "creditcard", "star", "bolt", "bag"]

    init(editingItem: SubscriptionItem? = nil) {
        self.editingItem = editingItem
        _name = State(initialValue: editingItem?.name ?? "")
        if let price = editingItem?.price, price > 0 {
            _priceText = State(initialValue: String(format: "%.0f", price))
        } else {
            _priceText = State(initialValue: "")
        }
        _cycle = State(initialValue: editingItem?.cycle ?? .monthly)
        _nextBillingDate = State(initialValue: editingItem?.nextBillingDate ?? (Calendar.current.date(byAdding: .day, value: 14, to: .now) ?? .now))
        _remindDaysBefore = State(initialValue: editingItem?.remindDaysBefore ?? 3)
        _remindEnabled = State(initialValue: editingItem?.remindEnabled ?? true)
        _iconName = State(initialValue: editingItem?.iconName ?? "creditcard")
        _palette = State(initialValue: editingItem?.palette ?? .blue)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("订阅信息") {
                    TextField("名称（如：iCloud / Netflix / 京东Plus）", text: $name)
                    TextField("金额（元）", text: $priceText)
                        .keyboardType(.decimalPad)
                    Picker("扣费周期", selection: $cycle) {
                        ForEach(BillingCycle.allCases) { c in
                            Text(c.rawValue).tag(c)
                        }
                    }
                    .pickerStyle(.segmented)
                    DatePicker("下次扣费 / 到期日", selection: $nextBillingDate, displayedComponents: .date)
                }

                Section("到期提醒") {
                    Toggle("开启到期提醒", isOn: $remindEnabled)
                    if remindEnabled {
                        Stepper("提前 \(remindDaysBefore) 天提醒", value: $remindDaysBefore, in: 1...30)
                    }
                }

                Section("卡片图标与配色") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 12) {
                        ForEach(subIcons, id: \.self) { icon in
                            let selected = iconName == icon
                            Button {
                                iconName = icon
                            } label: {
                                Image(systemName: icon)
                                    .font(.body)
                                    .frame(width: 44, height: 44)
                                    .background(
                                        RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous)
                                            .fill(selected ? AppTheme.accentFill : AppTheme.raised)
                                    )
                                    .foregroundStyle(selected ? AppTheme.onAccent : AppTheme.textPrimary)
                            }
                            .buttonStyle(.tactileControl)
                        }
                    }
                    .padding(.vertical, 4)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(AccentPalette.allCases) { p in
                                let picked = palette == p
                                Button {
                                    palette = p
                                } label: {
                                    Circle()
                                        .fill(p.color)
                                        .frame(width: 24, height: 24)
                                        .overlay(
                                            Circle()
                                                .strokeBorder(AppTheme.textPrimary, lineWidth: picked ? 2.5 : 0)
                                                .padding(-3)
                                        )
                                }
                                .buttonStyle(.tactileControl)
                                .accessibilityLabel(p.label)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
            }
            .navigationTitle(editingItem == nil ? "新增订阅" : "编辑订阅")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        let price = Double(priceText) ?? 0
                        if let editingItem {
                            editingItem.name = trimmedName
                            editingItem.price = price
                            editingItem.cycle = cycle
                            editingItem.nextBillingDate = Calendar.current.startOfDay(for: nextBillingDate)
                            editingItem.remindDaysBefore = remindDaysBefore
                            editingItem.remindEnabled = remindEnabled
                            editingItem.iconName = iconName
                            editingItem.palette = palette
                            ReminderScheduler.schedule(editingItem)
                        } else {
                            let sub = SubscriptionItem(
                                name: trimmedName,
                                price: price,
                                cycle: cycle,
                                nextBillingDate: nextBillingDate,
                                remindDaysBefore: remindDaysBefore,
                                remindEnabled: remindEnabled,
                                iconName: iconName,
                                palette: palette
                            )
                            modelContext.insert(sub)
                            ReminderScheduler.schedule(sub)
                        }
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

private struct AddCountdownSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let editingEvent: CountdownEvent?

    @State private var title: String
    @State private var category: CountdownCategory
    @State private var relation: BirthdayRelation
    @State private var targetDate: Date
    @State private var repeatYearly: Bool
    @State private var iconName: String
    @State private var palette: AccentPalette
    /// 用户手动点选过图标后，不再根据名称自动覆盖
    @State private var userPickedIcon: Bool

    init(editingEvent: CountdownEvent? = nil) {
        self.editingEvent = editingEvent
        _title = State(initialValue: editingEvent?.title ?? "")
        _category = State(initialValue: editingEvent?.category ?? .birthday)
        _relation = State(initialValue: editingEvent?.relation ?? .friend)
        _targetDate = State(initialValue: editingEvent?.targetDate ?? (Calendar.current.date(byAdding: .day, value: 30, to: .now) ?? .now))
        _repeatYearly = State(initialValue: editingEvent?.repeatYearly ?? true)
        _iconName = State(initialValue: editingEvent?.iconName ?? "birthday.cake.fill")
        _palette = State(initialValue: editingEvent?.palette ?? .blue)
        _userPickedIcon = State(initialValue: editingEvent != nil)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("倒计时类型") {
                    Picker("分类", selection: $category) {
                        ForEach(CountdownCategory.allCases) { c in
                            Text(c.rawValue).tag(c)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: category) { _, newVal in
                        if newVal == .birthday {
                            repeatYearly = true
                            iconName = "birthday.cake.fill"
                        } else {
                            repeatYearly = false
                            if !userPickedIcon {
                                iconName = "star.fill"
                            }
                        }
                    }

                    TextField(category == .birthday ? "谁的生日（如：妈妈生日）" : "事件名称（如：年假出发 / 发薪日）", text: $title)
                        .onChange(of: title) { _, newTitle in
                            guard category == .custom, !userPickedIcon,
                                  let style = CountdownEvent.suggestedStyle(for: newTitle) else { return }
                            withAnimation(.snappy) {
                                iconName = style.icon
                                palette = style.palette
                            }
                        }

                    if category == .birthday {
                        Picker("关系", selection: $relation) {
                            ForEach(BirthdayRelation.allCases) { r in
                                Text(r.rawValue).tag(r)
                            }
                        }
                    }

                    DatePicker("目标日期", selection: $targetDate, displayedComponents: .date)
                    Toggle("每年自动循环", isOn: $repeatYearly)
                }

                Section {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 8) {
                        ForEach(CountdownEvent.selectableIcons, id: \.self) { icon in
                            let selected = iconName == icon
                            Button {
                                iconName = icon
                                userPickedIcon = true
                            } label: {
                                Image(systemName: icon)
                                    .font(.body)
                                    .frame(width: 40, height: 40)
                                    .background(
                                        RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous)
                                            .fill(selected ? AppTheme.accentFill : AppTheme.raised)
                                    )
                                    .foregroundStyle(selected ? AppTheme.onAccent : AppTheme.textPrimary)
                            }
                            .buttonStyle(.tactileControl)
                        }
                    }
                    .padding(.vertical, 4)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(AccentPalette.allCases) { p in
                                let picked = palette == p
                                Button {
                                    palette = p
                                } label: {
                                    Circle()
                                        .fill(p.color)
                                        .frame(width: 24, height: 24)
                                        .overlay(
                                            Circle()
                                                .strokeBorder(AppTheme.textPrimary, lineWidth: picked ? 2.5 : 0)
                                                .padding(-3)
                                        )
                                }
                                .buttonStyle(.tactileControl)
                                .accessibilityLabel(p.label)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                } header: {
                    Text("选择专属图标与配色")
                } footer: {
                    Text("输入名称时会自动匹配图标（如“发薪日”→钞票、“演唱会”→麦克风），也可手动点选。")
                }

                if let editingEvent {
                    Section {
                        Button("删除倒计时", role: .destructive) {
                            ReminderScheduler.cancelCountdown(id: editingEvent.id)
                            modelContext.delete(editingEvent)
                            dismiss()
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                    }
                }
            }
            .navigationTitle(editingEvent == nil ? "新增倒计时" : "编辑倒计时")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
                        if let editingEvent {
                            editingEvent.title = trimmedTitle
                            editingEvent.category = category
                            editingEvent.relation = relation
                            editingEvent.targetDate = Calendar.current.startOfDay(for: targetDate)
                            editingEvent.repeatYearly = repeatYearly
                            editingEvent.iconName = iconName
                            editingEvent.palette = palette
                            ReminderScheduler.schedule(editingEvent)
                        } else {
                            let event = CountdownEvent(
                                title: trimmedTitle,
                                category: category,
                                relation: relation,
                                targetDate: targetDate,
                                repeatYearly: repeatYearly,
                                iconName: iconName,
                                palette: palette
                            )
                            modelContext.insert(event)
                            ReminderScheduler.schedule(event)
                        }
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
