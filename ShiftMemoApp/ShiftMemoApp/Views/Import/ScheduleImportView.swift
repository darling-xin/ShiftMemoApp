import SwiftUI
import SwiftData
import PhotosUI
#if canImport(UIKit)
import UIKit
#endif

/// 每周三张排班表导入中心（图片 OCR + 表格文本粘贴）与个人身份配置
struct ScheduleImportView: View {
    var isModal: Bool = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var allEntries: [ShiftEntry]
    @Query(sort: \WeeklyImportBatch.importedAt, order: .reverse) private var batches: [WeeklyImportBatch]

    @AppStorage("myStaffName") private var myStaffName: String = "林默"
    @AppStorage("myStaffCategory") private var myCategoryRaw: String = StaffCategory.thirdParty.rawValue

    private enum PendingDeleteScope: Equatable {
        case selectedWeek
        case all
    }

    @State private var selectedCategory: StaffCategory = .thirdParty
    @State private var weekStartDate: Date = Self.defaultWeekStart()
    @State private var rawTableText: String = ""
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var parsedDrafts: [ParsedShiftDraft] = []
    @State private var isRecognizing: Bool = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var pendingDeleteScope: PendingDeleteScope? = nil
    @State private var saveSuccessTrigger: Int = 0
    @State private var deleteFeedbackTrigger: Int = 0
    @State private var showRawTextEditor: Bool = false
    @State private var customShiftEditIndex: Int? = nil
    @State private var customShiftText: String = ""

    private let calendar = Calendar.mondayFirst

