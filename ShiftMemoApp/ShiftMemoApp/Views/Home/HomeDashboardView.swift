import SwiftUI
import SwiftData
import Observation

// MARK: - 首页桌面卡片模块化排序与显隐管理器

enum HomeDeskModule: String, Codable, CaseIterable, Identifiable {
    case lanyardBadge = "lanyardBadge"
    case weatherCloset = "weatherCloset"
    case restCalendar = "restCalendar"
    case shiftPartners = "shiftPartners"
    case quickCountdown = "quickCountdown"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lanyardBadge: return "挂绳工牌（今日与明日）"
        case .weatherCloset: return "微缩气象窗与木质衣架"
        case .restCalendar: return "撕页台历与连班电池"
        case .shiftPartners: return "同班搭子速览"
        case .quickCountdown: return "翻页倒计时与续费提醒"
        }
    }

    var systemImage: String {
        switch self {
        case .lanyardBadge: return "person.text.rectangle"
        case .weatherCloset: return "cloud.sun"
        case .restCalendar: return "calendar"
        case .shiftPartners: return "person.2"
        case .quickCountdown: return "timer"
        }
    }
}

struct HomeDeskModuleConfig: Codable, Identifiable, Equatable {
    var module: HomeDeskModule
    var isVisible: Bool

    var id: String { module.rawValue }
}

@Observable
final class HomeDeskLayoutManager {
    static let shared = HomeDeskLayoutManager()
    static let storageKey = "homeDeskLayout_v1"

    static let defaultConfigs: [HomeDeskModuleConfig] = [
        .init(module: .lanyardBadge, isVisible: true),
        .init(module: .weatherCloset, isVisible: true),
        .init(module: .restCalendar, isVisible: true),
        .init(module: .shiftPartners, isVisible: true),
        .init(module: .quickCountdown, isVisible: true)
    ]

    var configs: [HomeDeskModuleConfig] {
        didSet { save() }
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([HomeDeskModuleConfig].self, from: data),
           !decoded.isEmpty {
            // 确保后续新增模块也会自动补齐
            var merged = decoded
            for def in Self.defaultConfigs where !merged.contains(where: { $0.module == def.module }) {
                merged.append(def)
            }
            self.configs = merged
        } else {
            self.configs = Self.defaultConfigs
        }
    }

    func move(from source: IndexSet, to destination: Int) {
        configs.move(fromOffsets: source, toOffset: destination)
    }

    func resetDefaults() {
        configs = Self.defaultConfigs
    }

