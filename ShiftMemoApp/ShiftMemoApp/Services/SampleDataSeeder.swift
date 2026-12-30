import Foundation
import SwiftData

/// 首次启动时注入一周示例排班（含三张表）与影视/游戏备忘，便于直接体验界面
enum SampleDataSeeder {
    private static let hasSeededSchedulesKey = "hasSeededInitialSchedules_v1"

    static func markSchedulesSeededOrManaged() {
        UserDefaults.standard.set(true, forKey: hasSeededSchedulesKey)
    }

    static func seedIfNeeded(context: ModelContext) {
        let shiftDescriptor = FetchDescriptor<ShiftEntry>()
        let existingShifts = (try? context.fetchCount(shiftDescriptor)) ?? 0

        if existingShifts > 0 {
            markSchedulesSeededOrManaged()
        } else if !UserDefaults.standard.bool(forKey: hasSeededSchedulesKey) {
            seedWeeklySchedules(context: context)
            markSchedulesSeededOrManaged()
        }

        let memoDescriptor = FetchDescriptor<MediaMemoItem>()
        if ((try? context.fetchCount(memoDescriptor)) ?? 0) == 0 {
            seedMemos(context: context)
        }

        let subDescriptor = FetchDescriptor<SubscriptionItem>()
        if ((try? context.fetchCount(subDescriptor)) ?? 0) == 0 {
            seedSubscriptions(context: context)
        }

        let countdownDescriptor = FetchDescriptor<CountdownEvent>()
        if ((try? context.fetchCount(countdownDescriptor)) ?? 0) == 0 {
            seedCountdowns(context: context)
        }

        let buyDescriptor = FetchDescriptor<WishBuyItem>()
        if ((try? context.fetchCount(buyDescriptor)) ?? 0) == 0 {
            seedWishBuyItems(context: context)
        }

        let placeDescriptor = FetchDescriptor<PlaceToVisit>()
        if ((try? context.fetchCount(placeDescriptor)) ?? 0) == 0 {
            seedPlaces(context: context)
        }
    }

    static func seedWeeklySchedules(context: ModelContext, anchorDate: Date = .now) {
        let calendar = Calendar.mondayFirst
        // 周一为第一天，周日为最后一天
        let dates = calendar.mondayToSundayDates(for: anchorDate)

        // 1. 第三方人员表（包含默认“我”，使用真实药房/住院班型代码）
        let thirdPartyRows: [(String, [(ShiftType, String)])] = [
            ("林默", [(.morning, "正1"), (.morning, "调配"), (.afternoon, "中1"), (.off, "休"), (.night, "夜辅1"), (.night, "下"), (.morning, "摆药-艾办")]),
            ("陈浩", [(.afternoon, "中2"), (.night, "夜"), (.night, "下"), (.morning, "加药-住院"), (.morning, "正2"), (.afternoon, "中3"), (.off, "调休")]),
            ("周雅婷", [(.night, "夜辅2"), (.night, "下"), (.morning, "01机-住院"), (.morning, "正3"), (.afternoon, "中2"), (.off, "休"), (.morning, "正")]),
            ("赵磊", [(.morning, "正4"), (.morning, "摆药-艾办"), (.morning, "正1"), (.off, "年假"), (.morning, "调配"), (.off, "休"), (.off, "休")])
        ]

        // 2. 医院人员表
        let hospitalRows: [(String, [(ShiftType, String)])] = [
            ("王主任", [(.morning, "正"), (.morning, "正"), (.morning, "正"), (.morning, "正"), (.morning, "正"), (.off, "休"), (.off, "休")]),
            ("李护士长", [(.morning, "正1"), (.morning, "正2"), (.morning, "调配"), (.morning, "正1"), (.morning, "加药-住院"), (.off, "休"), (.off, "休")]),
            ("张药师", [(.afternoon, "中1"), (.morning, "01机-住院"), (.night, "夜"), (.night, "下"), (.morning, "正3"), (.afternoon, "中2"), (.off, "休")]),
            ("刘药师", [(.night, "夜"), (.night, "下"), (.afternoon, "中3"), (.night, "夜辅"), (.night, "下"), (.morning, "正2"), (.morning, "正1")]),
            ("孙技师", [(.morning, "摆药-艾办"), (.afternoon, "中2"), (.morning, "加药-住院"), (.afternoon, "中1"), (.off, "公休"), (.night, "夜"), (.night, "下")])
        ]

        // 3. 实习生表
        let internRows: [(String, [(ShiftType, String)])] = [
            ("实习生-小陈", [(.morning, "正1"), (.morning, "调配"), (.morning, "01机-住院"), (.off, "休"), (.afternoon, "中1"), (.morning, "正2"), (.off, "休")]),
            ("实习生-许诺", [(.afternoon, "中2"), (.afternoon, "中3"), (.off, "请假"), (.morning, "加药-住院"), (.morning, "摆药-艾办"), (.afternoon, "中1"), (.off, "休")]),
            ("实习生-林子轩", [(.morning, "正3"), (.off, "休"), (.afternoon, "中2"), (.afternoon, "中3"), (.morning, "正4"), (.off, "休"), (.morning, "正1")])
        ]

        insertRows(thirdPartyRows, category: .thirdParty, dates: dates, context: context)
        insertRows(hospitalRows, category: .hospital, dates: dates, context: context)
        insertRows(internRows, category: .intern, dates: dates, context: context)
    }

