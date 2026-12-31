import Foundation

// MARK: - 同班搭子匹配结果

struct ShiftPartnerResult {
    let ruleTitle: String
    let isSoloStation: Bool
    let partners: [ShiftEntry]
    let emptyReason: String

    var partnerNamesSummary: String {
        if isSoloStation {
            return "独立岗位 · 无搭子"
        }
        if partners.isEmpty {
            return emptyReason
        }
        return partners.map(\.personName).joined(separator: "、")
    }
}

// MARK: - 月度班次统计

struct MonthlyShiftStats {
    let monthTitle: String
    let morningCount: Int
    let afternoonCount: Int
    let nightCount: Int
    let pureNightCount: Int
    let nightAssistCount: Int
    let offCount: Int
    let otherCount: Int
    let workingDays: Int
    let longestStreak: Int
    let recordedDays: Int
}

// MARK: - 排班洞察与异常自检服务

enum ShiftInsightsService {
    private static let calendar = Calendar.mondayFirst

    static func isSelf(_ entry: ShiftEntry, myName: String) -> Bool {
        let target = myName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return false }
        return entry.personName == target || entry.personName.contains(target)
    }

    static func findMyEntry(
        on date: Date,
        in allEntries: [ShiftEntry],
        myName: String,
        myCategory: StaffCategory
    ) -> ShiftEntry? {
        let target = myName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return nil }
        let dayEntries = allEntries.filter { calendar.isDate($0.date, inSameDayAs: date) }
        return dayEntries.first { $0.category == myCategory && $0.personName == target }
            ?? dayEntries.first { $0.personName == target }
            ?? dayEntries.first { $0.category == myCategory && $0.personName.contains(target) }
            ?? dayEntries.first { $0.personName.contains(target) }
    }

    /// 严格按 Kyle 的岗位搭子规则计算当日同班搭子：
    /// 1. 01机 / 加药：没有搭子（独立岗位）
    /// 2. 调配：搭子为「早八点半」实习生
    /// 3. 中班（中1/中2/中3/中班）：搭子为「中1」「中2」以及上中班的实习生
    /// 4. 正班（含「正」）：搭子为「正1」「正2」以及其他上正班的见习与第三方人员
    /// 始终排除本人
    static func findPartners(
        for myEntry: ShiftEntry?,
        on date: Date,
        in allEntries: [ShiftEntry],
        myName: String
    ) -> ShiftPartnerResult {
        guard let myEntry else {
            return ShiftPartnerResult(
                ruleTitle: "未导入当日班次",
                isSoloStation: false,
                partners: [],
                emptyReason: "导入本周排班后自动匹配搭子"
            )
        }

        let label = myEntry.rawShiftLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if myEntry.shiftType == .off {
            return ShiftPartnerResult(
                ruleTitle: "休息日",
                isSoloStation: false,
                partners: [],
                emptyReason: "今天休息，安心充电"
            )
        }
        if label == "下" {
            return ShiftPartnerResult(
                ruleTitle: "下夜休整",
                isSoloStation: false,
                partners: [],
                emptyReason: "下夜班休整，无同班搭子"
            )
        }

        let candidates = allEntries.filter {
            calendar.isDate($0.date, inSameDayAs: date) && !isSelf($0, myName: myName)
        }

        // Rule 1: 01机 / 加药 独立岗位，没有搭子
        if label.contains("01机") || label.contains("加药") {
            return ShiftPartnerResult(
                ruleTitle: "独立岗位 · 无搭子",
                isSoloStation: true,
                partners: [],
                emptyReason: "该岗位独立值守，无搭子"
            )
        }

        // Rule 2: 调配 → 早八点半实习生
        if label.contains("调配") {
            let matched = candidates.filter { entry in
                guard entry.category == .intern else { return false }
                let raw = entry.rawShiftLabel
                return raw.contains("早八点半")
                    || raw.contains("8点半")
                    || raw.contains("8:30")
                    || raw.contains("08:30")
            }
            return ShiftPartnerResult(
                ruleTitle: "调配搭子 · 早八点半实习生",
                isSoloStation: false,
                partners: sortPartners(matched),
                emptyReason: "当日未匹配到早八点半实习生"
            )
        }

        // Rule 3: 中班 → 中1、中2 以及上中班的实习生
        if myEntry.shiftType == .afternoon || label.hasPrefix("中") {
            let matched = candidates.filter { entry in
                let raw = entry.rawShiftLabel
                if raw.contains("中1") || raw.contains("中2") {
                    return true
                }
                if entry.category == .intern && (entry.shiftType == .afternoon || raw.hasPrefix("中")) {
                    return true
                }
                return false
            }
            return ShiftPartnerResult(
                ruleTitle: "中班搭子 · 中1/中2及中班实习生",
                isSoloStation: false,
                partners: sortPartners(matched),
                emptyReason: "当日暂无其他中1/中2或中班实习生"
            )
        }

        // Rule 4: 正班 → 正1、正2 以及其他上正班的见习与第三方人员
        if label.contains("正") {
            let matched = candidates.filter { entry in
                let raw = entry.rawShiftLabel
                if raw.contains("正1") || raw.contains("正2") {
                    return true
                }
                if entry.category == .thirdParty && raw.contains("正") {
                    return true
                }
                return false
            }
            return ShiftPartnerResult(
                ruleTitle: "正班搭子 · 正1/正2及正班见习第三方",
                isSoloStation: false,
                partners: sortPartners(matched),
                emptyReason: "当日暂无其他正1/正2或正班见习第三方"
            )
        }

        // Fallback: 其他在岗班型（如夜、夜辅、摆药-艾办）
        let matched = candidates.filter { entry in
            entry.shiftType == myEntry.shiftType && !(label.contains("夜") && entry.rawShiftLabel == "下")
        }
        return ShiftPartnerResult(
            ruleTitle: "同班次同事",
            isSoloStation: false,
            partners: sortPartners(matched),
            emptyReason: "当日暂无其他同班次同事"
        )
    }

    private static func sortPartners(_ list: [ShiftEntry]) -> [ShiftEntry] {
        var seen = Set<String>()
        return list.sorted { lhs, rhs in
            if lhs.category.displayOrder != rhs.category.displayOrder {
                return lhs.category.displayOrder < rhs.category.displayOrder
            }
            return lhs.personName < rhs.personName
        }.filter { entry in
            seen.insert("\(entry.categoryRaw)-\(entry.personName)").inserted
        }
    }

    /// 统计指定月份的个人班次分布与最长连续上班天数
    static func monthlyStats(
        for monthAnchor: Date,
        in allEntries: [ShiftEntry],
        myName: String,
        myCategory: StaffCategory
    ) -> MonthlyShiftStats {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.dateFormat = "yyyy年M月"
        let monthTitle = fmt.string(from: monthAnchor)

        let targetYear = calendar.component(.year, from: monthAnchor)
        let targetMonth = calendar.component(.month, from: monthAnchor)

        let myEntries = allEntries.filter { entry in
            calendar.component(.year, from: entry.date) == targetYear
                && calendar.component(.month, from: entry.date) == targetMonth
                && isSelf(entry, myName: myName)
        }

        // 若某天有重复记录，优先本人所在分类
        var byDay: [Date: ShiftEntry] = [:]
        for entry in myEntries {
            let day = calendar.startOfDay(for: entry.date)
            if let existing = byDay[day] {
                if existing.category != myCategory && entry.category == myCategory {
                    byDay[day] = entry
                }
            } else {
                byDay[day] = entry
            }
        }

        var morning = 0
        var afternoon = 0
        var night = 0
        var pureNight = 0
        var nightAssist = 0
        var off = 0
        var other = 0

        for entry in byDay.values {
            let raw = entry.rawShiftLabel
            if raw.contains("夜辅") {
                nightAssist += 1
            }
            switch entry.shiftType {
            case .morning:
                morning += 1
            case .afternoon:
                afternoon += 1
            case .night:
                night += 1
                if raw == "夜" { pureNight += 1 }
            case .off:
                off += 1
            case .custom:
                other += 1
            }
        }

        let workingDays = morning + afternoon + night + other

        // 计算当月最长连续上班天数（"下" 计入夜间收尾，休息断开）
        let sortedDays = byDay.keys.sorted()
        var longest = 0
        var current = 0
        var prevDay: Date?
        for day in sortedDays {
            guard let entry = byDay[day] else { continue }
            let isWork = entry.shiftType != .off
            if isWork {
                if let prev = prevDay,
                   let diff = calendar.dateComponents([.day], from: prev, to: day).day,
                   diff == 1 {
                    current += 1
                } else {
                    current = 1
                }
                longest = max(longest, current)
                prevDay = day
            } else {
                current = 0
                prevDay = day
            }
        }

        return MonthlyShiftStats(
            monthTitle: monthTitle,
            morningCount: morning,
            afternoonCount: afternoon,
            nightCount: night,
            pureNightCount: pureNight,
            nightAssistCount: nightAssist,
            offCount: off,
            otherCount: other,
            workingDays: workingDays,
            longestStreak: longest,
            recordedDays: byDay.count
        )
    }

    /// 计算截至今天已连续上班几天（首页能量电池用）
    static func currentWorkStreak(
        upTo today: Date,
        in allEntries: [ShiftEntry],
        myName: String,
        myCategory: StaffCategory
    ) -> Int {
        let startToday = calendar.startOfDay(for: today)
        var streak = 0
        for offset in 0..<21 {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: startToday),
                  let entry = findMyEntry(on: day, in: allEntries, myName: myName, myCategory: myCategory) else {
                break
            }
            if entry.shiftType == .off {
                break
            }
            streak += 1
        }
        return streak
    }

    /// 导入预览黄点异常自检：检测夜班次日未接「下」、未识别班型或超长乱码
    static func detectAnomalies(in drafts: [ParsedShiftDraft]) -> [UUID: String] {
        var anomalies: [UUID: String] = [:]

        // 建立 (personName, dayStart) -> draft 索引
        var lookup: [String: ParsedShiftDraft] = [:]
        for draft in drafts {
            let day = calendar.startOfDay(for: draft.date)
            lookup["\(draft.personName)|\(day.timeIntervalSince1970)"] = draft
        }

        let suspiciousPunctuation = CharacterSet(charactersIn: "?？!！@#￥$%^&*_=\\|")
        for draft in drafts {
            let raw = draft.rawShiftLabel.trimmingCharacters(in: .whitespacesAndNewlines)

            if draft.shiftType == .custom {
                anomalies[draft.id] = "未识别的班型代码「\(raw)」，请点选修正"
                continue
            }

            if raw.count > 10 {
                anomalies[draft.id] = "识别文案过长（可能串行或粘连），请核对"
                continue
            }

            if raw.unicodeScalars.contains(where: { suspiciousPunctuation.contains($0) }) {
                anomalies[draft.id] = "包含疑似 OCR 噪点符号，请核对"
                continue
            }

            if raw == "夜" {
                let nextDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: draft.date))
                if let nextDay,
                   let nextDraft = lookup["\(draft.personName)|\(nextDay.timeIntervalSince1970)"] {
                    let nextRaw = nextDraft.rawShiftLabel.trimmingCharacters(in: .whitespacesAndNewlines)
                    if nextRaw != "下" && !nextRaw.hasPrefix("下") && nextDraft.shiftType != .off {
                        anomalies[draft.id] = "「夜」班次日未排「下」夜（次日为「\(nextRaw)」）"
                    }
                }
            }
        }

        return anomalies
    }
}
