import SwiftUI
import SwiftData

/// 排班主界面 v0.5：
/// 1. 手账彩色索引贴纸 + 不遮挡文字的镂空黄铜燕尾夹（直接衔接到下方写字板）
/// 2. 不锈钢弹簧夹 + 两侧连续穿孔打卡纸写字板
/// 3. 磁吸立体珐琅小胸牌「同班搭子」
/// 4. 本人行手绘暖色荧光笔涂抹底纹 + 左侧别一枚立体银色回形针
/// 5. 三组名单支持手动 3D 手风琴折纸收起并永久记忆折叠状态（首次默认全展开）
struct TodayShiftsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Query(sort: \ShiftEntry.date) private var allEntries: [ShiftEntry]
    @Query(sort: \CountdownEvent.targetDate) private var countdowns: [CountdownEvent]

    @AppStorage("myStaffName") private var myStaffName: String = "林默"
    @AppStorage("myStaffCategory") private var myCategoryRaw: String = StaffCategory.thirdParty.rawValue
    /// 永久记忆手动折叠的分组（默认空 = 首次三组全部展开）
    @AppStorage("foldedStaffCategories_v1") private var foldedCategoriesRaw: String = ""

    @Binding var selectedDate: Date
    @State private var hideOffStaff: Bool = true
    @State private var selectedShiftFilter: ShiftType? = nil
    @State private var showingImportSheet: Bool = false
    @State private var editingEntry: ShiftEntry?
    @State private var statsMonthAnchor: Date = Calendar.mondayFirst.startOfDay(for: .now)
    @State private var isSyncingCalendar: Bool = false
    @State private var syncStatusMessage: String?
    @State private var foldFeedbackTrigger: Int = 0
    @Namespace private var shiftStripNamespace

    private let calendar = Calendar.mondayFirst

    private var myCategory: StaffCategory { StaffCategory.resolve(myCategoryRaw) }
    private var today: Date { calendar.startOfDay(for: .now) }
    private var weekDates: [Date] { calendar.mondayToSundayDates(for: selectedDate) }

    private var foldedCategorySet: Set<String> {
        Set(foldedCategoriesRaw.split(separator: ",").map(String.init))
    }

    private func isCategoryFolded(_ category: StaffCategory) -> Bool {
        foldedCategorySet.contains(category.rawValue)
    }

    private func toggleCategoryFold(_ category: StaffCategory) {
        var set = foldedCategorySet
        if set.contains(category.rawValue) {
            set.remove(category.rawValue)
        } else {
            set.insert(category.rawValue)
        }
        foldFeedbackTrigger += 1
        withAnimation(AppMotion.responsive(.spring(response: 0.36, dampingFraction: 0.78), reduceMotion: reduceMotion)) {
            foldedCategoriesRaw = set.sorted().joined(separator: ",")
        }
    }

    private var hasAnyEntriesOnSelectedDay: Bool {
        allEntries.contains { calendar.isDate($0.date, inSameDayAs: selectedDate) }
    }

    private var selectedDayEntries: [ShiftEntry] {
        allEntries
            .filter { calendar.isDate($0.date, inSameDayAs: selectedDate) }
            .filter { !hideOffStaff || $0.shiftType.isWorking }
            .filter { selectedShiftFilter == nil || $0.shiftType == selectedShiftFilter }
    }

    private var mySelectedEntry: ShiftEntry? {
        ShiftInsightsService.findMyEntry(on: selectedDate, in: allEntries, myName: myStaffName, myCategory: myCategory)
    }

    private var selectedPartnerResult: ShiftPartnerResult {
        ShiftInsightsService.findPartners(for: mySelectedEntry, on: selectedDate, in: allEntries, myName: myStaffName)
    }

    private var matchedPartnerIDs: Set<UUID> {
        Set(selectedPartnerResult.partners.map(\.id))
    }

    private var monthlyStats: MonthlyShiftStats {
        ShiftInsightsService.monthlyStats(
            for: statsMonthAnchor,
            in: allEntries,
            myName: myStaffName,
            myCategory: myCategory
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 16) {
                    VStack(spacing: 0) {
                        weekSwitcherRow
                        plannerIndexTabs
                            .zIndex(5)
                        clipboardRosterBoard
                            .zIndex(2)
                    }

                    monthlyStatsAndCalendarCard
                }
                .padding(.horizontal, 14)
                .padding(.top, 8)
                .padding(.bottom, 18)
            }
            .background(LiquidDeskBackgroundView())
            .navigationTitle("工作排班")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingImportSheet = true
                    } label: {
                        Label("导入与设置", systemImage: "tray.and.arrow.down")
                    }
                }
            }
            .sheet(isPresented: $showingImportSheet) {
                NavigationStack {
                    ScheduleImportView(isModal: true)
                }
            }
            .sheet(item: $editingEntry) { entry in
                QuickEditShiftSheet(entry: entry) {
                    WidgetSnapshotStore.updateFromAppData(
                        allEntries: allEntries,
                        myName: myStaffName,
                        myCategory: myCategory,
                        weatherReport: WeatherManager.shared.report,
                        countdowns: countdowns
                    )
                    ReminderScheduler.scheduleUpcomingShifts(
                        allEntries: allEntries,
                        myName: myStaffName,
                        myCategory: myCategory,
                        weatherReport: WeatherManager.shared.report
                    )
                }
            }
            .sensoryFeedback(.selection, trigger: selectedDate)
            .sensoryFeedback(.selection, trigger: selectedShiftFilter)
            .sensoryFeedback(.impact(weight: .light), trigger: hideOffStaff)
            .sensoryFeedback(.impact(weight: .light), trigger: foldFeedbackTrigger)
            .overlay(alignment: .top) {
                if let msg = syncStatusMessage {
                    Text(msg)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.onAccent)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(AppTheme.accentFill))
                        .shadow(color: Color.black.opacity(0.18), radius: 8, y: 4)
                        .padding(.top, 10)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
        }
    }

    // MARK: - 1. 手账彩色索引贴纸 + 镂空黄铜燕尾夹（绝不遮挡文字）

    private var weekSwitcherRow: some View {
        HStack(spacing: 8) {
            Button {
                if let prev = calendar.date(byAdding: .day, value: -7, to: selectedDate) {
                    withAnimation(AppMotion.responsive(AppMotion.selection, reduceMotion: reduceMotion)) {
                        selectedDate = prev
                    }
                }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(width: 34, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.tactileControl)

            Spacer()

            Text(weekRangeTitle)
                .font(.caption.weight(.medium).monospacedDigit())
                .foregroundStyle(AppTheme.textSecondary)

            if calendar.startOfMondayWeek(for: selectedDate) != calendar.startOfMondayWeek(for: today) {
                Button("回本周") {
                    withAnimation(AppMotion.responsive(AppMotion.selection, reduceMotion: reduceMotion)) {
                        selectedDate = today
                    }
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(AppTheme.accent)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous).fill(AppTheme.raised))
                .buttonStyle(.tactileControl)
            }

            Spacer()

            Button {
                if let next = calendar.date(byAdding: .day, value: 7, to: selectedDate) {
                    withAnimation(AppMotion.responsive(AppMotion.selection, reduceMotion: reduceMotion)) {
                        selectedDate = next
                    }
                }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(width: 34, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.tactileControl)
        }
        .padding(.bottom, 26) // 为选中索引签顶部镂空黄铜燕尾夹留出充足不遮挡空间
    }

    private var plannerIndexTabs: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(Array(weekDates.enumerated()), id: \.offset) { idx, date in
                let isSelected = calendar.isDate(date, inSameDayAs: selectedDate)
                let isToday = calendar.isDateInToday(date)
                let myShift = findMyEntry(on: date)?.shiftType
                let tabFill = plannerTabColor(index: idx, isSelected: isSelected)
                let labelColor: Color = isSelected ? AppTheme.onAccent : (colorScheme == .dark ? Color(white: 0.90) : Color(red: 0.24, green: 0.21, blue: 0.18))

                Button {
                    withAnimation(AppMotion.responsive(.spring(response: 0.34, dampingFraction: 0.72), reduceMotion: reduceMotion)) {
                        selectedDate = date
                    }
                } label: {
                    VStack(spacing: 1.5) {
                        HStack(spacing: 2) {
                            Text(isToday ? "今天" : weekdaySymbol(date))
                                .font(.system(size: 10, weight: isSelected ? .bold : .semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            if let myShift {
                                Circle()
                                    .fill(isSelected ? Color.white.opacity(0.95) : myShift.badgeColor)
                                    .frame(width: 4.5, height: 4.5)
                            }
                        }
                        .foregroundStyle(labelColor.opacity(isSelected ? 0.96 : 0.85))

                        Text("\(calendar.component(.day, from: date))")
                            .font(.system(size: isSelected ? 17 : 15, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(labelColor)
                            .contentTransition(.numericText())
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, isSelected ? 12 : 7)
                    .padding(.bottom, isSelected ? 10 : 6)
                    .background {
                        UnevenRoundedRectangle(
                            topLeadingRadius: 9,
                            bottomLeadingRadius: 0,
                            bottomTrailingRadius: 0,
                            topTrailingRadius: 9,
                            style: .continuous
                        )
                        .fill(
                            LinearGradient(
                                colors: [tabFill.opacity(1.0), tabFill.opacity(0.88)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .overlay {
                            Image("tex_cotton_paper")
                                .resizable(resizingMode: .tile)
                                .opacity(isSelected ? 0.08 : 0.16)
                                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 9, topTrailingRadius: 9, style: .continuous))
                                .allowsHitTesting(false)
                        }
                        .overlay(
                            UnevenRoundedRectangle(topLeadingRadius: 9, topTrailingRadius: 9, style: .continuous)
                                .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.14 : 0.55), lineWidth: 0.8)
                        )
                        .shadow(color: Color.black.opacity(isSelected ? 0.18 : 0.08), radius: isSelected ? 5 : 2, x: 0, y: -1)
                    }
                    .overlay(alignment: .top) {
                        if isSelected {
                            brassClipOverlay
                        }
                    }
                }
                .buttonStyle(.plain)
                .zIndex(isSelected ? 10 : 1)
                .offset(y: isSelected ? -4 : 0)
            }
        }
        .padding(.horizontal, 10)
    }

    @ViewBuilder
    private var brassClipOverlay: some View {
        let img = Image("prop_brass_binder_clip")
            .resizable()
            .scaledToFit()
            .frame(width: 34, height: 42)
            .shadow(color: Color.black.opacity(0.28), radius: 2.5, x: 0, y: 2)
            // 严格上移夹口至索引签最上缘，绝不遮挡“周四”/“今天”等文字
            .offset(y: -31)
            .allowsHitTesting(false)

        if reduceMotion {
            img
        } else {
            img.matchedGeometryEffect(id: "brassBinderClip", in: shiftStripNamespace)
        }
    }

    private func plannerTabColor(index: Int, isSelected: Bool) -> Color {
        if isSelected {
            return AppTheme.accentFill
        }
        if colorScheme == .dark {
            let darkTabs: [Color] = [
                Color(red: 0.25, green: 0.30, blue: 0.23), // sage
                Color(red: 0.22, green: 0.28, blue: 0.35), // sky
                Color(red: 0.34, green: 0.29, blue: 0.20), // honey
                Color(red: 0.35, green: 0.26, blue: 0.23), // apricot
                Color(red: 0.30, green: 0.25, blue: 0.34), // lavender
                Color(red: 0.35, green: 0.25, blue: 0.22), // peach
                Color(red: 0.22, green: 0.31, blue: 0.31)  // mist teal
            ]
            return darkTabs[index % darkTabs.count]
        } else {
            let lightTabs: [Color] = [
                Color(red: 0.78, green: 0.84, blue: 0.72), // 周一 豆绿
                Color(red: 0.72, green: 0.81, blue: 0.89), // 周二 雾蓝
                Color(red: 0.92, green: 0.83, blue: 0.62), // 周三 姜黄
                Color(red: 0.92, green: 0.76, blue: 0.69), // 周四 暖杏
                Color(red: 0.83, green: 0.75, blue: 0.89), // 周五 薰衣草
                Color(red: 0.92, green: 0.77, blue: 0.70), // 周六 蜜桃
                Color(red: 0.72, green: 0.84, blue: 0.83)  // 周日 雾青
            ]
            return lightTabs[index % lightTabs.count]
        }
    }

    // MARK: - 2. 写字板夹 + 两侧连续穿孔打卡纸

    private var clipboardRosterBoard: some View {
        let boardColorTop = colorScheme == .dark ? Color(red: 0.23, green: 0.18, blue: 0.14) : Color(red: 0.74, green: 0.60, blue: 0.45)
        let boardColorBot = colorScheme == .dark ? Color(red: 0.15, green: 0.12, blue: 0.09) : Color(red: 0.62, green: 0.48, blue: 0.34)

        return ZStack(alignment: .top) {
            // 胡桃木/牛皮纸硬背写字板
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(LinearGradient(colors: [boardColorTop, boardColorBot], startPoint: .top, endPoint: .bottom))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.10 : 0.32), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.42 : 0.16), radius: 10, x: 0, y: 5)

            // 连续穿孔打卡纸主体
            VStack(spacing: 14) {
                filterControls
                    .padding(.top, 20)

                if hasAnyEntriesOnSelectedDay {
                    partnersEnamelRack
                }

                if !hasAnyEntriesOnSelectedDay {
                    ContentUnavailableView {
                        Label("当日暂无排班", systemImage: "calendar")
                    } description: {
                        Text("点击右上角导入本周的三张排班表")
                    } actions: {
                        Button("导入排班表") {
                            showingImportSheet = true
                        }
                        .liquidGlassProminentAction()
                    }
                    .padding(.vertical, 20)
                } else {
                    VStack(spacing: 12) {
                        ForEach(StaffCategory.allCases.sorted(by: { $0.displayOrder < $1.displayOrder })) { category in
                            categorySection(category: category, entries: entries(for: category))
                        }
                    }
                }
            }
            .padding(.horizontal, 24) // 留出两侧穿孔边带
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(AppTheme.paper)
                    Image("tex_cotton_paper")
                        .resizable(resizingMode: .tile)
                        .opacity(colorScheme == .dark ? 0.05 : 0.18)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    tractorFeedMarginHoles
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(AppTheme.hairline, lineWidth: 0.9)
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.30 : 0.10), radius: 4, x: 0, y: 2)
            .padding(.horizontal, 7)
            .padding(.top, 14)
            .padding(.bottom, 9)

            // 写字板顶部立体不锈钢弹簧夹
            Image("prop_steel_clipboard_clip")
                .resizable()
                .scaledToFit()
                .frame(width: 112)
                .shadow(color: Color.black.opacity(0.32), radius: 4, x: 0, y: 3)
                .offset(y: -4)
                .allowsHitTesting(false)
        }
    }

    private var tractorFeedMarginHoles: some View {
        HStack {
            verticalHoleColumn
            Spacer()
            verticalHoleColumn
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 14)
        .allowsHitTesting(false)
    }

    private var verticalHoleColumn: some View {
        GeometryReader { geo in
            let step: CGFloat = 24
            let count = max(3, Int(geo.size.height / step))
            VStack(spacing: 0) {
                ForEach(0..<count, id: \.self) { _ in
                    Circle()
                        .fill(AppTheme.bg.opacity(colorScheme == .dark ? 0.92 : 0.85))
                        .frame(width: 6.5, height: 6.5)
                        .overlay(Circle().strokeBorder(Color.black.opacity(colorScheme == .dark ? 0.55 : 0.16), lineWidth: 0.7))
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(width: 8, height: geo.size.height)
        }
        .frame(width: 8)
    }

    // MARK: - 3. 磁吸立体珐琅小胸牌「同班搭子」

    private var partnersEnamelRack: some View {
        let result = selectedPartnerResult
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: result.isSoloStation ? "person.fill" : "person.2.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AppTheme.accent)
                Text("同班搭子")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
                if let me = mySelectedEntry {
                    Text("我的：\(me.rawShiftLabel)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AppTheme.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(AppTheme.accent.opacity(0.12)))
                }
                Spacer()
                Text(result.ruleTitle)
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textMuted)
                    .lineLimit(1)
            }

            if result.isSoloStation {
                HStack(spacing: 6) {
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textMuted)
                    Text("01机 / 加药为独立岗位，当日无同班搭子")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            } else if result.partners.isEmpty {
                Text(result.emptyReason)
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(result.partners.enumerated()), id: \.element.id) { idx, partner in
                            enamelPartnerPin(partner: partner, warmStyle: idx % 2 == 1)
                        }
                    }
                    .padding(.vertical, 3)
                }
            }

            PerforatedTearLine(showsNotches: false, lineColor: AppTheme.hairline)
        }
    }

    private func enamelPartnerPin(partner: ShiftEntry, warmStyle: Bool) -> some View {
        let metalRim: [Color] = warmStyle
            ? [Color(red: 0.90, green: 0.78, blue: 0.56), Color(red: 0.62, green: 0.48, blue: 0.28)]
            : [Color(red: 0.92, green: 0.93, blue: 0.95), Color(red: 0.64, green: 0.66, blue: 0.70)]
        let enamelFill: [Color] = colorScheme == .dark
            ? (warmStyle ? [Color(red: 0.28, green: 0.23, blue: 0.17), Color(red: 0.20, green: 0.17, blue: 0.13)] : [Color(red: 0.22, green: 0.23, blue: 0.26), Color(red: 0.16, green: 0.17, blue: 0.20)])
            : (warmStyle ? [Color(red: 0.98, green: 0.94, blue: 0.87), Color(red: 0.91, green: 0.84, blue: 0.72)] : [Color(red: 0.96, green: 0.97, blue: 0.98), Color(red: 0.87, green: 0.89, blue: 0.91)])

        return HStack(spacing: 6) {
            Circle()
                .fill(partner.shiftType.badgeColor)
                .frame(width: 7, height: 7)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.65), lineWidth: 0.8))

            Text(partner.personName)
                .font(.caption.weight(.bold))
                .foregroundStyle(AppTheme.textPrimary)

            Text(partner.rawShiftLabel)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(AppTheme.textSecondary)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(
            Capsule()
                .fill(LinearGradient(colors: enamelFill, startPoint: .top, endPoint: .bottom))
        )
        .overlay(
            Capsule()
                .strokeBorder(LinearGradient(colors: metalRim, startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.8)
        )
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.35 : 0.14), radius: 2.5, x: 0, y: 1.5)
    }

    // MARK: - 4. 筛选控件

    private var filterControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(selectedDateTitle)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                Text("共 \(selectedDayEntries.filter { $0.shiftType.isWorking }.count) 人在岗")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppTheme.textMuted)
            }

            LiquidGlassBarContainer(spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        filterChip(title: "全部", shift: nil)
                        ForEach([ShiftType.morning, .afternoon, .night]) { shift in
                            filterChip(title: shift.rawValue, shift: shift)
                        }
                        Button {
                            withAnimation(AppMotion.responsive(AppMotion.selection, reduceMotion: reduceMotion)) {
                                hideOffStaff.toggle()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: hideOffStaff ? "eye.slash" : "eye")
                                    .font(.caption2)
                                Text(hideOffStaff ? "仅看上班" : "含休息")
                                    .font(.caption.weight(.medium))
                            }
                            .foregroundStyle(hideOffStaff ? AppTheme.textPrimary : AppTheme.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous).fill(AppTheme.raised))
                            .overlay(RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous).strokeBorder(AppTheme.hairline, lineWidth: 0.8))
                        }
                        .buttonStyle(.tactileControl)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private func filterChip(title: String, shift: ShiftType?) -> some View {
        let isSelected = selectedShiftFilter == shift
        return Button {
            withAnimation(AppMotion.responsive(AppMotion.selection, reduceMotion: reduceMotion)) {
                selectedShiftFilter = shift
            }
        } label: {
            HStack(spacing: 5) {
                if let shift {
                    Circle()
                        .fill(isSelected ? AppTheme.onAccent : shift.badgeColor)
                        .frame(width: 6, height: 6)
                }
                Text(title)
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(isSelected ? AppTheme.onAccent : AppTheme.textPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous).fill(isSelected ? AppTheme.accentFill : AppTheme.raised))
            .overlay(RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous).strokeBorder(isSelected ? Color.clear : AppTheme.hairline, lineWidth: 0.8))
        }
        .buttonStyle(.tactileControl)
    }

    // MARK: - 5. 可手动 3D 手风琴折纸收起的分组名单

    private func categorySection(category: StaffCategory, entries: [ShiftEntry]) -> some View {
        let rawGroupEntries = allEntries.filter {
            $0.category == category && calendar.isDate($0.date, inSameDayAs: selectedDate)
        }
        let workingCount = rawGroupEntries.filter { $0.shiftType.isWorking }.count
        let isMyGroup = category == myCategory
        let isFolded = isCategoryFolded(category)

        return VStack(alignment: .leading, spacing: 0) {
            if isFolded {
                // 3D 折纸收起窄纸签（带折痕光影与展开提示）
                Button {
                    toggleCategoryFold(category)
                } label: {
                    AccordionFoldedStripView(
                        title: category.rawValue,
                        workingCount: workingCount,
                        isMyGroup: isMyGroup
                    )
                }
                .buttonStyle(.tactileCard)
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            } else {
                // 展开态分组头（点击可手风琴折叠）
                Button {
                    toggleCategoryFold(category)
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: category.systemImage)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.textMuted)
                            .frame(width: 16)
                        Text(category.rawValue)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(AppTheme.textPrimary)
                        if isMyGroup {
                            Text("本组")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(AppTheme.accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(AppTheme.accent.opacity(0.12)))
                        }
                        Spacer()
                        Text("\(workingCount) 人在岗")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(AppTheme.textMuted)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(AppTheme.textMuted)
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                PerforatedTearLine(showsNotches: false, lineColor: AppTheme.textMuted.opacity(0.28))

                if entries.isEmpty {
                    Text(rawGroupEntries.isEmpty ? "尚未导入该组本周排班" : "当日暂无符合筛选条件的在岗人员")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textMuted)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 14)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                            staffRow(entry: entry)
                            if index < entries.count - 1 {
                                Divider()
                                    .overlay(AppTheme.hairline)
                                    .padding(.leading, 38)
                            }
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }

    private func staffRow(entry: ShiftEntry) -> some View {
        let isMe = isCurrentUser(entry)
        let isPartner = !isMe && matchedPartnerIDs.contains(entry.id)

        return Button {
            editingEntry = entry
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous)
                        .fill(isMe ? AppTheme.accentFill : AppTheme.raised)
                        .frame(width: 26, height: 26)
                    Text(String(entry.personName.prefix(1)))
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(isMe ? AppTheme.onAccent : AppTheme.textSecondary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        ZStack(alignment: .leading) {
                            if isMe {
                                // 手绘暖色荧光笔涂抹底纹
                                HighlighterStrokeView(tint: AppTheme.accent)
                                    .frame(height: 18)
                                    .padding(.horizontal, -5)
                            }
                            Text(entry.personName + (isMe ? " (本人)" : ""))
                                .font(.subheadline.weight(isMe ? .bold : .medium))
                                .foregroundStyle(isMe ? AppTheme.textPrimary : AppTheme.textPrimary)
                        }
                        if isPartner {
                            Text("搭子")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(AppTheme.accent)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(AppTheme.accent.opacity(0.12)))
                        }
                    }
                    Text(nextDaySummary(for: entry))
                        .font(.caption2)
                        .foregroundStyle(isMe ? AppTheme.textSecondary : AppTheme.textMuted)
                }

                Spacer()

                ShiftBadge(shiftType: entry.shiftType, rawLabel: entry.rawShiftLabel)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 9)
            .frame(minHeight: 46)
            .overlay(alignment: .leading) {
                if isMe {
                    // 跨过左侧打卡纸边缘的立体银色回形针
                    SilverPaperclipView()
                        .frame(width: 34, height: 18)
                        .offset(x: -31)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.tactileCard)
    }

    // MARK: - 6. 月度班次统计 & 系统日历同步

    private var monthlyStatsAndCalendarCard: some View {
        let stats = monthlyStats

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("月度班次统计", systemImage: "chart.bar")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)

                Spacer()

                HStack(spacing: 4) {
                    Button {
                        if let prev = calendar.date(byAdding: .month, value: -1, to: statsMonthAnchor) {
                            statsMonthAnchor = prev
                        }
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.caption.weight(.semibold))
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.tactileControl)

                    Text(stats.monthTitle)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(AppTheme.textPrimary)

                    Button {
                        if let next = calendar.date(byAdding: .month, value: 1, to: statsMonthAnchor) {
                            statsMonthAnchor = next
                        }
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.tactileControl)
                }
            }

            LazyVGrid(columns: [
                GridItem(.flexible(), spacing: 8),
                GridItem(.flexible(), spacing: 8),
                GridItem(.flexible(), spacing: 8),
                GridItem(.flexible(), spacing: 8)
            ], spacing: 8) {
                statCell(label: "早班", value: "\(stats.morningCount)", dot: ShiftType.morning.badgeColor)
                statCell(label: "中班", value: "\(stats.afternoonCount)", dot: ShiftType.afternoon.badgeColor)
                statCell(label: "夜/下", value: "\(stats.nightCount)", dot: ShiftType.night.badgeColor)
                statCell(label: "休息", value: "\(stats.offCount)", dot: ShiftType.off.badgeColor)
            }

            HStack(spacing: 12) {
                Text("在岗 \(stats.workingDays) 天 · 夜辅 \(stats.nightAssistCount) 次 · 最长连班 \(stats.longestStreak) 天")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppTheme.textSecondary)
                Spacer()
            }

            PerforatedTearLine(showsNotches: false)

            Button {
                syncMonthToCalendar()
            } label: {
                HStack(spacing: 6) {
                    if isSyncingCalendar {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "calendar.badge.plus")
                    }
                    Text(isSyncingCalendar ? "正在同步" : "同步本月排班到系统日历")
                        .font(.caption.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
            }
            .liquidGlassProminentAction()
            .disabled(isSyncingCalendar)
        }
        .padding(14)
        .tactilePaperCard(cornerRadius: AppTheme.cardRadius)
    }

    private func statCell(label: String, value: String, dot: Color) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                Circle()
                    .fill(dot)
                    .frame(width: 5, height: 5)
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textMuted)
            }
            Text(value)
                .font(.headline.weight(.semibold).monospacedDigit())
                .foregroundStyle(AppTheme.textPrimary)
                .contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous).fill(AppTheme.raised))
    }

    private func syncMonthToCalendar() {
        isSyncingCalendar = true
        Task {
            let result = await CalendarSyncService.syncMyShifts(
                allEntries: allEntries,
                myName: myStaffName,
                myCategory: myCategory,
                monthAnchor: statsMonthAnchor
            )
            await MainActor.run {
                isSyncingCalendar = false
                switch result {
                case .success(let message):
                    showToast(message)
                case .failure(let error):
                    showToast(error.localizedDescription)
                }
            }
        }
    }

    private func showToast(_ text: String) {
        withAnimation(.snappy) { syncStatusMessage = text }
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            await MainActor.run {
                withAnimation(.easeOut) {
                    if syncStatusMessage == text { syncStatusMessage = nil }
                }
            }
        }
    }

    // MARK: - Helpers

    private var weekRangeTitle: String {
        guard let first = weekDates.first, let last = weekDates.last else { return "" }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.dateFormat = "M月d日"
        return "周一 \(fmt.string(from: first)) — 周日 \(fmt.string(from: last))"
    }

    private func findMyEntry(on date: Date) -> ShiftEntry? {
        ShiftInsightsService.findMyEntry(on: date, in: allEntries, myName: myStaffName, myCategory: myCategory)
    }

    private func isCurrentUser(_ entry: ShiftEntry) -> Bool {
        ShiftInsightsService.isSelf(entry, myName: myStaffName)
    }

    private func entries(for category: StaffCategory) -> [ShiftEntry] {
        selectedDayEntries
            .filter { $0.category == category }
            .sorted { lhs, rhs in
                let lhsMe = isCurrentUser(lhs)
                let rhsMe = isCurrentUser(rhs)
                if lhsMe != rhsMe { return lhsMe }
                let lhsP = matchedPartnerIDs.contains(lhs.id)
                let rhsP = matchedPartnerIDs.contains(rhs.id)
                if lhsP != rhsP { return lhsP }
                if lhs.shiftType.sortRank != rhs.shiftType.sortRank {
                    return lhs.shiftType.sortRank < rhs.shiftType.sortRank
                }
                return lhs.personName < rhs.personName
            }
    }

    private func nextDaySummary(for entry: ShiftEntry) -> String {
        guard let nextDay = calendar.date(byAdding: .day, value: 1, to: entry.date) else { return "" }
        let next = allEntries.first {
            $0.personName == entry.personName
                && $0.category == entry.category
                && calendar.isDate($0.date, inSameDayAs: nextDay)
        }
        guard let next else { return "次日：未导入" }
        if next.rawShiftLabel == next.shiftType.rawValue {
            return "次日：\(next.shiftType.rawValue)"
        }
        return "次日：\(next.rawShiftLabel) · \(next.shiftType.rawValue)"
    }

    private func weekdaySymbol(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "E"
        return formatter.string(from: date)
    }

    private var selectedDateTitle: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 EEEE"
        return formatter.string(from: selectedDate)
    }
}

