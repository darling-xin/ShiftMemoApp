import Foundation
import SwiftData
import SwiftUI

/// 娱乐备忘类型：电影 / 游戏
enum MediaKind: String, Codable, CaseIterable, Identifiable {
    case movie = "电影"
    case game = "游戏"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .movie: return "film"
        case .game: return "gamecontroller"
        }
    }

    var filledSystemImage: String {
        switch self {
        case .movie: return "film.fill"
        case .game: return "gamecontroller.fill"
        }
    }

    var accentColor: Color {
        switch self {
        case .movie: return AppTheme.accent
        case .game: return AppTheme.textSecondary
        }
    }

    var actionDoneTitle: String {
        switch self {
        case .movie: return "已看"
        case .game: return "已玩"
        }
    }

    var actionTodoTitle: String {
        switch self {
        case .movie: return "想看"
        case .game: return "想玩"
        }
    }
}

/// 备忘完成状态
enum MemoStatus: String, Codable, CaseIterable, Identifiable {
    case wishlist = "待体验"
    case inProgress = "进行中"
    case completed = "已完成"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .wishlist: return "bookmark.fill"
        case .inProgress: return "play.circle.fill"
        case .completed: return "checkmark.circle.fill"
        }
    }
}

/// 电影与游戏灵感备忘录（SwiftData 持久化）
@Model
final class MediaMemoItem {
    var id: UUID
    var title: String
    var kindRaw: String
    var statusRaw: String
    /// 平台或渠道（如 PS5 / Switch / Steam / 影院 / Netflix）
    var platform: String
    /// 当时为什么想看/想玩（防止之后忘记心动原因）
    var reasonNote: String
    /// 标签（如“科幻”、“双人”、“下班解压”）
    var tags: [String]
    var isPinned: Bool
    var createdAt: Date
    var completedAt: Date?

    // SwiftData 轻量迁移安全：所有新增字段均提供默认值或可选类型
    var coverImageURL: String = ""
    var customCoverData: Data? = nil
    var releaseYear: String = ""
    var ratingText: String = ""
    var creatorCredit: String = ""
    var summaryText: String = ""

    init(
        id: UUID = UUID(),
        title: String,
        kind: MediaKind,
        status: MemoStatus = .wishlist,
        platform: String = "",
        reasonNote: String = "",
        tags: [String] = [],
        isPinned: Bool = false,
        createdAt: Date = .now,
        completedAt: Date? = nil,
        coverImageURL: String = "",
        customCoverData: Data? = nil,
        releaseYear: String = "",
        ratingText: String = "",
        creatorCredit: String = "",
        summaryText: String = ""
    ) {
        self.id = id
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.kindRaw = kind.rawValue
        self.statusRaw = status.rawValue
        self.platform = platform
        self.reasonNote = reasonNote
        self.tags = tags
        self.isPinned = isPinned
        self.createdAt = createdAt
        self.completedAt = completedAt
        self.coverImageURL = coverImageURL
        self.customCoverData = customCoverData
        self.releaseYear = releaseYear
        self.ratingText = ratingText
        self.creatorCredit = creatorCredit
        self.summaryText = summaryText
    }

    var kind: MediaKind {
        get { MediaKind(rawValue: kindRaw) ?? .movie }
        set { kindRaw = newValue.rawValue }
    }

    var status: MemoStatus {
        get { MemoStatus(rawValue: statusRaw) ?? .wishlist }
        set { statusRaw = newValue.rawValue }
    }
}