    var body: some View {
        Form {
            if !isModal {
                Section("外观与主题配色") {
                    ThemePaletteSelectorContent()
                        .padding(.vertical, 4)
                }
            }

            myIdentitySection
            weeklyThreeSheetsOverview
            importWorkspaceSection

            if !parsedDrafts.isEmpty {
                previewDraftsSection
            }

            scheduleDataManagementSection
        }
        .navigationTitle("三表导入与设置")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isModal {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }

            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(role: .destructive) {
                        pendingDeleteScope = .selectedWeek
                    } label: {
                        Label(selectedWeekActionTitle, systemImage: "calendar.badge.minus")
                    }
                    .disabled(selectedWeekEntries.isEmpty)

                    Button(role: .destructive) {
                        pendingDeleteScope = .all
                    } label: {
                        Label("删除全部排班数据", systemImage: "trash")
                    }
                    .disabled(allEntries.isEmpty)
                } label: {
                    Label("清理排班", systemImage: "trash")
                }
                .disabled(allEntries.isEmpty)
            }
        }
        .onAppear {
            myCategoryRaw = StaffCategory.resolve(myCategoryRaw).rawValue
        }
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task { await handlePickedPhoto(newItem) }
        }
        .alert("导入失败", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("确定", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .confirmationDialog(
            deleteConfirmationTitle,
            isPresented: Binding(
                get: { pendingDeleteScope != nil },
                set: { if !$0 { pendingDeleteScope = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let scope = pendingDeleteScope {
                switch scope {
                case .selectedWeek:
                    Button("删除该周全部 \(selectedWeekEntries.count) 条排班", role: .destructive) {
                        deleteSelectedWeekSchedules()
                        pendingDeleteScope = nil
                    }
                case .all:
                    Button("清空全部 \(allEntries.count) 条排班", role: .destructive) {
                        deleteAllSchedules()
                        pendingDeleteScope = nil
                    }
                }
                Button("取消", role: .cancel) {
                    pendingDeleteScope = nil
                }
            }
        } message: {
            if let scope = pendingDeleteScope {
                switch scope {
                case .selectedWeek:
                    Text("将删除 \(selectedWeekRangeText) 全部 3 个分组共 \(selectedWeekEntries.count) 条排班记录，删除后无法恢复。")
                case .all:
                    Text("将清空本地所有周共 \(allEntries.count) 条排班记录与导入批次，订阅倒数和心愿清单不受影响，删除后无法恢复。")
                }
            }
        }
        .sensoryFeedback(.success, trigger: saveSuccessTrigger)
        .sensoryFeedback(.warning, trigger: deleteFeedbackTrigger)
        .sensoryFeedback(.selection, trigger: selectedCategory)
        .alert(
            "自定义班次",
            isPresented: Binding(
                get: { customShiftEditIndex != nil },
                set: { if !$0 { customShiftEditIndex = nil } }
            )
        ) {
            TextField("如：正1+夜辅 / 产假50 / 培训", text: $customShiftText)
            Button("取消", role: .cancel) {
                customShiftEditIndex = nil
            }
            Button("保存") {
                if let idx = customShiftEditIndex, parsedDrafts.indices.contains(idx) {
                    let (newType, newLabel) = ShiftType.parse(from: customShiftText)
                    parsedDrafts[idx].shiftType = newType
                    parsedDrafts[idx].rawShiftLabel = newLabel
                }
                customShiftEditIndex = nil
            }
        } message: {
            Text("输入任意班次文案，系统会自动识别所属班型大类。")
        }
    }

    // MARK: - Sections

    private var myIdentitySection: some View {
        Section {
            HStack {
                Text("我的姓名")
                Spacer()
                TextField("需与排班表一致", text: $myStaffName)
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(AppTheme.accent)
            }

            Picker("我所属分组", selection: $myCategoryRaw) {
                ForEach(StaffCategory.allCases) { category in
                    Label(category.rawValue, systemImage: category.systemImage)
                        .tag(category.rawValue)
                }
            }
        } header: {
            Text("个人身份绑定")
        } footer: {
            Text("绑定后，首页会自动展示“我”今日与明日班次，并在排班页列表中高亮突出。")
        }
    }

    private var weeklyThreeSheetsOverview: some View {
        Section("本周三张排班表状态") {
            DatePicker("本周周一日期", selection: $weekStartDate, displayedComponents: .date)
                .onChange(of: weekStartDate) { _, newValue in
                    let aligned = calendar.startOfMondayWeek(for: newValue)
                    if aligned != newValue { weekStartDate = aligned }
                }

            ForEach(StaffCategory.allCases.sorted(by: { $0.displayOrder < $1.displayOrder })) { category in
                let count = countEntriesForWeek(category: category)
                HStack {
                    Label(category.rawValue, systemImage: category.systemImage)
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    if count > 0 {
                        Text("已导入 \(count) 条")
                            .font(.caption.weight(.medium).monospacedDigit())
                            .foregroundStyle(AppTheme.positive)
                    } else {
                        Text("待导入")
                            .font(.caption)
                            .foregroundStyle(AppTheme.warning)
                    }
                    if selectedCategory == category {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(AppTheme.accent)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    selectedCategory = category
                }
            }
        }
    }

    private var importWorkspaceSection: some View {
        Section {
            Picker("当前导入表类型", selection: $selectedCategory) {
                ForEach(StaffCategory.allCases) { category in
                    Text(category.shortTitle).tag(category)
                }
            }
            .pickerStyle(.segmented)

            PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                HStack {
                    Label("从相册选择排班表截图 (OCR 识别)", systemImage: "photo.on.rectangle")
                    Spacer()
                    if isRecognizing {
                        HStack(spacing: 6) {
                            ProgressView()
                            Text("正在逐格精准识别...")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textMuted)
                        }
                    }
                }
            }
            .disabled(isRecognizing)

            #if canImport(UIKit)
            Button {
                pasteAndParseFromClipboard()
            } label: {
                Label("从剪贴板粘贴并解析", systemImage: "doc.on.clipboard")
            }
            #endif

            if let statusMessage {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                    Text(statusMessage)
                }
                .font(.caption)
                .foregroundStyle(AppTheme.positive)
            }

            DisclosureGroup("手动粘贴文本 / 查看识别原稿", isExpanded: $showRawTextEditor) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Excel / 微信表格文本")
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Button("填入\(selectedCategory.shortTitle)示例") {
                            rawTableText = sampleText(for: selectedCategory)
                            showRawTextEditor = true
                            parseCurrentText()
                        }
                        .font(.caption)
                    }

                    TextEditor(text: $rawTableText)
                        .font(.caption.monospaced())
                        .frame(minHeight: 112)
                        .padding(8)
                        .background(
                            RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous)
                                .fill(AppTheme.raised)
                        )

                    Button("解析表格文本") {
                        parseCurrentText()
                    }
                    .liquidGlassProminentAction()
                    .disabled(rawTableText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.top, 4)
            }
        } header: {
            Text("导入第 \(selectedCategory.displayOrder + 1) 张表：\(selectedCategory.rawValue)")
        } footer: {
            Text("支持“姓名, 周一, 周二...”或带日期表头（如 2026.12.28 / 12/7），自动识别归类：含“正”/“早”/摆药-艾办/调配/加药-住院/01机-住院→早班，中1~3/中班→中班，夜/下/夜辅→夜班，含“休”“假”→休息。")
        }
    }

    private let previewCorrectionCodes: [String] = [
        "正1", "正2", "正3", "正", "正1+夜辅", "正2+夜辅", "正3+夜辅",
        "正-分处方", "早八点半", "调配", "摆药-艾办", "摆药-艾办+夜辅", "加药-住院", "01机-住院",
        "中1", "中2", "中3", "中班",
        "夜", "夜辅", "下",
        "休", "补休", "培训", "请假"
    ]

    private var previewPersonNames: [String] {
        var seen = Set<String>()
        var ordered: [String] = []
        for draft in parsedDrafts {
            if seen.insert(draft.personName).inserted {
                ordered.append(draft.personName)
            }
        }
        return ordered
    }

    private var previewDates: [Date] {
        Array(Set(parsedDrafts.map { calendar.startOfDay(for: $0.date) })).sorted()
    }

    private func draftIndex(personName: String, date: Date) -> Int? {
        parsedDrafts.firstIndex {
            $0.personName == personName && calendar.isDate($0.date, inSameDayAs: date)
        }
    }

    private func weekdayShortLabel(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.dateFormat = "E"
        return fmt.string(from: date)
    }

    private func monthDayLabel(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.dateFormat = "M/d"
        return fmt.string(from: date)
    }

    private var previewDraftsSection: some View {
        let persons = previewPersonNames
        let dates = previewDates

        return Section {
            ScrollView(.horizontal, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 0) {
                    // 表头行：姓名 + 日期列
                    HStack(spacing: 6) {
                        Text("姓名")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.textSecondary)
                            .frame(width: 92, alignment: .leading)

                        ForEach(dates, id: \.self) { date in
                            VStack(spacing: 1) {
                                Text(weekdayShortLabel(date))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text(monthDayLabel(date))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(AppTheme.textMuted)
                            }
                            .frame(width: 108)
                        }
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 8)
                    .background(AppTheme.raised)

                    Divider()
                        .overlay(AppTheme.hairline)

                    // 人员与每日班次二维矩阵
                    ForEach(Array(persons.enumerated()), id: \.element) { rowIdx, personName in
                        let isMe = !myStaffName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            && (personName == myStaffName || personName.contains(myStaffName))

                        HStack(spacing: 6) {
                            Text(personName)
                                .font(.caption.weight(isMe ? .bold : .medium))
                                .foregroundStyle(isMe ? AppTheme.accent : AppTheme.textPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                                .frame(width: 92, alignment: .leading)

                            ForEach(dates, id: \.self) { date in
                                if let idx = draftIndex(personName: personName, date: date) {
                                    let draft = parsedDrafts[idx]
                                    Menu {
                                        ForEach(previewCorrectionCodes, id: \.self) { code in
                                            Button(code) {
                                                let (newType, newLabel) = ShiftType.parse(from: code)
                                                parsedDrafts[idx].shiftType = newType
                                                parsedDrafts[idx].rawShiftLabel = newLabel
                                            }
                                        }
                                        Divider()
                                        Button {
                                            customShiftText = draft.rawShiftLabel
                                            customShiftEditIndex = idx
                                        } label: {
                                            Label("自定义班次...", systemImage: "pencil")
                                        }
                                    } label: {
                                        ShiftBadge(
                                            shiftType: draft.shiftType,
                                            rawLabel: draft.rawShiftLabel,
                                            compact: true,
                                            hideCategoryLabel: true
                                        )
                                        .frame(width: 108)
                                    }
                                    .buttonStyle(.plain)
                                } else {
                                    Text("-")
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textMuted)
                                        .frame(width: 108)
                                }
                            }
                        }
                        .padding(.vertical, 8)
                        .padding(.horizontal, 8)
                        .background(isMe ? AppTheme.accent.opacity(0.08) : Color.clear)

                        if rowIdx < persons.count - 1 {
                            Divider()
                                .overlay(AppTheme.hairline)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: AppTheme.innerCardRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: AppTheme.innerCardRadius, style: .continuous)
                        .strokeBorder(AppTheme.hairline, lineWidth: 1)
                )
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))

            Button {
                commitDrafts()
            } label: {
                Label("确认保存到【\(selectedCategory.rawValue)】", systemImage: "checkmark.circle")
                    .frame(maxWidth: .infinity)
            }
            .liquidGlassProminentAction()
        } header: {
            Text("解析预览（共 \(persons.count) 人 · \(parsedDrafts.count) 条 · 点任意格可微调）")
        } footer: {
            Text("表格已按二维列对齐解析；左右滑动核对每天班次，点击任意班次标签即可微调。")
        }
    }

    private var scheduleDataManagementSection: some View {
        Section {
            Button(role: .destructive) {
                pendingDeleteScope = .selectedWeek
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Label(selectedWeekActionTitle, systemImage: "calendar.badge.minus")
                            .foregroundStyle(selectedWeekEntries.isEmpty ? AppTheme.textMuted : AppTheme.danger)
                        Text(selectedWeekRangeText)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(AppTheme.textMuted)
                    }
                    Spacer()
                    Text("共 \(selectedWeekEntries.count) 条")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(AppTheme.textMuted)
                }
            }
            .disabled(selectedWeekEntries.isEmpty)

            Button(role: .destructive) {
                pendingDeleteScope = .all
            } label: {
                HStack(spacing: 12) {
                    Label("删除全部排班数据", systemImage: "trash")
                        .foregroundStyle(allEntries.isEmpty ? AppTheme.textMuted : AppTheme.danger)
                    Spacer()
                    Text("共 \(allEntries.count) 条")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(AppTheme.textMuted)
                }
            }
            .disabled(allEntries.isEmpty)
        } header: {
            Text("排班数据管理")
        } footer: {
            Text("仅清空排班表与导入批次记录，不会影响订阅倒数、心愿清单等其他数据。")
        }
    }

    // MARK: - Week Range & Deletion Helpers

    private var normalizedWeekStart: Date {
        calendar.startOfMondayWeek(for: weekStartDate)
    }

    private var selectedWeekEnd: Date {
        calendar.date(byAdding: .day, value: 7, to: normalizedWeekStart) ?? normalizedWeekStart
    }

    private var isSelectedWeekCurrentWeek: Bool {
        calendar.isDate(normalizedWeekStart, inSameDayAs: calendar.startOfMondayWeek(for: .now))
    }

    private var selectedWeekEntries: [ShiftEntry] {
        allEntries.filter { $0.date >= normalizedWeekStart && $0.date < selectedWeekEnd }
    }

    private var selectedWeekBatches: [WeeklyImportBatch] {
        batches.filter { $0.weekStartDate >= normalizedWeekStart && $0.weekStartDate < selectedWeekEnd }
    }

    private var selectedWeekRangeText: String {
        let start = normalizedWeekStart
        let end = calendar.date(byAdding: .day, value: 6, to: start) ?? start
        let m1 = calendar.component(.month, from: start)
        let d1 = calendar.component(.day, from: start)
        let m2 = calendar.component(.month, from: end)
        let d2 = calendar.component(.day, from: end)
        return "\(m1)月\(d1)日—\(m2)月\(d2)日"
    }

    private var selectedWeekActionTitle: String {
        isSelectedWeekCurrentWeek ? "删除本周排班数据" : "删除所选周排班数据"
    }

    private var deleteConfirmationTitle: String {
        switch pendingDeleteScope {
        case .selectedWeek:
            return "删除\(isSelectedWeekCurrentWeek ? "本周" : "所选周")排班数据"
        case .all:
            return "删除全部排班数据"
        case nil:
            return ""
        }
    }

    // MARK: - Actions

    private func handlePickedPhoto(_ item: PhotosPickerItem) async {
        isRecognizing = true
        statusMessage = nil
        defer { isRecognizing = false }

        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                throw ScheduleParseError.imageDecodingFailed
            }
            #if canImport(UIKit) && canImport(Vision)
            guard let image = UIImage(data: data) else {
                throw ScheduleParseError.imageDecodingFailed
            }
            let result = try await ScheduleParserService.parseImage(
                image,
                category: selectedCategory,
                weekStartDate: weekStartDate
            )
            if let detectedStart = result.detectedWeekStart {
                weekStartDate = detectedStart
            }
            rawTableText = result.rawRecognizedTable
            parsedDrafts = result.drafts
            if result.drafts.isEmpty {
                errorMessage = ScheduleParseError.noRecognizedRows.localizedDescription
            } else {
                statusMessage = "\(result.recognitionMethod) · \(result.personCount) 人共 \(result.drafts.count) 条"
            }
            #else
            throw ScheduleParseError.visionUnavailable
            #endif
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func parseCurrentText() {
        let drafts = ScheduleParserService.parseTableText(
            rawTableText,
            category: selectedCategory,
            weekStartDate: weekStartDate
        )
        parsedDrafts = drafts
        if drafts.isEmpty {
            errorMessage = ScheduleParseError.noRecognizedRows.localizedDescription
        } else {
            let persons = Set(drafts.map(\.personName)).count
            statusMessage = "成功解析 \(persons) 人共 \(drafts.count) 条"
        }
    }

    #if canImport(UIKit)
    private func pasteAndParseFromClipboard() {
        guard let pasted = UIPasteboard.general.string,
              !pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "剪贴板中暂无文本，请先从微信或表格复制排班内容。"
            return
        }
        rawTableText = pasted
        parseCurrentText()
    }
    #endif

    private func commitDrafts() {
        let batchId = UUID()
        let start = calendar.startOfMondayWeek(for: weekStartDate)
        let end = calendar.date(byAdding: .day, value: 7, to: start) ?? start

        // 覆盖同一周、同一分组的旧排班，防止重复
        for existing in allEntries where existing.category == selectedCategory && existing.date >= start && existing.date < end {
            modelContext.delete(existing)
        }

        for draft in parsedDrafts {
            let entry = ShiftEntry(
                date: draft.date,
                personName: draft.personName,
                category: draft.category,
                shiftType: draft.shiftType,
                rawShiftLabel: draft.rawShiftLabel,
                batchId: batchId
            )
            modelContext.insert(entry)
        }

        let batch = WeeklyImportBatch(
            id: batchId,
            weekStartDate: start,
            category: selectedCategory,
            sourceDescription: "文本/OCR导入",
            entryCount: parsedDrafts.count
        )
        modelContext.insert(batch)
        SampleDataSeeder.markSchedulesSeededOrManaged()
        try? modelContext.save()

        statusMessage = "已保存 \(selectedCategory.rawValue) 共 \(parsedDrafts.count) 条排班"
        parsedDrafts = []
        rawTableText = ""
        saveSuccessTrigger += 1

        if isModal {
            dismiss()
        }
    }

    private func deleteSelectedWeekSchedules() {
        let deletedCount = selectedWeekEntries.count
        for entry in selectedWeekEntries {
            modelContext.delete(entry)
        }
        for batch in selectedWeekBatches {
            modelContext.delete(batch)
        }
        SampleDataSeeder.markSchedulesSeededOrManaged()
        try? modelContext.save()
        deleteFeedbackTrigger += 1
        statusMessage = "已删除\(isSelectedWeekCurrentWeek ? "本周" : "所选周")共 \(deletedCount) 条排班"
    }

    private func deleteAllSchedules() {
        let deletedCount = allEntries.count
        for entry in allEntries {
            modelContext.delete(entry)
        }
        for batch in batches {
            modelContext.delete(batch)
        }
        SampleDataSeeder.markSchedulesSeededOrManaged()
        try? modelContext.save()
        deleteFeedbackTrigger += 1
        statusMessage = "已清空全部 \(deletedCount) 条排班数据"
    }

    private func countEntriesForWeek(category: StaffCategory) -> Int {
        let start = normalizedWeekStart
        let end = selectedWeekEnd
        return allEntries.filter {
            $0.category == category && $0.date >= start && $0.date < end
        }.count
    }

    private func sampleText(for category: StaffCategory) -> String {
        switch category {
        case .thirdParty:
            return """
            姓名, 周一, 周二, 周三, 周四, 周五, 周六, 周日
            \(myStaffName), 正1, 调配, 中1, 休, 夜辅1, 下, 摆药-艾办
            陈浩, 中2, 夜, 下, 加药-住院, 正2, 中3, 调休
            周雅婷, 夜辅2, 下, 01机-住院, 正3, 中2, 休, 正
            """
        case .hospital:
            return """
            姓名, 周一, 周二, 周三, 周四, 周五, 周六, 周日
            王主任, 正, 正, 正, 正, 正, 休, 休
            张药师, 中1, 01机-住院, 夜, 下, 正3, 中2, 休
            刘药师, 夜, 下, 中3, 夜辅, 下, 正2, 正1
            """
        case .intern:
            return """
            姓名, 周一, 周二, 周三, 周四, 周五, 周六, 周日
            实习生-小陈, 正1, 调配, 01机-住院, 休, 中1, 正2, 休
            实习生-许诺, 中2, 中3, 请假, 加药-住院, 摆药-艾办, 中1, 休
            """
        }
    }

    private static func defaultWeekStart() -> Date {
        Calendar.mondayFirst.startOfMondayWeek(for: .now)
    }
}
