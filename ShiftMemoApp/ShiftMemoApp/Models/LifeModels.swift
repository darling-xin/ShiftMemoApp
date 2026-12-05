import Foundation
import SwiftData
import SwiftUI

// MARK: - 1. 订阅统计与到期提醒

enum BillingCycle: String, Codable, CaseIterable, Identifiable {
    case monthly = "月付"
    case quarterly = "季付"
    case yearly = "年付"

    var id: String { rawValue }

    var monthlyMultiplier: Double {
        switch self {
        case .monthly: return 1.0
        case .quarterly: return 1.0 / 3.0
        case .yearly: return 1.0 / 12.0
        }
    }

    var yearlyMultiplier: Double {
        switch self {
        case .monthly: return 12.0
        case .quarterly: return 4.0
        case .yearly: return 1.0
        }
    }
}

enum AccentPalette: String, Codable, CaseIterable, Identifiable {
    case blue, indigo, purple, pink, orange, teal, green, red

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .blue: return Color(red: 0.000, green: 0.384, blue: 0.878)   // #0062E0 电光蓝
        case .indigo: return Color(red: 0.357, green: 0.310, blue: 0.910) // #5B4FE8 靛紫
        case .purple: return Color(red: 0.545, green: 0.239, blue: 1.000) // #8B3DFF 亮紫
        case .pink: return Color(red: 0.878, green: 0.149, blue: 0.439)   // #E02670 玫粉
        case .orange: return Color(red: 0.918, green: 0.416, blue: 0.071) // #EA6A12 活力橙
        case .teal: return Color(red: 0.031, green: 0.569, blue: 0.698)   // #0891B2 青绿
        case .green: return Color(red: 0.020, green: 0.588, blue: 0.412)  // #059669 翡翠绿
        case .red: return Color(red: 0.863, green: 0.149, blue: 0.149)    // #DC2626 珊瑚红
        }
    }

    var label: String {
        switch self {
        case .blue: return "海蓝"
        case .indigo: return "靛蓝"
        case .purple: return "星紫"
        case .pink: return "绯红"
        case .orange: return "暖橙"
        case .teal: return "青绿"
        case .green: return "森绿"
        case .red: return "珊瑚"
        }
    }
}

@Model
final class SubscriptionItem {
    var id: UUID
    var name: String
    var price: Double
    var cycleRaw: String
    var nextBillingDate: Date
    var remindDaysBefore: Int
    var remindEnabled: Bool
    var iconName: String
    var paletteRaw: String
    var note: String
    var createdAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        price: Double,
        cycle: BillingCycle = .monthly,
        nextBillingDate: Date,
        remindDaysBefore: Int = 3,
        remindEnabled: Bool = true,
        iconName: String = "creditcard.fill",
        palette: AccentPalette = .blue,
        note: String = "",
        createdAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.price = price
        self.cycleRaw = cycle.rawValue
        self.nextBillingDate = Calendar.current.startOfDay(for: nextBillingDate)
        self.remindDaysBefore = remindDaysBefore
        self.remindEnabled = remindEnabled
        self.iconName = iconName
        self.paletteRaw = palette.rawValue
        self.note = note
        self.createdAt = createdAt
    }

    var cycle: BillingCycle {
        get { BillingCycle(rawValue: cycleRaw) ?? .monthly }
        set { cycleRaw = newValue.rawValue }
    }

    var palette: AccentPalette {
        get { AccentPalette(rawValue: paletteRaw) ?? .blue }
        set { paletteRaw = newValue.rawValue }
    }

    var monthlyCost: Double { price * cycle.monthlyMultiplier }
    var yearlyCost: Double { price * cycle.yearlyMultiplier }

    var daysUntilRenewal: Int {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let target = cal.startOfDay(for: nextBillingDate)
        return cal.dateComponents([.day], from: today, to: target).day ?? 0
    }

    var isExpiringSoon: Bool {
        daysUntilRenewal <= remindDaysBefore
    }

    /// 续期顺延到下一周期
    func advanceToNextCycle() {
        let cal = Calendar.current
        switch cycle {
        case .monthly:
            nextBillingDate = cal.date(byAdding: .month, value: 1, to: nextBillingDate) ?? nextBillingDate
        case .quarterly:
            nextBillingDate = cal.date(byAdding: .month, value: 3, to: nextBillingDate) ?? nextBillingDate
        case .yearly:
            nextBillingDate = cal.date(byAdding: .year, value: 1, to: nextBillingDate) ?? nextBillingDate
        }
    }
}

