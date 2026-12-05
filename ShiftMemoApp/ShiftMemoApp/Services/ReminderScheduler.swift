import Foundation
import UserNotifications

/// 本地通知：订阅到期提醒 + 生日/自定义倒计时提醒（全部在本机调度，无需服务器）
enum ReminderScheduler {
    /// 通知统一在当天上午 9:00 推送
    private static let remindHour = 9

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

        // 提前 N 天提醒
        if let early = Calendar.current.date(byAdding: .day, value: -sub.remindDaysBefore, to: sub.nextBillingDate) {
            add(
                id: "sub-\(sub.id.uuidString)-early",
                title: "订阅即将到期：\(sub.name)",
                body: "\(dateText) 将扣费 \(priceText)（\(sub.cycle.rawValue)），不需要的话记得提前取消。",
                on: early
            )
        }
        // 到期当天提醒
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

    /// App 启动时整体重排（生日每年滚动、订阅续期后日期变化都会被同步）
    static func rescheduleAll(subscriptions: [SubscriptionItem], countdowns: [CountdownEvent]) {
        subscriptions.forEach { schedule($0) }
        countdowns.forEach { schedule($0) }
    }

    // MARK: - Private

    private static func add(id: String, title: String, body: String, on day: Date) {
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: day)
        comps.hour = remindHour
        comps.minute = 0
        // 已过去的时间点不再调度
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
