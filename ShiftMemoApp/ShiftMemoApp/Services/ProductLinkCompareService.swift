import Foundation
import CoreFoundation

/// 从京东 / 淘宝 / 天猫 / 拼多多分享口令或链接解析出的商品草稿
struct ImportedProductDraft: Sendable {
    var rawInput: String
    var sourceURL: String
    var canonicalURL: String
    var platform: EcommercePlatform
    var sku: String
    var title: String
    var currentPrice: Double?
    var coverImageURL: String
    var suggestedGroup: String
    var historicalLowPrice: Double?
    var historicalLowNote: String
    var priceHistory: [WishPricePoint]
    var platformQuotes: [PlatformPriceQuote]
    var statusSummary: String
}

/// 电商链接解析与全网公开好价/历史低价查询服务
/// - 仅访问公开商品元信息与公开折扣搜索页，不做任何验证码绕过或登录态爬取
/// - 若目标站点返回风控页或超时，立即平滑降级并提示用户通过内置比价浏览器查看
enum ProductLinkCompareService {

    private static let mobileUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1"

    // MARK: - 1. 对外主入口

    static func parseAndCompare(
        rawInput: String,
        availableGroups: [String]
    ) async -> ImportedProductDraft {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let extractedURLString = extractFirstURL(in: trimmed) ?? ""
        let initialTitle = extractShareTitle(from: trimmed)
        let sharePrice = extractPrice(from: trimmed)
        var platform = EcommercePlatform.detect(from: trimmed)

        var resolvedURLString = extractedURLString
        var pageHTML = ""
        var fetchedTitle = ""
        var fetchedImage = ""
        var fetchedPrice: Double? = nil

        // Step A: 展开短链与 JS 跳转页（如 m.tb.cn / 3.cn / u.jd.com）
        if !extractedURLString.isEmpty {
            let unwrapped = await unwrapRedirectAndFetchHTML(urlString: extractedURLString)
            if !unwrapped.finalURL.isEmpty {
                resolvedURLString = unwrapped.finalURL
            }
            pageHTML = unwrapped.html
        }

        // Step B: 规范化 URL、平台和 SKU
        let canonical = canonicalize(urlString: resolvedURLString.isEmpty ? extractedURLString : resolvedURLString)
        if canonical.platform != .manual && canonical.platform != .other {
            platform = canonical.platform
        } else if platform == .manual {
            platform = canonical.platform
        }
        let sku = canonical.sku
        let canonicalURL = canonical.url

        // Step C: 从页面 HTML 解析 OpenGraph / JSON-LD / 内嵌字段
        if !pageHTML.isEmpty && !looksLikeVerificationPage(pageHTML) {
            let meta = extractMetadata(from: pageHTML)
            fetchedTitle = meta.title
            fetchedImage = meta.imageURL
            fetchedPrice = meta.price
        }

        var currentPrice = fetchedPrice ?? sharePrice

        // Step D: 若识别到京东 SKU，尝试查询公开价格接口
        var history: [WishPricePoint] = []
        var quotes: [PlatformPriceQuote] = []
        if platform == .jd, !sku.isEmpty,
           let jdQuote = await fetchJDPublicPrice(sku: sku) {
            if jdQuote.price > 0 {
                currentPrice = jdQuote.price
                quotes.append(PlatformPriceQuote(
                    platformRaw: EcommercePlatform.jd.rawValue,
                    price: jdQuote.price,
                    title: "京东当前参考价",
                    url: canonicalURL.isEmpty ? extractedURLString : canonicalURL
                ))
            }
            if let refPrice = jdQuote.referencePrice, refPrice > jdQuote.price * 1.03 {
                history.append(WishPricePoint(
                    date: Calendar.current.date(byAdding: .day, value: -14, to: .now) ?? .now,
                    price: refPrice,
                    tag: "参考原价"
                ))
            }
        }

        // 组合最终商品名
        let rawTitle = !isGenericTitle(initialTitle) ? initialTitle
            : (!isGenericTitle(fetchedTitle) ? fetchedTitle : "")
        let cleanedTitle = cleanProductTitle(rawTitle)
        let finalTitle: String
        if !cleanedTitle.isEmpty {
            finalTitle = cleanedTitle
        } else if !sku.isEmpty {
            finalTitle = "\(platform.rawValue)商品 \(sku)"
        } else {
            finalTitle = ""
        }

        // Step E: 公开好价搜索（提取跨平台历史好价低点与比价参考）
        var historicalLowPrice: Double? = nil
        var historicalLowNote = "点击比价雷达查看完整史低曲线"
        var dealFoundCount = 0

        let searchKeyword = buildSearchKeyword(from: finalTitle)
        if !searchKeyword.isEmpty {
            let deals = await fetchPublicDealQuotes(keyword: searchKeyword, anchorPrice: currentPrice)
            dealFoundCount = deals.count
            for deal in deals {
                quotes.append(deal)
            }

            if let minDeal = deals.min(by: { $0.price < $1.price }) {
                historicalLowPrice = minDeal.price
                historicalLowNote = "公开好价参考（\(minDeal.platform.shortLabel)）"
                history.append(WishPricePoint(
                    date: Calendar.current.date(byAdding: .day, value: -7, to: .now) ?? .now,
                    price: minDeal.price,
                    tag: "好价参考"
                ))
            }
        }

        if let price = currentPrice, price > 0 {
            history.append(WishPricePoint(date: .now, price: price, tag: "当前价"))
            if quotes.isEmpty && platform != .manual {
                quotes.append(PlatformPriceQuote(
                    platformRaw: platform.rawValue,
                    price: price,
                    title: finalTitle.isEmpty ? "当前记录价" : finalTitle,
                    url: canonicalURL.isEmpty ? extractedURLString : canonicalURL
                ))
            }
        }

        let dedupedQuotes = deduplicateQuotes(quotes)
        let suggestedGroup = suggestGroup(for: finalTitle, availableGroups: availableGroups)

        var statusParts: [String] = []
        if !sku.isEmpty {
            statusParts.append("已识别\(platform.shortLabel)商品")
        } else if !extractedURLString.isEmpty {
            statusParts.append("已提取\(platform.rawValue)链接")
        }
        if let price = currentPrice, price > 0 {
            statusParts.append("当前约 ¥\(Int(price.rounded()))")
        }
        if let low = historicalLowPrice, low > 0 {
            statusParts.append("参考史低 ¥\(Int(low.rounded()))（\(dealFoundCount)条好价）")
        } else {
            statusParts.append("可打开比价雷达查历史曲线")
        }

        return ImportedProductDraft(
            rawInput: trimmed,
            sourceURL: extractedURLString,
            canonicalURL: canonicalURL.isEmpty ? extractedURLString : canonicalURL,
            platform: platform,
            sku: sku,
            title: finalTitle,
            currentPrice: currentPrice,
            coverImageURL: fetchedImage,
            suggestedGroup: suggestedGroup,
            historicalLowPrice: historicalLowPrice,
            historicalLowNote: historicalLowNote,
            priceHistory: history.sorted { $0.date < $1.date },
            platformQuotes: dedupedQuotes,
            statusSummary: statusParts.joined(separator: " · ")
        )
    }