// MARK: - 手绘荧光笔涂抹底纹

private struct HighlighterStrokeView: View {
    let tint: Color

    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            var pass1 = Path()
            pass1.move(to: CGPoint(x: 2, y: h * 0.28))
            pass1.addQuadCurve(to: CGPoint(x: w - 1, y: h * 0.22), control: CGPoint(x: w * 0.5, y: h * 0.08))
            pass1.addLine(to: CGPoint(x: w - 4, y: h * 0.88))
            pass1.addQuadCurve(to: CGPoint(x: 0, y: h * 0.82), control: CGPoint(x: w * 0.48, y: h * 0.96))
            pass1.closeSubpath()
            ctx.fill(pass1, with: .color(tint.opacity(0.24)))

            var pass2 = Path()
            pass2.move(to: CGPoint(x: 4, y: h * 0.46))
            pass2.addLine(to: CGPoint(x: w - 6, y: h * 0.40))
            pass2.addLine(to: CGPoint(x: w - 8, y: h * 0.72))
            pass2.addLine(to: CGPoint(x: 2, y: h * 0.76))
            pass2.closeSubpath()
            ctx.fill(pass2, with: .color(tint.opacity(0.14)))
        }
        .allowsHitTesting(false)
    }
}

// MARK: - 3D 手风琴折纸收起窄纸签

