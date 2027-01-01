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

// MARK: - 3. 想买清单（电商链接导入 · 历史低价 · 跨平台比价 · Folia 收藏磁贴）

enum EcommercePlatform: String, Codable, CaseIterable, Identifiable {
    case jd = "京东"
    case taobao = "淘宝"
    case tmall = "天猫"
    case pdd = "拼多多"
    case apple = "Apple"
    case other = "网购链接"
    case manual = "心愿单"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .jd: return "京东"
        case .taobao: return "淘宝"
        case .tmall: return "天猫"
        case .pdd: return "拼多多"
        case .apple: return "Apple"
        case .other: return "网购"
        case .manual: return "心愿"
        }
    }

    var systemImage: String {
        switch self {
        case .jd: return "shippingbox.fill"
        case .taobao: return "bag.fill"
        case .tmall: return "crown.fill"
        case .pdd: return "tag.fill"
        case .apple: return "apple.logo"
        case .other: return "link"
        case .manual: return "sparkles"
        }
    }

    var brandColor: Color {
        switch self {
        case .jd: return Color(red: 0.882, green: 0.145, blue: 0.106)     // #E1251B
        case .taobao: return Color(red: 1.000, green: 0.314, blue: 0.000) // #FF5000
        case .tmall: return Color(red: 0.898, green: 0.000, blue: 0.216)  // #E50037
        case .pdd: return Color(red: 0.878, green: 0.180, blue: 0.141)    // #E02E24
        case .apple: return Color(red: 0.200, green: 0.200, blue: 0.220)
        case .other: return Color(red: 0.031, green: 0.569, blue: 0.698)
        case .manual: return AppTheme.accent
        }
    }

    static func resolve(_ raw: String) -> EcommercePlatform {
        if let exact = EcommercePlatform(rawValue: raw) { return exact }
        let lower = raw.lowercased()
        if lower.contains("jd") || raw.contains("京东") { return .jd }
        if lower.contains("tmall") || raw.contains("天猫") { return .tmall }
        if lower.contains("taobao") || raw.contains("淘宝") { return .taobao }
        if lower.contains("pdd") || lower.contains("yangkeduo") || raw.contains("拼多多") { return .pdd }
        if lower.contains("apple") || raw.contains("苹果") { return .apple }
        if !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .other }
        return .manual
    }

    static func detect(from urlOrText: String) -> EcommercePlatform {
        let lower = urlOrText.lowercased()
        if lower.contains("jd.com") || lower.contains("3.cn") || lower.contains("jd.hk")
            || lower.contains("京口令") || urlOrText.contains("【京东】") || urlOrText.contains("京东") {
            return .jd
        }
        if lower.contains("tmall.com") || lower.contains("tmall.hk") || urlOrText.contains("【天猫】") || urlOrText.contains("天猫") {
            return .tmall
        }
        if lower.contains("taobao.com") || lower.contains("m.tb.cn") || lower.contains("tb.cn")
            || lower.contains("e.tb.cn") || urlOrText.contains("【淘宝】") || urlOrText.contains("淘宝") {
            return .taobao
        }
        if lower.contains("yangkeduo.com") || lower.contains("pinduoduo.com") || lower.contains("pdd.com")
            || urlOrText.contains("拼多多") {
            return .pdd
        }
        if lower.contains("apple.com") {
            return .apple
        }
        if lower.contains("http://") || lower.contains("https://") {
            return .other
        }
        return .manual
    }

    func searchURL(for query: String) -> URL? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            return nil
        }
        switch self {
        case .jd:
            return URL(string: "https://so.m.jd.com/ware/search.action?keyword=\(encoded)")
        case .taobao, .tmall:
            return URL(string: "https://s.m.taobao.com/h5?q=\(encoded)")
        case .pdd:
            return URL(string: "https://mobile.yangkeduo.com/search_result.html?search_key=\(encoded)")
        case .apple:
            return URL(string: "https://www.apple.com.cn/search/\(encoded)")
        case .other, .manual:
            return URL(string: "https://m.smzdm.com/search/?s=\(encoded)")
        }
    }
}

struct WishPricePoint: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var date: Date
    var price: Double
    var tag: String = "记录"
}

struct PlatformPriceQuote: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var platformRaw: String
    var price: Double
    var title: String
    var url: String = ""

    var platform: EcommercePlatform {
        EcommercePlatform.resolve(platformRaw)
    }
}

enum WishPriceVerdict: Equatable {
    case historicalLow
    case targetReached
    case nearLow
    case waitPromo
    case tracking

    var label: String {
        switch self {
        case .historicalLow: return "史低好价"
        case .targetReached: return "达目标价"
        case .nearLow: return "接近史低"
        case .waitPromo: return "建议观望"
        case .tracking: return "比价中"
        }
    }

    var systemImage: String {
        switch self {
        case .historicalLow: return "flame.fill"
        case .targetReached: return "target"
        case .nearLow: return "sparkles"
        case .waitPromo: return "clock.fill"
        case .tracking: return "chart.line.uptrend.xyaxis"
        }
    }

