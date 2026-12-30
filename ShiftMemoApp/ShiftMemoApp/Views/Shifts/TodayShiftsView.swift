import SwiftUI
import SwiftData

/// 排班主界面：
/// 1. 周一为第一天、周日为最后一天的 7 天切换条
/// 2. Liquid Glass 悬浮筛选栏（仅控制层使用玻璃材质）
/// 3. 按【见习与第三方人员】【医院人员】【实习生】严格分组展示当日名单与次日班型，并对本人排班行进行高亮突出
/// 4. 右上角保留「导入与设置」入口
struct TodayShiftsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \ShiftEntry.date) private var allEntries: [ShiftEntry]

    @AppStorage("myStaffName") private var myStaffName: String = "林默"
    @AppStorage("myStaffCategory") private var myCategoryRaw: String = StaffCategory.thirdParty.rawValue

    @Binding var selectedDate: Date
    @State private var hideOffStaff: Bool = true
    @State private var selectedShiftFilter: ShiftType? = nil
    @State private var showingImportSheet: Bool = false
    @State private var editingEntry: ShiftEntry?
    @Namespace private var shiftStripNamespace

    private let calendar = Calendar.mondayFirst

    private var myCategory: StaffCategory {
        StaffCategory.resolve(myCategoryRaw)
    }

    private var today: Date { calendar.startOfDay(for: .now) }

    /// 严格从周一为第一天到周日为最后一天的本周 7 天
    private var weekDates: [Date] {
        calendar.mondayToSundayDates(for: selectedDate)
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

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 20) {
                    weekDateStrip

                    filterControls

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
                        .padding(.top, 24)
                    } else {
                        // 严格按照 见习与第三方人员 / 医院人员 / 实习生 分开显示
                        ForEach(StaffCategory.allCases.sorted(by: { $0.displayOrder < $1.displayOrder })) { category in
                            categorySection(category: category, entries: entries(for: category))
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(AppTheme.bg)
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
                QuickEditShiftSheet(entry: entry)
            }
            .sensoryFeedback(.selection, trigger: selectedDate)
            .sensoryFeedback(.selection, trigger: selectedShiftFilter)
            .sensoryFeedback(.impact(weight: .light), trigger: hideOffStaff)
        }
    }

    // MARK: - Subviews

    private var weekDateStrip: some View {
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
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.textSecondary)
                        .frame(width: 40, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.tactileControl)

                Spacer()

                Text(weekRangeTitle)
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(AppTheme.textSecondary)
                    .contentTransition(.numericText())

                if calendar.startOfMondayWeek(for: selectedDate) != calendar.startOfMondayWeek(for: today) {
                    Button("回本周") {
                        withAnimation(AppMotion.responsive(AppMotion.selection, reduceMotion: reduceMotion)) {
                            selectedDate = today
                        }
                    }
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(AppTheme.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous)
                            .fill(AppTheme.raised)
                    )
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
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.textSecondary)
                        .frame(width: 40, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.tactileControl)
            }

            HStack(spacing: 8) {
                ForEach(Array(weekDates.enumerated()), id: \.offset) { _, date in
                    let isSelected = calendar.isDate(date, inSameDayAs: selectedDate)
                    let isToday = calendar.isDateInToday(date)
                    let myShift = findMyEntry(on: date)?.shiftType

                    Button {
                        withAnimation(AppMotion.responsive(AppMotion.selection, reduceMotion: reduceMotion)) {
                            selectedDate = date
                        }
                    } label: {
                        VStack(spacing: 4) {
                            Text(isToday ? "今天" : weekdaySymbol(date))
                                .font(.caption2)
                                .foregroundStyle(isSelected ? AppTheme.onAccent.opacity(0.85) : AppTheme.textMuted)

                            Text("\(calendar.component(.day, from: date))")
                                .font(.callout.weight(.medium).monospacedDigit())
                                .foregroundStyle(isSelected ? AppTheme.onAccent : AppTheme.textPrimary)
                                .contentTransition(.numericText())

                            ZStack {
                                if isSelected && myShift != nil {
                                    Circle()
                                        .fill(Color.white.opacity(0.92))
                                        .frame(width: 10, height: 10)
                                }
                                Circle()
                                    .fill(myShift?.badgeColor ?? .clear)
                                    .frame(width: 6, height: 6)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 64)
                        .background {
                            if isSelected {
                                if reduceMotion {
                                    RoundedRectangle(cornerRadius: AppTheme.innerCardRadius, style: .continuous)
                                        .fill(AppTheme.accentFill)
                                } else {
                                    RoundedRectangle(cornerRadius: AppTheme.innerCardRadius, style: .continuous)
                                        .fill(AppTheme.accentFill)
                                        .matchedGeometryEffect(id: "selectedDayPill", in: shiftStripNamespace)
                                }
                            } else {
                                RoundedRectangle(cornerRadius: AppTheme.innerCardRadius, style: .continuous)
                                    .fill(AppTheme.card)
                            }
                        }
                        .overlay(
                            RoundedRectangle(cornerRadius: AppTheme.innerCardRadius, style: .continuous)
                                .strokeBorder(isSelected ? Color.clear : AppTheme.hairline, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.tactileControl)
                }
            }
        }
    }

    private var weekRangeTitle: String {
        guard let first = weekDates.first, let last = weekDates.last else { return "" }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.dateFormat = "M月d日"
        return "周一 \(fmt.string(from: first)) — 周日 \(fmt.string(from: last))"
    }

    private var filterControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(selectedDateTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .contentTransition(.numericText())
                Spacer()
                Text("共 \(selectedDayEntries.filter { $0.shiftType.isWorking }.count) 人在岗")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppTheme.textMuted)
                    .contentTransition(.numericText())
            }

            // 控制层使用 Liquid Glass 容器承载筛选按钮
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
                        .background(
                            RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous)
                                .fill(AppTheme.raised)
                        )
                }
                Spacer()
                Text("\(workingCount) 人上班")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppTheme.textMuted)
                    .contentTransition(.numericText())
            }
            .padding(.horizontal, 4)

            VStack(spacing: 0) {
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
            .solidCardSurface(cornerRadius: AppTheme.cardRadius)
        }
    }

    private func staffRow(entry: ShiftEntry) -> some View {
        let isMe = isCurrentUser(entry)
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
                                .padding(.vertical, 2)
                                .background(
                                    RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous)
                                        .fill(AppTheme.accentFill)
                                )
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
            .padding(.vertical, 12)
            .frame(minHeight: 48)
            .background(isMe ? AppTheme.accent.opacity(0.11) : Color.clear)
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

    // MARK: - Helpers

    private func findMyEntry(on date: Date) -> ShiftEntry? {
        allEntries.first {
            calendar.isDate($0.date, inSameDayAs: date) && isCurrentUser($0)
        }
    }

    private func isCurrentUser(_ entry: ShiftEntry) -> Bool {
        let target = myStaffName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return false }
        return entry.personName == target || entry.personName.contains(target)
    }

    private func entries(for category: StaffCategory) -> [ShiftEntry] {
        selectedDayEntries
            .filter { $0.category == category }
            .sorted { lhs, rhs in
                // 本人优先置顶，其次按 早→中→夜→休 排序，再按姓名
                let lhsMe = isCurrentUser(lhs)
                let rhsMe = isCurrentUser(rhs)
                if lhsMe != rhsMe { return lhsMe }
                if lhs.shiftType.sortRank != rhs.shiftType.sortRank {
                    return lhs.shiftType.sortRank < rhs.shiftType.sortRank
                }
                return lhs.personName < rhs.personName
            }
    }

    /// 同一人员在所选日期次日的班次概要，如“次日：中1 · 中班”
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
                        Text(entry.personName)
                            .font(.headline)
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
                        Text("归类结果")
                            .foregroundStyle(AppTheme.textSecondary)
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
                                .background(
                                    RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous)
                                        .fill(selected ? AppTheme.accentFill : AppTheme.raised)
                                )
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
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                inputText = entry.rawShiftLabel
            }
            .sensoryFeedback(.selection, trigger: inputText)
        }
        .presentationDetents([.medium])
    }
}