    func reloadFromDefaults() {
        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([HomeDeskModuleConfig].self, from: data),
           !decoded.isEmpty {
            var merged = decoded
            for def in Self.defaultConfigs where !merged.contains(where: { $0.module == def.module }) {
                merged.append(def)
            }
            configs = merged
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(configs) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}

// MARK: - KyleDesk 首页工作台

struct HomeDashboardView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    let onOpenShiftsOnDate: (Date) -> Void

    @Query(sort: \ShiftEntry.date) private var allEntries: [ShiftEntry]
    @Query(sort: \CountdownEvent.targetDate) private var countdowns: [CountdownEvent]
    @Query(sort: \SubscriptionItem.nextBillingDate) private var subscriptions: [SubscriptionItem]

    @AppStorage("myStaffName") private var myStaffName: String = "林默"
    @AppStorage("myStaffCategory") private var myCategoryRaw: String = StaffCategory.thirdParty.rawValue

    @State private var weatherManager = WeatherManager.shared
    @State private var layoutManager = HomeDeskLayoutManager.shared
    @State private var showingThemeSheet: Bool = false
    @State private var showingLayoutSheet: Bool = false
    @State private var showingLocationSheet: Bool = false
    @State private var navFeedbackTrigger: Int = 0
    @State private var refreshFeedbackTrigger: Int = 0

    private let calendar = Calendar.mondayFirst

    private enum WeatherDisplayState: Equatable {
        case setup, loading, report, idle
    }

    private var weatherDisplayState: WeatherDisplayState {
        if weatherManager.savedLocation == nil && weatherManager.report == nil { return .setup }
        if weatherManager.isLoading && weatherManager.report == nil { return .loading }
        if weatherManager.report != nil { return .report }
        return .idle
    }

    private var myCategory: StaffCategory { StaffCategory.resolve(myCategoryRaw) }
    private var today: Date { calendar.startOfDay(for: .now) }
    private var tomorrow: Date { calendar.date(byAdding: .day, value: 1, to: today) ?? today }

    private var myTodayEntry: ShiftEntry? {
        ShiftInsightsService.findMyEntry(on: today, in: allEntries, myName: myStaffName, myCategory: myCategory)
    }
    private var myTomorrowEntry: ShiftEntry? {
        ShiftInsightsService.findMyEntry(on: tomorrow, in: allEntries, myName: myStaffName, myCategory: myCategory)
    }

    private var todayPartners: ShiftPartnerResult {
        ShiftInsightsService.findPartners(for: myTodayEntry, on: today, in: allEntries, myName: myStaffName)
    }

    private var tomorrowPartners: ShiftPartnerResult {
        ShiftInsightsService.findPartners(for: myTomorrowEntry, on: tomorrow, in: allEntries, myName: myStaffName)
    }

    private var thisWeekDates: [Date] {
        calendar.mondayToSundayDates(for: today)
    }

    private var myWeekDaySlots: [WeeklyRestDaySlot] {
        thisWeekDates.map { date in
            WeeklyRestDaySlot(
                date: date,
                entry: ShiftInsightsService.findMyEntry(on: date, in: allEntries, myName: myStaffName, myCategory: myCategory)
            )
        }
    }

    private var myNextWeekFirstOffEntry: ShiftEntry? {
        guard let nextWeekAnchor = calendar.date(byAdding: .day, value: 7, to: today) else { return nil }
        return calendar.mondayToSundayDates(for: nextWeekAnchor)
            .compactMap { ShiftInsightsService.findMyEntry(on: $0, in: allEntries, myName: myStaffName, myCategory: myCategory) }
            .first { $0.shiftType == .off }
    }

    private var currentWorkStreak: Int {
        ShiftInsightsService.currentWorkStreak(upTo: today, in: allEntries, myName: myStaffName, myCategory: myCategory)
    }

    private var nearestCountdown: CountdownEvent? {
        countdowns.min(by: { $0.daysRemaining < $1.daysRemaining })
    }

    private var expiringSubCount: Int {
        subscriptions.filter { $0.remindEnabled && $0.isExpiringSoon }.count
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 16) {
                    homeHeaderStrip

                    ForEach(layoutManager.configs.filter(\.isVisible)) { config in
                        moduleView(for: config.module)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(LiquidDeskBackgroundView())
            .navigationTitle("KyleDesk")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showingLayoutSheet = true
                    } label: {
                        Label("桌面布局", systemImage: "square.grid.2x2")
                    }

                    Button {
                        showingThemeSheet = true
                    } label: {
                        Label("主题", systemImage: "paintpalette")
                    }
                }
            }
            .sheet(isPresented: $showingThemeSheet) {
                ThemeSettingsSheet()
            }
            .sheet(isPresented: $showingLayoutSheet) {
                HomeDeskLayoutSheet()
            }
            .sheet(isPresented: $showingLocationSheet) {
                WeatherLocationPickerSheet()
            }
            .refreshable {
                refreshFeedbackTrigger += 1
                await weatherManager.refreshIfNeeded(force: true)
                syncBackgroundServices()
            }
            .task {
                await weatherManager.refreshIfNeeded(force: false)
                syncBackgroundServices()
            }
            .onChange(of: allEntries.count) { _, _ in
                syncBackgroundServices()
            }
            .onChange(of: weatherManager.report?.fetchedAt) { _, _ in
                syncBackgroundServices()
            }
            .sensoryFeedback(.impact(weight: .light), trigger: navFeedbackTrigger)
            .sensoryFeedback(.selection, trigger: refreshFeedbackTrigger)
        }
    }

    private func syncBackgroundServices() {
        WidgetSnapshotStore.updateFromAppData(
            allEntries: allEntries,
            myName: myStaffName,
            myCategory: myCategory,
            weatherReport: weatherManager.report,
            countdowns: countdowns
        )
        ReminderScheduler.scheduleUpcomingShifts(
            allEntries: allEntries,
            myName: myStaffName,
            myCategory: myCategory,
            weatherReport: weatherManager.report
        )
    }

    @ViewBuilder
    private func moduleView(for module: HomeDeskModule) -> some View {
        switch module {
        case .lanyardBadge:
            HeroMyShiftCard(
                myName: myStaffName,
                myCategoryTitle: myCategory.rawValue,
                todayEntry: myTodayEntry,
                tomorrowEntry: myTomorrowEntry,
                weekSlots: myWeekDaySlots,
                todayPartners: todayPartners,
                onSelectToday: {
                    navFeedbackTrigger += 1
                    onOpenShiftsOnDate(today)
                },
                onSelectTomorrow: {
                    navFeedbackTrigger += 1
                    onOpenShiftsOnDate(tomorrow)
                }
            )
        case .weatherCloset:
            tomorrowWeatherCard
        case .restCalendar:
            WeeklyRestReminderCard(
                myName: myStaffName,
                today: today,
                daySlots: myWeekDaySlots,
                nextWeekFirstOffEntry: myNextWeekFirstOffEntry,
                currentWorkStreak: currentWorkStreak,
                onSelectDate: { targetDate in
                    navFeedbackTrigger += 1
                    onOpenShiftsOnDate(targetDate)
                }
            )
        case .shiftPartners:
            shiftPartnersSummaryCard
        case .quickCountdown:
            quickCountdownCard
        }
    }

    // MARK: - Subviews

    private var homeHeaderStrip: some View {
        HStack {
            Text(todayDateTitle)
                .font(.caption.weight(.medium))
                .foregroundStyle(AppTheme.textSecondary)
            Spacer()
            Text("私人工作台")
                .font(.caption)
                .foregroundStyle(AppTheme.textMuted)
        }
        .padding(.horizontal, 4)
    }

    private var shiftPartnersSummaryCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("同班搭子", systemImage: "person.2")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                Text(todayPartners.ruleTitle)
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textMuted)
                    .lineLimit(1)
            }

            HStack(spacing: 12) {
                partnerMiniBox(title: "今天 · \(myTodayEntry?.rawShiftLabel ?? "未导入")", result: todayPartners)
                partnerMiniBox(title: "明天 · \(myTomorrowEntry?.rawShiftLabel ?? "未导入")", result: tomorrowPartners)
            }
        }
        .padding(14)
        .tactilePaperCard(cornerRadius: AppTheme.cardRadius)
    }

    private func partnerMiniBox(title: String, result: ShiftPartnerResult) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption2.weight(.medium))
                .foregroundStyle(AppTheme.textMuted)
                .lineLimit(1)

            if result.isSoloStation {
                Text("独立岗位 · 无搭子")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.textSecondary)
            } else if result.partners.isEmpty {
                Text(result.emptyReason)
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(2)
            } else {
                Text(result.partnerNamesSummary)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: AppTheme.innerCardRadius, style: .continuous)
                .fill(AppTheme.raised)
        )
    }

    private var quickCountdownCard: some View {
        HStack(spacing: 12) {
            if let event = nearestCountdown {
                let days = event.daysRemaining
                let digits = days == 0 ? ["今", "天"] : String(max(0, min(999, days))).map { String($0) }
                HStack(spacing: 4) {
                    ForEach(Array(digits.enumerated()), id: \.offset) { _, ch in
                        SplitFlapDigitView(character: ch, accentColor: days <= 3 ? AppTheme.accent : nil, width: 28, height: 40)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(days == 0 ? "就在今天" : "距离最近纪念日")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textMuted)
                    Text(event.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                    if expiringSubCount > 0 {
                        Text("\(expiringSubCount) 项订阅即将扣费")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(AppTheme.warning)
                    }
                }
            } else {
                Image(systemName: "timer")
                    .font(.title3)
                    .foregroundStyle(AppTheme.textMuted)
                Text("暂无倒计时，前往「订阅倒数」添加")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }

            Spacer()
        }
        .padding(14)
        .tactilePaperCard(cornerRadius: AppTheme.cardRadius)
    }

    private var tomorrowWeatherCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Text("明日天气与穿搭")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(tomorrowShortTitle)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(AppTheme.textMuted)
                }

                Spacer()

                Button {
                    showingLocationSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: weatherManager.savedLocation?.isFromGPS == true ? "location.fill" : "mappin.and.ellipse")
                            .font(.caption2)
                        Text(weatherManager.savedLocation?.name ?? "选择城市")
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(AppTheme.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous).fill(AppTheme.raised))
                }
                .buttonStyle(.tactileControl)

                if weatherManager.savedLocation != nil {
                    Button {
                        refreshFeedbackTrigger += 1
                        Task { await weatherManager.refreshIfNeeded(force: true) }
                    } label: {
                        Group {
                            if weatherManager.isLoading {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                        }
                        .frame(width: 32, height: 32)
                    }
                    .buttonStyle(.tactileControl)
                    .disabled(weatherManager.isLoading)
                }
            }

            Group {
                switch weatherDisplayState {
                case .setup:
                    weatherSetupPlaceholder
                case .loading:
                    weatherLoadingSkeleton
                case .report:
                    if let report = weatherManager.report {
                        weatherReportBody(report)
                    }
                case .idle:
                    EmptyView()
                }
            }
            .animation(AppMotion.responsive(AppMotion.layout, reduceMotion: reduceMotion), value: weatherDisplayState)

            if let errorMessage = weatherManager.errorMessage {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(AppTheme.warning)
                        .padding(.top, 2)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                    Spacer()
                    Button("切换城市") { showingLocationSheet = true }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.accent)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous).fill(AppTheme.raised))
            }
        }
        .padding(16)
        .tactilePaperCard(cornerRadius: AppTheme.cardRadius)
    }

    private var weatherLoadingSkeleton: some View {
        VStack(alignment: .leading, spacing: 12) {
            RoundedRectangle(cornerRadius: AppTheme.innerCardRadius, style: .continuous)
                .fill(AppTheme.raised)
                .frame(height: 82)
            HStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: AppTheme.innerCardRadius, style: .continuous)
                        .fill(AppTheme.raised)
                        .frame(height: 52)
                }
            }
        }
        .skeletonShimmer()
    }

    private var weatherSetupPlaceholder: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("开启定位或手动选择城市后，自动播报明日天气并在木质衣架上挂出明日穿搭建议。")
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
            HStack(spacing: 10) {
                Button {
                    Task { await weatherManager.requestCurrentLocationAndFetch() }
                } label: {
                    HStack(spacing: 6) {
                        if weatherManager.isLocating {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "location.fill")
                        }
                        Text(weatherManager.isLocating ? "定位中" : "获取当前位置")
                    }
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
                }
                .liquidGlassProminentAction()
                .disabled(weatherManager.isLocating)

                Button {
                    showingLocationSheet = true
                } label: {
                    Label("手动选城市", systemImage: "building.2")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.textPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous).fill(AppTheme.raised))
                }
                .buttonStyle(.tactileControl)
            }
        }
    }

    private func weatherReportBody(_ report: TomorrowWeatherReport) -> some View {
        let info = WMOWeatherDescriptor.info(for: report.weatherCode)
        let advice = DressingAdvisor.advise(for: report, tomorrowShift: myTomorrowEntry?.shiftType)

        return VStack(alignment: .leading, spacing: 12) {
            // 微缩气象橱窗 + 3D 天气 PNG
            HStack(spacing: 12) {
                Image(info.assetName)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 62, height: 62)

                VStack(alignment: .leading, spacing: 3) {
                    Text(info.title)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("体感 \(Int(report.apparentMin.rounded()))°~\(Int(report.apparentMax.rounded()))° · 降水 \(report.precipitationProbabilityMax)%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(AppTheme.textSecondary)
                }

                Spacer(minLength: 4)

                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(Int(report.tempMin.rounded()))° / \(Int(report.tempMax.rounded()))°")
                        .font(.title3.weight(.bold).monospacedDigit())
                        .foregroundStyle(AppTheme.textPrimary)
                        .contentTransition(.numericText())
                    Text("风速 \(Int(report.windSpeedMax.rounded())) km/h")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(AppTheme.textMuted)
                }
            }
            .padding(12)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: AppTheme.innerCardRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: colorScheme == .dark
                                    ? [Color(red: 0.14, green: 0.17, blue: 0.22), AppTheme.raised]
                                    : [info.tint.opacity(0.14), AppTheme.raised],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    RoundedRectangle(cornerRadius: AppTheme.innerCardRadius, style: .continuous)
                        .strokeBorder(AppTheme.hairline, lineWidth: 1)
                }
            )

            // 早 / 午 / 晚 时段气温条
            if !report.periods.isEmpty {
                HStack(spacing: 8) {
                    ForEach(report.periods) { slot in
                        let slotInfo = WMOWeatherDescriptor.info(for: slot.weatherCode)
                        VStack(spacing: 4) {
                            Text("\(slot.label) \(slot.hourLabel)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(AppTheme.textMuted)
                            HStack(spacing: 4) {
                                Image(slotInfo.assetName)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: 20, height: 20)
                                Text("\(Int(slot.temperature.rounded()))°")
                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(AppTheme.textPrimary)
                            }
                            if slot.precipitationProbability >= 20 {
                                Text("雨 \(slot.precipitationProbability)%")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: AppTheme.innerCardRadius, style: .continuous).fill(AppTheme.raised))
                    }
                }
            }

            // 立体木质衣杆（带黄铜端盖与投影）+ 摇曳 3D 衣物挂件穿搭区
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    // 左侧黄铜壁挂端盖
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.90, green: 0.76, blue: 0.44), Color(red: 0.56, green: 0.42, blue: 0.18)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: 7, height: 14)

                    // 圆柱实木横杆（高光+木纹肌理+底影）
                    ZStack {
                        Rectangle()
                            .fill(
                                LinearGradient(
                                    colors: [
                                        AppTheme.woodRail.opacity(0.68),
                                        AppTheme.woodRail,
                                        Color(red: 0.34, green: 0.21, blue: 0.11)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                        Canvas { ctx, size in
                            var y: CGFloat = 2.0
                            while y < size.height {
                                var p = Path()
                                p.move(to: CGPoint(x: 0, y: y))
                                p.addCurve(
                                    to: CGPoint(x: size.width, y: y + (Int(y) % 2 == 0 ? 0.6 : -0.6)),
                                    control1: CGPoint(x: size.width * 0.35, y: y - 0.8),
                                    control2: CGPoint(x: size.width * 0.7, y: y + 0.8)
                                )
                                ctx.stroke(p, with: .color(Color.black.opacity(0.14)), lineWidth: 0.6)
                                y += 2.6
                            }
                        }
                        .allowsHitTesting(false)
                    }
                    .frame(height: 10)
                    .shadow(color: Color.black.opacity(0.24), radius: 2.5, x: 0, y: 2)

                    // 右侧黄铜壁挂端盖
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.90, green: 0.76, blue: 0.44), Color(red: 0.56, green: 0.42, blue: 0.18)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: 7, height: 14)
                }
                .zIndex(2)

                HStack(alignment: .top, spacing: 12) {
                    SwayingGarmentHanger(
                        garmentAsset: advice.outfitAssetName,
                        needsUmbrella: advice.needsUmbrella,
                        reduceMotion: reduceMotion
                    )
                    .frame(width: 84, height: 88)
                    .offset(y: -4)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(advice.headline)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)

                        if !advice.tags.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(advice.tags, id: \.self) { tag in
                                        Text(tag)
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(AppTheme.accent)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 3)
                                            .background(RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous).fill(AppTheme.paper))
                                            .overlay(RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous).strokeBorder(AppTheme.hairline, lineWidth: 1))
                                    }
                                }
                            }
                        }

                        Text(advice.summary)
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 10)
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: AppTheme.innerCardRadius, style: .continuous).fill(AppTheme.raised))
        }
    }

    private var todayDateTitle: String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.dateFormat = "M月d日 EEEE"
        return fmt.string(from: today)
    }

    private var tomorrowShortTitle: String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.dateFormat = "M月d日 E"
        return fmt.string(from: tomorrow)
    }
}

