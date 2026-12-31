import SwiftUI
import SwiftData

/// 排班主界面：
/// 1. 复古游标卡尺 7 天滑轨（周一至周日，含刻度与班次圆点）
/// 2. Liquid Glass 悬浮筛选栏
/// 3. 当日同班搭子卡（严格按 Kyle 岗位规则匹配）
/// 4. 穿孔打卡纸分组名单（本人高亮 + 搭子标记）
/// 5. 月度班次统计 & 一键同步 iOS 系统日历
struct TodayShiftsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Query(sort: \ShiftEntry.date) private var allEntries: [ShiftEntry]
    @Query(sort: \CountdownEvent.targetDate) private var countdowns: [CountdownEvent]

    @AppStorage("myStaffName") private var myStaffName: String = "林默"
    @AppStorage("myStaffCategory") private var myCategoryRaw: String = StaffCategory.thirdParty.rawValue

    @Binding var selectedDate: Date
    @State private var hideOffStaff: Bool = true
    @State private var selectedShiftFilter: ShiftType? = nil
    @State private var showingImportSheet: Bool = false
    @State private var editingEntry: ShiftEntry?
    @State private var statsMonthAnchor: Date = Calendar.mondayFirst.startOfDay(for: .now)
    @State private var isSyncingCalendar: Bool = false
    @State private var syncStatusMessage: String?
    @Namespace private var shiftStripNamespace

    private let calendar = Calendar.mondayFirst

    private var myCategory: StaffCategory { StaffCategory.resolve(myCategoryRaw) }
    private var today: Date { calendar.startOfDay(for: .now) }
    private var weekDates: [Date] { calendar.mondayToSundayDates(for: selectedDate) }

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
                LazyVStack(spacing: 18) {
                    vernierWeekRuler

                    filterControls

                    if hasAnyEntriesOnSelectedDay {
                        partnersCard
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
                        .padding(.top, 16)
                    } else {
                        ForEach(StaffCategory.allCases.sorted(by: { $0.displayOrder < $1.displayOrder })) { category in
                            categorySection(category: category, entries: entries(for: category))
                        }
                    }

                    monthlyStatsAndCalendarCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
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

    // MARK: - 1. 复古游标卡尺 7 天滑轨

    private var vernierWeekRuler: some View {
        VStack(spacing: 8) {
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
                        .frame(width: 36, height: 32)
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
                    .padding(.vertical, 4)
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
                        .frame(width: 36, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.tactileControl)
            }

            // 金属卡尺导轨 + 底部毫米刻度
            VStack(spacing: 4) {
                HStack(spacing: 4) {
                    ForEach(Array(weekDates.enumerated()), id: \.offset) { _, date in
                        let isSelected = calendar.isDate(date, inSameDayAs: selectedDate)
                        let isToday = calendar.isDateInToday(date)
                        let myShift = findMyEntry(on: date)?.shiftType

                        Button {
                            withAnimation(AppMotion.responsive(AppMotion.selection, reduceMotion: reduceMotion)) {
                                selectedDate = date
                            }
                        } label: {
                            VStack(spacing: 3) {
                                Text(isToday ? "今天" : weekdaySymbol(date))
                                    .font(.caption2.weight(isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? AppTheme.onAccent.opacity(0.90) : AppTheme.textMuted)

                                Text("\(calendar.component(.day, from: date))")
                                    .font(.callout.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(isSelected ? AppTheme.onAccent : AppTheme.textPrimary)

                                ZStack {
                                    if isSelected && myShift != nil {
                                        Circle()
                                            .fill(Color.white.opacity(0.92))
                                            .frame(width: 9, height: 9)
                                    }
                                    Circle()
                                        .fill(myShift?.badgeColor ?? .clear)
                                        .frame(width: 5.5, height: 5.5)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 58)
                            .background {
                                if isSelected {
                                    if reduceMotion {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(AppTheme.accentFill)
                                    } else {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(AppTheme.accentFill)
                                            .matchedGeometryEffect(id: "vernierCursor", in: shiftStripNamespace)
                                    }
                                }
                            }
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(isSelected ? Color.white.opacity(0.35) : .clear, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.tactileControl)
                    }
                }

                // 游标卡尺毫米刻度线
                Canvas { ctx, size in
                    let totalTicks = 28
                    let step = size.width / CGFloat(totalTicks)
                    let tickColor = (colorScheme == .dark ? Color.white : Color.black).opacity(0.18)
                    for i in 0...totalTicks {
                        let x = CGFloat(i) * step
                        let h: CGFloat = (i % 4 == 0) ? 7 : 4
                        var p = Path()
                        p.move(to: CGPoint(x: x, y: size.height))
                        p.addLine(to: CGPoint(x: x, y: size.height - h))
                        ctx.stroke(p, with: .color(tickColor), lineWidth: 0.9)
                    }
                }
                .frame(height: 8)
                .padding(.horizontal, 4)
            }
            .padding(8)
            .background(BrushedMetalCardSurface(cornerRadius: AppTheme.cardRadius))
        }
    }

    // MARK: - 2. 当日同班搭子卡

    private var partnersCard: some View {
        let result = selectedPartnerResult
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: result.isSoloStation ? "person.fill" : "person.2.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accent)
                Text("同班搭子")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                if let me = mySelectedEntry {
                    Text("我的班次：\(me.rawShiftLabel)")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(AppTheme.textSecondary)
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
                        ForEach(result.partners) { partner in
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(partner.shiftType.badgeColor)
                                    .frame(width: 6, height: 6)
                                Text(partner.personName)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text(partner.rawShiftLabel)
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous).fill(AppTheme.raised))
                            .overlay(RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous).strokeBorder(AppTheme.hairline, lineWidth: 1))
                        }
                    }
                }
            }
        }
        .padding(14)
        .tactilePaperCard(cornerRadius: AppTheme.cardRadius)
    }

    // MARK: - 3. 筛选控件

    private var filterControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(selectedDateTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                Text("共 \(selectedDayEntries.filter { $0.shiftType.isWorking }.count) 人在岗")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppTheme.textMuted)
            }

            LiquidGlassBarContainer(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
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
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .liquidGlassControl(cornerRadius: AppTheme.controlRadius)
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
            HStack(spacing: 6) {
                if let shift {
                    Circle()
                        .fill(isSelected ? AppTheme.onAccent : shift.badgeColor)
                        .frame(width: 6, height: 6)
                }
                Text(title)
                    .font(.caption.weight(.medium))
            }
            .foregroundStyle(isSelected ? AppTheme.onAccent : AppTheme.textPrimary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .liquidGlassControl(
                cornerRadius: AppTheme.controlRadius,
                tintColor: isSelected ? AppTheme.accentFill : nil
            )
        }
        .buttonStyle(.tactileControl)
    }

    // MARK: - 4. 穿孔打卡纸分组名单

    private func categorySection(category: StaffCategory, entries: [ShiftEntry]) -> some View {
        let rawGroupEntries = allEntries.filter {
            $0.category == category && calendar.isDate($0.date, inSameDayAs: selectedDate)
        }
        let workingCount = rawGroupEntries.filter { $0.shiftType.isWorking }.count
        let isMyGroup = category == myCategory

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: category.systemImage)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.textMuted)
                    .frame(width: 16)
                Text(category.rawValue)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                if isMyGroup {
                    Text("本组")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(AppTheme.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous).fill(AppTheme.raised))
                }
                Spacer()
                Text("\(workingCount) 人上班")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppTheme.textMuted)
            }
            .padding(.horizontal, 4)

            VStack(spacing: 0) {
                // 打卡纸顶部微缩穿孔边
                HStack(spacing: 12) {
                    ForEach(0..<10, id: \.self) { _ in
                        Circle()
                            .fill(AppTheme.bg)
                            .frame(width: 5, height: 5)
                            .overlay(Circle().strokeBorder(AppTheme.hairline, lineWidth: 0.6))
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
                .padding(.bottom, 6)

                PerforatedTearLine(showsNotches: false, lineColor: AppTheme.hairline)

                if entries.isEmpty {
                    Text(rawGroupEntries.isEmpty ? "尚未导入该组本周排班" : "当日暂无符合筛选条件的在岗人员")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.textMuted)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 16)
                } else {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        staffRow(entry: entry)
                        if index < entries.count - 1 {
                            Divider()
                                .overlay(AppTheme.hairline)
                                .padding(.leading, 52)
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous))
            .tactilePaperCard(cornerRadius: AppTheme.cardRadius)
        }
    }

    private func staffRow(entry: ShiftEntry) -> some View {
        let isMe = isCurrentUser(entry)
        let isPartner = !isMe && matchedPartnerIDs.contains(entry.id)

        return Button {
            editingEntry = entry
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous)
                        .fill(isMe ? AppTheme.accentFill : AppTheme.raised)
                        .frame(width: 28, height: 28)
                    Text(String(entry.personName.prefix(1)))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isMe ? AppTheme.onAccent : AppTheme.textSecondary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(entry.personName)
                            .font(.subheadline.weight(isMe ? .bold : .medium))
                            .foregroundStyle(isMe ? AppTheme.accent : AppTheme.textPrimary)
                        if isMe {
                            Text("本人")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(AppTheme.onAccent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous).fill(AppTheme.accentFill))
                        } else if isPartner {
                            Text("搭子")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(AppTheme.accent)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous).fill(AppTheme.accent.opacity(0.12)))
                        }
                    }
                    Text(nextDaySummary(for: entry))
                        .font(.caption)
                        .foregroundStyle(isMe ? AppTheme.textSecondary : AppTheme.textMuted)
                }

                Spacer()

                ShiftBadge(shiftType: entry.shiftType, rawLabel: entry.rawShiftLabel)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .frame(minHeight: 48)
            .background(isMe ? AppTheme.accent.opacity(0.09) : Color.clear)
            .overlay(alignment: .leading) {
                if isMe {
                    Capsule()
                        .fill(AppTheme.accentFill)
                        .frame(width: 3.5)
                        .padding(.vertical, 6)
                        .padding(.leading, 2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.tactileCard)
    }

    // MARK: - 5. 月度班次统计 & 系统日历同步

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