    var badgeColor: Color {
        switch self {
        case .historicalLow: return Color(red: 0.063, green: 0.639, blue: 0.396) // #10A365
        case .targetReached: return Color(red: 0.008, green: 0.518, blue: 0.780) // #0284C7
        case .nearLow: return Color(red: 0.910, green: 0.416, blue: 0.063)       // #E86A10
        case .waitPromo: return Color(red: 0.863, green: 0.149, blue: 0.149)     // #DC2626
        case .tracking: return Color(red: 0.45, green: 0.47, blue: 0.52)
        }
    }
}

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

    // SwiftData 轻量迁移安全：所有新增字段均提供默认值或可选类型
    var sourceURL: String = ""
    var canonicalURL: String = ""
    var platformRaw: String = ""
    var productSKU: String = ""
    var coverImageURL: String = ""
    var customCoverData: Data? = nil
    var historicalLowPrice: Double? = nil
    var historicalLowNote: String = ""
    var targetPrice: Double? = nil
    var priceHistoryJSON: String = ""
    var platformQuotesJSON: String = ""
    var isFavoriteTile: Bool = true
    var tileTintHex: String = ""
    var lastPriceCheckAt: Date? = nil

    static let defaultGroups: [String] = ["数码外设", "居家生活", "服饰鞋包", "游戏周边", "其他"]

    init(
        id: UUID = UUID(),
        name: String,
        estimatedPrice: Double,
        groupName: String = "数码外设",
        isPurchased: Bool = false,
        note: String = "",
        createdAt: Date = .now,
        purchasedAt: Date? = nil,
        sourceURL: String = "",
        canonicalURL: String = "",
        platformRaw: String = "",
        productSKU: String = "",
        coverImageURL: String = "",
        customCoverData: Data? = nil,
        historicalLowPrice: Double? = nil,
        historicalLowNote: String = "",
        targetPrice: Double? = nil,
        priceHistoryJSON: String = "",
        platformQuotesJSON: String = "",
        isFavoriteTile: Bool = true,
        tileTintHex: String = "",
        lastPriceCheckAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.estimatedPrice = estimatedPrice
        self.groupName = groupName
        self.isPurchased = isPurchased
        self.note = note
        self.createdAt = createdAt
        self.purchasedAt = purchasedAt
        self.sourceURL = sourceURL
        self.canonicalURL = canonicalURL
        self.platformRaw = platformRaw
        self.productSKU = productSKU
        self.coverImageURL = coverImageURL
        self.customCoverData = customCoverData
        self.historicalLowPrice = historicalLowPrice
        self.historicalLowNote = historicalLowNote
        self.targetPrice = targetPrice
        self.priceHistoryJSON = priceHistoryJSON
        self.platformQuotesJSON = platformQuotesJSON
        self.isFavoriteTile = isFavoriteTile
        self.tileTintHex = tileTintHex
        self.lastPriceCheckAt = lastPriceCheckAt
    }

    var platform: EcommercePlatform {
        get {
            if !platformRaw.isEmpty {
                return EcommercePlatform.resolve(platformRaw)
            }
            if !canonicalURL.isEmpty {
                return EcommercePlatform.detect(from: canonicalURL)
            }
            if !sourceURL.isEmpty {
                return EcommercePlatform.detect(from: sourceURL)
            }
            return .manual
        }
        set {
            platformRaw = newValue.rawValue
        }
    }

    var preferredLinkURL: URL? {
        let candidate = canonicalURL.isEmpty ? sourceURL : canonicalURL
        guard !candidate.isEmpty else { return nil }
        return URL(string: candidate)
    }

    var priceHistory: [WishPricePoint] {
        get {
            guard !priceHistoryJSON.isEmpty,
                  let data = priceHistoryJSON.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([WishPricePoint].self, from: data) else {
                return []
            }
            return decoded.sorted { $0.date < $1.date }
        }
        set {
            let sorted = newValue.sorted { $0.date < $1.date }
            if let data = try? JSONEncoder().encode(sorted),
               let json = String(data: data, encoding: .utf8) {
                priceHistoryJSON = json
            }
        }
    }

    var platformQuotes: [PlatformPriceQuote] {
        get {
            guard !platformQuotesJSON.isEmpty,
                  let data = platformQuotesJSON.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([PlatformPriceQuote].self, from: data) else {
                return []
            }
            return decoded.sorted { $0.price < $1.price }
        }
        set {
            let sorted = newValue.sorted { $0.price < $1.price }
            if let data = try? JSONEncoder().encode(sorted),
               let json = String(data: data, encoding: .utf8) {
                platformQuotesJSON = json
            }
        }
    }

    var effectiveHistoricalLow: Double? {
        var candidates: [Double] = []
        if let low = historicalLowPrice, low > 0 {
            candidates.append(low)
        }
        for pt in priceHistory where pt.price > 0 {
            candidates.append(pt.price)
        }
        for quote in platformQuotes where quote.price > 0 {
            candidates.append(quote.price)
        }
        return candidates.min()
    }

    var diffFromHistoricalLow: Double? {
        guard let low = effectiveHistoricalLow, low > 0, estimatedPrice > 0 else { return nil }
        return estimatedPrice - low
    }

    var priceVerdict: WishPriceVerdict {
        guard estimatedPrice > 0 else { return .tracking }
        if let target = targetPrice, target > 0, estimatedPrice <= target {
            return .targetReached
        }
        guard let low = effectiveHistoricalLow, low > 0 else { return .tracking }
        if estimatedPrice <= low * 1.005 {
            return .historicalLow
        }
        if estimatedPrice <= low * 1.12 {
            return .nearLow
        }
        return .waitPromo
    }

    func recordPriceSnapshot(_ price: Double, tag: String = "记录", date: Date = .now) {
        guard price > 0 else { return }
        var history = priceHistory
        let cal = Calendar.current
        if let existingIdx = history.lastIndex(where: { cal.isDate($0.date, inSameDayAs: date) && $0.tag == tag }) {
            history[existingIdx].price = price
            history[existingIdx].date = date
        } else {
            history.append(WishPricePoint(date: date, price: price, tag: tag))
        }
        priceHistory = history
        if let curLow = historicalLowPrice {
            if price < curLow {
                historicalLowPrice = price
            }
        } else if history.count >= 2 || tag == "史低" || tag == "好价参考" {
            historicalLowPrice = history.map(\.price).min()
        }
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
