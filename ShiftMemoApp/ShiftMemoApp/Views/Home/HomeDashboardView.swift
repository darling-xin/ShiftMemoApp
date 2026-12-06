import SwiftUI
import SwiftData

/// KyleDesk 首页工作台：
/// 1. 顶部展示本周休息时间提醒卡（周一至周日休息日高亮与倒计时，点击直达对应日期排班）
/// 2. 展示「我」今天与明天的班次工牌（点击可直达排班页对应日期）
/// 3. 展示明日天气预报（早/午/晚温度）与结合明日班型的穿衣通勤建议
/// 4. 右上角提供外观与主题配色入口
struct HomeDashboardView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let onOpenShiftsOnDate: (Date) -> Void

    @Query(sort: \ShiftEntry.date) private var allEntries: [ShiftEntry]

    @AppStorage("myStaffName") private var myStaffName: String = "林默"
    @AppStorage("myStaffCategory") private var myCategoryRaw: String = StaffCategory.thirdParty.rawValue

    @State private var weatherManager = WeatherManager.shared
    @State private var showingThemeSheet: Bool = false
    @State private var showingLocationSheet: Bool = false
    @State private var navFeedbackTrigger: Int = 0
    @State private var refreshFeedbackTrigger: Int = 0

    private let calendar = Calendar.mondayFirst

    private enum WeatherDisplayState: Equatable {
        case setup
        case loading
        case report
        case idle
    }

    private var weatherDisplayState: WeatherDisplayState {
        if weatherManager.savedLocation == nil && weatherManager.report == nil {
            return .setup
        }
        if weatherManager.isLoading && weatherManager.report == nil {
            return .loading
        }
        if weatherManager.report != nil {
            return .report
        }
        return .idle
    }

    private var myCategory: StaffCategory {
        StaffCategory.resolve(myCategoryRaw)
    }

    private var today: Date { calendar.startOfDay(for: .now) }
    private var tomorrow: Date { calendar.date(byAdding: .day, value: 1, to: today) ?? today }

    private var myTodayEntry: ShiftEntry? { findMyEntry(on: today) }
    private var myTomorrowEntry: ShiftEntry? { findMyEntry(on: tomorrow) }

    private var thisWeekDates: [Date] {
        calendar.mondayToSundayDates(for: today)
    }

    private var myWeekDaySlots: [WeeklyRestDaySlot] {
        thisWeekDates.map { WeeklyRestDaySlot(date: $0, entry: findMyEntry(on: $0)) }
    }

    private var myNextWeekFirstOffEntry: ShiftEntry? {
        guard let nextWeekAnchor = calendar.date(byAdding: .day, value: 7, to: today) else { return nil }
        return calendar.mondayToSundayDates(for: nextWeekAnchor)
            .compactMap { findMyEntry(on: $0) }
            .first { $0.shiftType == .off }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 16) {
                    homeHeaderStrip

                    WeeklyRestReminderCard(
                        myName: myStaffName,
                        today: today,
                        daySlots: myWeekDaySlots,
                        nextWeekFirstOffEntry: myNextWeekFirstOffEntry,
                        onSelectDate: { targetDate in
                            navFeedbackTrigger += 1
                            onOpenShiftsOnDate(targetDate)
                        }
                    )

                    HeroMyShiftCard(
                        myName: myStaffName,
                        myCategoryTitle: myCategory.rawValue,
                        todayEntry: myTodayEntry,
                        tomorrowEntry: myTomorrowEntry,
                        onSelectToday: {
                            navFeedbackTrigger += 1
                            onOpenShiftsOnDate(today)
                        },
                        onSelectTomorrow: {
                            navFeedbackTrigger += 1
                            onOpenShiftsOnDate(tomorrow)
                        }
                    )

                    tomorrowWeatherCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(AppTheme.bg)
            .navigationTitle("KyleDesk")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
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
            .sheet(isPresented: $showingLocationSheet) {
                WeatherLocationPickerSheet()
            }
            .refreshable {
                refreshFeedbackTrigger += 1
                await weatherManager.refreshIfNeeded(force: true)
            }
            .task {
                await weatherManager.refreshIfNeeded(force: false)
            }
            .sensoryFeedback(.impact(weight: .light), trigger: navFeedbackTrigger)
            .sensoryFeedback(.selection, trigger: refreshFeedbackTrigger)
        }
    }

    // MARK: - Subviews

    private var homeHeaderStrip: some View {
        HStack {
            Text(todayDateTitle)
                .font(.caption.weight(.medium))
                .foregroundStyle(AppTheme.textSecondary)
            Spacer()
            Text("Kyle 的私人工作台")
                .font(.caption)
                .foregroundStyle(AppTheme.textMuted)
        }
        .padding(.horizontal, 4)
    }

    private var tomorrowWeatherCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Text("明日天气")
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
                    .background(
                        RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous)
                            .fill(AppTheme.raised)
                    )
                }
                .buttonStyle(.tactileControl)

                if weatherManager.savedLocation != nil {
                    Button {
                        refreshFeedbackTrigger += 1
                        Task { await weatherManager.refreshIfNeeded(force: true) }
                    } label: {
                        Group {
                            if weatherManager.isLoading {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                        }
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.tactileControl)
                    .disabled(weatherManager.isLoading)
                }
            }

            Group {
                switch weatherDisplayState {
                case .setup:
                    weatherSetupPlaceholder
                        .transition(.opacity)
                case .loading:
                    weatherLoadingSkeleton
                        .transition(.opacity)
                case .report:
                    if let report = weatherManager.report {
                        weatherReportBody(report)
                            .transition(.opacity)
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
                    Button("切换城市") {
                        showingLocationSheet = true
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.accent)
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous)
                        .fill(AppTheme.raised)
                )
            }
        }
        .padding(16)
        .solidCardSurface(cornerRadius: AppTheme.cardRadius)
    }

    private var weatherLoadingSkeleton: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: AppTheme.innerCardRadius, style: .continuous)
                    .fill(AppTheme.raised)
                    .frame(width: 44, height: 44)

                VStack(alignment: .leading, spacing: 6) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(AppTheme.raised)
                        .frame(width: 68, height: 14)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(AppTheme.raised)
                        .frame(width: 150, height: 11)
                }

                Spacer(minLength: 8)

                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(AppTheme.raised)
                    .frame(width: 64, height: 22)
            }

            HStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: AppTheme.innerCardRadius, style: .continuous)
                        .fill(AppTheme.raised)
                        .frame(height: 54)
                }
            }

            RoundedRectangle(cornerRadius: AppTheme.innerCardRadius, style: .continuous)
                .fill(AppTheme.raised)
                .frame(height: 82)
        }
        .skeletonShimmer()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在加载明日天气与穿衣建议")
    }

    private var weatherSetupPlaceholder: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("开启定位或手动选择城市后，首页会自动播报明日天气并结合明天班次给出穿衣建议（位置会记住在本地）。")
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Button {
                    Task { await weatherManager.requestCurrentLocationAndFetch() }
                } label: {
                    HStack(spacing: 6) {
                        if weatherManager.isLocating {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "location.fill")
                        }
                        Text(weatherManager.isLocating ? "定位中..." : "获取当前位置")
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
                        .background(
                            RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous)
                                .fill(AppTheme.raised)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous)
                                .strokeBorder(AppTheme.hairline, lineWidth: 1)
                        )
                }
                .buttonStyle(.tactileControl)
            }
        }
    }

    private func weatherReportBody(_ report: TomorrowWeatherReport) -> some View {
        let info = WMOWeatherDescriptor.info(for: report.weatherCode)
        let advice = DressingAdvisor.advise(for: report, tomorrowShift: myTomorrowEntry?.shiftType)

        return VStack(alignment: .leading, spacing: 12) {
            // 核心天气概览
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: AppTheme.innerCardRadius, style: .continuous)
                        .fill(AppTheme.raised)
                        .frame(width: 44, height: 44)
                    Image(systemName: info.symbol)
                        .font(.title3)
                        .foregroundStyle(info.tint)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(info.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("体感 \(Int(report.apparentMin.rounded()))°~\(Int(report.apparentMax.rounded()))° · 降水 \(report.precipitationProbabilityMax)% · 风速 \(Int(report.windSpeedMax.rounded())) km/h")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(AppTheme.textMuted)
                        .lineLimit(2)
                        .contentTransition(.numericText())
                }

                Spacer(minLength: 8)

                Text("\(Int(report.tempMin.rounded()))° / \(Int(report.tempMax.rounded()))°")
                    .font(.title3.weight(.bold).monospacedDigit())
                    .foregroundStyle(AppTheme.textPrimary)
                    .contentTransition(.numericText())
            }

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
                                Image(systemName: slotInfo.symbol)
                                    .font(.caption)
                                    .foregroundStyle(slotInfo.tint)
                                Text("\(Int(slot.temperature.rounded()))°")
                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .contentTransition(.numericText())
                            }
                            if slot.precipitationProbability >= 20 {
                                Text("雨 \(slot.precipitationProbability)%")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: AppTheme.innerCardRadius, style: .continuous)
                                .fill(AppTheme.raised)
                        )
                    }
                }
            }

            // 穿衣建议（结合温度与明天班次）
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: advice.iconName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.accent)
                    Text("穿衣建议 · \(advice.headline)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                }

                if !advice.tags.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(advice.tags, id: \.self) { tag in
                                Text(tag)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(AppTheme.accent)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(
                                        RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous)
                                            .fill(AppTheme.card)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous)
                                            .strokeBorder(AppTheme.hairline, lineWidth: 1)
                                    )
                            }
                        }
                    }
                }

                Text(advice.summary)
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: AppTheme.innerCardRadius, style: .continuous)
                    .fill(AppTheme.raised)
            )
        }
    }

    // MARK: - Helpers

    private func findMyEntry(on date: Date) -> ShiftEntry? {
        let target = myStaffName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return nil }
        let dayEntries = allEntries.filter { calendar.isDate($0.date, inSameDayAs: date) }
        return dayEntries.first { $0.category == myCategory && $0.personName == target }
            ?? dayEntries.first { $0.personName == target }
            ?? dayEntries.first { $0.category == myCategory && $0.personName.contains(target) }
            ?? dayEntries.first { $0.personName.contains(target) }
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
                            if weatherManager.errorMessage == nil {
                                dismiss()
                            }
                        }
                    } label: {
                        HStack {
                            Label("使用当前位置（GPS 自动定位）", systemImage: "location.fill")
                                .foregroundStyle(AppTheme.accent)
                            Spacer()
                            if weatherManager.isLocating {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(weatherManager.isLocating)

                    if let err = weatherManager.errorMessage {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(AppTheme.warning)
                    }
                }

                Section("搜索城市") {
                    HStack(spacing: 8) {
                        TextField("输入城市名（如：杭州、上海、Suzhou）", text: $searchText)
                            .submitLabel(.search)
                            .onSubmit {
                                Task { await runCitySearch() }
                            }
                        Button("搜索") {
                            Task { await runCitySearch() }
                        }
                        .disabled(searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSearching)
                    }

                    if isSearching {
                        HStack {
                            ProgressView()
                            Text("正在搜索城市...")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textMuted)
                        }
                    } else if let searchError {
                        Text(searchError)
                            .font(.caption)
                            .foregroundStyle(AppTheme.warning)
                    } else {
                        ForEach(searchResults) { city in
                            Button {
                                Task {
                                    await weatherManager.selectManualLocation(
                                        SavedWeatherLocation(
                                            name: city.name,
                                            latitude: city.latitude,
                                            longitude: city.longitude,
                                            isFromGPS: false
                                        )
                                    )
                                    dismiss()
                                }
                            } label: {
                                HStack {
                                    Text(city.displayName)
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textMuted)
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
                                    .background(
                                        RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous)
                                            .fill(selected ? AppTheme.accentFill : AppTheme.raised)
                                    )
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
            if results.isEmpty {
                searchError = "未找到匹配城市，可尝试简写或拼音搜索。"
            }
        } catch {
            searchError = "城市搜索失败，请检查网络连接后重试。"
        }
    }
}
