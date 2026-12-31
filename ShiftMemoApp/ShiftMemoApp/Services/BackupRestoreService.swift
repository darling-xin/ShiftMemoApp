import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

// MARK: - JSON 备份数据模型（涵盖全部 8 个 SwiftData 模型 + UserDefaults 偏好，绝不含 Keychain 密钥）

struct KyleDeskBackupPayload: Codable {
    var schemaVersion: Int = 1
    var exportedAt: Date = .now
    var appVersion: String = "0.4"

    var shifts: [ShiftDTO] = []
    var batches: [BatchDTO] = []
    var memos: [MemoDTO] = []
    var subscriptions: [SubscriptionDTO] = []
    var countdowns: [CountdownDTO] = []
    var wishItems: [WishBuyDTO] = []
    var places: [PlaceDTO] = []
    var preferences: PreferencesDTO = PreferencesDTO()

    struct ShiftDTO: Codable {
        var id: UUID
        var date: Date
        var personName: String
        var categoryRaw: String
        var shiftTypeRaw: String
        var rawShiftLabel: String
        var note: String
        var batchId: UUID?
    }

    struct BatchDTO: Codable {
        var id: UUID
        var importedAt: Date
        var weekStartDate: Date
        var categoryRaw: String
        var sourceDescription: String
        var entryCount: Int
    }

    struct MemoDTO: Codable {
        var id: UUID
        var title: String
        var kindRaw: String
        var statusRaw: String
        var platform: String
        var reasonNote: String
        var tags: [String]
        var isPinned: Bool
        var createdAt: Date
        var completedAt: Date?
        var coverImageURL: String?
        var customCoverDataBase64: String?
        var releaseYear: String?
        var ratingText: String?
        var creatorCredit: String?
        var summaryText: String?
    }

    struct SubscriptionDTO: Codable {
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
    }

    struct CountdownDTO: Codable {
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
    }

    struct WishBuyDTO: Codable {
        var id: UUID
        var name: String
        var estimatedPrice: Double
        var groupName: String
        var isPurchased: Bool
        var note: String
        var createdAt: Date
        var purchasedAt: Date?
        var sourceURL: String
        var canonicalURL: String
        var platformRaw: String
        var productSKU: String
        var coverImageURL: String
        var customCoverDataBase64: String?
        var historicalLowPrice: Double?
        var historicalLowNote: String
        var targetPrice: Double?
        var priceHistoryJSON: String
        var platformQuotesJSON: String
        var isFavoriteTile: Bool
        var tileTintHex: String
        var lastPriceCheckAt: Date?
    }

    struct PlaceActivityDTO: Codable {
        var id: UUID
        var title: String
        var kindRaw: String
        var isDone: Bool
        var note: String
        var createdAt: Date
    }

    struct PlaceDTO: Codable {
        var id: UUID
        var name: String
        var region: String
        var note: String
        var createdAt: Date
        var activities: [PlaceActivityDTO]
    }

    struct PreferencesDTO: Codable {
        var myStaffName: String?
        var myStaffCategory: String?
        var selectedThemePalette: String?
        var selectedThemeAppearance: String?
        var selectedDeskBackdropStyle: String?
        var wishBuyManagedGroups: [String]?
        var homeDeskLayoutDataBase64: String?
        var bedtimeReminderEnabled: Bool?
        var bedtimeReminderHour: Int?
        var bedtimeReminderMinute: Int?
    }
}

struct KyleDeskBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data = Data()) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let content = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = content
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

enum BackupRestoreMode {
    case merge
    case replaceAll
}