    private static func insertRows(
        _ rows: [(String, [(ShiftType, String)])],
        category: StaffCategory,
        dates: [Date],
        context: ModelContext
    ) {
        for (name, shifts) in rows {
            for (index, date) in dates.enumerated() where index < shifts.count {
                let (shiftType, rawLabel) = shifts[index]
                let entry = ShiftEntry(
                    date: date,
                    personName: name,
                    category: category,
                    shiftType: shiftType,
                    rawShiftLabel: rawLabel
                )
                context.insert(entry)
            }
        }
    }

    static func seedMemos(context: ModelContext) {
        let items: [MediaMemoItem] = [
            MediaMemoItem(
                title: "黑神话：悟空",
                kind: .game,
                status: .inProgress,
                platform: "PS5 / Steam",
                reasonNote: "第四章还没打完，周末休息接着推主线",
                tags: ["动作", "单机"],
                isPinned: true
            ),
            MediaMemoItem(
                title: "沙丘 2 (Dune: Part Two)",
                kind: .movie,
                status: .wishlist,
                platform: "Apple TV / 投影仪",
                reasonNote: "同事推荐音效和配乐极震撼，适合夜班补觉后晚上看",
                tags: ["科幻", "IMAX视听"],
                isPinned: true
            ),
            MediaMemoItem(
                title: "宇宙机器人 (Astro Bot)",
                kind: .game,
                status: .wishlist,
                platform: "PS5",
                reasonNote: "下班累了想玩点轻松解压不费脑的平台跳跃",
                tags: ["解压", "轻松"]
            ),
            MediaMemoItem(
                title: "因果报应 (Maharaja)",
                kind: .movie,
                status: .wishlist,
                platform: "流媒体",
                reasonNote: "微博看到剪辑说反转很强，先记下来免得忘了片名",
                tags: ["悬疑", "高分"]
            ),
            MediaMemoItem(
                title: "哈迪斯 2 (Hades II)",
                kind: .game,
                status: .wishlist,
                platform: "Steam Deck",
                reasonNote: "值备班碎片时间可以来一局肉鸽",
                tags: ["肉鸽", "碎片时间"]
            ),
            MediaMemoItem(
                title: "机器人之梦",
                kind: .movie,
                status: .completed,
                platform: "影院",
                reasonNote: "看完后劲很大，配乐太好听了",
                tags: ["动画", "治愈"],
                completedAt: .now.addingTimeInterval(-86400 * 3)
            )
        ]

        items.forEach { context.insert($0) }
    }

