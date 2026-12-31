import Foundation
import UserNotifications

/// 本地通知：订阅到期提醒 + 生日/自定义倒计时提醒 + 睡前次日班次与穿衣通知
enum ReminderScheduler {
    private static let remindHour = 9

    static let bedtimeEnabledKey = "bedtimeReminderEnabled"
    static let bedtimeHourKey = "bedtimeReminderHour"
    static let bedtimeMinuteKey = "bedtimeReminderMinute"

    static var isBedtimeReminderEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: bedtimeEnabledKey) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: bedtimeEnabledKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: bedtimeEnabledKey)
        }
    }

    static var bedtimeHour: Int {
        get {
            if UserDefaults.standard.object(forKey: bedtimeHourKey) == nil {
                return 21
            }
            return UserDefaults.standard.integer(forKey: bedtimeHourKey)
        }
        set {
            UserDefaults.standard.set(max(0, min(23, newValue)), forKey: bedtimeHourKey)
        }
    }

    static var bedtimeMinute: Int {
        get {
            if UserDefaults.standard.object(forKey: bedtimeMinuteKey) == nil {
                return 30
            }
            return UserDefaults.standard.integer(forKey: bedtimeMinuteKey)
        }
        set {
            UserDefaults.standard.set(max(0, min(59, newValue)), forKey: bedtimeMinuteKey)
        }
    }

    static func requestAuthorization() async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
    }

    // MARK: - 订阅

    static func schedule(_ sub: SubscriptionItem) {
        cancelSubscription(id: sub.id)
        guard sub.remindEnabled else { return }

        let priceText = String(format: "¥%.0f", sub.price)
        let dateText = sub.nextBillingDate.formatted(.dateTime.month().day())

        if let early = Calendar.current.date(byAdding: .day, value: -sub.remindDaysBefore, to: sub.nextBillingDate) {
            add(
                id: "sub-\(sub.id.uuidString)-early",
                title: "订阅即将到期：\(sub.name)",
                body: "\(dateText) 将扣费 \(priceText)（\(sub.cycle.rawValue)），不需要的话记得提前取消。",
                on: early
            )
        }
        add(
            id: "sub-\(sub.id.uuidString)-due",
            title: "今天扣费：\(sub.name)",
            body: "\(priceText) / \(sub.cycle.rawValue)。续费后在 App 内点卡片「已续费」即可顺延。",
            on: sub.nextBillingDate
        )
    }

    static func cancelSubscription(id: UUID) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [
            "sub-\(id.uuidString)-early",
            "sub-\(id.uuidString)-due"
        ])
    }

    // MARK: - 倒计时

    static func schedule(_ event: CountdownEvent) {
        cancelCountdown(id: event.id)
        let target = event.nextOccurrenceDate
        let isBirthday = event.category == .birthday

        if let dayBefore = Calendar.current.date(byAdding: .day, value: -1, to: target) {
            add(
                id: "cd-\(event.id.uuidString)-before",
                title: isBirthday ? "明天是\(event.title)" : "明天：\(event.title)",
                body: event.note.isEmpty ? "提前准备" : event.note,
                on: dayBefore
            )
        }
        add(
            id: "cd-\(event.id.uuidString)-day",
            title: isBirthday ? "今天是\(event.title)" : "今日到期：\(event.title)",
            body: event.note.isEmpty ? "倒计时已到达" : event.note,
            on: target
        )
    }

    static func cancelCountdown(id: UUID) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [
            "cd-\(id.uuidString)-before",
            "cd-\(id.uuidString)-day"
        ])
    }

    // MARK: - 睡前次日班次与穿衣建议通知

    private struct PendingShiftAlert: Sendable {
        let id: String
        let title: String
        let body: String
        let comps: DateComponents
    }

    @MainActor
    static func scheduleUpcomingShifts(
        allEntries: [ShiftEntry],
        myName: String,
        myCategory: StaffCategory,
        weatherReport: TomorrowWeatherReport?
    ) {
        let enabled = isBedtimeReminderEnabled
        var alerts: [PendingShiftAlert] = []

        if enabled {
            let cal = Calendar.mondayFirst
            let today = cal.startOfDay(for: .now)
            let hour = bedtimeHour
            let minute = bedtimeMinute

            for offset in 0..<14 {
                guard let fireDay = cal.date(byAdding: .day, value: offset, to: today),
                      let nextDay = cal.date(byAdding: .day, value: 1, to: fireDay),
                      let nextEntry = ShiftInsightsService.findMyEntry(
                        on: nextDay,
                        in: allEntries,
                        myName: myName,
                        myCategory: myCategory
                      ) else {
                    continue
                }

                var comps = cal.dateComponents([.year, .month, .day], from: fireDay)
                comps.hour = hour
                comps.minute = minute
                guard let fireDate = cal.date(from: comps), fireDate > .now else { continue }

                let partnerResult = ShiftInsightsService.findPartners(
                    for: nextEntry,
                    on: nextDay,
                    in: allEntries,
                    myName: myName
                )

                var lines: [String] = []
                if partnerResult.isSoloStation {
                    lines.append("独立岗位，无同班搭子。")
                } else if !partnerResult.partners.isEmpty {
                    lines.append("搭子：\(partnerResult.partnerNamesSummary)。")
                }

                if offset == 0, let weatherReport {
                    let advice = DressingAdvisor.advise(for: weatherReport, tomorrowShift: nextEntry.shiftType)
                    let info = WMOWeatherDescriptor.info(for: weatherReport.weatherCode)
                    let tempStr = "\(Int(weatherReport.tempMin.rounded()))°~\(Int(weatherReport.tempMax.rounded()))°"
                    lines.append("明日\(info.title) \(tempStr)，建议：\(advice.headline)。")
                    if advice.needsUmbrella {
                        lines.append("降水概率 \(weatherReport.precipitationProbabilityMax)%，记得带伞。")
                    }
                } else if nextEntry.shiftType == .off {
                    lines.append("明天休息，今晚安心放松。")
                } else {
                    lines.append("早点休息，明天通勤顺利。")
                }

                alerts.append(PendingShiftAlert(
                    id: "shift-bedtime-\(offset)-\(Int(nextDay.timeIntervalSince1970))",
                    title: "明日班次：\(nextEntry.rawShiftLabel) · \(nextEntry.shiftType.rawValue)",
                    body: lines.joined(separator: " "),
                    comps: comps
                ))
            }
        }

        Task {
            let center = UNUserNotificationCenter.current()
            let existing = await center.pendingNotificationRequests()
            let idsToRemove = existing.map(\.identifier).filter { $0.hasPrefix("shift-bedtime-") }
            if !idsToRemove.isEmpty {
                center.removePendingNotificationRequests(withIdentifiers: idsToRemove)
            }
            for alert in alerts {
                let content = UNMutableNotificationContent()
                content.title = alert.title
                content.body = alert.body
                content.sound = .default
                let trigger = UNCalendarNotificationTrigger(dateMatching: alert.comps, repeats: false)
                let request = UNNotificationRequest(identifier: alert.id, content: content, trigger: trigger)
                try? await center.add(request)
            }
        }
    }

    static func rescheduleAll(subscriptions: [SubscriptionItem], countdowns: [CountdownEvent]) {
        subscriptions.forEach { schedule($0) }
        countdowns.forEach { schedule($0) }
    }

    // MARK: - Private

    private static func add(id: String, title: String, body: String, on day: Date) {
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: day)
        comps.hour = remindHour
        comps.minute = 0
        guard let fireDate = Calendar.current.date(from: comps), fireDate > .now else { return }

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default

        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request)
    }
}
