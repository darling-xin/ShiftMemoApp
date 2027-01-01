import SwiftUI
import SwiftData
import PhotosUI
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif

/// 每周三张排班表导入中心（OCR + 剪贴板图片/文本 + 黄点异常自检）与系统设置（睡前通知 / JSON 备份恢复 / DeepSeek API / 日历同步）
struct ScheduleImportView: View {
    var isModal: Bool = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var allEntries: [ShiftEntry]
    @Query(sort: \WeeklyImportBatch.importedAt, order: .reverse) private var batches: [WeeklyImportBatch]
    @Query(sort: \CountdownEvent.targetDate) private var countdowns: [CountdownEvent]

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

    // 睡前通知
    @State private var bedtimeEnabled: Bool = ReminderScheduler.isBedtimeReminderEnabled
    @State private var bedtimeTime: Date = Self.makeTimeDate(hour: ReminderScheduler.bedtimeHour, minute: ReminderScheduler.bedtimeMinute)

    // JSON 备份与恢复
    @State private var backupDocument = KyleDeskBackupDocument()
    @State private var showingBackupExporter: Bool = false
    @State private var showingBackupImporter: Bool = false
    @State private var pendingRestoreData: Data? = nil
    @State private var showingRestoreModeDialog: Bool = false
    @State private var backupFeedbackMessage: String?

    // DeepSeek API Key (Keychain)
    @State private var deepSeekKeyInput: String = ""
    @State private var deepSeekStatusText: String = DeepSeekKeychainStore.hasAPIKey ? "已配置（保存在系统 Keychain）" : "未配置（仍可使用免费公开片库/Steam）"
    @State private var isTestingDeepSeek: Bool = false

    // 日历同步
    @State private var isSyncingCalendar: Bool = false

    private let calendar = Calendar.mondayFirst

    private var draftAnomalies: [UUID: String] {
        ShiftInsightsService.detectAnomalies(in: parsedDrafts)
    }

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