enum BackupRestoreService {
    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    @MainActor
    static func exportBackupData(context: ModelContext) throws -> Data {
        let shifts = try context.fetch(FetchDescriptor<ShiftEntry>())
        let batches = try context.fetch(FetchDescriptor<WeeklyImportBatch>())
        let memos = try context.fetch(FetchDescriptor<MediaMemoItem>())
        let subscriptions = try context.fetch(FetchDescriptor<SubscriptionItem>())
        let countdowns = try context.fetch(FetchDescriptor<CountdownEvent>())
        let wishItems = try context.fetch(FetchDescriptor<WishBuyItem>())
        let places = try context.fetch(FetchDescriptor<PlaceToVisit>())

        let defaults = UserDefaults.standard
        let wishGroups: [String]? = defaults.data(forKey: "wishBuyManagedGroups")
            .flatMap { try? JSONDecoder().decode([String].self, from: $0) }
        let layoutBase64 = defaults.data(forKey: "homeDeskLayout_v1")?.base64EncodedString()

        let payload = KyleDeskBackupPayload(
            shifts: shifts.map {
                .init(id: $0.id, date: $0.date, personName: $0.personName, categoryRaw: $0.categoryRaw,
                      shiftTypeRaw: $0.shiftTypeRaw, rawShiftLabel: $0.rawShiftLabel, note: $0.note, batchId: $0.batchId)
            },
            batches: batches.map {
                .init(id: $0.id, importedAt: $0.importedAt, weekStartDate: $0.weekStartDate,
                      categoryRaw: $0.categoryRaw, sourceDescription: $0.sourceDescription, entryCount: $0.entryCount)
            },
            memos: memos.map {
                .init(id: $0.id, title: $0.title, kindRaw: $0.kindRaw, statusRaw: $0.statusRaw,
                      platform: $0.platform, reasonNote: $0.reasonNote, tags: $0.tags, isPinned: $0.isPinned,
                      createdAt: $0.createdAt, completedAt: $0.completedAt,
                      coverImageURL: $0.coverImageURL,
                      customCoverDataBase64: $0.customCoverData?.base64EncodedString(),
                      releaseYear: $0.releaseYear,
                      ratingText: $0.ratingText,
                      creatorCredit: $0.creatorCredit,
                      summaryText: $0.summaryText)
            },
            subscriptions: subscriptions.map {
                .init(id: $0.id, name: $0.name, price: $0.price, cycleRaw: $0.cycleRaw,
                      nextBillingDate: $0.nextBillingDate, remindDaysBefore: $0.remindDaysBefore,
                      remindEnabled: $0.remindEnabled, iconName: $0.iconName, paletteRaw: $0.paletteRaw,
                      note: $0.note, createdAt: $0.createdAt)
            },
            countdowns: countdowns.map {
                .init(id: $0.id, title: $0.title, categoryRaw: $0.categoryRaw, relationRaw: $0.relationRaw,
                      targetDate: $0.targetDate, repeatYearly: $0.repeatYearly, iconName: $0.iconName,
                      paletteRaw: $0.paletteRaw, note: $0.note, createdAt: $0.createdAt)
            },
            wishItems: wishItems.map {
                .init(id: $0.id, name: $0.name, estimatedPrice: $0.estimatedPrice, groupName: $0.groupName,
                      isPurchased: $0.isPurchased, note: $0.note, createdAt: $0.createdAt, purchasedAt: $0.purchasedAt,
                      sourceURL: $0.sourceURL, canonicalURL: $0.canonicalURL, platformRaw: $0.platformRaw,
                      productSKU: $0.productSKU, coverImageURL: $0.coverImageURL,
                      customCoverDataBase64: $0.customCoverData?.base64EncodedString(),
                      historicalLowPrice: $0.historicalLowPrice, historicalLowNote: $0.historicalLowNote,
                      targetPrice: $0.targetPrice, priceHistoryJSON: $0.priceHistoryJSON,
                      platformQuotesJSON: $0.platformQuotesJSON, isFavoriteTile: $0.isFavoriteTile,
                      tileTintHex: $0.tileTintHex, lastPriceCheckAt: $0.lastPriceCheckAt)
            },
            places: places.map { place in
                .init(
                    id: place.id,
                    name: place.name,
                    region: place.region,
                    note: place.note,
                    createdAt: place.createdAt,
                    activities: place.activities.map {
                        .init(id: $0.id, title: $0.title, kindRaw: $0.kindRaw, isDone: $0.isDone, note: $0.note, createdAt: $0.createdAt)
                    }
                )
            },
            preferences: .init(
                myStaffName: defaults.string(forKey: "myStaffName"),
                myStaffCategory: defaults.string(forKey: "myStaffCategory"),
                selectedThemePalette: defaults.string(forKey: "selectedThemePalette"),
                selectedThemeAppearance: defaults.string(forKey: "selectedThemeAppearance"),
                selectedDeskBackdropStyle: defaults.string(forKey: "selectedDeskBackdropStyle"),
                wishBuyManagedGroups: wishGroups,
                homeDeskLayoutDataBase64: layoutBase64,
                bedtimeReminderEnabled: ReminderScheduler.isBedtimeReminderEnabled,
                bedtimeReminderHour: ReminderScheduler.bedtimeHour,
                bedtimeReminderMinute: ReminderScheduler.bedtimeMinute
            )
        )

        return try makeEncoder().encode(payload)
    }