// MARK: - 轻柔摇曳木质衣架组件（镀铬弯钩 + 弧形实木肩架）

private struct SwayingGarmentHanger: View {
    let garmentAsset: String
    let needsUmbrella: Bool
    let reduceMotion: Bool

    @State private var sway: Bool = false

    var body: some View {
        ZStack(alignment: .top) {
            // 镀铬金属衣架弯钩
            Path { path in
                path.addArc(
                    center: CGPoint(x: 42, y: 4),
                    radius: 4.5,
                    startAngle: .degrees(180),
                    endAngle: .degrees(30),
                    clockwise: false
                )
                path.addLine(to: CGPoint(x: 42, y: 13))
            }
            .stroke(
                LinearGradient(colors: [Color(white: 0.92), Color(white: 0.50)], startPoint: .leading, endPoint: .trailing),
                style: StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round)
            )

            // 弧形实木肩架
            Path { path in
                path.move(to: CGPoint(x: 15, y: 27))
                path.addQuadCurve(to: CGPoint(x: 42, y: 13), control: CGPoint(x: 28, y: 16))
                path.addQuadCurve(to: CGPoint(x: 69, y: 27), control: CGPoint(x: 56, y: 16))
            }
            .stroke(
                LinearGradient(
                    colors: [AppTheme.woodRail.opacity(0.85), AppTheme.woodRail, Color(red: 0.34, green: 0.21, blue: 0.11)],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                style: StrokeStyle(lineWidth: 4.2, lineCap: .round, lineJoin: .round)
            )
            .shadow(color: Color.black.opacity(0.18), radius: 2, y: 1.5)

            Image(garmentAsset)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 68, height: 68)
                .shadow(color: Color.black.opacity(0.16), radius: 3, y: 2)
                .offset(y: 17)

            if needsUmbrella {
                Image("outfit_umbrella")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 30, height: 30)
                    .shadow(color: Color.black.opacity(0.18), radius: 2, y: 1.5)
                    .offset(x: 26, y: 50)
            }
        }
        .rotationEffect(.degrees(reduceMotion ? 0 : (sway ? 2.4 : -2.4)), anchor: .top)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 3.4).repeatForever(autoreverses: true)) {
                sway = true
            }
        }
    }
}