    static func seedSubscriptions(context: ModelContext) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let subs: [SubscriptionItem] = [
            SubscriptionItem(
                name: "iCloud+ 200GB",
                price: 21,
                cycle: .monthly,
                nextBillingDate: cal.date(byAdding: .day, value: 2, to: today) ?? today,
                remindDaysBefore: 3,
                iconName: "icloud.fill",
                palette: .blue,
                note: "照片与排班备份"
            ),
            SubscriptionItem(
                name: "Apple Music",
                price: 11,
                cycle: .monthly,
                nextBillingDate: cal.date(byAdding: .day, value: 12, to: today) ?? today,
                remindDaysBefore: 3,
                iconName: "music.note",
                palette: .pink,
                note: "上下班通勤听歌"
            ),
            SubscriptionItem(
                name: "PS Plus 二档",
                price: 515,
                cycle: .yearly,
                nextBillingDate: cal.date(byAdding: .day, value: 5, to: today) ?? today,
                remindDaysBefore: 7,
                iconName: "gamecontroller.fill",
                palette: .indigo,
                note: "到期前记得检查是否自动续费"
            ),
            SubscriptionItem(
                name: "B站大会员",
                price: 148,
                cycle: .yearly,
                nextBillingDate: cal.date(byAdding: .day, value: 45, to: today) ?? today,
                remindDaysBefore: 5,
                iconName: "play.tv.fill",
                palette: .teal,
                note: "追番和纪录片"
            )
        ]
        subs.forEach { context.insert($0) }
    }

    static func seedCountdowns(context: ModelContext) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let events: [CountdownEvent] = [
            CountdownEvent(
                title: "我的生日",
                category: .birthday,
                relation: .selfUser,
                targetDate: cal.date(byAdding: .day, value: 26, to: today) ?? today,
                repeatYearly: true,
                iconName: "birthday.cake.fill",
                palette: .pink,
                note: "提前订个喜欢的蛋糕"
            ),
            CountdownEvent(
                title: "妈妈生日",
                category: .birthday,
                relation: .family,
                targetDate: cal.date(byAdding: .day, value: 9, to: today) ?? today,
                repeatYearly: true,
                iconName: "gift.fill",
                palette: .orange,
                note: "记得提前选好礼物"
            ),
            CountdownEvent(
                title: "好友阿杰生日",
                category: .birthday,
                relation: .friend,
                targetDate: cal.date(byAdding: .day, value: 41, to: today) ?? today,
                repeatYearly: true,
                iconName: "heart.fill",
                palette: .red,
                note: "约着一起吃顿好的"
            ),
            CountdownEvent(
                title: "发薪日",
                category: .custom,
                relation: .selfUser,
                targetDate: cal.date(byAdding: .day, value: 10, to: today) ?? today,
                repeatYearly: false,
                iconName: "banknote.fill",
                palette: .green,
                note: "本月结算日"
            ),
            CountdownEvent(
                title: "年假旅行出发",
                category: .custom,
                relation: .selfUser,
                targetDate: cal.date(byAdding: .day, value: 64, to: today) ?? today,
                repeatYearly: false,
                iconName: "airplane.departure",
                palette: .blue,
                note: "提前规划行程与值班调休"
            )
        ]
        events.forEach { context.insert($0) }
    }

    static func seedWishBuyItems(context: ModelContext) {
        let cal = Calendar.current
        let now = Date.now

        func encodeHistory(_ points: [(daysAgo: Int, price: Double, tag: String)]) -> String {
            let list = points.map {
                WishPricePoint(
                    date: cal.date(byAdding: .day, value: -$0.daysAgo, to: now) ?? now,
                    price: $0.price,
                    tag: $0.tag
                )
            }
            guard let data = try? JSONEncoder().encode(list),
                  let json = String(data: data, encoding: .utf8) else {
                return ""
            }
            return json
        }

        func encodeQuotes(_ quotes: [(EcommercePlatform, Double, String)]) -> String {
            let list = quotes.map {
                PlatformPriceQuote(platformRaw: $0.0.rawValue, price: $0.1, title: $0.2)
            }
            guard let data = try? JSONEncoder().encode(list),
                  let json = String(data: data, encoding: .utf8) else {
                return ""
            }
            return json
        }

        let items: [WishBuyItem] = [
            WishBuyItem(
                name: "AirPods Pro 3",
                estimatedPrice: 1799,
                groupName: "数码外设",
                note: "夜班通勤降噪用",
                platformRaw: EcommercePlatform.jd.rawValue,
                historicalLowPrice: 1649,
                historicalLowNote: "大促好价参考（拼多多）",
                targetPrice: 1699,
                priceHistoryJSON: encodeHistory([(45, 1899, "首发价"), (28, 1799, "满减"), (14, 1649, "史低"), (0, 1799, "当前价")]),
                platformQuotesJSON: encodeQuotes([(.pdd, 1649, "百亿补贴"), (.jd, 1799, "自营旗舰"), (.tmall, 1849, "官方店")]),
                isFavoriteTile: true
            ),
            WishBuyItem(
                name: "Keychron 矮轴机械键盘",
                estimatedPrice: 469,
                groupName: "数码外设",
                note: "桌面无线化",
                platformRaw: EcommercePlatform.tmall.rawValue,
                historicalLowPrice: 469,
                historicalLowNote: "当前已至近 90 天史低",
                priceHistoryJSON: encodeHistory([(40, 569, "日常价"), (21, 519, "活动价"), (7, 489, "凑单价"), (0, 469, "史低")]),
                platformQuotesJSON: encodeQuotes([(.tmall, 469, "官方旗舰"), (.jd, 499, "自营店")]),
                isFavoriteTile: true
            ),
            WishBuyItem(
                name: "塞尔达：智慧的再现 实体卡",
                estimatedPrice: 298,
                groupName: "游戏周边",
                note: "Switch 便携玩",
                platformRaw: EcommercePlatform.pdd.rawValue,
                historicalLowPrice: 279,
                historicalLowNote: "拼多多百亿补贴低点",
                priceHistoryJSON: encodeHistory([(35, 349, "首发价"), (18, 319, "好价"), (9, 279, "史低"), (0, 298, "当前价")]),
                platformQuotesJSON: encodeQuotes([(.pdd, 279, "百亿补贴"), (.taobao, 298, "电玩专营"), (.jd, 318, "现货")]),
                isFavoriteTile: true
            ),
            WishBuyItem(
                name: "PS5 DualSense 午夜黑手柄",
                estimatedPrice: 489,
                groupName: "游戏周边",
                isPurchased: true,
                note: "双人本地联机备用",
                purchasedAt: now.addingTimeInterval(-86400 * 5),
                platformRaw: EcommercePlatform.jd.rawValue,
                historicalLowPrice: 439,
                historicalLowNote: "大促史低",
                priceHistoryJSON: encodeHistory([(30, 529, "日常价"), (12, 439, "史低"), (5, 489, "入手价")]),
                isFavoriteTile: false
            ),
            WishBuyItem(
                name: "人体工学护腰坐垫",
                estimatedPrice: 268,
                groupName: "居家生活",
                note: "加班久坐救星",
                platformRaw: EcommercePlatform.taobao.rawValue,
                historicalLowPrice: 229,
                historicalLowNote: "券后好价参考（淘宝）",
                priceHistoryJSON: encodeHistory([(30, 299, "日常价"), (15, 229, "史低"), (0, 268, "当前价")]),
                platformQuotesJSON: encodeQuotes([(.taobao, 229, "领券参考"), (.jd, 268, "自营现货")]),
                isFavoriteTile: true
            ),
            WishBuyItem(
                name: "防水通勤双肩包",
                estimatedPrice: 399,
                groupName: "服饰鞋包",
                note: "下班直奔健身房能装",
                platformRaw: EcommercePlatform.jd.rawValue,
                historicalLowPrice: 349,
                historicalLowNote: "换季清仓低价",
                priceHistoryJSON: encodeHistory([(25, 429, "吊牌价"), (10, 349, "史低"), (0, 399, "当前价")]),
                isFavoriteTile: false
            )
        ]
        items.forEach { context.insert($0) }
    }

    static func seedPlaces(context: ModelContext) {
        let chongqing = PlaceToVisit(name: "重庆", region: "川渝", note: "找个4天连休去一趟")
        let cqActivities = [
            PlaceActivity(title: "洪崖洞千厮门大桥看夜景", kind: .watch, note: "晚上亮灯后超震撼", place: chongqing),
            PlaceActivity(title: "坐一次长江索道", kind: .play, note: "建议提前线上买票", place: chongqing),
            PlaceActivity(title: "去居民楼吃老火锅", kind: .eat, isDone: false, note: "微辣起步", place: chongqing)
        ]
        chongqing.activities = cqActivities

        let shanghai = PlaceToVisit(name: "上海迪士尼 / 市区", region: "华东", note: "周末高铁两天一夜")
        let shActivities = [
            PlaceActivity(title: "创极速光轮 & 疯狂动物城", kind: .play, place: shanghai),
            PlaceActivity(title: "夜光幻影秀烟花", kind: .watch, place: shanghai),
            PlaceActivity(title: "浦东美术馆看夕阳外滩", kind: .watch, place: shanghai)
        ]
        shanghai.activities = shActivities

        context.insert(chongqing)
        context.insert(shanghai)
    }
}
