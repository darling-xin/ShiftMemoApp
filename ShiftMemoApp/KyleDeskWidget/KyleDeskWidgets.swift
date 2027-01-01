import WidgetKit
import SwiftUI

// MARK: - 独立快照读取（与主 App WidgetSnapshotStore 保持 Codable 字段一致）

struct KyleDeskWidgetSnapshot: Codable {
    var updatedAt: Date
    var myName: String
    var todayShiftLabel: String
    var todayShiftTypeRaw: String
    var tomorrowShiftLabel: String
    var tomorrowShiftTypeRaw: String
    var todayPartnersSummary: String
    var nextRestSummary: String
    var weatherSummary: String
    var outfitHeadline: String
    var nearestCountdownTitle: String
    var nearestCountdownDays: Int?

    static let appGroupID = "group.com.personal.ShiftMemoApp"
    static let storageKey = "kyledesk_widget_snapshot_v1"

    static func load() -> KyleDeskWidgetSnapshot {
        if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) != nil,
           let defaults = UserDefaults(suiteName: appGroupID),
           let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(KyleDeskWidgetSnapshot.self, from: data) {
            return decoded
        }
        return .preview
    }

    static let preview = KyleDeskWidgetSnapshot(
        updatedAt: .now,
        myName: "Kyle",
        todayShiftLabel: "正1",
        todayShiftTypeRaw: "早班",
        tomorrowShiftLabel: "中1",
        tomorrowShiftTypeRaw: "中班",
        todayPartnersSummary: "陈浩、周雅婷",
        nextRestSummary: "2天后休",
        weatherSummary: "晴朗 12°/20°",
        outfitHeadline: "风衣 / 夹克 + 长袖",
        nearestCountdownTitle: "发薪日",
        nearestCountdownDays: 10
    )
}

struct KyleDeskEntry: TimelineEntry {
    let date: Date
    let snapshot: KyleDeskWidgetSnapshot
}

struct KyleDeskProvider: TimelineProvider {
    func placeholder(in context: Context) -> KyleDeskEntry {
        KyleDeskEntry(date: .now, snapshot: .preview)
    }

    func getSnapshot(in context: Context, completion: @escaping (KyleDeskEntry) -> Void) {
        completion(KyleDeskEntry(date: .now, snapshot: KyleDeskWidgetSnapshot.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<KyleDeskEntry>) -> Void) {
        let entry = KyleDeskEntry(date: .now, snapshot: KyleDeskWidgetSnapshot.load())
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 30, to: .now) ?? .now.addingTimeInterval(1800)
        completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
    }
}

private func shiftDotColor(for typeRaw: String) -> Color {
    switch typeRaw {
    case "早班": return Color(red: 0.910, green: 0.416, blue: 0.063)
    case "中班": return Color(red: 0.008, green: 0.518, blue: 0.780)
    case "夜班": return Color(red: 0.357, green: 0.310, blue: 0.910)
    case "休息": return Color(red: 0.063, green: 0.639, blue: 0.396)
    default: return Color.secondary
    }
}

struct KyleDeskShiftWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: KyleDeskEntry

    private var s: KyleDeskWidgetSnapshot { entry.snapshot }

    var body: some View {
        switch family {
        case .systemSmall:
            smallView
        case .systemMedium:
            mediumView
        case .accessoryRectangular:
            accessoryRectangularView
        case .accessoryInline:
            accessoryInlineView
        default:
            smallView
        }
    }

    private var smallView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("KyleDesk")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(s.nextRestSummary)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color(red: 0.086, green: 0.639, blue: 0.290))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("今天")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                HStack(spacing: 5) {
                    Circle()
                        .fill(shiftDotColor(for: s.todayShiftTypeRaw))
                        .frame(width: 7, height: 7)
                    Text(s.todayShiftLabel)
                        .font(.title3.weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }

            Divider()

            HStack {
                Text("明天")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: 4) {
                    Circle()
                        .fill(shiftDotColor(for: s.tomorrowShiftTypeRaw))
                        .frame(width: 6, height: 6)
                    Text(s.tomorrowShiftLabel)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
            }
        }
    }

    private var mediumView: some View {
        HStack(spacing: 12) {
            // 左侧：迷你拉丝金属工牌
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(s.myName)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(s.nextRestSummary)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color(red: 0.086, green: 0.639, blue: 0.290))
                }

                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("今天").font(.system(size: 10)).foregroundStyle(.secondary)
                        HStack(spacing: 4) {
                            Circle().fill(shiftDotColor(for: s.todayShiftTypeRaw)).frame(width: 6, height: 6)
                            Text(s.todayShiftLabel).font(.headline.weight(.bold)).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("明天").font(.system(size: 10)).foregroundStyle(.secondary)
                        HStack(spacing: 4) {
                            Circle().fill(shiftDotColor(for: s.tomorrowShiftTypeRaw)).frame(width: 6, height: 6)
                            Text(s.tomorrowShiftLabel).font(.headline.weight(.bold)).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                Text("搭子：\(s.todayPartnersSummary)")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Divider()

            // 右侧：天气穿搭 + 最近倒计时
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.weatherSummary)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Text(s.outfitHeadline)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                if let days = s.nearestCountdownDays {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.nearestCountdownTitle)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Text(days == 0 ? "就在今天" : "还有 \(days) 天")
                            .font(.subheadline.weight(.bold).monospacedDigit())
                    }
                }
            }
            .frame(width: 112, alignment: .leading)
        }
    }

    private var accessoryRectangularView: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("今 \(s.todayShiftLabel) · 明 \(s.tomorrowShiftLabel)")
                .font(.headline)
                .lineLimit(1)
            Text("\(s.nextRestSummary) · \(s.weatherSummary)")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private var accessoryInlineView: some View {
        Text("今\(s.todayShiftLabel) 明\(s.tomorrowShiftLabel) · \(s.nextRestSummary)")
    }
}

struct KyleDeskShiftWidget: Widget {
    let kind: String = "KyleDeskShiftWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: KyleDeskProvider()) { entry in
            KyleDeskShiftWidgetEntryView(entry: entry)
                .containerBackground(for: .widget) {
                    LinearGradient(
                        colors: [
                            Color(red: 0.969, green: 0.957, blue: 0.933),
                            Color(red: 0.937, green: 0.914, blue: 0.875)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
        }
        .configurationDisplayName("KyleDesk 排班工牌")
        .description("查看今日与明日班次、同班搭子、天气穿搭及最近倒计时。")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}
