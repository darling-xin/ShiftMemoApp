import Foundation
import Security
import ImageIO
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Keychain 安全存储 DeepSeek API Key（不随 JSON 备份导出）

enum DeepSeekKeychainStore {
    private static let service = "com.personal.ShiftMemoApp.deepseek"
    private static let account = "apiKey"

    static var hasAPIKey: Bool {
        guard let key = loadAPIKey() else { return false }
        return !key.isEmpty
    }

    static func saveAPIKey(_ rawKey: String) -> Bool {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, let data = key.data(using: .utf8) else {
            deleteAPIKey()
            return false
        }

        deleteAPIKey()
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemAdd(query as CFDictionary, nil)
        return status == errSecSuccess
    }

    static func loadAPIKey() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let str = String(data: data, encoding: .utf8) else {
            return nil
        }
        return str.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @discardableResult
    static func deleteAPIKey() -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

// MARK: - 影游元数据自动匹配结果

struct MatchedMediaMetadata: Sendable {
    var canonicalTitle: String
    var releaseYear: String
    var ratingText: String
    var creatorCredit: String
    var summaryText: String
    var suggestedPlatform: String
    var suggestedTags: [String]
    var coverImageURL: String
    var coverImageData: Data?
    var sourceNote: String
}

// MARK: - 免费公开源（iTunes / Steam）+ 可选 DeepSeek API 增强服务

enum MediaMetadataService {
    private static let deepSeekEndpoint = URL(string: "https://api.deepseek.com/chat/completions")!

    static func autoMatch(title: String, kind: MediaKind) async -> MatchedMediaMetadata? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var aiMeta: DeepSeekMediaDraft? = nil
        if let apiKey = DeepSeekKeychainStore.loadAPIKey(), !apiKey.isEmpty {
            aiMeta = await queryDeepSeek(title: trimmed, kind: kind, apiKey: apiKey)
        }

        let searchTerms: [String] = {
            var list: [String] = []
            if let eng = aiMeta?.englishOrSearchTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !eng.isEmpty {
                list.append(eng)
            }
            list.append(trimmed)
            return list
        }()

        var publicMeta: MatchedMediaMetadata? = nil
        for term in searchTerms {
            switch kind {
            case .movie:
                publicMeta = await searchITunesMovieOrShow(term: term)
            case .game:
                publicMeta = await searchSteamGame(term: term)
                if publicMeta == nil {
                    publicMeta = await searchITunesAppGame(term: term)
                }
            }
            if publicMeta != nil { break }
        }

        // 合并 AI 增强与公开封面/资料
        if var merged = publicMeta {
            if let ai = aiMeta {
                if merged.releaseYear.isEmpty, let y = ai.year, !y.isEmpty { merged.releaseYear = y }
                if merged.creatorCredit.isEmpty, let c = ai.creator, !c.isEmpty { merged.creatorCredit = c }
                if let r = ai.rating, !r.isEmpty { merged.ratingText = r }
                if let s = ai.summary, !s.isEmpty { merged.summaryText = s }
                if let p = ai.platform, !p.isEmpty { merged.suggestedPlatform = p }
                if let tags = ai.tags, !tags.isEmpty { merged.suggestedTags = Array(tags.prefix(3)) }
                merged.sourceNote = "\(merged.sourceNote) + DeepSeek"
            }
            if !merged.coverImageURL.isEmpty && merged.coverImageData == nil {
                merged.coverImageData = await downloadCoverThumbnail(urlString: merged.coverImageURL)
            }
            return merged
        }

        if let ai = aiMeta {
            return MatchedMediaMetadata(
                canonicalTitle: trimmed,
                releaseYear: ai.year ?? "",
                ratingText: ai.rating ?? "",
                creatorCredit: ai.creator ?? "",
                summaryText: ai.summary ?? "",
                suggestedPlatform: ai.platform ?? "",
                suggestedTags: Array((ai.tags ?? []).prefix(3)),
                coverImageURL: "",
                coverImageData: nil,
                sourceNote: "DeepSeek"
            )
        }

        return nil
    }

    static func testDeepSeekConnection(apiKey: String) async -> (Bool, String) {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (false, "请输入有效的 DeepSeek API Key") }

