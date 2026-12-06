import SwiftUI

/// 本周单日排班槽位（周一至周日），供首页休息提醒卡展示
struct WeeklyRestDaySlot: Identifiable {
    let date: Date
    let entry: ShiftEntry?

    var id: Date { date }
}

/// 首页顶部「本周休息提醒」信息卡：
/// 1. 自动统计本周（周一至周日）的休息日、连休天数与最近一次休息倒计时
/// 2. 展示周一至周日 7 天迷你状态条，高亮休息日与今日位置，点击任意一天可直达排班页对应日期
struct WeeklyRestReminderCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let myName: String
    let today: Date
    let daySlots: [WeeklyRestDaySlot]
    let nextWeekFirstOffEntry: ShiftEntry?
    let onSelectDate: (Date) -> Void

    private let calendar = Calendar.mondayFirst

    private enum BadgeStyle {
        case solidPositive
        case tintedPositive
        case warning
        case neutral
        case accentMuted
    }

    private struct RestSummary {
        let overline: String
        let headline: String
        let badgeText: String
        let badgeStyle: BadgeStyle
        let targetDate: Date
    }

    private var todayStart: Date {
        calendar.startOfDay(for: today)
    }

    private var trimmedName: String {
        myName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var hasMyScheduleThisWeek: Bool {
        daySlots.contains { $0.entry != nil }
    }

    private var offSlots: [WeeklyRestDaySlot] {
        daySlots.filter { $0.entry?.shiftType == .off }
    }

    private var todayOffSlot: WeeklyRestDaySlot? {
        offSlots.first { calendar.isDate($0.date, inSameDayAs: todayStart) }
    }

    private var upcomingOffSlots: [WeeklyRestDaySlot] {
        offSlots.filter { calendar.startOfDay(for: $0.date) > todayStart }
    }

    private var isTodayOff: Bool {
        todayOffSlot != nil
    }

    private var hasUpcomingRest: Bool {
        !upcomingOffSlots.isEmpty || nextWeekFirstOffEntry != nil
    }

    private var restSummary: RestSummary {
        guard hasMyScheduleThisWeek else {
            return RestSummary(
                overline: "本周休息提醒",
                headline: trimmedName.isEmpty ? "请先绑定个人姓名" : "本周排班尚未导入",
                badgeText: "去导入",
                badgeStyle: .accentMuted,
                targetDate: todayStart
            )
        }

        if let todayOff = todayOffSlot {
            let label = shortRestLabel(for: todayOff.entry?.rawShiftLabel ?? "休")
            let badgeText = label == "休" ? "今日休息" : "今日\(label)"
            let consecutiveCount = consecutiveOffCountStartingToday()
            let headline: String
            if consecutiveCount >= 2 {
                headline = "今天休息 · 连休 \(consecutiveCount) 天"
            } else if let nextOff = upcomingOffSlots.first {
                headline = "今天休息 · 下次\(shortWeekday(for: nextOff.date)) \(slashMonthDay(for: nextOff.date))"
            } else {
                headline = "今天休息，好好放松"
            }
            return RestSummary(
                overline: "本周休息提醒 · 共休 \(offSlots.count) 天",
                headline: headline,
                badgeText: badgeText,
                badgeStyle: .solidPositive,
                targetDate: todayStart
            )
        }

        if let firstUpcoming = upcomingOffSlots.first {
            let daysUntil = max(1, daysBetween(todayStart, firstUpcoming.date))
            let badgeText = daysUntil == 1 ? "明天休息" : "还有 \(daysUntil) 天"
            let headline: String
            if upcomingOffSlots.count == 1 {
                headline = daysUntil == 1
                    ? "明天休息 · \(shortWeekday(for: firstUpcoming.date)) \(slashMonthDay(for: firstUpcoming.date))"
                    : "\(shortWeekday(for: firstUpcoming.date))休息 · \(slashMonthDay(for: firstUpcoming.date))"
            } else if upcomingOffSlots.count == 2 {
                let second = upcomingOffSlots[1]
                let isConsecutive = daysBetween(firstUpcoming.date, second.date) == 1
                headline = isConsecutive
                    ? "\(shortWeekday(for: firstUpcoming.date))、\(shortWeekday(for: second.date))连休"
                    : "\(shortWeekday(for: firstUpcoming.date))、\(shortWeekday(for: second.date))休息"
            } else {
                headline = "\(shortWeekday(for: firstUpcoming.date))起共 \(upcomingOffSlots.count) 天休息"
            }
            return RestSummary(
                overline: "本周休息提醒 · 共休 \(offSlots.count) 天",
                headline: headline,
                badgeText: badgeText,
                badgeStyle: .tintedPositive,
                targetDate: firstUpcoming.date
            )
        }

        if !offSlots.isEmpty {
            let overline = "本周休息提醒 · 已休 \(offSlots.count) 天"
            if let nextWeekOff = nextWeekFirstOffEntry {
                let daysUntil = max(1, daysBetween(todayStart, nextWeekOff.date))
                return RestSummary(
                    overline: overline,
                    headline: "下周\(shortWeekday(for: nextWeekOff.date))休息 · \(slashMonthDay(for: nextWeekOff.date))",
                    badgeText: daysUntil == 1 ? "明天休息" : "还有 \(daysUntil) 天",
                    badgeStyle: .tintedPositive,
                    targetDate: nextWeekOff.date
                )
            }
            let passedHeadline = offSlots.count <= 3
                ? "本周已休 \(offSlots.map { shortWeekday(for: $0.date) }.joined(separator: "、"))"
                : "本周 \(offSlots.count) 天休息已过"
            return RestSummary(
                overline: overline,
                headline: passedHeadline,
                badgeText: "已休完",
                badgeStyle: .neutral,
                targetDate: todayStart
            )
        }

        if let nextWeekOff = nextWeekFirstOffEntry {
            let daysUntil = max(1, daysBetween(todayStart, nextWeekOff.date))
            return RestSummary(
                overline: "本周休息提醒",
                headline: "本周满勤 · 下周\(shortWeekday(for: nextWeekOff.date))休",
                badgeText: daysUntil == 1 ? "明天休息" : "还有 \(daysUntil) 天",
                badgeStyle: .tintedPositive,
                targetDate: nextWeekOff.date
            )
        }

        return RestSummary(
            overline: "本周休息提醒",
            headline: "本周暂未安排休息",
            badgeText: "本周满勤",
            badgeStyle: .warning,
            targetDate: todayStart
        )
    }

    var body: some View {
        let summary = restSummary

        VStack(alignment: .leading, spacing: 12) {
            Button {
                onSelectDate(summary.targetDate)
            } label: {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous)
                            .fill(iconTileBackground)
                            .frame(width: 36, height: 36)

                        Image(systemName: isTodayOff ? "cup.and.saucer.fill" : "cup.and.saucer")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(iconForeground)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(summary.overline)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(AppTheme.textMuted)
                            .lineLimit(1)
                            .contentTransition(.numericText())

                        Text(summary.headline)
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .contentTransition(.numericText())
                    }

                    Spacer(minLength: 8)

                    summaryBadge(text: summary.badgeText, style: summary.badgeStyle)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.tactileCard)

            if !hasMyScheduleThisWeek {
                Text("导入本周排班表后，将按周一至周日展示你的休息安排")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: 6) {
                    ForEach(daySlots) { slot in
                        dayCellButton(for: slot)
                    }
                }
            }
        }
        .padding(14)
        .solidCardSurface(
            cornerRadius: AppTheme.cardRadius,
            highlightedBorder: isTodayOff ? AppTheme.positive.opacity(0.45) : nil
        )
        .animation(AppMotion.responsive(AppMotion.layout, reduceMotion: reduceMotion), value: summary.headline)
    }

    // MARK: - Subviews

    private var iconTileBackground: Color {
        if isTodayOff { return AppTheme.positive }
        if hasUpcomingRest { return AppTheme.positive.opacity(0.14) }
        return AppTheme.raised
    }

    private var iconForeground: Color {
        if isTodayOff { return AppTheme.onSemanticFill }
        if hasUpcomingRest { return AppTheme.positive }
        return AppTheme.textMuted
    }

    @ViewBuilder
    private func summaryBadge(text: String, style: BadgeStyle) -> some View {
        let fg: Color
        let bg: Color
        let border: Color

        switch style {
        case .solidPositive:
            fg = AppTheme.onSemanticFill
            bg = AppTheme.positive
            border = Color.clear
        case .tintedPositive:
            fg = AppTheme.positive
            bg = AppTheme.positive.opacity(0.14)
            border = Color.clear
        case .warning:
            fg = AppTheme.warning
            bg = AppTheme.warning.opacity(0.14)
            border = Color.clear
        case .neutral:
            fg = AppTheme.textSecondary
            bg = AppTheme.raised
            border = AppTheme.hairline
        case .accentMuted:
            fg = AppTheme.accent
            bg = AppTheme.raised
            border = AppTheme.hairline
        }

        Text(text)
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(fg)
            .contentTransition(.numericText())
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous)
                    .fill(bg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous)
                    .strokeBorder(border, lineWidth: 1)
            )
    }

    private func dayCellButton(for slot: WeeklyRestDaySlot) -> some View {
        let slotDay = calendar.startOfDay(for: slot.date)
        let isToday = calendar.isDate(slotDay, inSameDayAs: todayStart)
        let isPast = slotDay < todayStart
        let isOff = slot.entry?.shiftType == .off

        let cellFill: Color
        let cellStroke: Color
        let cellForeground: Color

        if isOff {
            if isToday {
                cellFill = AppTheme.positive
                cellStroke = Color.clear
                cellForeground = AppTheme.onSemanticFill
            } else if isPast {
                cellFill = AppTheme.positive.opacity(0.08)
                cellStroke = Color.clear
                cellForeground = AppTheme.positive.opacity(0.7)
            } else {
                cellFill = AppTheme.positive.opacity(0.16)
                cellStroke = AppTheme.positive.opacity(0.45)
                cellForeground = AppTheme.positive
            }
        } else {
            if isToday {
                cellFill = AppTheme.raised
                cellStroke = AppTheme.accent.opacity(0.5)
                cellForeground = AppTheme.accent
            } else if isPast {
                cellFill = AppTheme.raised.opacity(0.35)
                cellStroke = Color.clear
                cellForeground = AppTheme.textMuted.opacity(0.75)
            } else {
                cellFill = AppTheme.raised.opacity(0.75)
                cellStroke = Color.clear
                cellForeground = AppTheme.textSecondary
            }
        }

        let valueText: String
        if isOff {
            valueText = shortRestLabel(for: slot.entry?.rawShiftLabel ?? "休")
        } else {
            valueText = "\(calendar.component(.day, from: slot.date))"
        }

        return Button {
            onSelectDate(slot.date)
        } label: {
            VStack(spacing: 3) {
                Text(weekdayChar(for: slot.date))
                    .font(.caption2.weight(isToday ? .semibold : .regular))

                Text(valueText)
                    .font(isOff ? .caption2.weight(.semibold) : .caption2.weight(isToday ? .semibold : .medium).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                Circle()
                    .fill(isToday ? (isOff ? AppTheme.onSemanticFill : AppTheme.accent) : Color.clear)
                    .frame(width: 4, height: 4)
            }
            .foregroundStyle(cellForeground)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(cellFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(cellStroke, lineWidth: 1)
            )
        }
        .buttonStyle(.tactileControl)
    }

    // MARK: - Helpers

    private func consecutiveOffCountStartingToday() -> Int {
        guard let todayIndex = daySlots.firstIndex(where: { calendar.isDate($0.date, inSameDayAs: todayStart) }) else {
            return 0
        }
        var count = 0
        for idx in todayIndex..<daySlots.count {
            if daySlots[idx].entry?.shiftType == .off {
                count += 1
            } else {
                break
            }
        }
        return count
    }

    private func weekdayChar(for date: Date) -> String {
        let symbols = ["日", "一", "二", "三", "四", "五", "六"]
        let idx = calendar.component(.weekday, from: date) - 1
        guard symbols.indices.contains(idx) else { return "" }
        return symbols[idx]
    }

    private func shortWeekday(for date: Date) -> String {
        "周" + weekdayChar(for: date)
    }

    private func slashMonthDay(for date: Date) -> String {
        let month = calendar.component(.month, from: date)
        let day = calendar.component(.day, from: date)
        return "\(month)/\(day)"
    }

    private func shortRestLabel(for rawLabel: String) -> String {
        let trimmed = rawLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "休" }
        if trimmed.count <= 2 { return trimmed }
        if trimmed.contains("年假") { return "年假" }
        if trimmed.contains("调休") { return "调休" }
        if trimmed.contains("公休") { return "公休" }
        if trimmed.contains("请假") { return "请假" }
        return "休"
    }

    private func daysBetween(_ from: Date, _ to: Date) -> Int {
        let start = calendar.startOfDay(for: from)
        let end = calendar.startOfDay(for: to)
        return calendar.dateComponents([.day], from: start, to: end).day ?? 0
    }
}
