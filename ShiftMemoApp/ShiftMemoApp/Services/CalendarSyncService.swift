import Foundation
import EventKit

/// 将 KyleDesk 个人排班一键同步至 iOS 系统日历「KyleDesk 排班」
enum CalendarSyncService {
    private static let calendarTitle = "KyleDesk 排班"
    private static let calendar = Calendar.mondayFirst

    enum SyncError: LocalizedError {
        case accessDenied
        case saveFailed(String)

        var errorDescription: String? {
            switch self {
            case .accessDenied:
                return "未获得日历权限，请在“设置 → 隐私与安全性 → 日历”中允许 KyleDesk 完全访问日历。"
            case .saveFailed(let msg):
                return "同步日历失败：\(msg)"
            }
        }
    }

    @MainActor
    static func syncMyShifts(
        allEntries: [ShiftEntry],
        myName: String,
        myCategory: StaffCategory,
        monthAnchor: Date? = nil
    ) async -> Result<String, SyncError> {
        let store = EKEventStore()
        let granted: Bool
        if #available(iOS 17.0, *) {
            granted = (try? await store.requestFullAccessToEvents()) ?? false
        } else {
            granted = false
        }
        guard granted else {
            return .failure(.accessDenied)
        }

        let targetCalendar: EKCalendar
        do {
            targetCalendar = try findOrCreateCalendar(in: store)
        } catch {
            return .failure(.saveFailed(error.localizedDescription))
        }

        let windowStart: Date
        let windowEnd: Date
        if let anchor = monthAnchor,
           let interval = calendar.dateInterval(of: .month, for: anchor) {
            windowStart = calendar.startOfDay(for: interval.start)
            windowEnd = calendar.startOfDay(for: interval.end)
        } else {
            let today = calendar.startOfDay(for: .now)
            windowStart = calendar.date(byAdding: .day, value: -7, to: today) ?? today
            windowEnd = calendar.date(byAdding: .day, value: 60, to: today) ?? today
        }

        // 幂等覆盖：先清除该时间段内「KyleDesk 排班」日历里的旧事件
        let predicate = store.predicateForEvents(withStart: windowStart, end: windowEnd, calendars: [targetCalendar])
        let existingEvents = store.events(matching: predicate)
        for existing in existingEvents {
            try? store.remove(existing, span: .thisEvent, commit: false)
        }

        var syncedCount = 0
        var cursor = windowStart
        while cursor < windowEnd {
            if let myEntry = ShiftInsightsService.findMyEntry(
                on: cursor,
                in: allEntries,
                myName: myName,
                myCategory: myCategory
            ) {
                let partnerResult = ShiftInsightsService.findPartners(
                    for: myEntry,
                    on: cursor,
                    in: allEntries,
                    myName: myName
                )
                let event = EKEvent(eventStore: store)
                event.calendar = targetCalendar
                event.title = "[KyleDesk] \(myEntry.rawShiftLabel) · \(myEntry.shiftType.rawValue)"

                let timing = shiftTiming(for: myEntry, on: cursor)
                event.isAllDay = timing.isAllDay
                event.startDate = timing.start
                event.endDate = timing.end

                var noteLines = ["班型：\(myEntry.rawShiftLabel)（\(myEntry.shiftType.rawValue)）"]
                if partnerResult.isSoloStation {
                    noteLines.append("搭子：独立岗位，无搭子")
                } else if !partnerResult.partners.isEmpty {
                    noteLines.append("同班搭子：\(partnerResult.partnerNamesSummary)")
                }
                if !myEntry.note.isEmpty {
                    noteLines.append("备注：\(myEntry.note)")
                }
                event.notes = noteLines.joined(separator: "\n")

                try? store.save(event, span: .thisEvent, commit: false)
                syncedCount += 1
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }

        do {
            try store.commit()
            if syncedCount == 0 {
                return .success("该时段暂无你的排班记录可同步")
            }
            return .success("已同步 \(syncedCount) 天排班至「\(calendarTitle)」日历")
        } catch {
            return .failure(.saveFailed(error.localizedDescription))
        }
    }

    private static func findOrCreateCalendar(in store: EKEventStore) throws -> EKCalendar {
        if let existing = store.calendars(for: .event).first(where: { $0.title == calendarTitle }) {
            return existing
        }
        let cal = EKCalendar(for: .event, eventStore: store)
        cal.title = calendarTitle
        if let defaultCal = store.defaultCalendarForNewEvents {
            cal.source = defaultCal.source
        } else if let icloud = store.sources.first(where: { $0.sourceType == .calDAV }) {
            cal.source = icloud
        } else if let local = store.sources.first(where: { $0.sourceType == .local }) {
            cal.source = local
        }
        try store.saveCalendar(cal, commit: true)
        return cal
    }

    private static func shiftTiming(for entry: ShiftEntry, on dayStart: Date) -> (isAllDay: Bool, start: Date, end: Date) {
        let raw = entry.rawShiftLabel
        if entry.shiftType == .off || raw == "下" {
            return (true, dayStart, dayStart)
        }

        func at(hour: Int, minute: Int, dayOffset: Int = 0) -> Date {
            let base = calendar.date(byAdding: .day, value: dayOffset, to: dayStart) ?? dayStart
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: base) ?? base
        }

        if raw.contains("早八点半") || raw.contains("8点半") || raw.contains("8:30") || raw.contains("08:30") {
            return (false, at(hour: 8, minute: 30), at(hour: 17, minute: 0))
        }
        switch entry.shiftType {
        case .morning:
            return (false, at(hour: 8, minute: 0), at(hour: 16, minute: 30))
        case .afternoon:
            return (false, at(hour: 13, minute: 30), at(hour: 21, minute: 30))
        case .night:
            if raw.contains("夜辅") {
                return (false, at(hour: 17, minute: 0), at(hour: 23, minute: 0))
            }
            return (false, at(hour: 21, minute: 0), at(hour: 8, minute: 0, dayOffset: 1))
        case .custom:
            return (true, dayStart, dayStart)
        case .off:
            return (true, dayStart, dayStart)
        }
    }
}
