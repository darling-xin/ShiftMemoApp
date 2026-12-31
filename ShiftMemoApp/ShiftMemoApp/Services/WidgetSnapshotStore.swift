import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

/// 与桌面/锁屏小组件共享的轻量快照结构
struct KyleDeskWidgetSnapshot: Codable, Sendable {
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
}

enum WidgetSnapshotStore {
    static let appGroupID = "group.com.personal.ShiftMemoApp"
    static let storageKey = "kyledesk_widget_snapshot_v1"

    private static var targetDefaults: UserDefaults {
        // 个人免费签名未配置 App Group 权限时平滑降级到 .standard，防止崩溃
        if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) != nil,
           let shared = UserDefaults(suiteName: appGroupID) {
            return shared
        }
        return .standard
    }

    static func save(_ snapshot: KyleDeskWidgetSnapshot) {
        if let data = try? JSONEncoder().encode(snapshot) {
            targetDefaults.set(data, forKey: storageKey)
        }
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    static func load() -> KyleDeskWidgetSnapshot? {
        guard let data = targetDefaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(KyleDeskWidgetSnapshot.self, from: data) else {
            return nil
        }
        return decoded
    }

    static func updateFromAppData(
        allEntries: [ShiftEntry],
        myName: String,
        myCategory: StaffCategory,
        weatherReport: TomorrowWeatherReport?,
        countdowns: [CountdownEvent]
    ) {
        let cal = Calendar.mondayFirst
        let today = cal.startOfDay(for: .now)
        let tomorrow = cal.date(byAdding: .day, value: 1, to: today) ?? today

        let todayEntry = ShiftInsightsService.findMyEntry(on: today, in: allEntries, myName: myName, myCategory: myCategory)
        let tomorrowEntry = ShiftInsightsService.findMyEntry(on: tomorrow, in: allEntries, myName: myName, myCategory: myCategory)
        let partners = ShiftInsightsService.findPartners(for: todayEntry, on: today, in: allEntries, myName: myName)

        // 计算最近一次休息
        let nextRestSummary: String
        if todayEntry?.shiftType == .off {
            nextRestSummary = "今日休息"
        } else {
            var foundText = "本周满勤"
            for offset in 1...14 {
                guard let d = cal.date(byAdding: .day, value: offset, to: today),
                      let e = ShiftInsightsService.findMyEntry(on: d, in: allEntries, myName: myName, myCategory: myCategory) else {
                    continue
                }
                if e.shiftType == .off {
                    foundText = offset == 1 ? "明天休息" : "\(offset)天后休"
                    break
                }
            }
            nextRestSummary = foundText
        }

        let weatherSummary: String
        let outfitHeadline: String
        if let report = weatherReport {
            let info = WMOWeatherDescriptor.info(for: report.weatherCode)
            let advice = DressingAdvisor.advise(for: report, tomorrowShift: tomorrowEntry?.shiftType)
            weatherSummary = "\(info.title) \(Int(report.tempMin.rounded()))°/\(Int(report.tempMax.rounded()))°"
            outfitHeadline = advice.headline
        } else {
            weatherSummary = "未设置天气城市"
            outfitHeadline = "打开首页选择定位"
        }

        let nearest = countdowns.min(by: { $0.daysRemaining < $1.daysRemaining })

        let snapshot = KyleDeskWidgetSnapshot(
            updatedAt: .now,
            myName: myName,
            todayShiftLabel: todayEntry?.rawShiftLabel ?? "未导入",
            todayShiftTypeRaw: todayEntry?.shiftTypeRaw ?? ShiftType.custom.rawValue,
            tomorrowShiftLabel: tomorrowEntry?.rawShiftLabel ?? "未导入",
            tomorrowShiftTypeRaw: tomorrowEntry?.shiftTypeRaw ?? ShiftType.custom.rawValue,
            todayPartnersSummary: partners.partnerNamesSummary,
            nextRestSummary: nextRestSummary,
            weatherSummary: weatherSummary,
            outfitHeadline: outfitHeadline,
            nearestCountdownTitle: nearest?.title ?? "暂无倒计时",
            nearestCountdownDays: nearest?.daysRemaining
        )
        save(snapshot)
    }
}