            bedtimeReminderSection
            backupRestoreSection
            deepSeekSettingsSection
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
            if deepSeekKeyInput.isEmpty, let existing = DeepSeekKeychainStore.loadAPIKey() {
                deepSeekKeyInput = existing
            }
        }
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task { await handlePickedPhoto(newItem) }
        }
        .fileExporter(
            isPresented: $showingBackupExporter,
            document: backupDocument,
            contentType: .json,
            defaultFilename: "KyleDesk-Backup-\(Self.filenameDateStamp()).json"
        ) { result in
            switch result {
            case .success:
                backupFeedbackMessage = "备份 JSON 已导出"
            case .failure(let err):
                errorMessage = "导出失败：\(err.localizedDescription)"
            }
        }
        .fileImporter(
            isPresented: $showingBackupImporter,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                let didStart = url.startAccessingSecurityScopedResource()
                defer { if didStart { url.stopAccessingSecurityScopedResource() } }
                do {
                    pendingRestoreData = try Data(contentsOf: url)
                    showingRestoreModeDialog = true
                } catch {
                    errorMessage = "读取备份文件失败：\(error.localizedDescription)"
                }
            case .failure(let err):
                errorMessage = "选择备份文件失败：\(err.localizedDescription)"
            }
        }
        .confirmationDialog("选择恢复方式", isPresented: $showingRestoreModeDialog, titleVisibility: .visible) {
            Button("合并恢复（保留现有数据，按 ID 去重）") {
                applyBackupRestore(mode: .merge)
            }
            Button("覆盖恢复（清空后还原备份）", role: .destructive) {
                applyBackupRestore(mode: .replaceAll)
            }
            Button("取消", role: .cancel) {
                pendingRestoreData = nil
            }
        } message: {
            Text("JSON 备份包含排班、影游备忘、订阅、倒计时、心愿商品、旅行清单及主题与布局偏好。")
        }
        .alert("操作提示", isPresented: Binding(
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
                Button("取消", role: .cancel) { pendingDeleteScope = nil }
            }
        } message: {
            if let scope = pendingDeleteScope {
                switch scope {
                case .selectedWeek:
                    Text("将删除 \(selectedWeekRangeText) 全部 3 个分组共 \(selectedWeekEntries.count) 条排班记录，删除后无法恢复。")
                case .all:
                    Text("将清空本地所有周共 \(allEntries.count) 条排班记录与导入批次，订阅倒数和心愿清单不受影响。")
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
            Button("取消", role: .cancel) { customShiftEditIndex = nil }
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
            Text("绑定后，首页挂绳工牌自动展示今日与明日班次，并用于同班搭子匹配与月度统计。")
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
                .onTapGesture { selectedCategory = category }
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
                            Text("逐格识别中")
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
                Label("从剪贴板粘贴图片或文本并解析", systemImage: "doc.on.clipboard")
            }
            .disabled(isRecognizing)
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
                        .background(RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous).fill(AppTheme.raised))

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
            Text("支持“姓名, 周一, 周二...”或带日期表头；剪贴板支持直接粘贴排班截图或文字。")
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
        for draft in parsedDrafts where seen.insert(draft.personName).inserted {
            ordered.append(draft.personName)
        }
        return ordered
    }

    private var previewDates: [Date] {
        Array(Set(parsedDrafts.map { calendar.startOfDay(for: $0.date) })).sorted()
    }

    private func draftIndex(personName: String, date: Date) -> Int? {
        parsedDrafts.firstIndex { $0.personName == personName && calendar.isDate($0.date, inSameDayAs: date) }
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
        let anomalies = draftAnomalies

        return Section {
            if !anomalies.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Circle()
                        .fill(AppTheme.warning)
                        .frame(width: 8, height: 8)
                        .padding(.top, 5)
                    Text("黄点自检发现 \(anomalies.count) 处疑似异常班次（如夜班次日未接「下」或未识别班型），点对应单元格即可查看原因并修正。")
                        .font(.caption)
                        .foregroundStyle(AppTheme.warning)
                }
            }

            ScrollView(.horizontal, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 0) {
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

                    Divider().overlay(AppTheme.hairline)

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
                                    let anomalyMsg = anomalies[draft.id]
                                    Menu {
                                        if let anomalyMsg {
                                            Section("异常提示") {
                                                Text(anomalyMsg)
                                            }
                                        }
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
                                        ZStack(alignment: .topTrailing) {
                                            ShiftBadge(
                                                shiftType: draft.shiftType,
                                                rawLabel: draft.rawShiftLabel,
                                                compact: true,
                                                hideCategoryLabel: true
                                            )
                                            .frame(width: 108)

                                            if anomalyMsg != nil {
                                                Circle()
                                                    .fill(Color(red: 0.96, green: 0.62, blue: 0.04))
                                                    .frame(width: 8, height: 8)
                                                    .overlay(Circle().strokeBorder(Color.white, lineWidth: 1))
                                                    .offset(x: -4, y: -3)
                                            }
                                        }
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
                            Divider().overlay(AppTheme.hairline)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: AppTheme.innerCardRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: AppTheme.innerCardRadius, style: .continuous).strokeBorder(AppTheme.hairline, lineWidth: 1))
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
            Text("解析预览（\(persons.count) 人 · \(parsedDrafts.count) 条 · 异常 \(anomalies.count) 处）")
        } footer: {
            Text("表格已按二维列对齐解析；黄点代表疑似异常班次，点任意格即可微调。")
        }
    }

    // MARK: - 睡前通知 & 日历同步

    private var bedtimeReminderSection: some View {
        Section {
            Toggle("睡前推送明日班次与穿衣建议", isOn: $bedtimeEnabled)
                .onChange(of: bedtimeEnabled) { _, enabled in
                    ReminderScheduler.isBedtimeReminderEnabled = enabled
                    Task {
                        await ReminderScheduler.requestAuthorization()
                        rescheduleShiftNotifications()
                    }
                }

            if bedtimeEnabled {
                DatePicker("提醒时间", selection: $bedtimeTime, displayedComponents: .hourAndMinute)
                    .onChange(of: bedtimeTime) { _, newTime in
                        let comps = Calendar.current.dateComponents([.hour, .minute], from: newTime)
                        ReminderScheduler.bedtimeHour = comps.hour ?? 21
                        ReminderScheduler.bedtimeMinute = comps.minute ?? 30
                        rescheduleShiftNotifications()
                    }
            }

            Button {
                syncShiftsToCalendar()
            } label: {
                HStack {
                    Label("一键同步排班到系统日历", systemImage: "calendar.badge.plus")
                    Spacer()
                    if isSyncingCalendar { ProgressView().controlSize(.small) }
                }
            }
            .disabled(isSyncingCalendar)
        } header: {
            Text("提醒与系统日历")
        } footer: {
            Text("睡前通知包含次日班型、同班搭子与明日天气穿衣建议；日历会写入独立的「KyleDesk 排班」日历。")
        }
    }

    // MARK: - 一键 JSON 备份与恢复

    private var backupRestoreSection: some View {
        Section {
            Button {
                prepareJSONExport()
            } label: {
                Label("导出全部数据备份 (JSON)", systemImage: "square.and.arrow.up")
            }

            Button {
                showingBackupImporter = true
            } label: {
                Label("从 JSON 备份恢复", systemImage: "square.and.arrow.down")
            }

            if let backupFeedbackMessage {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                    Text(backupFeedbackMessage)
                }
                .font(.caption)
                .foregroundStyle(AppTheme.positive)
            }
        } header: {
            Text("一键 JSON 备份与恢复")
        } footer: {
            Text("涵盖排班、影游备忘、订阅、倒计时、想买清单、旅行心愿与桌面布局/主题偏好（不含 DeepSeek API 密钥）。")
        }
    }

    // MARK: - 影游 AI 增强 (DeepSeek Keychain)

    private var deepSeekSettingsSection: some View {
        Section {
            SecureField("输入 DeepSeek API Key (sk-...)", text: $deepSeekKeyInput)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)

            HStack(spacing: 12) {
                Button("保存密钥") {
                    if DeepSeekKeychainStore.saveAPIKey(deepSeekKeyInput) {
                        deepSeekStatusText = "已安全保存至系统 Keychain"
                    } else {
                        deepSeekStatusText = "已清空密钥"
                    }
                }
                .foregroundStyle(AppTheme.accent)

                Button {
                    testDeepSeek()
                } label: {
                    HStack(spacing: 4) {
                        if isTestingDeepSeek { ProgressView().controlSize(.small) }
                        Text("测试连接")
                    }
                }
                .disabled(deepSeekKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isTestingDeepSeek)

                Spacer()

                if DeepSeekKeychainStore.hasAPIKey {
                    Button("清除", role: .destructive) {
                        DeepSeekKeychainStore.deleteAPIKey()
                        deepSeekKeyInput = ""
                        deepSeekStatusText = "已清除密钥"
                    }
                }
            }

            Text(deepSeekStatusText)
                .font(.caption)
                .foregroundStyle(AppTheme.textMuted)
        } header: {
            Text("影游备忘 AI 增强（可选 · DeepSeek）")
        } footer: {
            Text("未配置密钥时仍可免费自动匹配电影/游戏封面与资料；填入密钥后可补充中文简介、导演/开发商与口碑评分。密钥仅保存在本机 Keychain。")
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
            await runOCR(on: image)
            #else
            throw ScheduleParseError.visionUnavailable
            #endif
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    #if canImport(UIKit) && canImport(Vision)
    private func runOCR(on image: UIImage) async {
        do {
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
        } catch {
            errorMessage = error.localizedDescription
        }
    }
    #endif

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
        #if canImport(Vision)
        if let pastedImage = UIPasteboard.general.image {
            isRecognizing = true
            statusMessage = nil
            Task {
                await runOCR(on: pastedImage)
                isRecognizing = false
            }
            return
        }
        #endif

        guard let pasted = UIPasteboard.general.string,
              !pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "剪贴板中暂无图片或文本，请先复制排班截图或表格内容。"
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

        for existing in allEntries where existing.category == selectedCategory && existing.date >= start && existing.date < end {
            modelContext.delete(existing)
        }

        for draft in parsedDrafts {
            modelContext.insert(ShiftEntry(
                date: draft.date,
                personName: draft.personName,
                category: draft.category,
                shiftType: draft.shiftType,
                rawShiftLabel: draft.rawShiftLabel,
                batchId: batchId
            ))
        }

        modelContext.insert(WeeklyImportBatch(
            id: batchId,
            weekStartDate: start,
            category: selectedCategory,
            sourceDescription: "文本/OCR导入",
            entryCount: parsedDrafts.count
        ))
        SampleDataSeeder.markSchedulesSeededOrManaged()
        try? modelContext.save()

        rescheduleShiftNotifications()
        let refreshedEntries = (try? modelContext.fetch(FetchDescriptor<ShiftEntry>())) ?? allEntries
        WidgetSnapshotStore.updateFromAppData(
            allEntries: refreshedEntries,
            myName: myStaffName,
            myCategory: StaffCategory.resolve(myCategoryRaw),
            weatherReport: WeatherManager.shared.report,
            countdowns: countdowns
        )

        statusMessage = "已保存 \(selectedCategory.rawValue) 共 \(parsedDrafts.count) 条排班"
        parsedDrafts = []
        rawTableText = ""
        saveSuccessTrigger += 1

        if isModal { dismiss() }
    }

    private func rescheduleShiftNotifications() {
        let latest = (try? modelContext.fetch(FetchDescriptor<ShiftEntry>())) ?? allEntries
        ReminderScheduler.scheduleUpcomingShifts(
            allEntries: latest,
            myName: myStaffName,
            myCategory: StaffCategory.resolve(myCategoryRaw),
            weatherReport: WeatherManager.shared.report
        )
    }

    private func syncShiftsToCalendar() {
        isSyncingCalendar = true
        Task {
            let result = await CalendarSyncService.syncMyShifts(
                allEntries: allEntries,
                myName: myStaffName,
                myCategory: StaffCategory.resolve(myCategoryRaw),
                monthAnchor: nil
            )
            await MainActor.run {
                isSyncingCalendar = false
                switch result {
                case .success(let msg): statusMessage = msg
                case .failure(let err): errorMessage = err.localizedDescription
                }
            }
        }
    }

    private func prepareJSONExport() {
        do {
            let data = try BackupRestoreService.exportBackupData(context: modelContext)
            backupDocument = KyleDeskBackupDocument(data: data)
            showingBackupExporter = true
        } catch {
            errorMessage = "生成备份失败：\(error.localizedDescription)"
        }
    }

    private func applyBackupRestore(mode: BackupRestoreMode) {
        guard let data = pendingRestoreData else { return }
        pendingRestoreData = nil
        do {
            let summary = try BackupRestoreService.importBackupData(data, mode: mode, context: modelContext)
            backupFeedbackMessage = summary
            saveSuccessTrigger += 1
            rescheduleShiftNotifications()
        } catch {
            errorMessage = "恢复备份失败：\(error.localizedDescription)"
        }
    }

    private func testDeepSeek() {
        isTestingDeepSeek = true
        let key = deepSeekKeyInput
        Task {
            let (ok, message) = await MediaMetadataService.testDeepSeekConnection(apiKey: key)
            await MainActor.run {
                isTestingDeepSeek = false
                deepSeekStatusText = message
                if ok { _ = DeepSeekKeychainStore.saveAPIKey(key) }
            }
        }
    }

    // MARK: - Deletion & Helpers

    private var normalizedWeekStart: Date { calendar.startOfMondayWeek(for: weekStartDate) }
    private var selectedWeekEnd: Date { calendar.date(byAdding: .day, value: 7, to: normalizedWeekStart) ?? normalizedWeekStart }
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
        return "\(calendar.component(.month, from: start))月\(calendar.component(.day, from: start))日—\(calendar.component(.month, from: end))月\(calendar.component(.day, from: end))日"
    }
    private var selectedWeekActionTitle: String { isSelectedWeekCurrentWeek ? "删除本周排班数据" : "删除所选周排班数据" }
    private var deleteConfirmationTitle: String {
        switch pendingDeleteScope {
        case .selectedWeek: return "删除\(isSelectedWeekCurrentWeek ? "本周" : "所选周")排班数据"
        case .all: return "删除全部排班数据"
        case nil: return ""
        }
    }

    private func deleteSelectedWeekSchedules() {
        let deletedCount = selectedWeekEntries.count
        for entry in selectedWeekEntries { modelContext.delete(entry) }
        for batch in selectedWeekBatches { modelContext.delete(batch) }
        SampleDataSeeder.markSchedulesSeededOrManaged()
        try? modelContext.save()
        deleteFeedbackTrigger += 1
        statusMessage = "已删除\(isSelectedWeekCurrentWeek ? "本周" : "所选周")共 \(deletedCount) 条排班"
    }

    private func deleteAllSchedules() {
        let deletedCount = allEntries.count
        for entry in allEntries { modelContext.delete(entry) }
        for batch in batches { modelContext.delete(batch) }
        SampleDataSeeder.markSchedulesSeededOrManaged()
        try? modelContext.save()
        deleteFeedbackTrigger += 1
        statusMessage = "已清空全部 \(deletedCount) 条排班数据"
    }

    private func countEntriesForWeek(category: StaffCategory) -> Int {
        allEntries.filter { $0.category == category && $0.date >= normalizedWeekStart && $0.date < selectedWeekEnd }.count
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

    private static func makeTimeDate(hour: Int, minute: Int) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: .now) ?? .now
    }

    private static func filenameDateStamp() -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd"
        return fmt.string(from: .now)
    }
}
