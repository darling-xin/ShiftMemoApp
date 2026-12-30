import Foundation
import SwiftData
import SwiftUI

/// 三类排班人员分组（对应每周三张排班表）：见习与第三方人员（当前用户所属）、医院人员、实习生
enum StaffCategory: String, Codable, CaseIterable, Identifiable {
    case thirdParty = "见习与第三方人员"
    case hospital = "医院人员"
    case intern = "实习生"

    var id: String { rawValue }

    /// 兼容旧版或模糊分组名称（如“第三方人员”→“见习与第三方人员”）
    static func resolve(_ raw: String) -> StaffCategory {
        if let exact = StaffCategory(rawValue: raw) { return exact }
        if raw.contains("第三方") || raw.contains("见习") { return .thirdParty }
        if raw.contains("医院") { return .hospital }
        if raw.contains("实习") { return .intern }
        return .thirdParty
    }

    /// 分段控件等窄空间使用的短名称
    var shortTitle: String {
        switch self {
        case .thirdParty: return "见习/第三方"
        case .hospital: return "医院人员"
        case .intern: return "实习生"
        }
    }

    /// 展示顺序：优先突出自己所在的第三方人员，随后医院人员、实习生
    var displayOrder: Int {
        switch self {
        case .thirdParty: return 0
        case .hospital: return 1
        case .intern: return 2
        }
    }

    var systemImage: String {
        switch self {
        case .thirdParty: return "person.badge.shield.checkmark"
        case .hospital: return "cross.case"
        case .intern: return "graduationcap"
        }
    }

    var accentColor: Color {
        switch self {
        case .thirdParty: return AppTheme.accent
        case .hospital, .intern: return AppTheme.textSecondary
        }
    }
}

/// 班型大类（严格按用户规则归类），同时在 ShiftEntry 中保留原始班型名称
/// - 早班：正1、正2、正3、正4、正、正-分处方、早八点半（所有包含“正”或“早”的）、摆药-艾办、调配、加药-住院、01机-住院
/// - 中班：中1、中2、中3、中班
/// - 夜班：夜、下、所有带“夜辅”的（“下”显示为“下”并归类为夜班，不解析为休息）
/// - 休息：所有带“休”以及带“假”的
enum ShiftType: String, Codable, CaseIterable, Identifiable {
    case morning = "早班"
    case afternoon = "中班"
    case night = "夜班"
    case off = "休息"
    case custom = "其他"

    var id: String { rawValue }

    var isWorking: Bool {
        self != .off
    }

    /// 列表排序：早 → 中 → 夜 → 其他 → 休
    var sortRank: Int {
        switch self {
        case .morning: return 0
        case .afternoon: return 1
        case .night: return 2
        case .custom: return 3
        case .off: return 4
        }
    }

    var systemImage: String {
        switch self {
        case .morning: return "sunrise"
        case .afternoon: return "sun.max"
        case .night: return "moon.stars"
        case .off: return "cup.and.saucer"
        case .custom: return "clock"
        }
    }

    /// 6px 状态圆点与徽章指示色（鲜明高辨识度，不随主题色切换混淆）
    var badgeColor: Color {
        switch self {
        case .morning: return Color(red: 0.910, green: 0.416, blue: 0.063)   // #E86A10 活力琥珀橙
        case .afternoon: return Color(red: 0.008, green: 0.518, blue: 0.780) // #0284C7 晴空蓝
        case .night: return Color(red: 0.357, green: 0.310, blue: 0.910)     // #5B4FE8 星夜靛紫
        case .off: return Color(red: 0.063, green: 0.639, blue: 0.396)       // #10A365 翡翠绿
        case .custom: return AppTheme.textMuted
        }
    }

    /// 早班中不含“正”/“早”的固定班型代码
    static let morningCodes: [String] = ["摆药-艾办", "调配", "加药-住院", "01机-住院"]

