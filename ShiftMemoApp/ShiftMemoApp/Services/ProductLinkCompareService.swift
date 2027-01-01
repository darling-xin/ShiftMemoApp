import Foundation
import CoreFoundation
import ImageIO
#if canImport(UIKit)
import UIKit
#endif
#if canImport(WebKit)
import WebKit
#endif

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
    var coverImageData: Data? = nil
    /// 从商品页面 DOM 提取的主图列表（第 0 项即为商品页第 1 张主图）
    var galleryImageURLs: [String] = []
    var suggestedGroup: String
    var historicalLowPrice: Double?
    var historicalLowNote: String
    var priceHistory: [WishPricePoint]
    var platformQuotes: [PlatformPriceQuote]
    var statusSummary: String
}

/// 电商链接解析与全网公开好价/历史低价查询服务
/// - 已修复淘口令数字/优惠券数字被误抓为个位数价格的严重 Bug
/// - 自动识别并下载下采样商品封面图（<=420px JPEG），离线/无 Referer 也能瞬时显示
/// - 仅访问公开商品元信息与公开折扣搜索页，不做任何验证码绕过或登录态爬取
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

        // Step C: 先从静态 HTML 提取 OpenGraph / JSON-LD 候选信息
        var galleryCandidates: [String] = []
        if !pageHTML.isEmpty && !looksLikeVerificationPage(pageHTML) {
            let meta = extractMetadata(from: pageHTML)
            fetchedTitle = meta.title
            fetchedImage = meta.imageURL
            if !fetchedImage.isEmpty {
                galleryCandidates.append(upgradeProductImageResolution(fetchedImage))
            }
            fetchedPrice = meta.price
        }

        // Step C2: 离屏 WKWebView DOM 渲染抓首图（解决京东/淘宝 JS 渲染轮播抓不到主图的问题）
        #if canImport(WebKit) && canImport(UIKit)
        let webTarget = resolvedURLString.isEmpty ? canonicalURL : resolvedURLString
        if !webTarget.isEmpty, let targetURL = URL(string: webTarget) {
            let domResult = await WebDOMProductExtractor.extract(from: targetURL, timeoutSeconds: 4.8)
            if !domResult.isBlocked {
                if !domResult.galleryURLs.isEmpty {
                    let upgraded = domResult.galleryURLs.map { upgradeProductImageResolution($0) }
                    // DOM 轮播首图优先级最高，置前保证 #0 即为商品页面第 1 张主图
                    galleryCandidates = deduplicateStrings(upgraded + galleryCandidates)
                    if let firstDOMImg = galleryCandidates.first {
                        fetchedImage = firstDOMImg
                    }
                }
                if isGenericTitle(fetchedTitle) && !isGenericTitle(domResult.title) {
                    fetchedTitle = domResult.title
                }
                if let domPrice = domResult.price, domPrice >= 10 {
                    fetchedPrice = domPrice
                }
            }
        }
        #endif

        var currentPrice = pickMostPlausiblePrice(primary: fetchedPrice, fallback: sharePrice)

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

        // Step E: 公开好价搜索（提取跨平台历史好价低点）
        var historicalLowPrice: Double? = nil
        var historicalLowNote = "点击比价雷达查看完整史低曲线"
        var dealFoundCount = 0
        var dealFallbackImage = ""

        let searchKeyword = buildSearchKeyword(from: finalTitle)
        if !searchKeyword.isEmpty {
            let dealResult = await fetchPublicDealQuotes(keyword: searchKeyword, anchorPrice: currentPrice)
            let deals = dealResult.quotes
            dealFallbackImage = dealResult.fallbackImageURL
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

        // Step E2: 若原商品页因淘宝登录墙未能取到任何主图，用商品名查京东公开商品图兜底
        if galleryCandidates.isEmpty && !searchKeyword.isEmpty {
            let jdImgs = await fetchJDSearchGalleryImages(keyword: searchKeyword)
            if !jdImgs.isEmpty {
                galleryCandidates = deduplicateStrings(jdImgs)
            }
        }

        if !dealFallbackImage.isEmpty {
            galleryCandidates = deduplicateStrings(galleryCandidates + [dealFallbackImage])
        }

        // 若当前仍无有效价格，回退采用好价中位数而非个位数噪点
        if currentPrice == nil, !quotes.isEmpty {
            let sorted = quotes.map(\.price).sorted()
            currentPrice = sorted[sorted.count / 2]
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

        // Step F: 默认选择第 1 张商品主图并下载下采样（<=420px JPEG）
        var finalImageURL = galleryCandidates.first ?? ""
        var coverData: Data? = nil
        for candidateURL in galleryCandidates.prefix(4) {
            let dlPlatform: EcommercePlatform = candidateURL.contains("360buyimg") ? .jd : (candidateURL.contains("alicdn") ? .taobao : platform)
            if let data = await downloadCoverThumbnail(urlString: candidateURL, platform: dlPlatform) {
                coverData = data
                finalImageURL = candidateURL
                break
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
            statusParts.append("当前约 ¥\(formatPrice(price))")
        }
        if let low = historicalLowPrice, low > 0 {
            statusParts.append("参考史低 ¥\(formatPrice(low))（\(dealFoundCount)条好价）")
        } else {
            statusParts.append("可打开比价雷达查历史曲线")
        }
        if coverData != nil {
            statusParts.append("已默认选中第1张主图（共\(min(galleryCandidates.count, 4))张可选）")
        } else {
            statusParts.append("未能自动抓图，可点「网页点选主图」")
        }

        return ImportedProductDraft(
            rawInput: trimmed,
            sourceURL: extractedURLString,
            canonicalURL: canonicalURL.isEmpty ? extractedURLString : canonicalURL,
            platform: platform,
            sku: sku,
            title: finalTitle,
            currentPrice: currentPrice,
            coverImageURL: finalImageURL,
            coverImageData: coverData,
            galleryImageURLs: Array(galleryCandidates.prefix(6)),
            suggestedGroup: suggestedGroup,
            historicalLowPrice: historicalLowPrice,
            historicalLowNote: historicalLowNote,
            priceHistory: history.sorted { $0.date < $1.date },
            platformQuotes: dedupedQuotes,
            statusSummary: statusParts.joined(separator: " · ")
        )
    }

    /// 对已有清单商品一键刷新最新公开价格、补全封面与跨平台好价低点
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
        let anchor = newCurrentPrice ?? (item.estimatedPrice >= 10 ? item.estimatedPrice : nil)
        var fallbackImageURL = ""
        if !keyword.isEmpty {
            let dealResult = await fetchPublicDealQuotes(keyword: keyword, anchorPrice: anchor)
            fetchedQuotes.append(contentsOf: dealResult.quotes)
            fallbackImageURL = dealResult.fallbackImageURL
        }

        // 若旧条目缺少封面图，顺手补齐缩略图
        if item.customCoverData == nil {
            let targetImg = !item.coverImageURL.isEmpty ? item.coverImageURL : fallbackImageURL
            if !targetImg.isEmpty,
               let data = await downloadCoverThumbnail(urlString: targetImg, platform: item.platform) {
                item.customCoverData = data
                if item.coverImageURL.isEmpty {
                    item.coverImageURL = targetImg
                }
            }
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
                return "已更新 ¥\(formatPrice(fresh)) · 参考史低 ¥\(formatPrice(low))"
            }
            return "已更新最新参考价 ¥\(formatPrice(fresh))"
        }
        if !fetchedQuotes.isEmpty, let low = fetchedQuotes.min(by: { $0.price < $1.price })?.price {
            return "已获取 \(fetchedQuotes.count) 条好价，最低参考 ¥\(formatPrice(low))"
        }
        return "暂未获取到公开直连报价，点「比价」可在网页内查看曲线"
    }

    // MARK: - 2. 链接提取与价格清洗（根治淘口令 / 优惠券导致个位数价格 Bug）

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

    /// 剥离淘口令 / 京口令等混合字母数字分享码（避免 `￥6xKp2...￥` 被截出个位数 `6`）
    static func stripShareCodes(from text: String) -> String {
        var result = text
        let codePatterns = [
            #"[¥￥₴₤€$《\(（]\s*[A-Za-z0-9]{6,20}\s*[¥￥₴₤€$》\)）]"#,
            #"\b[0-9]{1,3}[¥￥₴₤€$][A-Za-z0-9]{6,18}[¥￥₴₤€$]"#,
            #"https?://\S+"#
        ]
        for pat in codePatterns {
            if let regex = try? NSRegularExpression(pattern: pat) {
                let range = NSRange(result.startIndex..., in: result)
                result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: " ")
            }
        }
        return result
    }

    /// 剥离满减券/立减/红包/定金/邮费噪点（避免 `"满99减5"` 或 `"1元券"` 覆盖真实商品价）
    static func stripCouponNoise(from text: String) -> String {
        var result = text
        let noisePatterns = [
            #"满\s*\d+(?:\.\d+)?\s*减\s*\d+(?:\.\d+)?"#,
            #"(?:立减|直降|补贴|返现|返京豆|返卡|领券减|领)\s*\d+(?:\.\d+)?\s*元?(?:优惠券|神券|满减券|现金券|券|红包|京豆|津贴)?"#,
            #"\d+(?:\.\d+)?\s*元(?:优惠券|神券|满减券|现金券|券|红包|京豆|定金|运费|邮费|津贴)"#,
            #"(?:减|返)\s*\d+(?:\.\d+)?\s*元?"#,
            #"(?:定金|邮费|运费|红包|券)(?:[:：]\s*[¥￥]?|\s*[¥￥])\d+(?:\.\d+)?"#,
            #"(?:定金|邮费|运费|红包|券)\d+(?:\.\d+)?\s*元?"#
        ]
        for pat in noisePatterns {
            if let regex = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]) {
                let range = NSRange(result.startIndex..., in: result)
                result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: " ")
            }
        }
        return result
    }

    static func extractPrice(from text: String, allowSmallSingleDigit: Bool = false) -> Double? {
        let sanitized = stripCouponNoise(from: stripShareCodes(from: text))

        // 按语义可信度分三档匹配，且严格要求数字后不紧跟字母或数字 `(?!\d|[A-Za-z])`
        let tieredPatterns = [
            #"(?:到手价|券后价|实付价|实付|售价|现价|参考价|活动价|低至|抢购价)\s*[¥￥]?\s*(\d{1,6}(?:\.\d{1,2})?)(?!\d|[A-Za-z])"#,
            #"[¥￥]\s*(\d{1,6}(?:\.\d{1,2})?)(?!\d|[A-Za-z])"#,
            #"(?<![\dA-Za-z\.])(\d{1,6}(?:\.\d{1,2})?)\s*元(?![\dA-Za-z]|券|红|减|返|运|邮|定)"#
        ]

        var allCandidates: [Double] = []
        for pattern in tieredPatterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let matches = regex.matches(in: sanitized, range: NSRange(sanitized.startIndex..., in: sanitized))
            var tierValues: [Double] = []
            for match in matches {
                guard match.numberOfRanges >= 2,
                      let range = Range(match.range(at: 1), in: sanitized),
                      let val = Double(sanitized[range]),
                      val >= 1 && val <= 500_000 else {
                    continue
                }
                tierValues.append(val)
            }
            if let realistic = tierValues.first(where: { $0 >= 10 }) {
                return realistic
            }
            allCandidates.append(contentsOf: tierValues)
        }

        if let realistic = allCandidates.first(where: { $0 >= 10 }) {
            return realistic
        }
        if allowSmallSingleDigit {
            return allCandidates.first
        }
        // 没有 >=10 的候选时，仅接受带显式小数的金额（例如 ¥6.90），抛弃疑似口令/券的孤立整数（如 6）
        return allCandidates.first(where: { $0.truncatingRemainder(dividingBy: 1) != 0 && $0 >= 1 })
    }

    private static func pickMostPlausiblePrice(primary: Double?, fallback: Double?) -> Double? {
        switch (primary, fallback) {
        case (let p?, let f?):
            if p < 10 && f >= 10 { return f }
            return p
        case (let p?, nil):
            return p
        case (nil, let f?):
            return f
        case (nil, nil):
            return nil
        }
    }

    private static func formatPrice(_ value: Double) -> String {
        if value.truncatingRemainder(dividingBy: 1) == 0 {
            return String(Int(value.rounded()))
        }
        return String(format: "%.2f", value)
    }

    // MARK: - 3. 短链展开与元信息/图片提取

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

    private static func extractMetadata(from html: String) -> (title: String, imageURL: String, price: Double?) {
        let ogTitle = extractMetaContent(propertyOrName: "og:title", in: html)
        let htmlTitle = firstMatch(pattern: #"<title[^>]*>(.*?)</title>"#, in: html, options: [.caseInsensitive, .dotMatchesLineSeparators]) ?? ""
        let jsonTitle = firstMatch(pattern: #""name"\s*:\s*"([^"]{3,90})""#, in: html) ?? ""
        let rawTitle = decodeHTMLEntities(!isGenericTitle(ogTitle) ? ogTitle : (!isGenericTitle(htmlTitle) ? htmlTitle : jsonTitle))

        // 多重商品主图提取（排除 icon / sprite / logo / 占位图）
        var imageCandidates: [String] = []
        imageCandidates.append(extractMetaContent(propertyOrName: "og:image", in: html))
        imageCandidates.append(extractMetaContent(propertyOrName: "twitter:image", in: html))
        imageCandidates.append(contentsOf: allMatches(
            pattern: #""(?:imageSrc|pic_url|picUrl|mainImage|itemPic|imgUrl|image)"\s*:\s*"((?:https?:)?//[^"]+)""#,
            in: html,
            limit: 6
        ))
        imageCandidates.append(contentsOf: allMatches(
            pattern: #"data-src=["']((?:https?:)?//[^"']+(?:360buyimg|alicdn|pddpic)[^"']+)["']"#,
            in: html,
            limit: 6
        ))
        imageCandidates.append(contentsOf: allMatches(
            pattern: #"((?:https?:)?//(?:img\d+\.360buyimg\.com|gw\.alicdn\.com|img\.alicdn\.com|img\.pddpic\.com)[^"'\s\)\\]+\.(?:jpg|jpeg|png|webp))"#,
            in: html,
            limit: 8
        ))

        let imageURL = imageCandidates
            .map { normalizeImageURL(decodeHTMLEntities($0).replacingOccurrences(of: "\\/", with: "/")) }
            .first(where: { isLikelyProductImage($0) }) ?? ""

        // 扫描所有价格字段候选，过滤掉 "price":"0" / "price":"1" 等布尔/运费噪点
        var priceCandidates: [Double] = []
        let ogPriceStr = extractMetaContent(propertyOrName: "product:price:amount", in: html)
        if let val = Double(ogPriceStr), val >= 1 && val <= 500_000 {
            priceCandidates.append(val)
        }
        let jsonPriceMatches = allMatches(
            pattern: #""(?:salePrice|finalPrice|jdPrice|skuPrice|lowPrice|price)"\s*:\s*"?(\d{1,6}(?:\.\d{1,2})?)"?"#,
            in: html,
            limit: 24
        )
        for pStr in jsonPriceMatches {
            if let val = Double(pStr), val >= 1 && val <= 500_000 {
                priceCandidates.append(val)
            }
        }
        let chosenPrice = priceCandidates.first(where: { $0 >= 10 })
            ?? priceCandidates.first(where: { $0 >= 5 })

        return (rawTitle, imageURL, chosenPrice)
    }

    private static func isLikelyProductImage(_ url: String) -> Bool {
        guard !url.isEmpty, url.hasPrefix("https://") else { return false }
        let lower = url.lowercased()
        let blacklist = ["sprite", "favicon", "avatar", "icon", "logo", "blank.", "loading", "1x1", "placeholder", "badge", "btn"]
        return !blacklist.contains(where: { lower.contains($0) })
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

    /// 带平台 Referer 下载并下采样商品封面缩略图（<=420px JPEG）
    static func downloadCoverThumbnail(
        urlString: String,
        platform: EcommercePlatform,
        maxPixel: Int = 420
    ) async -> Data? {
        let normalized = normalizeImageURL(urlString)
        guard !normalized.isEmpty, let url = URL(string: normalized) else { return nil }

        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue(mobileUserAgent, forHTTPHeaderField: "User-Agent")
        switch platform {
        case .jd:
            request.setValue("https://item.jd.com/", forHTTPHeaderField: "Referer")
        case .taobao, .tmall:
            request.setValue("https://item.taobao.com/", forHTTPHeaderField: "Referer")
        case .pdd:
            request.setValue("https://mobile.yangkeduo.com/", forHTTPHeaderField: "Referer")
        default:
            request.setValue("https://m.smzdm.com/", forHTTPHeaderField: "Referer")
        }

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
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
    ) async -> (quotes: [PlatformPriceQuote], fallbackImageURL: String) {
        guard let encoded = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://m.smzdm.com/search/?s=\(encoded)") else {
            return ([], "")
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
            return ([], "")
        }

        let html = decodeHTML(data: data)
        if html.isEmpty || looksLikeVerificationPage(html) {
            return ([], "")
        }

        let cardPattern = #"<li[^>]*class="[^"]*card-group-list[^"]*"[^>]*>(.*?)</li>"#
        var quotes: [PlatformPriceQuote] = []
        var fallbackImageURL = ""

        if let regex = try? NSRegularExpression(pattern: cardPattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) {
            let matches = regex.matches(in: html, range: NSRange(html.startIndex..., in: html)).prefix(12)
            for match in matches {
                guard let range = Range(match.range(at: 1), in: html) else { continue }
                let rawCardHTML = String(html[range])

                if fallbackImageURL.isEmpty {
                    let imgCandidate = firstMatch(
                        pattern: #"<img[^>]+(?:data-original|data-src|src)=["']((?:https?:)?//[^"']+)["']"#,
                        in: rawCardHTML,
                        options: [.caseInsensitive]
                    ) ?? ""
                    let normalized = normalizeImageURL(imgCandidate)
                    if isLikelyProductImage(normalized) {
                        fallbackImageURL = normalized
                    }
                }

                // 优先读取 SMZDM 专用价格节点（.z-highlight / .card-price / .price），避开“1元券/满99减5”
                let priceElementText = firstMatch(
                    pattern: #"class="[^"]*(?:z-highlight|card-price|feed-block-price|price)[^"]*"[^>]*>(.*?)</"#,
                    in: rawCardHTML,
                    options: [.caseInsensitive, .dotMatchesLineSeparators]
                ).map { stripHTMLTags($0) }

                let snippet = stripHTMLTags(rawCardHTML)
                let priceFromNode = priceElementText.flatMap { extractPrice(from: $0, allowSmallSingleDigit: false) }
                guard let price = priceFromNode ?? extractPrice(from: snippet, allowSmallSingleDigit: false) else {
                    continue
                }

                // 排除明显是券额/配件的个位数噪点
                if price < 10 && (anchorPrice ?? 100) >= 25 {
                    continue
                }
                if let anchor = anchorPrice, anchor > 0 {
                    if price < anchor * 0.25 || price > anchor * 2.5 {
                        continue
                    }
                }

                let detectedPlatform = EcommercePlatform.detect(from: snippet)
                let link = firstMatch(pattern: #"href="(https?://[^"]+)""#, in: rawCardHTML) ?? ""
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

        return (deduplicateQuotes(quotes), fallbackImageURL)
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

    private static func allMatches(
        pattern: String,
        in text: String,
        options: NSRegularExpression.Options = [.caseInsensitive],
        limit: Int = 12
    ) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return [] }
        let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).prefix(limit)
        return matches.compactMap { match in
            guard match.numberOfRanges >= 2,
                  let range = Range(match.range(at: 1), in: text) else {
                return nil
            }
            return String(text[range])
        }
    }

    // MARK: - 6. 商品主图高清升级、去重与京东搜索兜底

    static func upgradeProductImageResolution(_ raw: String) -> String {
        var url = normalizeImageURL(raw)
        guard !url.isEmpty else { return "" }
        let lower = url.lowercased()

        // 京东缩略图升级为高清 n1 主图
        if lower.contains("360buyimg.com") {
            url = url.replacingOccurrences(of: #"/n[2-9]/"#, with: "/n1/", options: .regularExpression)
            url = url.replacingOccurrences(of: #"/s\d+x\d+_jfs/"#, with: "/n1/jfs/", options: .regularExpression)
            url = url.replacingOccurrences(of: "!q70.jpg", with: ".jpg")
            url = url.replacingOccurrences(of: ".dpg", with: "")
            url = url.replacingOccurrences(of: ".avif", with: "")
        }

        // 淘宝/天猫剥离 _100x100.jpg / _.webp 等低清后缀
        if lower.contains("alicdn.com") {
            url = url.replacingOccurrences(of: #"_\d{2,4}x\d{2,4}(?:q\d+)?\.(?:jpg|jpeg|png|webp)(?:_\.webp)?$"#, with: "", options: [.regularExpression, .caseInsensitive])
            url = url.replacingOccurrences(of: #"_\.webp$"#, with: "", options: [.regularExpression, .caseInsensitive])
            url = url.replacingOccurrences(of: #"\.jpg_\d+x\d+.*$"#, with: ".jpg", options: [.regularExpression, .caseInsensitive])
        }

        return url
    }

    private static func deduplicateStrings(_ list: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for item in list {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !seen.contains(trimmed) else { continue }
            seen.insert(trimmed)
            out.append(trimmed)
        }
        return out
    }

    /// 当原链接（如淘宝）触发登录墙无法抓取主图时，用商品名在京东公开搜索页提取干净的商品主图作为兜底
    private static func fetchJDSearchGalleryImages(keyword: String) async -> [String] {
        guard let encoded = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://so.m.jd.com/ware/search.action?keyword=\(encoded)") else {
            return []
        }

        #if canImport(WebKit) && canImport(UIKit)
        let webRes = await WebDOMProductExtractor.extract(from: url, timeoutSeconds: 4.5, isSearchListing: true)
        if !webRes.isBlocked && !webRes.galleryURLs.isEmpty {
            return deduplicateStrings(webRes.galleryURLs.map { upgradeProductImageResolution($0) })
        }
        #endif

        // 轻量 HTTP 兜底正则提取京东商品图
        var req = URLRequest(url: url)
        req.timeoutInterval = 5
        req.setValue(mobileUserAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              http.statusCode == 200 else {
            return []
        }
        let html = decodeHTML(data: data)
        if looksLikeVerificationPage(html) { return [] }
        let matches = allMatches(
            pattern: #"((?:https?:)?//img\d+\.360buyimg\.com/(?:n\d|mobilecms)/[^"'\s\)\\]+\.(?:jpg|jpeg|png|webp))"#,
            in: html,
            limit: 8
        )
        return deduplicateStrings(matches.map { upgradeProductImageResolution($0) }.filter { isLikelyProductImage($0) })
    }
}

// MARK: - 离屏 WKWebView DOM 主图提取器（仅读取正常公开页面 DOM，遇登录/验证墙立即退出）

#if canImport(WebKit) && canImport(UIKit)
@MainActor
final class WebDOMProductExtractor: NSObject, WKNavigationDelegate {
    struct DOMResult: Sendable {
        var isBlocked: Bool = false
        var title: String = ""
        var price: Double? = nil
        var galleryURLs: [String] = []
    }

    private var webView: WKWebView?
    private var continuation: CheckedContinuation<DOMResult, Never>?
    private var retainedSelf: WebDOMProductExtractor?
    private var isCompleted: Bool = false
    private var pollTask: Task<Void, Never>?
    private let isSearchListing: Bool
    private let deadline: Date

    private init(timeoutSeconds: Double, isSearchListing: Bool) {
        self.isSearchListing = isSearchListing
        self.deadline = Date().addingTimeInterval(timeoutSeconds)
        super.init()
    }

    static func extract(
        from url: URL,
        timeoutSeconds: Double = 4.8,
        isSearchListing: Bool = false
    ) async -> DOMResult {
        let extractor = WebDOMProductExtractor(timeoutSeconds: timeoutSeconds, isSearchListing: isSearchListing)
        return await withCheckedContinuation { continuation in
            extractor.start(url: url, continuation: continuation)
        }
    }

    private func start(url: URL, continuation: CheckedContinuation<DOMResult, Never>) {
        self.continuation = continuation
        self.retainedSelf = self

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.allowsInlineMediaPlayback = true

        let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        wv.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1"
        wv.navigationDelegate = self
        self.webView = wv

        var request = URLRequest(url: url)
        request.timeoutInterval = 5.0
        wv.load(request)

        // 启动轻量轮询，等待 JS 轮播首图渲染完成或超时（绝不绕过验证码/登录）
        pollTask = Task { @MainActor [weak self] in
            // 稍等初次加载
            try? await Task.sleep(nanoseconds: 900_000_000)
            while let self, !self.isCompleted {
                let res = await self.inspectCurrentDOM()
                if res.isBlocked {
                    self.finish(with: res)
                    return
                }
                if !res.galleryURLs.isEmpty {
                    // 已捕获到主图列表，直接收工
                    self.finish(with: res)
                    return
                }
                if Date() >= self.deadline {
                    self.finish(with: res)
                    return
                }
                try? await Task.sleep(nanoseconds: 450_000_000)
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor [weak self] in
            guard let self, !self.isCompleted else { return }
            let res = await self.inspectCurrentDOM()
            if res.isBlocked || !res.galleryURLs.isEmpty {
                self.finish(with: res)
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(with: DOMResult())
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(with: DOMResult())
    }

    private func inspectCurrentDOM() async -> DOMResult {
        guard let wv = webView, !isCompleted else { return DOMResult() }

        let searchModeFlag = isSearchListing ? "true" : "false"
        let js = """
        (function() {
            var href = (location.href || '').toLowerCase();
            var title = (document.title || '').trim();
            var bodyText = (document.body ? (document.body.innerText || '') : '').slice(0, 600).toLowerCase();
            var blockedSignals = ['login.m.taobao', 'login.taobao', 'passport.jd', 'baxia', 'punish', 'captcha', 'verify'];
            var textSignals = ['滑动验证', '安全验证', '人机验证', '请登录', '访问受限'];
            for (var i = 0; i < blockedSignals.length; i++) {
                if (href.indexOf(blockedSignals[i]) !== -1) return JSON.stringify({ blocked: true, urls: [], title: title, price: '' });
            }
            if (bodyText.length < 400) {
                for (var j = 0; j < textSignals.length; j++) {
                    if (bodyText.indexOf(textSignals[j]) !== -1) return JSON.stringify({ blocked: true, urls: [], title: title, price: '' });
                }
            }

            var black = ['sprite', 'favicon', 'avatar', 'icon', 'logo', 'blank.', 'loading', '1x1', 'placeholder', 'badge', 'btn', '.gif', 'base64'];
            function isGood(u) {
                if (!u || typeof u !== 'string') return false;
                var s = u.trim();
                if (s.indexOf('//') === 0) s = 'https:' + s;
                if (s.indexOf('http://') !== 0 && s.indexOf('https://') !== 0) return false;
                var l = s.toLowerCase();
                for (var k = 0; k < black.length; k++) {
                    if (l.indexOf(black[k]) !== -1) return false;
                }
                return true;
            }
            function pickSrc(el) {
                if (!el) return '';
                return el.currentSrc || el.getAttribute('src') || el.getAttribute('data-src') || el.getAttribute('data-lazy-img') || el.getAttribute('data-original') || '';
            }

            var out = [];
            var seen = {};
            function add(u) {
                if (!isGood(u)) return;
                var s = u.trim();
                if (s.indexOf('//') === 0) s = 'https:' + s;
                if (s.indexOf('http://') === 0 && (s.indexOf('360buyimg') !== -1 || s.indexOf('alicdn') !== -1 || s.indexOf('pddpic') !== -1)) {
                    s = 'https://' + s.slice(7);
                }
                if (!seen[s]) { seen[s] = true; out.push(s); }
            }

            var isSearch = \(searchModeFlag);
            if (!isSearch) {
                var prioritySelectors = [
                    '#firstImg', '#spec-img', '.p-img img', '#slide img',
                    '.swiper-slide img', '[class*="slider"] img', '[class*="carousel"] img',
                    '[class*="mainPic"] img', '[class*="PicGallery"] img', '[class*="gallery"] img'
                ];
                for (var p = 0; p < prioritySelectors.length; p++) {
                    var els = document.querySelectorAll(prioritySelectors[p]);
                    for (var e = 0; e < els.length; e++) {
                        add(pickSrc(els[e]));
                        if (out.length >= 6) break;
                    }
                    if (out.length >= 6) break;
                }
            }

            if (out.length < 4) {
                var allImgs = document.querySelectorAll('img');
                for (var m = 0; m < allImgs.length; m++) {
                    var im = allImgs[m];
                    var rect = im.getBoundingClientRect ? im.getBoundingClientRect() : { top: 0, width: 0, height: 0 };
                    var natW = im.naturalWidth || 0;
                    var u = pickSrc(im);
                    var looksProductCDN = (u.indexOf('360buyimg.com') !== -1 || u.indexOf('alicdn.com/imgextra') !== -1 || u.indexOf('pddpic.com') !== -1);
                    if (isSearch) {
                        if (looksProductCDN && (natW >= 120 || rect.width >= 90)) add(u);
                    } else {
                        if (rect.top < 620 && (natW >= 180 || rect.width >= 150 || looksProductCDN)) add(u);
                    }
                    if (out.length >= 6) break;
                }
            }

            if (!isSearch && out.length === 0) {
                var og = document.querySelector('meta[property="og:image"]');
                if (og && og.content) add(og.content);
            }

            var priceEl = document.querySelector('[class*="price-now"], [class*="jdPrice"], .p-price .price, [class*="finalPrice"], [class*="priceText"], [class*="price"]');
            var priceTxt = priceEl ? (priceEl.innerText || '') : '';
            return JSON.stringify({ blocked: false, urls: out.slice(0, 6), title: title, price: priceTxt });
        })();
        """

        let raw: Any? = try? await wv.evaluateJavaScript(js)
        guard let jsonString = raw as? String,
              let data = jsonString.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return DOMResult()
        }

        let blocked = (dict["blocked"] as? Bool) ?? false
        let urls = (dict["urls"] as? [String]) ?? []
        let title = (dict["title"] as? String) ?? ""
        let priceTxt = (dict["price"] as? String) ?? ""
        let parsedPrice = ProductLinkCompareService.extractPrice(from: priceTxt, allowSmallSingleDigit: false)

        return DOMResult(isBlocked: blocked, title: title, price: parsedPrice, galleryURLs: urls)
    }

    private func finish(with result: DOMResult) {
        guard !isCompleted else { return }
        isCompleted = true
        pollTask?.cancel()
        pollTask = nil
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView = nil
        let cont = continuation
        continuation = nil
        retainedSelf = nil
        cont?.resume(returning: result)
    }
}
#endif