// MARK: - 首页桌面卡片排序与显隐弹窗

private struct HomeDeskLayoutSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable private var manager = HomeDeskLayoutManager.shared

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach($manager.configs) { $config in
                        HStack(spacing: 12) {
                            Image(systemName: config.module.systemImage)
                                .foregroundStyle(AppTheme.textSecondary)
                                .frame(width: 22)
                            Toggle(config.module.title, isOn: $config.isVisible)
                                .tint(AppTheme.accent)
                        }
                    }
                    .onMove { source, destination in
                        manager.move(from: source, to: destination)
                    }
                } header: {
                    Text("按住右侧拖动排序 · 开关控制显隐")
                } footer: {
                    Text("布局顺序会保存在本机，并支持随 JSON 备份同步导出。")
                }

                Section {
                    Button("恢复默认布局") {
                        withAnimation(.snappy) {
                            manager.resetDefaults()
                        }
                    }
                    .foregroundStyle(AppTheme.accent)
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("桌面卡片布局")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - 城市与定位选择弹窗

private struct WeatherLocationPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var weatherManager = WeatherManager.shared

    @State private var searchText: String = ""
    @State private var searchResults: [CitySearchResult] = []
    @State private var isSearching: Bool = false
    @State private var searchError: String?

    private let columns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    var body: some View {
        NavigationStack {
            List {
                Section("自动定位") {
                    Button {
                        Task {
                            await weatherManager.requestCurrentLocationAndFetch()
                            if weatherManager.errorMessage == nil { dismiss() }
                        }
                    } label: {
                        HStack {
                            Label("使用当前位置（GPS 自动定位）", systemImage: "location.fill")
                                .foregroundStyle(AppTheme.accent)
                            Spacer()
                            if weatherManager.isLocating { ProgressView() }
                        }
                    }
                    .disabled(weatherManager.isLocating)

                    if let err = weatherManager.errorMessage {
                        Text(err).font(.caption).foregroundStyle(AppTheme.warning)
                    }
                }

                Section("搜索城市") {
                    HStack(spacing: 8) {
                        TextField("输入城市名（如：杭州、上海、Suzhou）", text: $searchText)
                            .submitLabel(.search)
                            .onSubmit { Task { await runCitySearch() } }
                        Button("搜索") { Task { await runCitySearch() } }
                            .disabled(searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSearching)
                    }

                    if isSearching {
                        HStack {
                            ProgressView()
                            Text("正在搜索城市").font(.caption).foregroundStyle(AppTheme.textMuted)
                        }
                    } else if let searchError {
                        Text(searchError).font(.caption).foregroundStyle(AppTheme.warning)
                    } else {
                        ForEach(searchResults) { city in
                            Button {
                                Task {
                                    await weatherManager.selectManualLocation(
                                        SavedWeatherLocation(name: city.name, latitude: city.latitude, longitude: city.longitude, isFromGPS: false)
                                    )
                                    dismiss()
                                }
                            } label: {
                                HStack {
                                    Text(city.displayName).foregroundStyle(AppTheme.textPrimary)
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(AppTheme.textMuted)
                                }
                            }
                        }
                    }
                }

                Section("常用城市快捷选择") {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(WeatherManager.presetCities, id: \.name) { city in
                            let selected = weatherManager.savedLocation?.name == city.name
                            Button {
                                Task {
                                    await weatherManager.selectManualLocation(city)
                                    dismiss()
                                }
                            } label: {
                                Text(city.name)
                                    .font(.subheadline.weight(selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? AppTheme.onAccent : AppTheme.textPrimary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous).fill(selected ? AppTheme.accentFill : AppTheme.raised))
                            }
                            .buttonStyle(.tactileControl)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("天气所在城市")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func runCitySearch() async {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        isSearching = true
        searchError = nil
        defer { isSearching = false }
        do {
            let results = try await weatherManager.searchCities(query: query)
            searchResults = results
            if results.isEmpty { searchError = "未找到匹配城市，可尝试简写或拼音搜索" }
        } catch {
            searchError = "城市搜索失败，请检查网络连接后重试"
        }
    }
}
