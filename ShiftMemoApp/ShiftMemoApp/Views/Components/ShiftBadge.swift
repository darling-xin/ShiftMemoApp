import SwiftUI

/// 专属细节：6px 班次状态圆点 + 6px 极浅圆角中性标签
struct ShiftBadge: View {
    let shiftType: ShiftType
    var rawLabel: String? = nil
    var compact: Bool = false
    var hideCategoryLabel: Bool = false

    private var hasDistinctRaw: Bool {
        if let rawLabel, !rawLabel.isEmpty, rawLabel != shiftType.rawValue {
            return true
        }
        return false
    }

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(shiftType.badgeColor)
                .frame(width: 6, height: 6)

            if hideCategoryLabel {
                Text(rawLabel?.isEmpty == false ? (rawLabel ?? shiftType.rawValue) : shiftType.rawValue)
                    .font(compact ? .caption2.weight(.medium) : .caption.weight(.medium))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
            } else if hasDistinctRaw, let rawLabel {
                Text(rawLabel)
                    .font(compact ? .caption2.weight(.medium) : .caption.weight(.medium))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                Text(shiftType.rawValue)
                    .font(compact ? .caption2 : .caption)
                    .foregroundStyle(AppTheme.textMuted)
                    .lineLimit(1)
            } else {
                Text(shiftType.rawValue)
                    .font(compact ? .caption2.weight(.medium) : .caption.weight(.medium))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous)
                .fill(AppTheme.raised)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous)
                .strokeBorder(AppTheme.hairline, lineWidth: 1)
        )
    }
}

/// 顶部「今日 / 明日班次」工牌卡（页面核心视觉重心）
struct HeroMyShiftCard: View {
    let myName: String
    var myCategoryTitle: String = StaffCategory.thirdParty.rawValue
    let todayEntry: ShiftEntry?
    let tomorrowEntry: ShiftEntry?
    let onSelectToday: () -> Void
    let onSelectTomorrow: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(myCategoryTitle)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.textMuted)
                Spacer()
                Text(myName)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.textSecondary)
            }

            HStack(spacing: 12) {
                ShiftDayTile(
                    dayTitle: "今天",
                    subtitle: formattedShortDate(.now),
                    entry: todayEntry,
                    isPrimary: true,
                    action: onSelectToday
                )

                ShiftDayTile(
                    dayTitle: "明天",
                    subtitle: formattedShortDate(Calendar.mondayFirst.date(byAdding: .day, value: 1, to: .now) ?? .now),
                    entry: tomorrowEntry,
                    isPrimary: false,
                    action: onSelectTomorrow
                )
            }
        }
        .padding(16)
        .solidCardSurface(cornerRadius: AppTheme.cardRadius)
    }

    private func formattedShortDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 E"
        return formatter.string(from: date)
    }
}

private struct ShiftDayTile: View {
    let dayTitle: String
    let subtitle: String
    let entry: ShiftEntry?
    let isPrimary: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(dayTitle)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(isPrimary ? AppTheme.onHero.opacity(0.78) : AppTheme.textSecondary)
                    Spacer()
                    Text(subtitle)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(isPrimary ? AppTheme.onHero.opacity(0.65) : AppTheme.textMuted)
                }

                if let entry {
                    HStack(spacing: 8) {
                        ZStack {
                            if isPrimary {
                                Circle()
                                    .fill(Color.white.opacity(0.92))
                                    .frame(width: 10, height: 10)
                            }
                            Circle()
                                .fill(entry.shiftType.badgeColor)
                                .frame(width: 6, height: 6)
                        }
                        Text(entry.rawShiftLabel)
                            .font(.title3.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .foregroundStyle(isPrimary ? AppTheme.onHero : AppTheme.textPrimary)

                    Text(entry.shiftType.rawValue)
                        .font(.caption)
                        .foregroundStyle(isPrimary ? AppTheme.onHero.opacity(0.78) : AppTheme.textSecondary)
                } else {
                    Text("未导入")
                        .font(.headline.weight(.medium))
                        .foregroundStyle(isPrimary ? AppTheme.onHero.opacity(0.88) : AppTheme.textSecondary)
                    Text("请导入本周排班")
                        .font(.caption2)
                        .foregroundStyle(isPrimary ? AppTheme.onHero.opacity(0.65) : AppTheme.textMuted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: AppTheme.innerCardRadius, style: .continuous)
                    .fill(isPrimary ? AppTheme.heroSurface : AppTheme.raised)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppTheme.innerCardRadius, style: .continuous)
                    .strokeBorder(isPrimary ? Color.clear : AppTheme.hairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}
