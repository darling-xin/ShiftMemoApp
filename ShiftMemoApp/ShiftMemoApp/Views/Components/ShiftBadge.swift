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
        HStack(spacing: compact ? 4 : 6) {
            Circle()
                .fill(shiftType.badgeColor)
                .frame(width: 6, height: 6)

            if hasDistinctRaw, let rawLabel {
                Text(rawLabel)
                    .font(compact ? .caption2.weight(.medium) : .caption.weight(.medium))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(compact ? 0.72 : 1.0)
                if !hideCategoryLabel {
                    Text(shiftType.rawValue)
                        .font(compact ? .caption2 : .caption)
                        .foregroundStyle(AppTheme.textMuted)
                        .lineLimit(1)
                        .fixedSize(horizontal: compact, vertical: false)
                }
            } else {
                Text(shiftType.rawValue)
                    .font(compact ? .caption2.weight(.medium) : .caption.weight(.medium))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(compact ? 0.75 : 1.0)
            }
        }
        .padding(.horizontal, compact ? 6 : 8)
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

/// 首页视觉重心：拉丝金属挂绳工牌（正面：今日+明日班次；轻点/翻转 180° 背面：本周 7 天打卡孔 + 同班搭子 + 快速改班）
struct HeroMyShiftCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    let myName: String
    var myCategoryTitle: String = StaffCategory.thirdParty.rawValue
    let todayEntry: ShiftEntry?
    let tomorrowEntry: ShiftEntry?
    var weekSlots: [WeeklyRestDaySlot] = []
    var todayPartners: ShiftPartnerResult? = nil
    let onSelectToday: () -> Void
    let onSelectTomorrow: () -> Void

    @State private var isFlipped: Bool = false
    @State private var flipTrigger: Int = 0

    var body: some View {
        VStack(spacing: 0) {
            // 编织挂绳与主题色金属卡扣
            lanyardAssembly
                .zIndex(2)

            ZStack {
                frontCard
                    .modifier(BadgeFlipModifier(angle: isFlipped ? 180 : 0, isBack: false))

                backCard
                    .modifier(BadgeFlipModifier(angle: isFlipped ? 180 : 0, isBack: true))
            }
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.34 : 0.08),
                radius: 10,
                x: 0,
                y: 4
            )
        }
        .sensoryFeedback(.impact(weight: .light), trigger: flipTrigger)
    }

    // MARK: - 挂绳与金属卡扣

    private var lanyardAssembly: some View {
        VStack(spacing: -2) {
            // 顶部细挂绳织带
            HStack(spacing: 6) {
                Rectangle()
                    .fill(AppTheme.accentFill.opacity(0.88))
                    .frame(width: 14, height: 14)
                    .overlay(
                        Rectangle()
                            .stroke(Color.white.opacity(0.32), style: StrokeStyle(lineWidth: 0.8, dash: [2, 2]))
                            .padding(.horizontal, 2)
                    )
            }

            // 金属旋转卡扣
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [AppTheme.metalLight, AppTheme.metalDark],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 34, height: 12)
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(AppTheme.accent.opacity(0.55), lineWidth: 1)
                )
        }
        .offset(y: 6)
        .allowsHitTesting(false)
    }

    // MARK: - 正面：今日 + 明日并排工牌

    private var frontCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 顶部工牌槽孔
            HStack {
                Spacer()
                Capsule()
                    .fill(AppTheme.bg)
                    .frame(width: 44, height: 6)
                    .overlay(Capsule().strokeBorder(AppTheme.hairline, lineWidth: 0.8))
                Spacer()
            }
            .padding(.top, 4)

            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(myCategoryTitle)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(AppTheme.textMuted)
                    Text(myName.isEmpty ? "Kyle" : myName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                }

                Spacer()

                Button {
                    toggleFlip()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.2.squarepath")
                            .font(.caption2.weight(.semibold))
                        Text("背面搭子")
                            .font(.caption2.weight(.medium))
                    }
                    .foregroundStyle(AppTheme.textSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous)
                            .fill(AppTheme.paper.opacity(0.75))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous)
                            .strokeBorder(AppTheme.hairline, lineWidth: 1)
                    )
                }
                .buttonStyle(.tactileControl)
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
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 16)
        .background(BrushedMetalCardSurface(cornerRadius: AppTheme.cardRadius + 2))
        .onTapGesture {
            toggleFlip()
        }
    }

    // MARK: - 背面：本周 7 天打孔考勤条 + 同班搭子 + 跳转排班

    private var backCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Spacer()
                Capsule()
                    .fill(AppTheme.bg)
                    .frame(width: 44, height: 6)
                    .overlay(Capsule().strokeBorder(AppTheme.hairline, lineWidth: 0.8))
                Spacer()
            }
            .padding(.top, 4)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("工牌背面 · 本周打孔与搭子")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(todayPartners?.ruleTitle ?? "同班搭子实时匹配")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textMuted)
                }
                Spacer()
                Button {
                    toggleFlip()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.uturn.left")
                            .font(.caption2.weight(.semibold))
                        Text("回正面")
                            .font(.caption2.weight(.medium))
                    }
                    .foregroundStyle(AppTheme.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous)
                            .fill(AppTheme.paper.opacity(0.85))
                    )
                }
                .buttonStyle(.tactileControl)
            }

            // 本周 7 天打卡孔
            if !weekSlots.isEmpty {
                HStack(spacing: 6) {
                    ForEach(weekSlots) { slot in
                        let isToday = Calendar.mondayFirst.isDateInToday(slot.date)
                        let shiftType = slot.entry?.shiftType
                        VStack(spacing: 4) {
                            Text(shortWeekdayChar(slot.date))
                                .font(.system(size: 10, weight: isToday ? .bold : .medium))
                                .foregroundStyle(isToday ? AppTheme.accent : AppTheme.textMuted)
                            Circle()
                                .fill(shiftType?.badgeColor ?? AppTheme.bg)
                                .frame(width: 14, height: 14)
                                .overlay(
                                    Circle()
                                        .strokeBorder(isToday ? AppTheme.textPrimary : AppTheme.hairline, lineWidth: isToday ? 1.5 : 1)
                                )
                            Text(slot.entry.map { String($0.rawShiftLabel.prefix(2)) } ?? "·")
                                .font(.system(size: 9))
                                .foregroundStyle(AppTheme.textSecondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 8)
                .background(
                    RoundedRectangle(cornerRadius: AppTheme.innerCardRadius, style: .continuous)
                        .fill(AppTheme.paper.opacity(0.75))
                )
            }

            // 同班搭子摘要与快捷跳转
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("今日搭子")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textMuted)
                    if let result = todayPartners, !result.partners.isEmpty {
                        Text(result.partnerNamesSummary)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)
                    } else {
                        Text(todayPartners?.emptyReason ?? "暂无匹配搭子")
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                Button {
                    onSelectToday()
                } label: {
                    Text("查看/改班")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.onAccent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous)
                                .fill(AppTheme.accentFill)
                        )
                }
                .buttonStyle(.tactileControl)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 16)
        .background(BrushedMetalCardSurface(cornerRadius: AppTheme.cardRadius + 2, tintOverlay: AppTheme.accent))
        .onTapGesture {
            toggleFlip()
        }
    }

    private func toggleFlip() {
        flipTrigger += 1
        withAnimation(AppMotion.responsive(.snappy(duration: 0.44, extraBounce: 0.04), reduceMotion: reduceMotion)) {
            isFlipped.toggle()
        }
    }

    private func formattedShortDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 E"
        return formatter.string(from: date)
    }

    private func shortWeekdayChar(_ date: Date) -> String {
        let symbols = ["日", "一", "二", "三", "四", "五", "六"]
        let idx = Calendar.mondayFirst.component(.weekday, from: date) - 1
        return symbols.indices.contains(idx) ? symbols[idx] : ""
    }
}