    @MainActor
    static func importBackupData(
        _ data: Data,
        mode: BackupRestoreMode,
        context: ModelContext
    ) throws -> String {
        let payload = try makeDecoder().decode(KyleDeskBackupPayload.self, from: data)

        if mode == .replaceAll {
            try context.fetch(FetchDescriptor<ShiftEntry>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<WeeklyImportBatch>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<MediaMemoItem>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<SubscriptionItem>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<CountdownEvent>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<WishBuyItem>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<PlaceToVisit>()).forEach { context.delete($0) }
        }

        let existingShiftIDs = Set((try? context.fetch(FetchDescriptor<ShiftEntry>()))?.map(\.id) ?? [])
        let existingBatchIDs = Set((try? context.fetch(FetchDescriptor<WeeklyImportBatch>()))?.map(\.id) ?? [])
        let existingMemoIDs = Set((try? context.fetch(FetchDescriptor<MediaMemoItem>()))?.map(\.id) ?? [])
        let existingSubIDs = Set((try? context.fetch(FetchDescriptor<SubscriptionItem>()))?.map(\.id) ?? [])
        let existingCountdownIDs = Set((try? context.fetch(FetchDescriptor<CountdownEvent>()))?.map(\.id) ?? [])
        let existingWishIDs = Set((try? context.fetch(FetchDescriptor<WishBuyItem>()))?.map(\.id) ?? [])
        let existingPlaceIDs = Set((try? context.fetch(FetchDescriptor<PlaceToVisit>()))?.map(\.id) ?? [])

        var restoredCount = 0

        for dto in payload.shifts where mode == .replaceAll || !existingShiftIDs.contains(dto.id) {
            let entry = ShiftEntry(
                id: dto.id,
                date: dto.date,
                personName: dto.personName,
                category: StaffCategory.resolve(dto.categoryRaw),
                shiftType: ShiftType(rawValue: dto.shiftTypeRaw) ?? .custom,
                rawShiftLabel: dto.rawShiftLabel,
                note: dto.note,
                batchId: dto.batchId
            )
            context.insert(entry)
            restoredCount += 1
        }

        for dto in payload.batches where mode == .replaceAll || !existingBatchIDs.contains(dto.id) {
            context.insert(WeeklyImportBatch(
                id: dto.id,
                importedAt: dto.importedAt,
                weekStartDate: dto.weekStartDate,
                category: StaffCategory.resolve(dto.categoryRaw),
                sourceDescription: dto.sourceDescription,
                entryCount: dto.entryCount
            ))
        }

        for dto in payload.memos where mode == .replaceAll || !existingMemoIDs.contains(dto.id) {
            context.insert(MediaMemoItem(
                id: dto.id,
                title: dto.title,
                kind: MediaKind(rawValue: dto.kindRaw) ?? .movie,
                status: MemoStatus(rawValue: dto.statusRaw) ?? .wishlist,
                platform: dto.platform,
                reasonNote: dto.reasonNote,
                tags: dto.tags,
                isPinned: dto.isPinned,
                createdAt: dto.createdAt,
                completedAt: dto.completedAt,
                coverImageURL: dto.coverImageURL ?? "",
                customCoverData: dto.customCoverDataBase64.flatMap { Data(base64Encoded: $0) },
                releaseYear: dto.releaseYear ?? "",
                ratingText: dto.ratingText ?? "",
                creatorCredit: dto.creatorCredit ?? "",
                summaryText: dto.summaryText ?? ""
            ))
            restoredCount += 1
        }

        for dto in payload.subscriptions where mode == .replaceAll || !existingSubIDs.contains(dto.id) {
            context.insert(SubscriptionItem(
                id: dto.id,
                name: dto.name,
                price: dto.price,
                cycle: BillingCycle(rawValue: dto.cycleRaw) ?? .monthly,
                nextBillingDate: dto.nextBillingDate,
                remindDaysBefore: dto.remindDaysBefore,
                remindEnabled: dto.remindEnabled,
                iconName: dto.iconName,
                palette: AccentPalette(rawValue: dto.paletteRaw) ?? .blue,
                note: dto.note,
                createdAt: dto.createdAt
            ))
            restoredCount += 1
        }

        for dto in payload.countdowns where mode == .replaceAll || !existingCountdownIDs.contains(dto.id) {
            context.insert(CountdownEvent(
                id: dto.id,
                title: dto.title,
                category: CountdownCategory(rawValue: dto.categoryRaw) ?? .custom,
                relation: BirthdayRelation(rawValue: dto.relationRaw) ?? .friend,
                targetDate: dto.targetDate,
                repeatYearly: dto.repeatYearly,
                iconName: dto.iconName,
                palette: AccentPalette(rawValue: dto.paletteRaw) ?? .orange,
                note: dto.note,
                createdAt: dto.createdAt
            ))
            restoredCount += 1
        }

        for dto in payload.wishItems where mode == .replaceAll || !existingWishIDs.contains(dto.id) {
            context.insert(WishBuyItem(
                id: dto.id,
                name: dto.name,
                estimatedPrice: dto.estimatedPrice,
                groupName: dto.groupName,
                isPurchased: dto.isPurchased,
                note: dto.note,
                createdAt: dto.createdAt,
                purchasedAt: dto.purchasedAt,
                sourceURL: dto.sourceURL,
                canonicalURL: dto.canonicalURL,
                platformRaw: dto.platformRaw,
                productSKU: dto.productSKU,
                coverImageURL: dto.coverImageURL,
                customCoverData: dto.customCoverDataBase64.flatMap { Data(base64Encoded: $0) },
                historicalLowPrice: dto.historicalLowPrice,
                historicalLowNote: dto.historicalLowNote,
                targetPrice: dto.targetPrice,
                priceHistoryJSON: dto.priceHistoryJSON,
                platformQuotesJSON: dto.platformQuotesJSON,
                isFavoriteTile: dto.isFavoriteTile,
                tileTintHex: dto.tileTintHex,
                lastPriceCheckAt: dto.lastPriceCheckAt
            ))
            restoredCount += 1
        }

        for dto in payload.places where mode == .replaceAll || !existingPlaceIDs.contains(dto.id) {
            let place = PlaceToVisit(
                id: dto.id,
                name: dto.name,
                region: dto.region,
                note: dto.note,
                createdAt: dto.createdAt
            )
            context.insert(place)
            for actDTO in dto.activities {
                let act = PlaceActivity(
                    id: actDTO.id,
                    title: actDTO.title,
                    kind: PlaceActivityKind(rawValue: actDTO.kindRaw) ?? .play,
                    isDone: actDTO.isDone,
                    note: actDTO.note,
                    createdAt: actDTO.createdAt,
                    place: nil
                )
                context.insert(act)
                place.activities.append(act)
            }
            restoredCount += 1
        }

        // 恢复偏好设置
        let defaults = UserDefaults.standard
        let prefs = payload.preferences
        if let name = prefs.myStaffName, !name.isEmpty { defaults.set(name, forKey: "myStaffName") }
        if let cat = prefs.myStaffCategory, !cat.isEmpty { defaults.set(cat, forKey: "myStaffCategory") }
        if let palette = prefs.selectedThemePalette, let p = ThemePalette(rawValue: palette) {
            ThemeManager.shared.palette = p
        }
        if let appearance = prefs.selectedThemeAppearance, let a = ThemeAppearance(rawValue: appearance) {
            ThemeManager.shared.appearance = a
        }
        if let backdrop = prefs.selectedDeskBackdropStyle, let b = DeskBackdropStyle(rawValue: backdrop) {
            ThemeManager.shared.backdropStyle = b
        }
        if let groups = prefs.wishBuyManagedGroups {
            WishBuyGroupManager.shared.groups = groups
        }
        if let layoutBase64 = prefs.homeDeskLayoutDataBase64,
           let layoutData = Data(base64Encoded: layoutBase64) {
            defaults.set(layoutData, forKey: "homeDeskLayout_v1")
            HomeDeskLayoutManager.shared.reloadFromDefaults()
        }
        if let enabled = prefs.bedtimeReminderEnabled { ReminderScheduler.isBedtimeReminderEnabled = enabled }
        if let hour = prefs.bedtimeReminderHour { ReminderScheduler.bedtimeHour = hour }
        if let minute = prefs.bedtimeReminderMinute { ReminderScheduler.bedtimeMinute = minute }

        SampleDataSeeder.markSchedulesSeededOrManaged()
        try context.save()

        let modeText = mode == .replaceAll ? "覆盖恢复" : "合并恢复"
        return "已完成\(modeText)，共导入 \(restoredCount) 条记录"
    }
}