    /// 对已有清单商品一键刷新最新公开价格与跨平台好价低点
    @MainActor
    static func refreshPriceAndCompare(for item: WishBuyItem) async -> String {
        var newCurrentPrice: Double? = nil
        var fetchedQuotes: [PlatformPriceQuote] = []

        if item.platform == .jd, !item.productSKU.isEmpty,
           let jdQuote = await fetchJDPublicPrice(sku: item.productSKU) {
            if jdQuote.price > 0 {
                newCurrentPrice = jdQuote.price
                fetchedQuotes.append(PlatformPriceQuote(
                    platformRaw: EcommercePlatform.jd.rawValue,
                    price: jdQuote.price,
                    title: "京东当前参考价",
                    url: item.canonicalURL.isEmpty ? item.sourceURL : item.canonicalURL
                ))
            }
        }

        let keyword = buildSearchKeyword(from: item.name)
        let anchor = newCurrentPrice ?? (item.estimatedPrice > 0 ? item.estimatedPrice : nil)
        if !keyword.isEmpty {
            let deals = await fetchPublicDealQuotes(keyword: keyword, anchorPrice: anchor)
            fetchedQuotes.append(contentsOf: deals)
        }

        if let fresh = newCurrentPrice, fresh > 0 {
            item.estimatedPrice = fresh
            item.recordPriceSnapshot(fresh, tag: "刷新价", date: .now)
        }

        if !fetchedQuotes.isEmpty {
            var merged = item.platformQuotes
            merged.append(contentsOf: fetchedQuotes)
            item.platformQuotes = deduplicateQuotes(merged)
            if let minDeal = fetchedQuotes.min(by: { $0.price < $1.price }) {
                if item.historicalLowPrice == nil || minDeal.price < (item.historicalLowPrice ?? .greatestFiniteMagnitude) {
                    item.historicalLowPrice = minDeal.price
                    item.historicalLowNote = "公开好价参考（\(minDeal.platform.shortLabel)）"
                }
                item.recordPriceSnapshot(minDeal.price, tag: "好价参考", date: .now)
            }
        }

        item.lastPriceCheckAt = .now

        if let fresh = newCurrentPrice, fresh > 0 {
            if !fetchedQuotes.isEmpty, let low = item.effectiveHistoricalLow {
                return "已更新 ¥\(Int(fresh.rounded())) · 参考史低 ¥\(Int(low.rounded()))"
            }
            return "已更新最新参考价 ¥\(Int(fresh.rounded()))"
        }
        if !fetchedQuotes.isEmpty, let low = fetchedQuotes.min(by: { $0.price < $1.price })?.price {
            return "已获取 \(fetchedQuotes.count) 条好价，最低参考 ¥\(Int(low.rounded()))"
        }
        return "暂未获取到公开直连报价，点「比价/史低」可在网页内查看曲线"
    }