// MARK: - 2. 生日倒计时 & 自定义图标倒计时

enum CountdownCategory: String, Codable, CaseIterable, Identifiable {
    case birthday = "生日倒计时"
    case custom = "自定义倒计时"

    var id: String { rawValue }
}

enum BirthdayRelation: String, Codable, CaseIterable, Identifiable {
    case selfUser = "我自己"
    case family = "家人"
    case friend = "朋友"
    case partner = "恋人"

    var id: String { rawValue }
}

@Model
final class CountdownEvent {
    var id: UUID
    var title: String
    var categoryRaw: String
    var relationRaw: String
    var targetDate: Date
    var repeatYearly: Bool
    var iconName: String
    var paletteRaw: String
    var note: String
    var createdAt: Date

    static let selectableIcons: [String] = [
        "birthday.cake.fill", "gift.fill", "heart.fill", "airplane.departure",
        "star.fill", "sparkles", "gamecontroller.fill", "popcorn.fill",
        "banknote.fill", "graduationcap.fill", "bag.fill", "calendar.badge.clock",
        "music.mic", "beach.umbrella.fill", "tram.fill", "fork.knife",
        "figure.run", "pawprint.fill", "house.fill", "cross.case.fill",
        "book.fill", "trophy.fill", "car.fill", "fireworks"
    ]

    /// 根据事件名称关键词自动匹配合适的 SF Symbol 图标与主题色
    static func suggestedStyle(for title: String) -> (icon: String, palette: AccentPalette)? {
        let rules: [([String], String, AccentPalette)] = [
            (["生日", "生辰"], "birthday.cake.fill", .pink),
            (["纪念日", "恋爱", "结婚", "表白", "约会"], "heart.fill", .red),
            (["旅行", "旅游", "出发", "机票", "航班", "飞"], "airplane.departure", .blue),
            (["高铁", "火车", "回家", "返乡"], "tram.fill", .teal),
            (["发薪", "工资", "奖金", "还款", "信用卡"], "banknote.fill", .green),
            (["考试", "考证", "毕业", "开学", "答辩"], "graduationcap.fill", .indigo),
            (["演唱会", "音乐节", "live", "Live"], "music.mic", .purple),
            (["电影", "首映", "上映"], "popcorn.fill", .orange),
            (["游戏", "发售", "DLC", "Switch", "PS5"], "gamecontroller.fill", .indigo),
            (["休假", "年假", "假期", "放假", "调休"], "beach.umbrella.fill", .teal),
            (["春节", "过年", "元旦", "跨年", "除夕"], "fireworks", .red),
            (["聚餐", "火锅", "吃饭", "餐厅"], "fork.knife", .orange),
            (["马拉松", "跑步", "健身", "比赛"], "figure.run", .green),
            (["体检", "复查", "医院", "疫苗"], "cross.case.fill", .red),
            (["搬家", "入住", "房租", "交房"], "house.fill", .blue),
            (["宠物", "猫", "狗"], "pawprint.fill", .orange),
            (["购物", "双十一", "618", "快递"], "bag.fill", .pink),
            (["驾照", "提车", "自驾"], "car.fill", .blue)
        ]
        for (keywords, icon, palette) in rules where keywords.contains(where: { title.contains($0) }) {
            return (icon, palette)
        }
        return nil
    }

    init(
        id: UUID = UUID(),
        title: String,
        category: CountdownCategory = .custom,
        relation: BirthdayRelation = .friend,
        targetDate: Date,
        repeatYearly: Bool = false,
        iconName: String = "star.fill",
        palette: AccentPalette = .orange,
        note: String = "",
        createdAt: Date = .now
    ) {
        self.id = id
        self.title = title
        self.categoryRaw = category.rawValue
        self.relationRaw = relation.rawValue
        self.targetDate = Calendar.current.startOfDay(for: targetDate)
        self.repeatYearly = repeatYearly
        self.iconName = iconName
        self.paletteRaw = palette.rawValue
        self.note = note
        self.createdAt = createdAt
    }