    /// 从排班表单元格文字识别班型大类，返回 (大类, 原始名称)
    /// 判定优先级：下夜班("下") > 休息 > 夜班 > 中班 > 早班，避免“夜辅”“调休”之类被误判，且确保“下”不被当成“休”
    static func parse(from rawText: String) -> (ShiftType, String) {
        // 统一去除空白、全角空格，把全角横线/破折号归一为 "-"，并剥离边线识别残留标点
        let trimmed = rawText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\u{3000}", with: "")
            .replacingOccurrences(of: "＋", with: "+")
            .replacingOccurrences(of: "－", with: "-")
            .replacingOccurrences(of: "—", with: "-")
            .replacingOccurrences(of: "–", with: "-")
        let compact = trimmed.replacingOccurrences(of: " ", with: "")
        let borderNoise = CharacterSet(charactersIn: "|｜:：·•.,，;；'\"")
        let cleaned = compact
            .trimmingCharacters(in: borderNoise)
            .replacingOccurrences(of: "正E", with: "正")
            .replacingOccurrences(of: "中E", with: "中")
            .replacingOccurrences(of: "正I", with: "正1")
            .replacingOccurrences(of: "正l", with: "正1")
            .replacingOccurrences(of: "中I", with: "中1")
            .replacingOccurrences(of: "中l", with: "中1")

        // 1. 夜班下夜（"下"）：优先于“休”判定，直接保留显示为“下”并归类到夜班（排除“下午休/下午假”）
        if cleaned == "下"
            || ["下休", "下/休", "下-休", "下(休)", "下（休）", "下夜", "下夜班", "下班"].contains(cleaned) {
            return (.night, "下")
        }
        if cleaned.hasPrefix("下") && !cleaned.contains("午") && cleaned.count <= 3 {
            return (.night, cleaned)
        }

        // 2. 休息：所有带“休”以及带“假”的；空单元格 / 斜杠 / 横线 / 无 也视为休息
        if cleaned.isEmpty || cleaned.contains("休") || cleaned.contains("假")
            || cleaned == "/" || cleaned == "-" || cleaned == "--" || cleaned == "无" {
            return (.off, cleaned.isEmpty ? "休" : cleaned)
        }

        // 3. 夜班：夜、所有带“夜辅”的（含“夜”即归夜班）
        if cleaned.contains("夜") {
            return (.night, cleaned)
        }

        // 4. 中班：中1、中2、中3、中班（以“中”开头）
        if cleaned.hasPrefix("中") {
            return (.afternoon, cleaned)
        }

        // 5. 早班：所有包含“正”或“早”的 + 固定代码（兼容 OCR 把连字符识别成“一”或漏掉连字符）
        let canonical = cleaned
            .replacingOccurrences(of: "正一分处方", with: "正-分处方")
            .replacingOccurrences(of: "正分处方", with: "正-分处方")
            .replacingOccurrences(of: "摆药艾办", with: "摆药-艾办")
            .replacingOccurrences(of: "摆药一艾办", with: "摆药-艾办")
            .replacingOccurrences(of: "加药住院", with: "加药-住院")
            .replacingOccurrences(of: "加药一住院", with: "加药-住院")
            .replacingOccurrences(of: "01机住院", with: "01机-住院")
            .replacingOccurrences(of: "01机一住院", with: "01机-住院")
        if canonical.contains("正") || canonical.contains("早") || morningCodes.contains(where: { canonical.contains($0) }) {
            return (.morning, canonical)
        }

        // OCR 容错：识别时常把“01机”识别成“O1机”“0l机”“0I机”，或同时漏掉连字符
        let ocrFixed = canonical
            .replacingOccurrences(of: "O", with: "0")
            .replacingOccurrences(of: "l", with: "1")
            .replacingOccurrences(of: "I", with: "1")
            .replacingOccurrences(of: "01机住院", with: "01机-住院")
            .replacingOccurrences(of: "01机一住院", with: "01机-住院")
        if morningCodes.contains(where: { ocrFixed.contains($0) }) {
            return (.morning, ocrFixed)
        }

        return (.custom, canonical)
    }
}

/// 统一以“周一为每周第一天，周日为最后一天”的日历工具
extension Calendar {
    static var mondayFirst: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2 // Monday
        calendar.locale = Locale(identifier: "zh_CN")
        return calendar
    }

    /// 返回包含指定日期的那一周的周一 00:00:00
    func startOfMondayWeek(for date: Date) -> Date {
        let dayStart = startOfDay(for: date)
        let weekday = component(.weekday, from: dayStart) // Sun=1, Mon=2, ..., Sat=7
        let daysFromMonday = (weekday - 2 + 7) % 7
        return self.date(byAdding: .day, value: -daysFromMonday, to: dayStart) ?? dayStart
    }

    /// 返回从周一开始到周日结束的 7 天数组
    func mondayToSundayDates(for date: Date) -> [Date] {
        let monday = startOfMondayWeek(for: date)
        return (0..<7).compactMap { self.date(byAdding: .day, value: $0, to: monday) }
    }
}

/// 单条人员排班记录（SwiftData 持久化）
@Model
final class ShiftEntry {
    var id: UUID
    /// 归一化到当日 00:00:00 的日期
    var date: Date
    var personName: String
    var categoryRaw: String
    var shiftTypeRaw: String
    /// 原始班型文案（如“正1”、“摆药-艾办”、“01机-住院”）
    var rawShiftLabel: String
    /// 可选备注或岗位
    var note: String
    /// 导入批次标识
    var batchId: UUID?

    init(
        id: UUID = UUID(),
        date: Date,
        personName: String,
        category: StaffCategory,
        shiftType: ShiftType,
        rawShiftLabel: String? = nil,
        note: String = "",
        batchId: UUID? = nil
    ) {
        self.id = id
        self.date = Calendar.mondayFirst.startOfDay(for: date)
        self.personName = personName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.categoryRaw = category.rawValue
        self.shiftTypeRaw = shiftType.rawValue
        self.rawShiftLabel = rawShiftLabel ?? shiftType.rawValue
        self.note = note
        self.batchId = batchId
    }

    var category: StaffCategory {
        get { StaffCategory.resolve(categoryRaw) }
        set { categoryRaw = newValue.rawValue }
    }

    var shiftType: ShiftType {
        get { ShiftType(rawValue: shiftTypeRaw) ?? .custom }
        set { shiftTypeRaw = newValue.rawValue }
    }
}

/// 每周导入的三表批次记录
@Model
final class WeeklyImportBatch {
    var id: UUID
    var importedAt: Date
    var weekStartDate: Date
    var categoryRaw: String
    var sourceDescription: String
    var entryCount: Int

    init(
        id: UUID = UUID(),
        importedAt: Date = .now,
        weekStartDate: Date,
        category: StaffCategory,
        sourceDescription: String,
        entryCount: Int
    ) {
        self.id = id
        self.importedAt = importedAt
        self.weekStartDate = Calendar.mondayFirst.startOfDay(for: weekStartDate)
        self.categoryRaw = category.rawValue
        self.sourceDescription = sourceDescription
        self.entryCount = entryCount
    }

    var category: StaffCategory {
        StaffCategory.resolve(categoryRaw)
    }
}
