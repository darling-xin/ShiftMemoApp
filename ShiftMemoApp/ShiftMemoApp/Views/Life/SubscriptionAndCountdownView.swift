import SwiftUI
import SwiftData

/// 订阅与倒数视图（严格采用 Option A：纯缝线皮革卡包 + 拉丝金属卡抽拉续费 + 机械翻页钟倒计时）
struct SubscriptionAndCountdownView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Query(sort: \SubscriptionItem.nextBillingDate) private var subscriptions: [SubscriptionItem]
    @Query(sort: \CountdownEvent.targetDate) private var countdowns: [CountdownEvent]
    @Query(sort: \ShiftEntry.date) private var allEntries: [ShiftEntry]

    @AppStorage("myStaffName") private var myStaffName: String = "林默"
    @AppStorage("myStaffCategory") private var myCategoryRaw: String = StaffCategory.thirdParty.rawValue

    @State private var showingAddSubscription = false
    @State private var showingAddCountdown = false
    @State private var extractedSubscriptionID: UUID? = nil
    @State private var editingSubscription: SubscriptionItem?
    @State private var editingCountdown: CountdownEvent?
    @State private var renewFeedbackTrigger: Int = 0
    @State private var cardTapTrigger: Int = 0

    private let twoColumnGrid = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    private var monthlyTotal: Double { subscriptions.reduce(0) { $0 + $1.monthlyCost } }
    private var yearlyTotal: Double { subscriptions.reduce(0) { $0 + $1.yearlyCost } }
    private var expiringSoonCount: Int { subscriptions.filter { $0.daysUntilRenewal <= 7 }.count }
    private var sortedCountdowns: [CountdownEvent] { countdowns.sorted { $0.daysRemaining < $1.daysRemaining } }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 22) {
                    subscriptionSummaryCard

                    sectionHeader(
                        title: "缝线皮革卡包",
                        subtitle: expiringSoonCount > 0 ? "\(expiringSoonCount) 张即将到期已自动探头" : "轻点任意金属卡抽出续费",
                        actionTitle: "新增订阅"
                    ) {
                        showingAddSubscription = true
                    }

                    if subscriptions.isEmpty {
                        emptyTile(text: "暂无订阅项目，点击右上角添加")
                    } else {
                        leatherSubscriptionWallet
                    }

                    sectionHeader(
                        title: "翻页钟倒计时",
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
                                    splitFlapCountdownCard(event)
                                }
                                .buttonStyle(.tactileCard)
                                .contextMenu {
                                    Button { editingCountdown = event } label: {
                                        Label("编辑倒计时", systemImage: "pencil")
                                    }
                                    Button(role: .destructive) {
                                        ReminderScheduler.cancelCountdown(id: event.id)
                                        modelContext.delete(event)
                                        syncWidgetSnapshot()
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
            .background(LiquidDeskBackgroundView())
            .navigationTitle("订阅与倒数")
            .task {
                await ReminderScheduler.requestAuthorization()
                ReminderScheduler.rescheduleAll(subscriptions: subscriptions, countdowns: countdowns)
                syncWidgetSnapshot()
            }
            .onChange(of: countdowns.count) { _, _ in syncWidgetSnapshot() }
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
            .sensoryFeedback(.success, trigger: renewFeedbackTrigger)
            .sensoryFeedback(.impact(weight: .light), trigger: cardTapTrigger)
        }
    }

    // MARK: - Option A：纯缝线皮革卡包与抽拉式拉丝金属订阅卡

    private var leatherSubscriptionWallet: some View {
        let cardSpacing: CGFloat = 54
        let cardHeight: CGFloat = 104
        let topPadding: CGFloat = extractedSubscriptionID != nil ? 44 : 22
        let deckHeight = max(cardHeight + 24, CGFloat(max(subscriptions.count - 1, 0)) * cardSpacing + cardHeight + topPadding)
        let pocketHeight: CGFloat = 112

        return VStack(spacing: 12) {
            ZStack(alignment: .bottom) {
                // 卡包内衬背板
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: colorScheme == .dark
                                ? [Color(red: 0.14, green: 0.11, blue: 0.09), Color(red: 0.09, green: 0.07, blue: 0.06)]
                                : [Color(red: 0.56, green: 0.39, blue: 0.25), Color(red: 0.44, green: 0.29, blue: 0.18)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(height: deckHeight + 34)
                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.40 : 0.16), radius: 12, x: 0, y: 6)

                // 堆叠拉丝金属卡组
                ZStack(alignment: .top) {
                    ForEach(Array(subscriptions.enumerated()), id: \.element.id) { idx, sub in
                        let isExtracted = extractedSubscriptionID == sub.id
                        let isPeeking = sub.daysUntilRenewal <= 7
                        let baseOffsetY = CGFloat(idx) * cardSpacing
                        let extraLift: CGFloat = isExtracted ? -34 : (isPeeking ? -16 : 0)

                        metalSubscriptionCard(sub, isExtracted: isExtracted, isPeeking: isPeeking)
                            .frame(height: cardHeight)
                            .padding(.horizontal, 14)
                            .offset(y: max(-10, baseOffsetY + topPadding + extraLift))
                            .scaleEffect(isExtracted ? 1.02 : 1.0)
                            .zIndex(isExtracted ? 50 : Double(idx))
                            .onTapGesture {
                                cardTapTrigger += 1
                                withAnimation(AppMotion.responsive(.snappy(duration: 0.36, extraBounce: 0.06), reduceMotion: reduceMotion)) {
                                    extractedSubscriptionID = isExtracted ? nil : sub.id
                                }
                            }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: deckHeight + 24, alignment: .top)

                // 前袋缝线皮革口袋（覆盖最下缘形成真实插入感）
                VStack {
                    Spacer()
                    ZStack(alignment: .bottom) {
                        StitchedLeatherSurface(cornerRadius: 22, notchWidth: 96, notchDepth: 18)
                            .frame(height: pocketHeight)

                        HStack {
                            Text("KYLE WALLET")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(AppTheme.leatherStitch)
                            Spacer()
                            Text("共 \(subscriptions.count) 张订阅卡")
                                .font(.system(size: 10, weight: .medium).monospacedDigit())
                                .foregroundStyle(AppTheme.leatherStitch)
                        }
                        .padding(.horizontal, 22)
                        .padding(.bottom, 16)
                    }
                }
                .frame(height: deckHeight + 34)
                .allowsHitTesting(false)
            }

            // 选中卡片抽出后显示的操作托盘
            if let extractedID = extractedSubscriptionID,
               let activeSub = subscriptions.first(where: { $0.id == extractedID }) {
                extractedActionTray(for: activeSub)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    private func metalSubscriptionCard(_ sub: SubscriptionItem, isExtracted: Bool, isPeeking: Bool) -> some View {
        let days = sub.daysUntilRenewal
        let isUrgent = days <= 1
        let ledColor: Color = days < 0 || isUrgent ? AppTheme.danger : (isPeeking ? AppTheme.warning : AppTheme.positive)

        return HStack(spacing: 12) {
            // 左侧品牌色金属竖条
            Capsule()
                .fill(sub.palette.color)
                .frame(width: 4)
                .padding(.vertical, 6)

            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(sub.palette.color.opacity(0.16))
                    .frame(width: 34, height: 34)
                Image(systemName: sub.iconName)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(sub.palette.color)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(sub.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)

                    // 临期/状态 LED 指示灯
                    Circle()
                        .fill(ledColor)
                        .frame(width: 7, height: 7)
                }

                Text("下次扣费 \(sub.nextBillingDate.formatted(.dateTime.month().day())) · \(sub.cycle.rawValue)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(AppTheme.textMuted)
            }

            Spacer(minLength: 6)

            VStack(alignment: .trailing, spacing: 4) {
                Text("¥\(Int(sub.price.rounded()))")
                    .font(.headline.weight(.bold).monospacedDigit())
                    .foregroundStyle(AppTheme.textPrimary)
                Text(days < 0 ? "超期 \(-days) 天" : (days == 0 ? "今日到期" : "剩 \(days) 天"))
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(isPeeking ? ledColor : AppTheme.textSecondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(
            BrushedMetalCardSurface(
                cornerRadius: 14,
                tintOverlay: isExtracted ? AppTheme.accent : (isPeeking ? ledColor : nil)
            )
        )
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.36 : 0.14),
            radius: isExtracted ? 10 : 5,
            x: 0,
            y: isExtracted ? 5 : 2
        )
    }

    private func extractedActionTray(for sub: SubscriptionItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(sub.name) · \(sub.note.isEmpty ? "已抽出" : sub.note)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                Spacer()
                Button("收起") {
                    withAnimation(AppMotion.responsive(AppMotion.selection, reduceMotion: reduceMotion)) {
                        extractedSubscriptionID = nil
                    }
                }
                .font(.caption)
                .foregroundStyle(AppTheme.textMuted)
            }

            HStack(spacing: 8) {
                Button {
                    withAnimation(AppMotion.responsive(AppMotion.layout, reduceMotion: reduceMotion)) {
                        sub.advanceToNextCycle()
                        extractedSubscriptionID = nil
                    }
                    ReminderScheduler.schedule(sub)
                    renewFeedbackTrigger += 1
                } label: {
                    Label("已续费顺延", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .liquidGlassProminentAction()

                Button {
                    editingSubscription = sub
                } label: {
                    Image(systemName: "pencil")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .frame(width: 38, height: 34)
                        .background(RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous).fill(AppTheme.raised))
                }
                .buttonStyle(.tactileControl)

                Button {
                    sub.remindEnabled.toggle()
                    ReminderScheduler.schedule(sub)
                } label: {
                    Image(systemName: sub.remindEnabled ? "bell.fill" : "bell.slash")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(sub.remindEnabled ? AppTheme.accent : AppTheme.textMuted)
                        .frame(width: 38, height: 34)
                        .background(RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous).fill(AppTheme.raised))
                }
                .buttonStyle(.tactileControl)

                Button(role: .destructive) {
                    ReminderScheduler.cancelSubscription(id: sub.id)
                    extractedSubscriptionID = nil
                    modelContext.delete(sub)
                } label: {
                    Image(systemName: "trash")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.danger)
                        .frame(width: 38, height: 34)
                        .background(RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous).fill(AppTheme.raised))
                }
                .buttonStyle(.tactileControl)
            }
        }
        .padding(14)
        .tactilePaperCard(cornerRadius: AppTheme.cardRadius)
    }

    // MARK: - 机械翻页钟 3D 倒计时卡片

    private func splitFlapCountdownCard(_ event: CountdownEvent) -> some View {
        let days = event.daysRemaining
        let isNear = days <= 3
        let digits: [String] = days == 0
            ? ["今", "天"]
            : String(max(0, min(999, days))).map { String($0) }

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(event.palette.color.opacity(0.14))
                        .frame(width: 28, height: 28)
                    Image(systemName: event.iconName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(event.palette.color)
                }
                Spacer()
                Text(event.category == .birthday ? event.relation.rawValue : "自定义")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textMuted)
            }

            HStack(alignment: .lastTextBaseline, spacing: 4) {
                ForEach(Array(digits.enumerated()), id: \.offset) { _, ch in
                    SplitFlapDigitView(
                        character: ch,
                        accentColor: isNear ? Color(red: 0.99, green: 0.72, blue: 0.32) : nil,
                        width: digits.count >= 3 ? 28 : 34,
                        height: 46
                    )
                }
                if days > 0 {
                    Text("天")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.textSecondary)
                        .padding(.leading, 2)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(event.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                Text(event.nextOccurrenceDate, format: .dateTime.year().month().day())
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(AppTheme.textMuted)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tactilePaperCard(cornerRadius: AppTheme.cardRadius)
    }

    // MARK: - Subviews & Helpers

    private var subscriptionSummaryCard: some View {
        HStack(spacing: 0) {
            summaryMetric(title: "月均折合", value: "¥\(Int(monthlyTotal.rounded()))", accent: AppTheme.textPrimary)
            Divider().overlay(AppTheme.hairline).frame(height: 32)
            summaryMetric(title: "年度预计", value: "¥\(Int(yearlyTotal.rounded()))", accent: AppTheme.textPrimary)
            Divider().overlay(AppTheme.hairline).frame(height: 32)
            summaryMetric(title: "即将到期", value: "\(expiringSoonCount) 项", accent: expiringSoonCount > 0 ? AppTheme.warning : AppTheme.textSecondary)
        }
        .padding(.vertical, 16)
        .tactilePaperCard(cornerRadius: AppTheme.cardRadius)
    }

    private func summaryMetric(title: String, value: String, accent: Color) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.caption).foregroundStyle(AppTheme.textMuted)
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
                Text(title).font(.title3.weight(.semibold)).foregroundStyle(AppTheme.textPrimary)
                Text(subtitle).font(.caption).foregroundStyle(AppTheme.textMuted)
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

    private func emptyTile(text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(AppTheme.textMuted)
            .frame(maxWidth: .infinity)
            .padding(24)
            .tactilePaperCard(cornerRadius: AppTheme.cardRadius)
    }

    private func syncWidgetSnapshot() {
        WidgetSnapshotStore.updateFromAppData(
            allEntries: allEntries,
            myName: myStaffName,
            myCategory: StaffCategory.resolve(myCategoryRaw),
            weatherReport: WeatherManager.shared.report,
            countdowns: countdowns
        )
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
                    TextField("金额（元）", text: $priceText).keyboardType(.decimalPad)
                    Picker("扣费周期", selection: $cycle) {
                        ForEach(BillingCycle.allCases) { c in Text(c.rawValue).tag(c) }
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
                            Button { iconName = icon } label: {
                                Image(systemName: icon)
                                    .font(.body)
                                    .frame(width: 44, height: 44)
                                    .background(RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous).fill(selected ? AppTheme.accentFill : AppTheme.raised))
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
                                Button { palette = p } label: {
                                    Circle()
                                        .fill(p.color)
                                        .frame(width: 24, height: 24)
                                        .overlay(Circle().strokeBorder(AppTheme.textPrimary, lineWidth: picked ? 2.5 : 0).padding(-3))
                                }
                                .buttonStyle(.tactileControl)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
            }
            .navigationTitle(editingItem == nil ? "新增订阅" : "编辑订阅")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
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
                                name: trimmedName, price: price, cycle: cycle,
                                nextBillingDate: nextBillingDate, remindDaysBefore: remindDaysBefore,
                                remindEnabled: remindEnabled, iconName: iconName, palette: palette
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
                        ForEach(CountdownCategory.allCases) { c in Text(c.rawValue).tag(c) }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: category) { _, newVal in
                        if newVal == .birthday {
                            repeatYearly = true
                            iconName = "birthday.cake.fill"
                        } else {
                            repeatYearly = false
                            if !userPickedIcon { iconName = "star.fill" }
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
                            ForEach(BirthdayRelation.allCases) { r in Text(r.rawValue).tag(r) }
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
                                    .background(RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous).fill(selected ? AppTheme.accentFill : AppTheme.raised))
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
                                Button { palette = p } label: {
                                    Circle()
                                        .fill(p.color)
                                        .frame(width: 24, height: 24)
                                        .overlay(Circle().strokeBorder(AppTheme.textPrimary, lineWidth: picked ? 2.5 : 0).padding(-3))
                                }
                                .buttonStyle(.tactileControl)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                } header: {
                    Text("选择专属图标与配色")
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
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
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
                                title: trimmedTitle, category: category, relation: relation,
                                targetDate: targetDate, repeatYearly: repeatYearly,
                                iconName: iconName, palette: palette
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
