import SwiftUI
import SwiftData

/// KyleDesk 首页工作台：
/// 1. 展示「我」今天与明天的班次工牌（点击可直达排班页对应日期）
/// 2. 展示明日天气预报（早/午/晚温度）与结合明日班型的穿衣通勤建议
/// 3. 右上角提供外观与主题配色入口
struct HomeDashboardView: View {
    let onOpenShiftsOnDate: (Date) -> Void

    @Query(sort: \ShiftEntry.date) private var allEntries: [ShiftEntry]

    @AppStorage("myStaffName") private var myStaffName: String = "林默"
    @AppStorage("myStaffCategory") private var myCategoryRaw: String = StaffCategory.thirdParty.rawValue

    @State private var weatherManager = WeatherManager.shared
    @State private var showingThemeSheet: Bool = false
    @State private var showingLocationSheet: Bool = false

    private let calendar = Calendar.mondayFirst

    private var myCategory: StaffCategory {
        StaffCategory.resolve(myCategoryRaw)
    }

    private var today: Date { calendar.startOfDay(for: .now) }
    private var tomorrow: Date { calendar.date(byAdding: .day, value: 1, to: today) ?? today }

    private var myTodayEntry: ShiftEntry? { findMyEntry(on: today) }
    private var myTomorrowEntry: ShiftEntry? { findMyEntry(on: tomorrow) }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 16) {
                    homeHeaderStrip

                    HeroMyShiftCard(
                        myName: myStaffName,
                        myCategoryTitle: myCategory.rawValue,
                        todayEntry: myTodayEntry,
                        tomorrowEntry: myTomorrowEntry,
                        onSelectToday: { onOpenShiftsOnDate(today) },
                        onSelectTomorrow: { onOpenShiftsOnDate(tomorrow) }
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
                await weatherManager.refreshIfNeeded(force: true)
            }
            .task {
                await weatherManager.refreshIfNeeded(force: false)
            }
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
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous)
                            .fill(AppTheme.raised)
                    )
                }
                .buttonStyle(.plain)

                if weatherManager.savedLocation != nil {
                    Button {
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
                        .frame(width: 26, height: 26)
                    }
                    .buttonStyle(.plain)
                    .disabled(weatherManager.isLoading)
                }
            }

            if weatherManager.savedLocation == nil && weatherManager.report == nil {
                weatherSetupPlaceholder
            } else if weatherManager.isLoading && weatherManager.report == nil {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在获取明日天气与穿衣建议...")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 20)
            } else if let report = weatherManager.report {
                weatherReportBody(report)
            }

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
                .buttonStyle(.plain)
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
                }

                Spacer(minLength: 8)

                Text("\(Int(report.tempMin.rounded()))° / \(Int(report.tempMax.rounded()))°")
                    .font(.title3.weight(.bold).monospacedDigit())
                    .foregroundStyle(AppTheme.textPrimary)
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
        return allEntries.first {
            calendar.isDate($0.date, inSameDayAs: date)
                && ($0.personName == target || $0.personName.contains(target))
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
                            .buttonStyle(.plain)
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
