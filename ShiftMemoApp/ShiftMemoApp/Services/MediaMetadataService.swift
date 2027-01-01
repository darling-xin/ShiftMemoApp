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

struct MatchedMediaMetadata: Identifiable, Sendable {
    var id: UUID = UUID()
    var canonicalTitle: String
    var releaseYear: String
    var ratingText: String
    var creatorCredit: String
    var summaryText: String
    var suggestedPlatform: String
    var suggestedTags: [String]
    var coverImageURL: String
    var fallbackCoverURL: String = ""
    var coverImageData: Data?
    var sourceNote: String
}

// MARK: - 高准度中文多源（豆瓣 / Bangumi v0 / Steam 竖版封面 / iTunes）+ 可选 DeepSeek 增强

enum MediaMetadataService {
    private static let deepSeekEndpoint = URL(string: "https://api.deepseek.com/chat/completions")!
    private static let bangumiUserAgent = "KyleDesk/0.5 (iOS)"
    private static let mobileUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148 Safari/604.1"

    static func autoMatch(title: String, kind: MediaKind) async -> MatchedMediaMetadata? {
        let list = await autoMatchCandidates(title: title, kind: kind, limit: 1)
        return list.first
    }

    /// 并发检索多源中文影游库，默认返回最多 5 张候选（第 1 条最准且自动携带 DeepSeek 增强资料）
    static func autoMatchCandidates(
        title: String,
        kind: MediaKind,
        limit: Int = 5
    ) async -> [MatchedMediaMetadata] {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var aiMeta: DeepSeekMediaDraft? = nil
        if let apiKey = DeepSeekKeychainStore.loadAPIKey(), !apiKey.isEmpty {
            aiMeta = await queryDeepSeek(title: trimmed, kind: kind, apiKey: apiKey)
        }

        var searchTerms: [String] = [trimmed]
        if let eng = aiMeta?.englishOrSearchTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !eng.isEmpty,
           eng.lowercased() != trimmed.lowercased() {
            searchTerms.append(eng)
        }

        var collected: [MatchedMediaMetadata] = []
        switch kind {
        case .movie:
            let douban = await searchDoubanMovies(term: trimmed)
            collected.append(contentsOf: douban)

            let bgm = await searchBangumiSubjects(term: trimmed, kind: .movie)
            collected.append(contentsOf: bgm)

            if collected.count < limit {
                for term in searchTerms {
                    let itunes = await searchITunesMoviesOrShows(term: term)
                    collected.append(contentsOf: itunes)
                    if collected.count >= limit + 2 { break }
                }
            }
        case .game:
            let bgm = await searchBangumiSubjects(term: trimmed, kind: .game)
            collected.append(contentsOf: bgm)

            for term in searchTerms {
                let steam = await searchSteamGames(term: term)
                collected.append(contentsOf: steam)
                if collected.count >= limit + 2 { break }
            }

            if collected.count < limit {
                for term in searchTerms {
                    let appGames = await searchITunesAppGames(term: term)
                    collected.append(contentsOf: appGames)
                    if collected.count >= limit + 2 { break }
                }
            }
        }

        // 去重（按规范化标题 + 来源封面 URL）
        var seenKeys = Set<String>()
        var deduped: [MatchedMediaMetadata] = []
        for item in collected {
            let key = "\(item.coverImageURL)|\(item.canonicalTitle.lowercased())"
            if !seenKeys.contains(key) {
                seenKeys.insert(key)
                deduped.append(item)
            }
            if deduped.count >= limit { break }
        }

        // 若完全没有公开封面命中但有 DeepSeek 结果，仍返回一条资料草稿
        if deduped.isEmpty, let ai = aiMeta {
            return [
                MatchedMediaMetadata(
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
            ]
        }

        // 将 DeepSeek 增强信息融合到最匹配的第 1 条候选
        if !deduped.isEmpty, let ai = aiMeta {
            var top = deduped[0]
            if top.releaseYear.isEmpty, let y = ai.year, !y.isEmpty { top.releaseYear = y }
            if top.creatorCredit.isEmpty, let c = ai.creator, !c.isEmpty { top.creatorCredit = c }
            if let r = ai.rating, !r.isEmpty { top.ratingText = r }
            if top.summaryText.isEmpty, let s = ai.summary, !s.isEmpty { top.summaryText = s }
            if top.suggestedPlatform.isEmpty, let p = ai.platform, !p.isEmpty { top.suggestedPlatform = p }
            if top.suggestedTags.isEmpty, let tags = ai.tags, !tags.isEmpty { top.suggestedTags = Array(tags.prefix(3)) }
            top.sourceNote = "\(top.sourceNote) + DeepSeek"
            deduped[0] = top
        }

        // 并发下载候选封面缩略图（解决豆瓣防盗链 Referer 问题，确保候选墙瞬时展示）
        let downloaded: [Int: (data: Data?, usedURL: String)] = await withTaskGroup(
            of: (Int, Data?, String).self
        ) { group in
            for (idx, item) in deduped.enumerated() {
                group.addTask {
                    guard !item.coverImageURL.isEmpty else { return (idx, nil, "") }
                    if let d = await downloadCoverThumbnail(urlString: item.coverImageURL) {
                        return (idx, d, item.coverImageURL)
                    }
                    if !item.fallbackCoverURL.isEmpty,
                       let fd = await downloadCoverThumbnail(urlString: item.fallbackCoverURL) {
                        return (idx, fd, item.fallbackCoverURL)
                    }
                    return (idx, nil, item.coverImageURL)
                }
            }
            var map: [Int: (Data?, String)] = [:]
            for await (idx, data, usedURL) in group {
                map[idx] = (data, usedURL)
            }
            return map
        }

        for idx in deduped.indices {
            if let entry = downloaded[idx] {
                deduped[idx].coverImageData = entry.data
                if !entry.usedURL.isEmpty {
                    deduped[idx].coverImageURL = entry.usedURL
                }
            }
        }

        return deduped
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

    // MARK: - 1. 豆瓣影视联想接口（中文电影/剧集竖版高清海报）

    private static func searchDoubanMovies(term: String) async -> [MatchedMediaMetadata] {
        guard let encoded = term.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://movie.douban.com/j/subject_suggest?q=\(encoded)") else {
            return []
        }

        var req = URLRequest(url: url)
        req.timeoutInterval = 6
        req.setValue(mobileUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("https://movie.douban.com/", forHTTPHeaderField: "Referer")

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              http.statusCode == 200,
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }

        var results: [MatchedMediaMetadata] = []
        for entry in list.prefix(4) {
            let itemType = ((entry["type"] as? String) ?? "").lowercased()
            if !itemType.isEmpty && itemType != "movie" && itemType != "tv" {
                continue
            }
            let title = ((entry["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            let subTitle = ((entry["sub_title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let year = ((entry["year"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let smallImg = ((entry["img"] as? String) ?? "").replacingOccurrences(of: "\\/", with: "/")
            let largeImg = smallImg.replacingOccurrences(of: "/view/photo/s_ratio_poster/", with: "/view/photo/l/")

            results.append(MatchedMediaMetadata(
                canonicalTitle: title,
                releaseYear: year,
                ratingText: "",
                creatorCredit: subTitle,
                summaryText: "",
                suggestedPlatform: itemType == "tv" ? "流媒体 / B站" : "影院 / 流媒体",
                suggestedTags: [],
                coverImageURL: largeImg.isEmpty ? smallImg : largeImg,
                fallbackCoverURL: smallImg,
                coverImageData: nil,
                sourceNote: "豆瓣影视"
            ))
        }
        return results
    }

    // MARK: - 2. Bangumi 番组计划 v0 接口（中文游戏/动画/剧集竖版封面与评分）

    private static func searchBangumiSubjects(term: String, kind: MediaKind) async -> [MatchedMediaMetadata] {
        guard let url = URL(string: "https://api.bgm.tv/v0/search/subjects?limit=5") else {
            return []
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 7
        req.setValue(bangumiUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let types: [Int] = kind == .game ? [4] : [2, 6]
        let payload: [String: Any] = [
            "keyword": term,
            "filter": ["type": types]
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              http.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["data"] as? [[String: Any]] else {
            return []
        }

        var results: [MatchedMediaMetadata] = []
        for entry in list.prefix(5) {
            let cn = ((entry["name_cn"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let orig = ((entry["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let displayTitle = cn.isEmpty ? orig : cn
            guard !displayTitle.isEmpty else { continue }

            let dateStr = (entry["date"] as? String) ?? ""
            let year = dateStr.count >= 4 ? String(dateStr.prefix(4)) : ""

            var ratingText = ""
            if let rating = entry["rating"] as? [String: Any],
               let score = rating["score"] as? Double,
               score > 0 {
                ratingText = String(format: "BGM %.1f", score)
            }

            let rawSummary = ((entry["summary"] as? String) ?? "")
                .replacingOccurrences(of: "\r\n", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let summary = rawSummary.count > 76 ? String(rawSummary.prefix(76)) + "…" : rawSummary

            var tags: [String] = []
            if let metaTags = entry["meta_tags"] as? [String], !metaTags.isEmpty {
                tags = Array(metaTags.prefix(3))
            } else if let tagArr = entry["tags"] as? [[String: Any]] {
                tags = tagArr.compactMap { $0["name"] as? String }.prefix(3).map { $0 }
            }

            var coverCommon = ""
            var coverLarge = ""
            if let images = entry["images"] as? [String: Any] {
                coverCommon = ensureHTTPS((images["common"] as? String) ?? "")
                coverLarge = ensureHTTPS((images["large"] as? String) ?? "")
            }
            let primaryCover = coverCommon.isEmpty ? coverLarge : coverCommon
            let fallbackCover = primaryCover == coverLarge ? "" : coverLarge
            let platform = ((entry["platform"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

            results.append(MatchedMediaMetadata(
                canonicalTitle: displayTitle,
                releaseYear: year,
                ratingText: ratingText,
                creatorCredit: orig == displayTitle ? "" : orig,
                summaryText: summary,
                suggestedPlatform: platform.isEmpty || platform == "游戏" ? (kind == .game ? "PC / 主机" : "流媒体") : platform,
                suggestedTags: tags,
                coverImageURL: primaryCover,
                fallbackCoverURL: fallbackCover,
                coverImageData: nil,
                sourceNote: "Bangumi"
            ))
        }
        return results
    }

    // MARK: - 3. Steam Storefront API（优先竖版包装封面 library_600x900.jpg，回退 header.jpg）

    private static func searchSteamGames(term: String) async -> [MatchedMediaMetadata] {
        var comps = URLComponents(string: "https://store.steampowered.com/api/storesearch/")!
        comps.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "l", value: "schinese"),
            URLQueryItem(name: "cc", value: "CN")
        ]
        guard let url = comps.url else { return [] }

        var req = URLRequest(url: url)
        req.timeoutInterval = 7
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              http.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["items"] as? [[String: Any]] else {
            return []
        }

        var results: [MatchedMediaMetadata] = []
        for (idx, item) in items.prefix(3).enumerated() {
            guard let appID = item["id"] as? Int else { continue }
            let name = (item["name"] as? String) ?? term
            let verticalURL = "https://shared.cloudflare.steamstatic.com/store_item_assets/steam/apps/\(appID)/library_600x900.jpg"
            let headerURL = "https://shared.cloudflare.steamstatic.com/store_item_assets/steam/apps/\(appID)/header.jpg"

            var year = ""
            var developer = ""
            var tags: [String] = []
            var summary = ""
            var ratingText = ""

            if idx == 0,
               let detailURL = URL(string: "https://store.steampowered.com/api/appdetails?appids=\(appID)&l=schinese&cc=CN") {
                var dReq = URLRequest(url: detailURL)
                dReq.timeoutInterval = 5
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

            results.append(MatchedMediaMetadata(
                canonicalTitle: name,
                releaseYear: year,
                ratingText: ratingText,
                creatorCredit: developer,
                summaryText: summary,
                suggestedPlatform: "Steam",
                suggestedTags: tags,
                coverImageURL: verticalURL,
                fallbackCoverURL: headerURL,
                coverImageData: nil,
                sourceNote: "Steam"
            ))
        }
        return results
    }

    // MARK: - 4. Apple iTunes Search API（兜底）

    private static func searchITunesMoviesOrShows(term: String) async -> [MatchedMediaMetadata] {
        let attempts: [(String, String)] = [("movie", "cn"), ("movie", "us"), ("tvShow", "cn")]
        var out: [MatchedMediaMetadata] = []
        for (media, country) in attempts {
            let hits = await queryITunes(term: term, media: media, entity: nil, country: country, limit: 3)
            out.append(contentsOf: hits)
            if out.count >= 3 { break }
        }
        return out
    }

    private static func searchITunesAppGames(term: String) async -> [MatchedMediaMetadata] {
        let cnHits = await queryITunes(term: term, media: "software", entity: "software", country: "cn", limit: 3)
        if !cnHits.isEmpty {
            return cnHits
        }
        return await queryITunes(term: term, media: "software", entity: "software", country: "us", limit: 3)
    }

    private static func queryITunes(
        term: String,
        media: String,
        entity: String?,
        country: String,
        limit: Int
    ) async -> [MatchedMediaMetadata] {
        var comps = URLComponents(string: "https://itunes.apple.com/search")!
        var items: [URLQueryItem] = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "media", value: media),
            URLQueryItem(name: "country", value: country),
            URLQueryItem(name: "limit", value: "\(limit)")
        ]
        if let entity {
            items.append(URLQueryItem(name: "entity", value: entity))
        }
        comps.queryItems = items
        guard let url = comps.url else { return [] }

        var req = URLRequest(url: url)
        req.timeoutInterval = 7
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              http.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [[String: Any]] else {
            return []
        }

        var out: [MatchedMediaMetadata] = []
        for entry in results {
            let name = (entry["trackName"] as? String) ?? (entry["collectionName"] as? String) ?? term
            let artist = (entry["artistName"] as? String) ?? ""
            let genre = (entry["primaryGenreName"] as? String) ?? ""
            let rawDate = (entry["releaseDate"] as? String) ?? ""
            let year = rawDate.count >= 4 ? String(rawDate.prefix(4)) : ""
            let desc = ((entry["longDescription"] as? String) ?? (entry["shortDescription"] as? String) ?? (entry["description"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let shortDesc = desc.count > 72 ? String(desc.prefix(72)) + "…" : desc
            let art100 = (entry["artworkUrl100"] as? String) ?? ""
            let art600 = art100.replacingOccurrences(of: "100x100bb", with: "600x600bb")

            let ratingStr: String
            if let avg = entry["averageUserRating"] as? Double, avg > 0 {
                ratingStr = String(format: "%.1f / 5", avg)
            } else if let advis = entry["contentAdvisoryRating"] as? String, !advis.isEmpty {
                ratingStr = advis
            } else {
                ratingStr = ""
            }

            out.append(MatchedMediaMetadata(
                canonicalTitle: name,
                releaseYear: year,
                ratingText: ratingStr,
                creatorCredit: artist,
                summaryText: shortDesc,
                suggestedPlatform: media == "software" ? "手机 / 平板" : "Apple TV / 流媒体",
                suggestedTags: genre.isEmpty ? [] : [genre],
                coverImageURL: ensureHTTPS(art600),
                coverImageData: nil,
                sourceNote: "Apple公开库"
            ))
        }
        return out
    }

    // MARK: - 5. DeepSeek JSON 增强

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
        req.timeoutInterval = 9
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

    // MARK: - 6. 缩略图下载（支持豆瓣 / Bangumi Referer）与下采样（<=480px JPEG）

    static func downloadCoverThumbnail(urlString: String, maxPixel: Int = 480) async -> Data? {
        let safeURLString = ensureHTTPS(urlString)
        guard let url = URL(string: safeURLString), safeURLString.hasPrefix("https://") else { return nil }

        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        let lower = safeURLString.lowercased()
        if lower.contains("doubanio.com") || lower.contains("douban.com") {
            req.setValue(mobileUserAgent, forHTTPHeaderField: "User-Agent")
            req.setValue("https://movie.douban.com/", forHTTPHeaderField: "Referer")
        } else if lower.contains("bgm.tv") {
            req.setValue(bangumiUserAgent, forHTTPHeaderField: "User-Agent")
            req.setValue("https://bgm.tv/", forHTTPHeaderField: "Referer")
        } else {
            req.setValue(mobileUserAgent, forHTTPHeaderField: "User-Agent")
        }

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
            return UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.80)
            #else
            return data
            #endif
        }.value
    }

    private static func ensureHTTPS(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\\/", with: "/")
        if trimmed.hasPrefix("//") { return "https:" + trimmed }
        if trimmed.hasPrefix("http://") { return "https://" + trimmed.dropFirst("http://".count) }
        return trimmed
    }
}