    var category: CountdownCategory {
        get { CountdownCategory(rawValue: categoryRaw) ?? .custom }
        set { categoryRaw = newValue.rawValue }
    }

    var relation: BirthdayRelation {
        get { BirthdayRelation(rawValue: relationRaw) ?? .friend }
        set { relationRaw = newValue.rawValue }
    }

    var palette: AccentPalette {
        get { AccentPalette(rawValue: paletteRaw) ?? .orange }
        set { paletteRaw = newValue.rawValue }
    }

    /// 自动计算下一次目标日期（生日/每年循环事件跨年后自动滚动到下一年）
    var nextOccurrenceDate: Date {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let base = cal.startOfDay(for: targetDate)

        guard repeatYearly || category == .birthday else {
            return base
        }

        let monthDay = cal.dateComponents([.month, .day], from: base)
        let currentYear = cal.component(.year, from: today)
        var candidateComps = DateComponents(year: currentYear, month: monthDay.month, day: monthDay.day)
        if let candidate = cal.date(from: candidateComps) {
            if candidate >= today {
                return candidate
            }
            candidateComps.year = currentYear + 1
            return cal.date(from: candidateComps) ?? base
        }
        return base
    }

    var daysRemaining: Int {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        return cal.dateComponents([.day], from: today, to: nextOccurrenceDate).day ?? 0
    }
}

// MARK: - 3. 想买清单（预计价格统计 + 分组）

@Model
final class WishBuyItem {
    var id: UUID
    var name: String
    var estimatedPrice: Double
    var groupName: String
    var isPurchased: Bool
    var note: String
    var createdAt: Date
    var purchasedAt: Date?

    static let defaultGroups: [String] = ["数码外设", "居家生活", "服饰鞋包", "游戏周边", "其他"]

    init(
        id: UUID = UUID(),
        name: String,
        estimatedPrice: Double,
        groupName: String = "数码外设",
        isPurchased: Bool = false,
        note: String = "",
        createdAt: Date = .now,
        purchasedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.estimatedPrice = estimatedPrice
        self.groupName = groupName
        self.isPurchased = isPurchased
        self.note = note
        self.createdAt = createdAt
        self.purchasedAt = purchasedAt
    }
}

// MARK: - 4. 想去的地方 & 当地想玩/想看清单

enum PlaceActivityKind: String, Codable, CaseIterable, Identifiable {
    case play = "想玩"
    case watch = "想看"
    case eat = "想吃"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .play: return "figure.walk"
        case .watch: return "eyes"
        case .eat: return "fork.knife"
        }
    }

    var accentColor: Color {
        AppTheme.textSecondary
    }
}

@Model
final class PlaceToVisit {
    var id: UUID
    var name: String
    var region: String
    var note: String
    var createdAt: Date

    @Relationship(deleteRule: .cascade, inverse: \PlaceActivity.place)
    var activities: [PlaceActivity]

    init(
        id: UUID = UUID(),
        name: String,
        region: String = "",
        note: String = "",
        createdAt: Date = .now,
        activities: [PlaceActivity] = []
    ) {
        self.id = id
        self.name = name
        self.region = region
        self.note = note
        self.createdAt = createdAt
        self.activities = activities
    }

    var completedCount: Int {
        activities.filter(\.isDone).count
    }
}

@Model
final class PlaceActivity {
    var id: UUID
    var title: String
    var kindRaw: String
    var isDone: Bool
    var note: String
    var createdAt: Date
    var place: PlaceToVisit?

    init(
        id: UUID = UUID(),
        title: String,
        kind: PlaceActivityKind = .play,
        isDone: Bool = false,
        note: String = "",
        createdAt: Date = .now,
        place: PlaceToVisit? = nil
    ) {
        self.id = id
        self.title = title
        self.kindRaw = kind.rawValue
        self.isDone = isDone
        self.note = note
        self.createdAt = createdAt
        self.place = place
    }

    var kind: PlaceActivityKind {
        get { PlaceActivityKind(rawValue: kindRaw) ?? .play }
        set { kindRaw = newValue.rawValue }
    }
}