private struct AccordionFoldedStripView: View {
    @Environment(\.colorScheme) private var colorScheme
    let title: String
    let workingCount: Int
    let isMyGroup: Bool

    var body: some View {
        ZStack {
            // 折叠纸面交替光影棱面（模拟三道纸张折痕）
            VStack(spacing: 0) {
                LinearGradient(
                    colors: colorScheme == .dark
                        ? [Color(white: 0.16), Color(white: 0.11)]
                        : [Color(red: 0.94, green: 0.91, blue: 0.85), Color(red: 0.87, green: 0.83, blue: 0.76)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 12)

                LinearGradient(
                    colors: colorScheme == .dark
                        ? [Color(white: 0.21), Color(white: 0.15)]
                        : [Color(red: 0.98, green: 0.96, blue: 0.92), Color(red: 0.92, green: 0.89, blue: 0.82)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 24)

                LinearGradient(
                    colors: colorScheme == .dark
                        ? [Color(white: 0.12), Color(white: 0.08)]
                        : [Color(red: 0.84, green: 0.80, blue: 0.72), Color(red: 0.95, green: 0.93, blue: 0.88)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 12)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(AppTheme.hairline, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.35 : 0.10), radius: 3, x: 0, y: 2)

            // 中央斜向微弱折痕高光线
            HStack {
                Spacer().frame(width: 110)
                Path { p in
                    p.move(to: CGPoint(x: 0, y: 0))
                    p.addLine(to: CGPoint(x: -10, y: 48))
                }
                .stroke(Color.black.opacity(colorScheme == .dark ? 0.22 : 0.08), lineWidth: 1)
                .frame(width: 12, height: 48)
                Spacer()
            }
            .allowsHitTesting(false)

            HStack(spacing: 8) {
                Text("\(title) · \(workingCount)人在岗")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(isMyGroup ? AppTheme.accent : AppTheme.textPrimary)

                Spacer()

                HStack(spacing: 4) {
                    Image(systemName: "map")
                        .font(.system(size: 10))
                    Text("已折叠 · 点击展开")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(AppTheme.textSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(AppTheme.paper.opacity(colorScheme == .dark ? 0.65 : 0.86))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(AppTheme.hairline, lineWidth: 0.7)
                )
            }
            .padding(.horizontal, 12)
        }
        .frame(height: 48)
    }
}


/// 临时调班 / 换班快速修改弹窗
private struct QuickEditShiftSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let entry: ShiftEntry
    var onSaved: () -> Void = {}

    @State private var inputText: String = ""

    private let presetShifts: [String] = [
        "正1", "正2", "正3", "正4", "正",
        "正1+夜辅", "正2+夜辅", "正3+夜辅",
        "摆药-艾办", "摆药-艾办+夜辅", "调配", "加药-住院", "01机-住院",
        "中1", "中2", "中3",
        "夜", "夜辅1", "夜辅2", "下",
        "休", "补休", "调休", "培训", "请假"
    ]

    private var parsedPreview: (ShiftType, String) {
        ShiftType.parse(from: inputText)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text(entry.personName).font(.headline)
                        Spacer()
                        Text(entry.date, format: .dateTime.month().day().weekday())
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    HStack {
                        Text("班次代码")
                        TextField("输入或点选下方班型", text: $inputText)
                            .multilineTextAlignment(.trailing)
                    }
                    HStack {
                        Text("归类结果").foregroundStyle(AppTheme.textSecondary)
                        Spacer()
                        ShiftBadge(shiftType: parsedPreview.0, rawLabel: parsedPreview.1)
                    }
                } header: {
                    Text("调整班次")
                }

                Section("常用班型速选") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], spacing: 8) {
                        ForEach(presetShifts, id: \.self) { code in
                            let (type, _) = ShiftType.parse(from: code)
                            let selected = inputText == code
                            Button {
                                withAnimation(AppMotion.responsive(AppMotion.selection, reduceMotion: reduceMotion)) {
                                    inputText = code
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(selected ? AppTheme.onAccent : type.badgeColor)
                                        .frame(width: 6, height: 6)
                                    Text(code)
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .padding(.horizontal, 8)
                                .background(RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous).fill(selected ? AppTheme.accentFill : AppTheme.raised))
                                .foregroundStyle(selected ? AppTheme.onAccent : AppTheme.textPrimary)
                            }
                            .buttonStyle(.tactileControl)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("修改班次")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let (parsedType, parsedLabel) = ShiftType.parse(from: inputText)
                        entry.shiftType = parsedType
                        entry.rawShiftLabel = parsedLabel
                        onSaved()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear { inputText = entry.rawShiftLabel }
            .sensoryFeedback(.selection, trigger: inputText)
        }
        .presentationDetents([.medium])
    }
}