    // MARK: - 2. 链接提取与短链展开

    static func extractFirstURL(in text: String) -> String? {
        let pattern = #"https?://[A-Za-z0-9\-\._~:/\?#\[\]@!\$&'\(\)\*\+,;=%]+"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 0), in: text) else {
            return nil
        }
        var url = String(text[range])
        let trailingChars = CharacterSet(charactersIn: ".,;，；。！!？?）)】」』\"'")
        url = url.trimmingCharacters(in: trailingChars)
        return url.isEmpty ? nil : url
    }

    static func extractShareTitle(from text: String) -> String {
        // 优先提取「...」或 "..." 里的商品标题（常见于淘宝/京东 App 分享文案）
        let patterns = [
            #"「([^」]{2,80})」"#,
            #"『([^』]{2,80})』"#,
            #"“([^”]{2,80})”"#,
            #""([^"]{4,80})""#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
               let range = Range(match.range(at: 1), in: text) {
                let candidate = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !isGenericTitle(candidate) {
                    return candidate
                }
            }
        }
        return ""
    }

    static func extractPrice(from text: String) -> Double? {
        let patterns = [
            #"(?:到手价|券后价|参考价|售价|现价|低至|¥|￥)\s*(\d{1,6}(?:\.\d{1,2})?)"#,
            #"(\d{1,6}(?:\.\d{1,2})?)\s*元"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
               let range = Range(match.range(at: 1), in: text),
               let val = Double(text[range]),
               val >= 1 && val <= 500_000 {
                return val
            }
        }
        return nil
    }

    private static func unwrapRedirectAndFetchHTML(urlString: String) async -> (finalURL: String, html: String) {
        guard let initialURL = URL(string: urlString) else {
            return (urlString, "")
        }
        var currentURL = initialURL
        var latestHTML = ""

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 10
        let session = URLSession(configuration: config)

        for _ in 0..<3 {
            var request = URLRequest(url: currentURL)
            request.httpMethod = "GET"
            request.setValue(mobileUserAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
            request.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")

            guard let (data, response) = try? await session.data(for: request) else {
                break
            }
            if let http = response as? HTTPURLResponse {
                if let respURL = http.url {
                    currentURL = respURL
                }
                guard (200...399).contains(http.statusCode) else {
                    break
                }
            }
            let html = decodeHTML(data: data)
            latestHTML = html

            if looksLikeVerificationPage(html) {
                break
            }

            if let jsTarget = extractEmbeddedRedirectURL(from: html),
               let nextURL = URL(string: jsTarget),
               nextURL.absoluteString != currentURL.absoluteString {
                currentURL = nextURL
                continue
            }
            break
        }

        return (currentURL.absoluteString, latestHTML)
    }

    private static func extractEmbeddedRedirectURL(from html: String) -> String? {
        let patterns = [
            #"var\s+url\s*=\s*['"](https?://[^'"]+)['"]"#,
            #"hrl\s*=\s*['"](https?://[^'"]+)['"]"#,
            #"location\.href\s*=\s*['"](https?://[^'"]+)['"]"#,
            #"http-equiv=["']refresh["'][^>]*url=([^"'>\s]+)"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
               let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
               let range = Range(match.range(at: 1), in: html) {
                let raw = decodeHTMLEntities(String(html[range]))
                    .replacingOccurrences(of: "\\/", with: "/")
                if raw.hasPrefix("http://") || raw.hasPrefix("https://") {
                    return raw
                }
            }
        }
        return nil
    }

    private static func canonicalize(urlString: String) -> (url: String, platform: EcommercePlatform, sku: String) {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let components = URLComponents(string: trimmed) else {
            return (trimmed, EcommercePlatform.detect(from: trimmed), "")
        }
        let host = (components.host ?? "").lowercased()
        let path = components.path
        let queryItems = components.queryItems ?? []

        func queryValue(_ names: [String]) -> String? {
            for name in names {
                if let val = queryItems.first(where: { $0.name.lowercased() == name.lowercased() })?.value,
                   !val.isEmpty {
                    return val
                }
            }
            return nil
        }

        if host.contains("jd.com") || host.contains("jd.hk") || host.contains("3.cn") {
            let sku = firstMatch(pattern: #"/(\d{6,16})\.html"#, in: path)
                ?? queryValue(["sku", "skuId", "wareId"])
                ?? ""
            let canonicalURL = sku.isEmpty ? trimmed : "https://item.jd.com/\(sku).html"
            return (canonicalURL, .jd, sku)
        }

        if host.contains("tmall.com") || host.contains("tmall.hk") {
            let sku = queryValue(["id", "itemId"]) ?? ""
            let canonicalURL = sku.isEmpty ? trimmed : "https://detail.tmall.com/item.htm?id=\(sku)"
            return (canonicalURL, .tmall, sku)
        }

        if host.contains("taobao.com") || host.contains("tb.cn") {
            let sku = queryValue(["id", "itemId", "item_id"]) ?? ""
            let canonicalURL = sku.isEmpty ? trimmed : "https://item.taobao.com/item.htm?id=\(sku)"
            return (canonicalURL, .taobao, sku)
        }

        if host.contains("yangkeduo.com") || host.contains("pinduoduo.com") {
            let sku = queryValue(["goods_id", "goodsId"]) ?? ""
            let canonicalURL = sku.isEmpty ? trimmed : "https://mobile.yangkeduo.com/goods.html?goods_id=\(sku)"
            return (canonicalURL, .pdd, sku)
        }

        return (trimmed, EcommercePlatform.detect(from: trimmed), "")
    }

    // MARK: - 3. 元信息提取

    private static func extractMetadata(from html: String) -> (title: String, imageURL: String, price: Double?) {
        let ogTitle = extractMetaContent(propertyOrName: "og:title", in: html)
        let htmlTitle = firstMatch(pattern: #"<title[^>]*>(.*?)</title>"#, in: html, options: [.caseInsensitive, .dotMatchesLineSeparators]) ?? ""
        let jsonTitle = firstMatch(pattern: #""name"\s*:\s*"([^"]{3,90})""#, in: html) ?? ""
        let rawTitle = decodeHTMLEntities(!isGenericTitle(ogTitle) ? ogTitle : (!isGenericTitle(htmlTitle) ? htmlTitle : jsonTitle))

        let ogImage = extractMetaContent(propertyOrName: "og:image", in: html)
        let jsonImage = firstMatch(pattern: #""(?:imageSrc|pic_url|image)"\s*:\s*"((?:https?:)?//[^"]+)""#, in: html) ?? ""
        let rawImage = decodeHTMLEntities(!ogImage.isEmpty ? ogImage : jsonImage)
            .replacingOccurrences(of: "\\/", with: "/")
        let imageURL = normalizeImageURL(rawImage)

        var price: Double? = nil
        let ogPriceStr = extractMetaContent(propertyOrName: "product:price:amount", in: html)
        if let val = Double(ogPriceStr), val >= 1 && val <= 500_000 {
            price = val
        }
        if price == nil,
           let priceStr = firstMatch(pattern: #""(?:jdPrice|lowPrice|price)"\s*:\s*"?(\d{1,6}(?:\.\d{1,2})?)"?"#, in: html),
           let val = Double(priceStr), val >= 1 && val <= 500_000 {
            price = val
        }

        return (rawTitle, imageURL, price)
    }

    private static func extractMetaContent(propertyOrName key: String, in html: String) -> String {
        let escaped = NSRegularExpression.escapedPattern(for: key)
        let patterns = [
            "<meta[^>]+(?:property|name)=[\"']\(escaped)[\"'][^>]+content=[\"']([^\"']+)[\"']",
            "<meta[^>]+content=[\"']([^\"']+)[\"'][^>]+(?:property|name)=[\"']\(escaped)[\"']"
        ]
        for pattern in patterns {
            if let value = firstMatch(pattern: pattern, in: html, options: [.caseInsensitive]) {
                return decodeHTMLEntities(value)
            }
        }
        return ""
    }

    private static func normalizeImageURL(_ raw: String) -> String {
        var url = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { return "" }
        if url.hasPrefix("//") {
            url = "https:" + url
        }
        let knownCDNs = ["360buyimg.com", "alicdn.com", "jd.com", "tbcdn.cn", "pddpic.com", "smzdmimg.com"]
        if url.hasPrefix("http://"), knownCDNs.contains(where: { url.lowercased().contains($0) }) {
            url = "https://" + url.dropFirst("http://".count)
        }
        return url.hasPrefix("https://") ? url : ""
    }

    // MARK: - 4. 公开价格与好价查询

    private static func fetchJDPublicPrice(sku: String) async -> (price: Double, referencePrice: Double?)? {
        guard let url = URL(string: "https://p.3.cn/prices/mgets?skuIds=J_\(sku)") else {
            return nil
        }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 5
        config.timeoutIntervalForResource = 6
        var request = URLRequest(url: url)
        request.setValue(mobileUserAgent, forHTTPHeaderField: "User-Agent")

        guard let (data, response) = try? await URLSession(configuration: config).data(for: request),
              let http = response as? HTTPURLResponse,
              http.statusCode == 200,
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let first = arr.first else {
            return nil
        }

        guard let pStr = first["p"] as? String, let price = Double(pStr), price > 0 else {
            return nil
        }
        let opStr = (first["op"] as? String) ?? (first["m"] as? String)
        let refPrice = opStr.flatMap(Double.init).flatMap { $0 > 0 ? $0 : nil }
        return (price, refPrice)
    }

    private static func fetchPublicDealQuotes(
        keyword: String,
        anchorPrice: Double?
    ) async -> [PlatformPriceQuote] {
        guard let encoded = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://m.smzdm.com/search/?s=\(encoded)") else {
            return []
        }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 5
        config.timeoutIntervalForResource = 6
        var request = URLRequest(url: url)
        request.setValue(mobileUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")

        guard let (data, response) = try? await URLSession(configuration: config).data(for: request),
              let http = response as? HTTPURLResponse,
              http.statusCode == 200 else {
            return []
        }

        let html = decodeHTML(data: data)
        if html.isEmpty || looksLikeVerificationPage(html) {
            return []
        }

        // 从公开搜索卡片片段中提取标题 + 价格 + 平台名称
        let cardPattern = #"<li[^>]*class="[^"]*card-group-list[^"]*"[^>]*>(.*?)</li>"#
        var quotes: [PlatformPriceQuote] = []

        if let regex = try? NSRegularExpression(pattern: cardPattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) {
            let matches = regex.matches(in: html, range: NSRange(html.startIndex..., in: html)).prefix(12)
            for match in matches {
                guard let range = Range(match.range(at: 1), in: html) else { continue }
                let snippet = stripHTMLTags(String(html[range]))
                guard let price = extractPrice(from: snippet) else { continue }
                if let anchor = anchorPrice, anchor > 0 {
                    // 过滤掉明显是配件/定金/保护壳的超低价噪点
                    if price < anchor * 0.25 || price > anchor * 2.5 {
                        continue
                    }
                }
                let detectedPlatform = EcommercePlatform.detect(from: snippet)
                let link = firstMatch(pattern: #"href="(https?://[^"]+)""#, in: String(html[range])) ?? ""
                let shortTitle = snippet.components(separatedBy: .whitespacesAndNewlines)
                    .filter { !$0.isEmpty }
                    .prefix(6)
                    .joined(separator: " ")
                quotes.append(PlatformPriceQuote(
                    platformRaw: detectedPlatform == .manual ? EcommercePlatform.other.rawValue : detectedPlatform.rawValue,
                    price: price,
                    title: String(shortTitle.prefix(36)),
                    url: link
                ))
            }
        }

        return deduplicateQuotes(quotes)
    }

    private static func deduplicateQuotes(_ quotes: [PlatformPriceQuote]) -> [PlatformPriceQuote] {
        var bestByPlatform: [String: PlatformPriceQuote] = [:]
        for quote in quotes where quote.price > 0 {
            let key = quote.platform.rawValue
            if let existing = bestByPlatform[key] {
                if quote.price < existing.price {
                    bestByPlatform[key] = quote
                }
            } else {
                bestByPlatform[key] = quote
            }
        }
        return bestByPlatform.values.sorted { $0.price < $1.price }
    }

    // MARK: - 5. 文本工具

    private static func looksLikeVerificationPage(_ html: String) -> Bool {
        let lower = html.lowercased()
        let signals = ["captcha", "verify", "人机验证", "滑动验证", "安全验证", "请登录", "访问受限", "baxia"]
        return html.count < 6000 && signals.contains(where: { lower.contains($0) })
    }

    private static func isGenericTitle(_ title: String) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count < 2 { return true }
        let generic = ["淘宝", "天猫", "京东", "拼多多", "商品详情", "登录", "验证", "jd.com", "taobao.com", "tmall.com", "点击查看"]
        return generic.contains(where: { trimmed.lowercased() == $0 }) || trimmed.count <= 3
    }

    private static func cleanProductTitle(_ raw: String) -> String {
        var title = raw
            .replacingOccurrences(of: "【京东】", with: "")
            .replacingOccurrences(of: "【淘宝】", with: "")
            .replacingOccurrences(of: "【天猫】", with: "")
            .replacingOccurrences(of: "【拼多多】", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let suffixes = ["-京东", "_京东", "-tmall.com天猫", "-天猫Tmall.com", "-淘宝网", " - 京东"]
        for suffix in suffixes {
            if let range = title.range(of: suffix, options: .caseInsensitive) {
                title = String(title[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return String(title.prefix(64))
    }

    private static func buildSearchKeyword(from title: String) -> String {
        let cleaned = cleanProductTitle(title)
            .replacingOccurrences(of: #"[^\p{Han}A-Za-z0-9\s\-\+]"#, with: " ", options: .regularExpression)
        let parts = cleaned.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let joined = parts.prefix(5).joined(separator: " ")
        return String(joined.prefix(24)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func suggestGroup(for title: String, availableGroups: [String]) -> String {
        let lower = title.lowercased()
        let rules: [(keywords: [String], groupKeywords: [String])] = [
            (["airpods", "耳机", "键盘", "鼠标", "显示器", "充电", "手机", "平板", "ipad", "iphone", "watch", "电脑", "音响", "相机", "ssd", "数码"], ["数码", "外设", "电子"]),
            (["switch", "ps5", "手柄", "卡带", "塞尔达", "游戏", "steam", "乐高", "盲盒", "手办"], ["游戏", "周边"]),
            (["坐垫", "台灯", "杯", "被", "枕", "收纳", "香薰", "吹风机", "牙刷", "咖啡", "锅", "家居", "居家"], ["居家", "生活"]),
            (["鞋", "包", "外套", "卫衣", "衬衫", "裤", "帽", "袜", "羽绒", "冲锋衣", "服饰"], ["服饰", "鞋包", "穿搭"])
        ]
        for rule in rules where rule.keywords.contains(where: { lower.contains($0) }) {
            if let matched = availableGroups.first(where: { g in rule.groupKeywords.contains(where: { g.contains($0) }) }) {
                return matched
            }
        }
        return availableGroups.first ?? "其他"
    }

    private static func decodeHTML(data: Data) -> String {
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        let gbk = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        if let decoded = String(data: data, encoding: gbk) {
            return decoded
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func decodeHTMLEntities(_ input: String) -> String {
        input
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }

    private static func stripHTMLTags(_ html: String) -> String {
        decodeHTMLEntities(
            html.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private static func firstMatch(
        pattern: String,
        in text: String,
        options: NSRegularExpression.Options = []
    ) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges >= 2,
              let range = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[range])
    }
}