private struct BadgeFlipModifier: ViewModifier, Animatable {
    var angle: Double
    let isBack: Bool

    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    func body(content: Content) -> some View {
        let norm = angle.truncatingRemainder(dividingBy: 360)
        let absAngle = norm < 0 ? norm + 360 : norm
        let showingBack = absAngle >= 90 && absAngle <= 270
        let visible = isBack ? showingBack : !showingBack

        return content
            .rotation3DEffect(
                .degrees(isBack ? angle + 180 : angle),
                axis: (x: 0, y: 1, z: 0),
                perspective: 0.5
            )
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(visible)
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
                        .foregroundStyle(isPrimary ? AppTheme.onHero.opacity(0.82) : AppTheme.textSecondary)
                    Spacer()
                    Text(subtitle)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(isPrimary ? AppTheme.onHero.opacity(0.72) : AppTheme.textMuted)
                        .contentTransition(.numericText())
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
                        .foregroundStyle(isPrimary ? AppTheme.onHero.opacity(0.82) : AppTheme.textSecondary)
                } else {
                    Text("未导入")
                        .font(.headline.weight(.medium))
                        .foregroundStyle(isPrimary ? AppTheme.onHero.opacity(0.9) : AppTheme.textSecondary)
                    Text("点此查看排班")
                        .font(.caption2)
                        .foregroundStyle(isPrimary ? AppTheme.onHero.opacity(0.72) : AppTheme.textMuted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: AppTheme.innerCardRadius, style: .continuous)
                    .fill(isPrimary ? AppTheme.heroSurface : AppTheme.paper.opacity(0.86))
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppTheme.innerCardRadius, style: .continuous)
                    .strokeBorder(isPrimary ? Color.clear : AppTheme.hairline, lineWidth: 1)
            )
        }
        .buttonStyle(.tactileCard)
    }
}
