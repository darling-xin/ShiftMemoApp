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
    @State private var isWalletFannedOut: Bool = false
    @State private var walletFanTrigger: Int = 0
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
                        title: "真皮金属卡包",
                        subtitle: isWalletFannedOut
                            ? "已弹开展示全部芯片卡 · 轻点皮袋收回"
                            : (expiringSoonCount > 0 ? "\(expiringSoonCount) 张临期亮灯 · 点皮袋弹卡 / 点卡管理" : "轻点棕色皮袋弹出全部卡片"),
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
            .sensoryFeedback(.impact(weight: .medium), trigger: walletFanTrigger)
        }
    }

    // MARK: - Option A 深度写实：荔枝纹真皮卡槽 + 全彩放射拉丝芯片卡 + 触控隔绝扇形弹卡

    private var leatherSubscriptionWallet: some View {
        let count = subscriptions.count
        let cardHeight: CGFloat = 148
        let pocketHeight: CGFloat = 128
        let stackedSpacing: CGFloat = 48
        let fannedSpacing: CGFloat = 82
        let spacing: CGFloat = isWalletFannedOut ? fannedSpacing : stackedSpacing
        let topClearance: CGFloat = extractedSubscriptionID != nil ? 44 : (isWalletFannedOut ? 26 : 16)
        // 确保最后一张（最前排）的顶部 48pt 以上完全露在棕色皮袋上方，第一张同样完整露头
        let frontCardVisibleAbovePocket: CGFloat = isWalletFannedOut ? 112 : 66
        let cardsStackHeight = CGFloat(max(count - 1, 0)) * spacing + cardHeight
        let walletBodyHeight = max(pocketHeight + 136, topClearance + CGFloat(max(count - 1, 0)) * spacing + frontCardVisibleAbovePocket + pocketHeight)
        let pocketShape = StitchedLeatherPocketShape(cornerRadius: 24, notchWidth: 96, notchDepth: 20)
        let leatherTex = colorScheme == .dark ? "tex_dark_leather" : "tex_saddle_leather"

        return VStack(spacing: 12) {
            ZStack(alignment: .bottom) {
                // 1. 卡包后背真皮与多层侧卡槽肋条
                ZStack {
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .fill(LinearGradient(colors: [AppTheme.leatherTop, AppTheme.leatherBottom], startPoint: .top, endPoint: .bottom))
                        .overlay {
                            Image(leatherTex)
                                .resizable()
                                .scaledToFill()
                                .opacity(colorScheme == .dark ? 0.88 : 0.94)
                                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: 26, style: .continuous)
                                .strokeBorder(
                                    Color(red: 0.16, green: 0.09, blue: 0.04).opacity(colorScheme == .dark ? 0.72 : 0.45),
                                    lineWidth: 2.0
                                )
                        }
                        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.50 : 0.24), radius: 14, x: 0, y: 8)

                    // 深色卡包内腔暗槽阴影
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.black.opacity(0.62), Color.black.opacity(0.28)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .padding(.horizontal, 14)
                        .padding(.top, 16)
                        .padding(.bottom, 22)

                    // 两侧多层真皮卡槽压线肋条
                    HStack {
                        walletSideSlotRibs(count: min(max(count, 3), 5))
                        Spacer()
                        walletSideSlotRibs(count: min(max(count, 3), 5))
                    }
                    .padding(.horizontal, 5)
                    .padding(.bottom, pocketHeight - 16)
                    .padding(.top, 46)
                }
                .frame(height: walletBodyHeight - 28)
                .allowsHitTesting(false)

                // 2. 全彩阳极氧化金属卡堆叠区（按 idx 升序从后往前排列，每张露头 >= 48pt）
                ZStack(alignment: .top) {
                    ForEach(Array(subscriptions.enumerated()), id: \.element.id) { idx, sub in
                        let isExtracted = extractedSubscriptionID == sub.id
                        let isPeeking = sub.daysUntilRenewal <= 7
                        let baseY = topClearance + CGFloat(idx) * spacing
                        let extraLift: CGFloat = isExtracted ? -32 : (isWalletFannedOut ? -8 : (isPeeking ? -6 : 0))
                        let fanTilt: Double = isWalletFannedOut ? Double(idx - max(count - 1, 0) / 2) * 0.65 : 0

                        metalSubscriptionCard(
                            sub,
                            index: idx,
                            isExtracted: isExtracted,
                            isPeeking: isPeeking,
                            isFannedOut: isWalletFannedOut
                        )
                        .frame(height: cardHeight)
                        .padding(.horizontal, 17)
                        .contentShape(
                            // 隔绝优化：未抽出/未弹开时仅卡片上半露头可点击，防止穿透到前袋真皮下方误触
                            TopStripHitShape(height: (isExtracted || isWalletFannedOut) ? cardHeight : stackedSpacing + 8)
                        )
                        .offset(y: max(0, baseY + extraLift))
                        .rotationEffect(.degrees(fanTilt))
                        .scaleEffect(isExtracted ? 1.025 : 1.0)
                        .zIndex(isExtracted ? 80 : Double(idx + 1))
                        .onTapGesture {
                            cardTapTrigger += 1
                            withAnimation(AppMotion.responsive(.spring(response: 0.36, dampingFraction: 0.74), reduceMotion: reduceMotion)) {
                                extractedSubscriptionID = isExtracted ? nil : sub.id
                            }
                        }
                        .animation(
                            reduceMotion
                                ? AppMotion.reduced
                                : .spring(response: 0.44, dampingFraction: 0.72).delay(Double(idx) * 0.032),
                            value: isWalletFannedOut
                        )
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: max(walletBodyHeight, cardsStackHeight + topClearance), alignment: .top)
                .zIndex(10)

                // 3. 前袋真皮口袋（独立 zIndex 100 实体命中隔绝，轻点棕色皮包弹开/收回全部卡片）
                ZStack(alignment: .bottom) {
                    StitchedLeatherSurface(cornerRadius: 24, notchWidth: 96, notchDepth: 20)
                        .frame(height: pocketHeight)

                    // 压印皮包铭文与互动提示
                    VStack(spacing: 6) {
                        HStack(spacing: 6) {
                            Image(systemName: isWalletFannedOut ? "chevron.compact.down" : "chevron.compact.up")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(AppTheme.leatherStitch.opacity(0.9))
                            Text(isWalletFannedOut ? "轻点皮袋收回卡组" : "轻点皮袋弹出全部卡片")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(AppTheme.leatherStitch)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(
                            Capsule()
                                .fill(Color.black.opacity(colorScheme == .dark ? 0.32 : 0.16))
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.7))
                        )

                        HStack {
                            Text("KYLE WALLET")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(AppTheme.leatherStitch.opacity(0.88))
                                .shadow(color: Color.black.opacity(0.4), radius: 0.5, y: 1)
                            Spacer()
                            Text("共 \(count) 张订阅卡")
                                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                .foregroundStyle(AppTheme.leatherStitch.opacity(0.88))
                                .shadow(color: Color.black.opacity(0.4), radius: 0.5, y: 1)
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.bottom, 16)
                    .allowsHitTesting(false)
                }
                .frame(height: pocketHeight)
                .contentShape(pocketShape)
                .onTapGesture {
                    walletFanTrigger += 1
                    withAnimation(AppMotion.responsive(.spring(response: 0.44, dampingFraction: 0.74), reduceMotion: reduceMotion)) {
                        if isWalletFannedOut {
                            isWalletFannedOut = false
                            extractedSubscriptionID = nil
                        } else {
                            isWalletFannedOut = true
                        }
                    }
                }
                .zIndex(100)
            }
            .frame(height: walletBodyHeight, alignment: .bottom)

            // 选中卡片抽出后显示的操作托盘
            if let extractedID = extractedSubscriptionID,
               let activeSub = subscriptions.first(where: { $0.id == extractedID }) {
                extractedActionTray(for: activeSub)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    private func walletSideSlotRibs(count: Int) -> some View {
        VStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { _ in
                VStack(spacing: 2) {
                    Rectangle()
                        .fill(Color.black.opacity(colorScheme == .dark ? 0.55 : 0.34))
                        .frame(width: 9, height: 2)
                    Rectangle()
                        .fill(Color.white.opacity(colorScheme == .dark ? 0.08 : 0.22))
                        .frame(width: 9, height: 1)
                }
                .frame(maxHeight: .infinity)
            }
        }
        .frame(width: 10)
    }

    private func metalSubscriptionCard(
        _ sub: SubscriptionItem,
        index: Int,
        isExtracted: Bool,
        isPeeking: Bool,
        isFannedOut: Bool
    ) -> some View {
        let days = sub.daysUntilRenewal
        let isUrgent = days <= 1
        let useSilver = (index == 0 && sub.palette == .blue) || (index == 0 && sub.name.lowercased().contains("icloud"))
        let lightText = AnodizedMetalCardSurface.usesLightText(palette: sub.palette, isSilverVariant: useSilver)
        let primaryText: Color = lightText ? .white : Color(red: 0.14, green: 0.15, blue: 0.17)
        let secondaryText: Color = lightText ? Color.white.opacity(0.82) : Color(red: 0.28, green: 0.30, blue: 0.34)
        let ledColor: Color = days < 0 || isUrgent
            ? Color(red: 1.0, green: 0.32, blue: 0.28)
            : (isPeeking ? Color(red: 1.0, green: 0.72, blue: 0.20) : Color(red: 0.30, green: 0.90, blue: 0.58))
        let cycleUnit: String = {
            switch sub.cycle {
            case .monthly: return "月"
            case .quarterly: return "季"
            case .yearly: return "年"
            }
        }()

        return VStack(alignment: .leading, spacing: 0) {
            // 顶部 48pt 恒定露头信息栏（叠放时每张卡片包括第一张均清晰可读）
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        .fill(lightText ? Color.white.opacity(0.22) : Color.black.opacity(0.08))
                        .frame(width: 30, height: 30)
                        .overlay(
                            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                                .strokeBorder(Color.white.opacity(lightText ? 0.32 : 0.6), lineWidth: 0.8)
                        )
                    Image(systemName: sub.iconName)
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(primaryText)
                }

                HStack(spacing: 6) {
                    Text(sub.name)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(primaryText)
                        .lineLimit(1)

                    if isPeeking {
                        Text(days < 0 ? "超期\(-days)天" : (days == 0 ? "今日到期" : "\(days)天后到期"))
                            .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                            .foregroundStyle(lightText ? Color(red: 0.20, green: 0.10, blue: 0.0) : Color(red: 0.52, green: 0.12, blue: 0.08))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color(red: 1.0, green: 0.88, blue: 0.56).opacity(0.95)))
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                Text("¥\(Int(sub.price.rounded()))/\(cycleUnit)")
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .foregroundStyle(primaryText)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                // 3D 呼吸 LED 指示灯
                ZStack {
                    if isPeeking {
                        Circle()
                            .fill(ledColor.opacity(0.45))
                            .frame(width: 13, height: 13)
                    }
                    Circle()
                        .fill(ledColor)
                        .frame(width: 7.5, height: 7.5)
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.7), lineWidth: 0.7))
                        .shadow(color: ledColor.opacity(isPeeking ? 0.9 : 0.4), radius: isPeeking ? 4 : 1.5)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 48)

            // 中下部芯片区（弹卡或抽出时完整展示）
            Spacer(minLength: 2)

            HStack(alignment: .center, spacing: 10) {
                GoldEMVChipView(width: 30, height: 22)

                Image(systemName: "wave.3.right")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(secondaryText.opacity(0.8))

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text("下次扣费 \(sub.nextBillingDate.formatted(.dateTime.month().day()))")
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(secondaryText)
                    Text(isExtracted ? "已抽出 · 下方操作" : (isFannedOut ? "轻点抽出管理" : "\(sub.cycle.rawValue)"))
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(primaryText.opacity(0.88))
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(
            AnodizedMetalCardSurface(
                palette: sub.palette,
                isSilverVariant: useSilver,
                cornerRadius: 15
            )
        )
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.45 : 0.22),
            radius: isExtracted ? 12 : 6,
            x: 0,
            y: isExtracted ? 6 : 3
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

/// 仅限卡片顶部露头区域的触控命中范围，配合前袋皮包实现 100% 物理触控隔绝
private struct TopStripHitShape: Shape {
    let height: CGFloat

    func path(in rect: CGRect) -> Path {
        let clampedH = min(max(0, height), rect.height)
        return Path(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: clampedH))
    }
}