        var req = URLRequest(url: deepSeekEndpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = 10
        req.setValue("Bearer \(trimmed)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let body: [String: Any] = [
            "model": "deepseek-chat",
            "messages": [["role": "user", "content": "回复 OK"]],
            "max_tokens": 5
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                return (false, "响应异常")
            }
            if http.statusCode == 200 {
                return (true, "连接成功，影游录入已启用 DeepSeek 增强")
            }
            if http.statusCode == 401 {
                return (false, "API Key 无效或已失效（HTTP 401）")
            }
            let snippet = String(data: data.prefix(120), encoding: .utf8) ?? ""
            return (false, "HTTP \(http.statusCode)：\(snippet)")
        } catch {
            return (false, "连接失败：\(error.localizedDescription)")
        }
    }

    // MARK: - DeepSeek JSON 增强

    private struct DeepSeekMediaDraft: Decodable {
        var englishOrSearchTitle: String?
        var year: String?
        var creator: String?
        var rating: String?
        var platform: String?
        var tags: [String]?
        var summary: String?
    }

    private static func queryDeepSeek(title: String, kind: MediaKind, apiKey: String) async -> DeepSeekMediaDraft? {
        var req = URLRequest(url: deepSeekEndpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = 10
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let kindLabel = kind == .movie ? "电影或剧集" : "电子游戏"
        let prompt = """
        请识别\(kindLabel)《\(title)》，仅输出严格 JSON（不要 markdown 代码块），字段如下：
        {"englishOrSearchTitle":"用于商店检索的英文原名或常用名","year":"上映或发售年份如2024","creator":"导演或开发商","rating":"简洁口碑评分如豆瓣8.5或IGN 9分","platform":"推荐观看或游玩平台","tags":["标签1","标签2"],"summary":"不超过45字的中文看点简介"}
        若不确定某字段请留空字符串或空数组。
        """

        let payload: [String: Any] = [
            "model": "deepseek-chat",
            "messages": [
                ["role": "system", "content": "你是一个精准的影视与游戏资料助手，只输出合法 JSON。"],
                ["role": "user", "content": prompt]
            ],
            "response_format": ["type": "json_object"],
            "temperature": 0.2,
            "max_tokens": 260
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              http.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String,
              let jsonData = content.data(using: .utf8) else {
            return nil
        }

        return try? JSONDecoder().decode(DeepSeekMediaDraft.self, from: jsonData)
    }

    // MARK: - iTunes Search API（免费电影/剧集封面与简介）

    private static func searchITunesMovieOrShow(term: String) async -> MatchedMediaMetadata? {
        let attempts: [(String, String)] = [("movie", "cn"), ("movie", "us"), ("tvShow", "cn"), ("tvShow", "us")]
        for (media, country) in attempts {
            if let hit = await queryITunes(term: term, media: media, entity: nil, country: country) {
                return hit
            }
        }
        return nil
    }

    private static func searchITunesAppGame(term: String) async -> MatchedMediaMetadata? {
        if let cn = await queryITunes(term: term, media: "software", entity: "software", country: "cn") {
            return cn
        }
        return await queryITunes(term: term, media: "software", entity: "software", country: "us")
    }

    private static func queryITunes(term: String, media: String, entity: String?, country: String) async -> MatchedMediaMetadata? {
        var comps = URLComponents(string: "https://itunes.apple.com/search")!
        var items: [URLQueryItem] = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "media", value: media),
            URLQueryItem(name: "country", value: country),
            URLQueryItem(name: "limit", value: "3")
        ]
        if let entity {
            items.append(URLQueryItem(name: "entity", value: entity))
        }
        comps.queryItems = items
        guard let url = comps.url else { return nil }

        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              http.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [[String: Any]],
              let first = results.first else {
            return nil
        }

        let name = (first["trackName"] as? String) ?? (first["collectionName"] as? String) ?? term
        let artist = (first["artistName"] as? String) ?? ""
        let genre = (first["primaryGenreName"] as? String) ?? ""
        let rawDate = (first["releaseDate"] as? String) ?? ""
        let year = rawDate.count >= 4 ? String(rawDate.prefix(4)) : ""
        let desc = ((first["longDescription"] as? String) ?? (first["shortDescription"] as? String) ?? (first["description"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let shortDesc = desc.count > 72 ? String(desc.prefix(72)) + "…" : desc
        let art100 = (first["artworkUrl100"] as? String) ?? ""
        let art600 = art100.replacingOccurrences(of: "100x100bb", with: "600x600bb")

        let ratingStr: String
        if let avg = first["averageUserRating"] as? Double, avg > 0 {
            ratingStr = String(format: "%.1f / 5", avg)
        } else if let advis = first["contentAdvisoryRating"] as? String, !advis.isEmpty {
            ratingStr = advis
        } else {
            ratingStr = ""
        }

        let tags = genre.isEmpty ? [] : [genre]
        let thumb = await downloadCoverThumbnail(urlString: art600)

        return MatchedMediaMetadata(
            canonicalTitle: name,
            releaseYear: year,
            ratingText: ratingStr,
            creatorCredit: artist,
            summaryText: shortDesc,
            suggestedPlatform: media == "software" ? "手机 / 平板" : "Apple TV / 流媒体",
            suggestedTags: tags,
            coverImageURL: art600,
            coverImageData: thumb,
            sourceNote: "Apple公开库"
        )
    }

    // MARK: - Steam Storefront API（免费游戏封面与开发商信息）

    private static func searchSteamGame(term: String) async -> MatchedMediaMetadata? {
        var comps = URLComponents(string: "https://store.steampowered.com/api/storesearch/")!
        comps.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "l", value: "schinese"),
            URLQueryItem(name: "cc", value: "CN")
        ]
        guard let url = comps.url else { return nil }

        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              http.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["items"] as? [[String: Any]],
              let first = items.first,
              let appID = first["id"] as? Int else {
            return nil
        }

        let name = (first["name"] as? String) ?? term
        let headerURL = "https://shared.cloudflare.steamstatic.com/store_item_assets/steam/apps/\(appID)/header.jpg"
        let fallbackURL = (first["tiny_image"] as? String) ?? ""

        var year = ""
        var developer = ""
        var tags: [String] = []
        var summary = ""
        var ratingText = ""

        if let detailURL = URL(string: "https://store.steampowered.com/api/appdetails?appids=\(appID)&l=schinese&cc=CN") {
            var dReq = URLRequest(url: detailURL)
            dReq.timeoutInterval = 6
            if let (dData, dResp) = try? await URLSession.shared.data(for: dReq),
               let dHTTP = dResp as? HTTPURLResponse,
               dHTTP.statusCode == 200,
               let dRoot = try? JSONSerialization.jsonObject(with: dData) as? [String: Any],
               let wrapper = dRoot["\(appID)"] as? [String: Any],
               let info = wrapper["data"] as? [String: Any] {
                if let devs = info["developers"] as? [String], let dev = devs.first {
                    developer = dev
                }
                if let rel = info["release_date"] as? [String: Any],
                   let dateStr = rel["date"] as? String {
                    if let match = dateStr.range(of: #"\d{4}"#, options: .regularExpression) {
                        year = String(dateStr[match])
                    }
                }
                if let genres = info["genres"] as? [[String: Any]] {
                    tags = genres.compactMap { $0["description"] as? String }.prefix(3).map { $0 }
                }
                if let short = info["short_description"] as? String {
                    let stripped = short.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    summary = stripped.count > 72 ? String(stripped.prefix(72)) + "…" : stripped
                }
                if let meta = info["metacritic"] as? [String: Any], let score = meta["score"] as? Int, score > 0 {
                    ratingText = "MC \(score)"
                }
            }
        }

        let chosenURL = headerURL
        var thumb = await downloadCoverThumbnail(urlString: chosenURL)
        if thumb == nil && !fallbackURL.isEmpty {
            thumb = await downloadCoverThumbnail(urlString: fallbackURL)
        }

        return MatchedMediaMetadata(
            canonicalTitle: name,
            releaseYear: year,
            ratingText: ratingText,
            creatorCredit: developer,
            summaryText: summary,
            suggestedPlatform: "Steam",
            suggestedTags: tags,
            coverImageURL: thumb != nil ? chosenURL : fallbackURL,
            coverImageData: thumb,
            sourceNote: "Steam公开库"
        )
    }

    // MARK: - 缩略图下载与下采样（<=420px JPEG）

    static func downloadCoverThumbnail(urlString: String, maxPixel: Int = 420) async -> Data? {
        guard let url = URL(string: urlString), urlString.hasPrefix("http") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              data.count > 512 else {
            return nil
        }

        return await Task.detached(priority: .userInitiated) { () -> Data? in
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: false
            ]
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                return nil
            }
            #if canImport(UIKit)
            return UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.78)
            #else
            return data
            #endif
        }.value
    }
}
