import Foundation
#if canImport(UIKit)
import UIKit
import ImageIO
import CoreImage
#endif
#if canImport(Vision)
import Vision
#endif

/// 导入预览行：提交前允许用户核对与微调
struct ParsedShiftDraft: Identifiable, Hashable {
    let id = UUID()
    var date: Date
    var personName: String
    var category: StaffCategory
    var shiftType: ShiftType
    var rawShiftLabel: String
}

/// 图片 / 表格解析结果（包含识别方式与自动识别的本周起始日期）
struct ScheduleParseResult {
    let drafts: [ParsedShiftDraft]
    let rawRecognizedTable: String
    let detectedWeekStart: Date?
    let recognitionMethod: String
    let personCount: Int
}

enum ScheduleParseError: LocalizedError {
    case emptyInput
    case imageDecodingFailed
    case visionUnavailable
    case noRecognizedRows

    var errorDescription: String? {
        switch self {
        case .emptyInput:
            return "未检测到有效的排班文本或表格内容。"
        case .imageDecodingFailed:
            return "无法读取所选排班表图片，请重试。"
        case .visionUnavailable:
            return "当前设备环境不支持 Vision 文字识别。"
        case .noRecognizedRows:
            return "未能从排班表中解析出人员与班次，建议改用表格复制文本或裁剪仅保留排班表格区域后重试。"
        }
    }
}

/// 排班表解析服务：
/// - 第一层（主引擎）：像素级表格线框探测 + 逐格去边框 3× 放大高清 OCR（彻底杜绝跨行跨列合字与错位）
/// - 第二层（兜底引擎）：针对无边框截图的二维坐标列锚点网格重建
/// - 同时支持 Excel / 微信制表符 / CSV 文本直接解析
enum ScheduleParserService {

    private static let ocrCustomWords: [String] = [
        "正1", "正2", "正3", "正4", "正",
        "摆药-艾办", "调配", "加药-住院", "01机-住院",
        "正1+夜辅", "正2+夜辅", "正3+夜辅", "摆药-艾办+夜辅",
        "中1", "中2", "中3",
        "夜", "夜辅", "夜辅1", "夜辅2", "下",
        "休", "补休", "调休", "公休", "年假", "请假", "产假", "培训", "盘点",
        "姓名", "序号", "周一", "周二", "周三", "周四", "周五", "周六", "周日",
        "星期一", "星期二", "星期三", "星期四", "星期五", "星期六", "星期日"
    ]

    // MARK: - 1. 图片 OCR 识别（支持周排班表截图 / 拍照）

    #if canImport(UIKit) && canImport(Vision)
    static func parseImage(
        _ image: UIImage,
        category: StaffCategory,
        weekStartDate: Date
    ) async throws -> ScheduleParseResult {
        guard let cgImage = makeUprightCGImage(from: image) else {
            throw ScheduleParseError.imageDecodingFailed
        }

        // 第一层：像素级表格线框探测 + 逐格去边框放大高清 OCR
        if let gridDetection = detectPixelTableGrid(cgImage: cgImage) {
            let cellGrid = try await recognizeCellsInGrid(
                cgImage: cgImage,
                hBands: gridDetection.hBands,
                vBands: gridDetection.vBands,
                grayPixels: gridDetection.grayPixels
            )
            let parsed = parseTableGrid(cellGrid, category: category, weekStartDate: weekStartDate)
            if !parsed.drafts.isEmpty {
                let tsv = formatGridAsTSV(cellGrid)
                let personCount = Set(parsed.drafts.map(\.personName)).count
                return ScheduleParseResult(
                    drafts: parsed.drafts,
                    rawRecognizedTable: tsv,
                    detectedWeekStart: parsed.detectedWeekStart,
                    recognitionMethod: "表格网格逐格精准识别",
                    personCount: personCount
                )
            }
        }

        // 第二层：无明显框线时的通用二维坐标列锚点网格重建
        let fallbackImage = makeUpscaledFullImageIfNeeded(cgImage: cgImage) ?? cgImage
        let boxes = try await recognizeTextBoxes(cgImage: fallbackImage, orientation: .up)
        guard !boxes.isEmpty else {
            throw ScheduleParseError.noRecognizedRows
        }

        let grid = reconstructTableGrid(from: boxes)
        let tableText = formatGridAsTSV(grid)
        let parsed = parseTableGrid(grid, category: category, weekStartDate: weekStartDate)
        let personCount = Set(parsed.drafts.map(\.personName)).count

        return ScheduleParseResult(
            drafts: parsed.drafts,
            rawRecognizedTable: tableText,
            detectedWeekStart: parsed.detectedWeekStart,
            recognitionMethod: "二维坐标网格重建",
            personCount: personCount
        )
    }

    /// 将任意 EXIF 方向的 UIImage 烘焙为正向 1:1 像素 RGB CGImage
    private static func makeUprightCGImage(from image: UIImage) -> CGImage? {
        if image.imageOrientation == .up, let cg = image.cgImage {
            return cg
        }
        let pixelW = max(Int((image.size.width * image.scale).rounded()), 1)
        let pixelH = max(Int((image.size.height * image.scale).rounded()), 1)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: pixelW, height: pixelH), format: format)
        let rendered = renderer.image { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: pixelW, height: pixelH))
        }
        return rendered.cgImage
    }

    private static func makeUpscaledFullImageIfNeeded(cgImage: CGImage) -> CGImage? {
        let w = cgImage.width
        let h = cgImage.height
        guard h < 900 else { return nil }
        let scale = 2
        let newW = w * scale
        let newH = h * scale
        guard let ctx = CGContext(
            data: nil,
            width: newW,
            height: newH,
            bitsPerComponent: 8,
            bytesPerRow: newW * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else {
            return nil
        }
        ctx.interpolationQuality = .high
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: newW, height: newH))
        return ctx.makeImage()
    }

    // MARK: Layer 1 — 像素级表格线框探测与逐格去边框放大 OCR

    private struct PixelBand {
        var min: Int
        var max: Int
    }

    private static func detectPixelTableGrid(
        cgImage: CGImage
    ) -> (hBands: [PixelBand], vBands: [PixelBand], grayPixels: [UInt8])? {
        let width = cgImage.width
        let height = cgImage.height
        guard width >= 120, height >= 80 else { return nil }

        var grayPixels = [UInt8](repeating: 255, count: width * height)
        guard let ctx = CGContext(
            data: &grayPixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return nil
        }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        let thresholds: [(darkThresh: UInt8, minRunH: Double, minRatioH: Double)] = [
            (185, 0.45, 0.50),
            (218, 0.40, 0.45)
        ]

        for cfg in thresholds {
            // 第一遍：全图扫描水平表格线，定位表格外接水平与垂直跨度
            guard let firstPassH = scanAxis(
                pixels: grayPixels,
                imageWidth: width,
                length: height,
                otherStart: 0,
                otherEnd: width,
                isHorizontal: true,
                darkThresh: cfg.darkThresh,
                maxGap: 2,
                minRun: cfg.minRunH,
                minRatio: cfg.minRatioH
            ), firstPassH.bands.count >= 4 else {
                continue
            }

            let tLeft = firstPassH.extentStart
            let tRight = firstPassH.extentEnd
            guard tRight - tLeft >= 80 else { continue }

            // 第二遍：严格在表格水平范围内精细扫描全部水平线（避免两侧黑边/白边干扰比例）
            guard let refinedH = scanAxis(
                pixels: grayPixels,
                imageWidth: width,
                length: height,
                otherStart: tLeft,
                otherEnd: tRight + 1,
                isHorizontal: true,
                darkThresh: cfg.darkThresh,
                maxGap: 3,
                minRun: 0.45,
                minRatio: 0.55
            ), refinedH.bands.count >= 4 else {
                continue
            }

            let tTop = refinedH.bands.first!.min
            let tBot = refinedH.bands.last!.max
            guard tBot - tTop >= 60 else { continue }

            // 第三遍：严格在表格垂直范围内扫描垂直分隔线
            guard let verticalScan = scanAxis(
                pixels: grayPixels,
                imageWidth: width,
                length: width,
                otherStart: tTop,
                otherEnd: tBot + 1,
                isHorizontal: false,
                darkThresh: cfg.darkThresh,
                maxGap: 3,
                minRun: 0.35,
                minRatio: 0.58
            ) else {
                continue
            }

            var vBands = verticalScan.bands.filter { $0.max >= tLeft - 4 && $0.min <= tRight + 4 }
            let tableW = tRight - tLeft

            // 若最左/最右外框线较细被漏掉，则使用水平线条的起止边界自动补全左右外边框
            if let firstV = vBands.first, firstV.min - tLeft > Int(Double(tableW) * 0.04) {
                vBands.insert(PixelBand(min: tLeft, max: tLeft), at: 0)
            }
            if let lastV = vBands.last, tRight - lastV.max > Int(Double(tableW) * 0.04) {
                vBands.append(PixelBand(min: tRight, max: tRight))
            }

            let hBands = cleanBands(refinedH.bands, minCellGap: 12)
            vBands = cleanBands(vBands, minCellGap: 20)

            let rowCount = hBands.count - 1
            let colCount = vBands.count - 1
            if (3...60).contains(rowCount) && (5...15).contains(colCount) {
                return (hBands, vBands, grayPixels)
            }
        }

        return nil
    }

    private static func scanAxis(
        pixels: [UInt8],
        imageWidth: Int,
        length: Int,
        otherStart: Int,
        otherEnd: Int,
        isHorizontal: Bool,
        darkThresh: UInt8,
        maxGap: Int,
        minRun: Double,
        minRatio: Double
    ) -> (bands: [PixelBand], extentStart: Int, extentEnd: Int)? {
        let span = max(otherEnd - otherStart, 1)
        var strongIndices: [Int] = []
        var spanBounds: [Int: (start: Int, end: Int)] = [:]

        for i in 0..<length {
            var bestRun = 0
            var curRun = 0
            var gap = 0
            var darkCount = 0
            var bestS = otherStart
            var bestE = otherStart
            var curS = otherStart

            for j in otherStart..<otherEnd {
                let pixel = isHorizontal
                    ? pixels[i * imageWidth + j]
                    : pixels[j * imageWidth + i]

                if pixel < darkThresh {
                    if curRun == 0 { curS = j }
                    darkCount += 1
                    curRun += 1 + gap
                    gap = 0
                    if curRun > bestRun {
                        bestRun = curRun
                        bestS = curS
                        bestE = j
                    }
                } else {
                    gap += 1
                    if gap > maxGap {
                        curRun = 0
                        gap = 0
                    }
                }
            }

            if Double(bestRun) / Double(span) >= minRun && Double(darkCount) / Double(span) >= minRatio {
                strongIndices.append(i)
                spanBounds[i] = (bestS, bestE)
            }
        }

        guard !strongIndices.isEmpty else { return nil }

        // 先按连续像素 (i - prev == 1) 分组，剔除厚度 > 12px 的深色纯背景块（如深色模式微信上下黑边）
        // 必须在 mergeDist 合并之前执行，防止距离较近的外框线被黑边吞掉
        var contiguousBlocks: [PixelBand] = [PixelBand(min: strongIndices[0], max: strongIndices[0])]
        for idx in strongIndices.dropFirst() {
            if idx - contiguousBlocks[contiguousBlocks.count - 1].max == 1 {
                contiguousBlocks[contiguousBlocks.count - 1].max = idx
            } else {
                contiguousBlocks.append(PixelBand(min: idx, max: idx))
            }
        }

        let maxSolidThickness = 12
        let thinBlocks = contiguousBlocks.filter { ($0.max - $0.min + 1) <= maxSolidThickness }
        guard !thinBlocks.isEmpty else { return nil }

        // 将相邻细线（如 Excel 分组双横线 [282, 289]）合并为单个边框带，保留完整上下界
        let mergeDist = 8
        var mergedBands: [PixelBand] = [thinBlocks[0]]
        for block in thinBlocks.dropFirst() {
            if block.min - mergedBands[mergedBands.count - 1].max <= mergeDist {
                mergedBands[mergedBands.count - 1].max = block.max
            } else {
                mergedBands.append(block)
            }
        }

        var starts: [Int] = []
        var ends: [Int] = []
        for band in mergedBands {
            for pos in band.min...band.max {
                if let b = spanBounds[pos] {
                    starts.append(b.start)
                    ends.append(b.end)
                }
            }
        }
        guard !starts.isEmpty, !ends.isEmpty else { return nil }
        starts.sort()
        ends.sort()
        let medianStart = starts[starts.count / 2]
        let medianEnd = ends[ends.count / 2]
        return (mergedBands, medianStart, medianEnd)
    }

    private static func cleanBands(_ bands: [PixelBand], minCellGap: Int) -> [PixelBand] {
        guard bands.count >= 2 else { return bands }
        var out: [PixelBand] = [bands[0]]
        for band in bands.dropFirst() {
            if band.min - out[out.count - 1].max < minCellGap {
                out[out.count - 1].max = band.max
            } else {
                out.append(band)
            }
        }
        return out
    }

    private static func recognizeCellsInGrid(
        cgImage: CGImage,
        hBands: [PixelBand],
        vBands: [PixelBand],
        grayPixels: [UInt8]
    ) async throws -> [[String]] {
        let rowCount = hBands.count - 1
        let colCount = vBands.count - 1
        let imgW = cgImage.width
        let imgH = cgImage.height

        var grid = Array(repeating: Array(repeating: "", count: colCount), count: rowCount)
        var tasks: [(row: Int, col: Int, rect: CGRect)] = []

        for r in 0..<rowCount {
            let y0 = max(0, hBands[r].max + 2)
            let y1 = min(imgH, hBands[r + 1].min - 2)
            guard y1 > y0 + 4 else { continue }

            for c in 0..<colCount {
                let x0 = max(0, vBands[c].max + 2)
                let x1 = min(imgW, vBands[c + 1].min - 2)
                guard x1 > x0 + 4 else { continue }

                // 快速墨迹预检：灰度 < 135 视为黑字墨迹（忽略亮黄色/橙色填充底色），纯空白格直接跳过
                var inkCount = 0
                outer: for y in y0..<y1 {
                    let rowOffset = y * imgW
                    for x in x0..<x1 {
                        if grayPixels[rowOffset + x] < 135 {
                            inkCount += 1
                            if inkCount >= 8 { break outer }
                        }
                    }
                }
                guard inkCount >= 8 else { continue }

                let cropRect = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
                tasks.append((r, c, cropRect))
            }
        }

        guard !tasks.isEmpty else { return grid }

        let maxConcurrent = 4
        try await withThrowingTaskGroup(of: (Int, Int, String).self) { group in
            var nextIdx = 0
            while nextIdx < min(maxConcurrent, tasks.count) {
                let item = tasks[nextIdx]
                nextIdx += 1
                group.addTask {
                    let text = try await recognizeSingleCellCrop(source: cgImage, rect: item.rect)
                    return (item.row, item.col, text)
                }
            }

            while let (r, c, text) = try await group.next() {
                grid[r][c] = text
                if nextIdx < tasks.count {
                    let item = tasks[nextIdx]
                    nextIdx += 1
                    group.addTask {
                        let text = try await recognizeSingleCellCrop(source: cgImage, rect: item.rect)
                        return (item.row, item.col, text)
                    }
                }
            }
        }

        return grid
    }

    private static func recognizeSingleCellCrop(source: CGImage, rect: CGRect) async throws -> String {
        guard let cellImage = makeUpscaledCellImage(from: source, cropRect: rect) else {
            return ""
        }
        return try await recognizeSingleCellText(cgImage: cellImage)
    }

    /// 线程安全的纯 CoreGraphics 裁剪 + 3× 放大 + 16px 白底留白，消除表格边框并大幅提升小字识别率
    private static func makeUpscaledCellImage(from source: CGImage, cropRect: CGRect) -> CGImage? {
        guard let cropped = source.cropping(to: cropRect) else { return nil }
        let srcW = cropped.width
        let srcH = cropped.height
        guard srcW > 0, srcH > 0 else { return nil }

        let scale = min(4.0, max(2.0, 96.0 / Double(srcH)))
        let pad = 16
        let scaledW = Int((Double(srcW) * scale).rounded())
        let scaledH = Int((Double(srcH) * scale).rounded())
        let outW = scaledW + pad * 2
        let outH = scaledH + pad * 2

        guard let ctx = CGContext(
            data: nil,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: outW * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else {
            return nil
        }

        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: outW, height: outH))
        ctx.interpolationQuality = .high
        ctx.draw(cropped, in: CGRect(x: pad, y: pad, width: scaledW, height: scaledH))
        return ctx.makeImage()
    }

    private static func recognizeSingleCellText(cgImage: CGImage) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let request = VNRecognizeTextRequest { request, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                let observations = request.results as? [VNRecognizedTextObservation] ?? []
                let ordered = observations.sorted { lhs, rhs in
                    let y1 = 1.0 - lhs.boundingBox.midY
                    let y2 = 1.0 - rhs.boundingBox.midY
                    if abs(y1 - y2) > 0.18 {
                        return y1 < y2
                    }
                    return lhs.boundingBox.minX < rhs.boundingBox.minX
                }
                let lines = ordered.compactMap { $0.topCandidates(1).first?.string }
                let merged = normalizeCellText(lines.joined(separator: "\n"))
                continuation.resume(returning: merged)
            }
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["zh-Hans", "en-US"]
            request.usesLanguageCorrection = true
            request.customWords = ocrCustomWords

            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
            do {
                try handler.perform([request])
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    // MARK: Layer 2 — 无明显框线时的通用二维坐标识别 + 列锚点对齐

    private struct OCRBox {
        let text: String
        let minX: CGFloat
        let maxX: CGFloat
        let midX: CGFloat
        let minY: CGFloat
        let maxY: CGFloat
        let midY: CGFloat
        let width: CGFloat
        let height: CGFloat

        init(text: String, minX: CGFloat, maxX: CGFloat, minY: CGFloat, maxY: CGFloat) {
            self.text = text
            self.minX = minX
            self.maxX = maxX
            self.midX = (minX + maxX) * 0.5
            self.minY = minY
            self.maxY = maxY
            self.midY = (minY + maxY) * 0.5
            self.width = max(maxX - minX, 0.001)
            self.height = max(maxY - minY, 0.001)
        }
    }

    private static func recognizeTextBoxes(
        cgImage: CGImage,
        orientation: CGImagePropertyOrientation
    ) async throws -> [OCRBox] {
        try await withCheckedThrowingContinuation { continuation in
            let request = VNRecognizeTextRequest { request, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                let observations = request.results as? [VNRecognizedTextObservation] ?? []
                var boxes: [OCRBox] = []
                boxes.reserveCapacity(observations.count)

                for obs in observations {
                    guard let top = obs.topCandidates(1).first else { continue }
                    let raw = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !raw.isEmpty else { continue }
                    let split = splitCandidateIntoBoxes(candidate: top, fallbackRect: obs.boundingBox)
                    boxes.append(contentsOf: split)
                }
                continuation.resume(returning: boxes)
            }
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["zh-Hans", "en-US"]
            request.usesLanguageCorrection = true
            request.minimumTextHeight = 0.008
            request.customWords = ocrCustomWords

            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
            do {
                try handler.perform([request])
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    /// 如果 Vision 把横向多个单元格合并为同一条观察结果，按词元精准拆分为独立单元格框
    private static func splitCandidateIntoBoxes(
        candidate: VNRecognizedText,
        fallbackRect: CGRect
    ) -> [OCRBox] {
        let str = candidate.string
        let topDownMinY = 1.0 - fallbackRect.maxY
        let topDownMaxY = 1.0 - fallbackRect.minY

        let tokenRanges = nonWhitespaceTokenRanges(in: str)
        guard tokenRanges.count >= 2 else {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            return [OCRBox(
                text: trimmed,
                minX: fallbackRect.minX,
                maxX: fallbackRect.maxX,
                minY: topDownMinY,
                maxY: topDownMaxY
            )]
        }

        let tokens = tokenRanges.map { String(str[$0]) }
        let looksLikeMultiCell = fallbackRect.width > 0.20
            || tokens.filter({ weekdayOffset(from: $0) != nil || extractMonthDayDate(from: $0, reference: .now) != nil }).count >= 2
            || tokens.filter({ ShiftType.parse(from: $0).0 != .custom }).count >= 2

        guard looksLikeMultiCell else {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            return [OCRBox(
                text: trimmed,
                minX: fallbackRect.minX,
                maxX: fallbackRect.maxX,
                minY: topDownMinY,
                maxY: topDownMaxY
            )]
        }

        var rects: [CGRect] = []
        rects.reserveCapacity(tokenRanges.count)
        for range in tokenRanges {
            if let rectObs = try? candidate.boundingBox(for: range) {
                rects.append(rectObs.boundingBox)
            } else {
                rects.append(.zero)
            }
        }

        let distinctMinXs = Set(rects.filter { $0.width > 0 }.map { Int(($0.minX * 1000).rounded()) })
        if distinctMinXs.count >= tokenRanges.count {
            return zip(tokens, rects).map { token, r in
                OCRBox(
                    text: token,
                    minX: r.minX,
                    maxX: r.maxX,
                    minY: 1.0 - r.maxY,
                    maxY: 1.0 - r.minY
                )
            }
        }

        if fallbackRect.width > 0.20 {
            let totalUTF16 = max(str.utf16.count, 1)
            return zip(tokens, tokenRanges).map { token, range in
                let startOffset = str.utf16.distance(from: str.startIndex, to: range.lowerBound)
                let endOffset = str.utf16.distance(from: str.startIndex, to: range.upperBound)
                let t0 = CGFloat(startOffset) / CGFloat(totalUTF16)
                let t1 = CGFloat(endOffset) / CGFloat(totalUTF16)
                let x0 = fallbackRect.minX + fallbackRect.width * t0
                let x1 = fallbackRect.minX + fallbackRect.width * t1
                return OCRBox(
                    text: token,
                    minX: x0,
                    maxX: max(x1, x0 + 0.01),
                    minY: topDownMinY,
                    maxY: topDownMaxY
                )
            }
        }

        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return [OCRBox(
            text: trimmed,
            minX: fallbackRect.minX,
            maxX: fallbackRect.maxX,
            minY: topDownMinY,
            maxY: topDownMaxY
        )]
    }

    private static func nonWhitespaceTokenRanges(in string: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        var tokenStart: String.Index?

        for idx in string.indices {
            let isSpace = string[idx].isWhitespace
            if isSpace {
                if let start = tokenStart {
                    ranges.append(start..<idx)
                    tokenStart = nil
                }
            } else if tokenStart == nil {
                tokenStart = idx
            }
        }
        if let start = tokenStart {
            ranges.append(start..<string.endIndex)
        }
        return ranges
    }

    private static func reconstructTableGrid(from boxes: [OCRBox]) -> [[String]] {
        guard !boxes.isEmpty else { return [] }

        let heights = boxes.map(\.height).sorted()
        let medianHeight = min(max(heights[heights.count / 2], 0.006), 0.06)

        let sortedY = boxes.sorted { $0.midY < $1.midY }
        var visualLines: [[OCRBox]] = []

        for box in sortedY {
            if var lastLine = visualLines.last, !lastLine.isEmpty {
                let avgY = lastLine.map(\.midY).reduce(0, +) / CGFloat(lastLine.count)
                let avgMinY = lastLine.map(\.minY).reduce(0, +) / CGFloat(lastLine.count)
                let avgMaxY = lastLine.map(\.maxY).reduce(0, +) / CGFloat(lastLine.count)
                let overlap = max(0, min(box.maxY, avgMaxY) - max(box.minY, avgMinY))
                let minH = min(box.height, max(avgMaxY - avgMinY, 0.001))
                let sameRow = overlap >= minH * 0.42 || abs(box.midY - avgY) <= medianHeight * 0.62

                if sameRow {
                    lastLine.append(box)
                    visualLines[visualLines.count - 1] = lastLine.sorted { $0.minX < $1.minX }
                    continue
                }
            }
            visualLines.append([box])
        }

        let (columnCenters, headerEndLineIdx, firstDayColIdx) = discoverColumnCenters(in: visualLines)
        guard !columnCenters.isEmpty else {
            return visualLines.map { $0.map(\.text) }
        }

        let colCount = columnCenters.count
        var rawGrid: [[String]] = []
        var lineBounds: [(minY: CGFloat, maxY: CGFloat)] = []
        var isHeaderFlags: [Bool] = []

        for (lineIdx, line) in visualLines.enumerated() {
            var rowCells = [String](repeating: "", count: colCount)
            for box in line {
                let colIdx = nearestColumnIndex(for: box.midX, centers: columnCenters)
                rowCells[colIdx] = mergeCellFragments(rowCells[colIdx], box.text)
            }
            let minY = line.map(\.minY).min() ?? 0
            let maxY = line.map(\.maxY).max() ?? 0
            rawGrid.append(rowCells)
            lineBounds.append((minY, maxY))
            isHeaderFlags.append(headerEndLineIdx.map { lineIdx <= $0 } ?? false)
        }

        var mergedGrid: [[String]] = []
        var mergedRowMaxYs: [CGFloat] = []

        for idx in rawGrid.indices {
            let row = rawGrid[idx]
            let isHeader = isHeaderFlags[idx]

            if !isHeader,
               idx > 0,
               !mergedGrid.isEmpty,
               let prevIsHeader = isHeaderFlags[safe: idx - 1],
               !prevIsHeader {
                let leftCheckLimit = max(firstDayColIdx, 1)
                let leftEmpty = row.prefix(leftCheckLimit).allSatisfy { $0.isEmpty }
                let hasShiftContent = row.dropFirst(leftCheckLimit).contains { !$0.isEmpty }
                let prevMaxY = mergedRowMaxYs.last ?? 0
                let gapY = lineBounds[idx].minY - prevMaxY

                if leftEmpty && hasShiftContent && gapY <= medianHeight * 1.9 {
                    var lastRow = mergedGrid[mergedGrid.count - 1]
                    for col in 0..<colCount where !row[col].isEmpty {
                        lastRow[col] = mergeCellFragments(lastRow[col], row[col])
                    }
                    mergedGrid[mergedGrid.count - 1] = lastRow
                    mergedRowMaxYs[mergedRowMaxYs.count - 1] = max(prevMaxY, lineBounds[idx].maxY)
                    continue
                }
            }

            mergedGrid.append(row)
            mergedRowMaxYs.append(lineBounds[idx].maxY)
        }

        return mergedGrid
    }

    private static func discoverColumnCenters(
        in visualLines: [[OCRBox]]
    ) -> (centers: [CGFloat], headerEndLineIdx: Int?, firstDayColIdx: Int) {
        let searchLimit = min(visualLines.count, 8)
        var daySlotXs: [Int: [CGFloat]] = [:]
        var matchedHeaderLines: [Int] = []

        for lineIdx in 0..<searchLimit {
            let line = visualLines[lineIdx]
            let standaloneWeekCount = line.filter { standaloneWeekdayOffset(from: $0.text) != nil }.count
            var lineDaySlots: [(slot: Int, x: CGFloat)] = []

            for box in line {
                if let wd = weekdayOffset(from: box.text, allowStandalone: standaloneWeekCount >= 4) {
                    lineDaySlots.append((wd, box.midX))
                }
            }

            if lineDaySlots.count >= 3 {
                matchedHeaderLines.append(lineIdx)
                for item in lineDaySlots {
                    daySlotXs[item.slot, default: []].append(item.x)
                }
            } else if !matchedHeaderLines.isEmpty,
                      let lastHeader = matchedHeaderLines.last,
                      lineIdx - lastHeader == 1 {
                let dateBoxes = line.filter { extractMonthDayDate(from: $0.text, reference: .now) != nil }
                if dateBoxes.count >= 3 {
                    matchedHeaderLines.append(lineIdx)
                    let observedMeans = daySlotXs.mapValues { xs in xs.reduce(0, +) / CGFloat(xs.count) }
                    for dBox in dateBoxes {
                        if let bestSlot = observedMeans.min(by: { abs($0.value - dBox.midX) < abs($1.value - dBox.midX) }),
                           abs(bestSlot.value - dBox.midX) < 0.08 {
                            daySlotXs[bestSlot.key, default: []].append(dBox.midX)
                        }
                    }
                }
            } else if matchedHeaderLines.isEmpty {
                let cal = Calendar.mondayFirst
                let datePairs: [(slot: Int, x: CGFloat)] = line.compactMap { box in
                    guard let date = extractMonthDayDate(from: box.text, reference: .now) else { return nil }
                    let weekday = cal.component(.weekday, from: date)
                    let slot = (weekday - 2 + 7) % 7
                    return (slot, box.midX)
                }
                if datePairs.count >= 4 {
                    matchedHeaderLines.append(lineIdx)
                    for item in datePairs {
                        daySlotXs[item.slot, default: []].append(item.x)
                    }
                }
            }
        }

        if daySlotXs.count >= 4 {
            var observedCenters: [Int: CGFloat] = [:]
            for (slot, xs) in daySlotXs {
                observedCenters[slot] = xs.reduce(0, +) / CGFloat(xs.count)
            }

            let orderedSlots = observedCenters.keys.sorted()
            var slopes: [CGFloat] = []
            for i in 0..<orderedSlots.count {
                for j in (i + 1)..<orderedSlots.count {
                    let s1 = orderedSlots[i]
                    let s2 = orderedSlots[j]
                    guard let x1 = observedCenters[s1], let x2 = observedCenters[s2], s2 > s1 else { continue }
                    slopes.append((x2 - x1) / CGFloat(s2 - s1))
                }
            }
            slopes.sort()
            let step = slopes.isEmpty ? 0.10 : slopes[slopes.count / 2]

            let anchors = orderedSlots.compactMap { slot -> CGFloat? in
                guard let x = observedCenters[slot] else { return nil }
                return x - CGFloat(slot) * step
            }.sorted()
            let x0 = anchors.isEmpty ? 0.25 : anchors[anchors.count / 2]

            let dayCenters = (0...6).map { slot -> CGFloat in
                if let exact = observedCenters[slot] {
                    return exact
                }
                return x0 + CGFloat(slot) * step
            }

            let firstDayBoundary = dayCenters[0] - step * 0.52
            let leftXs = visualLines
                .flatMap { $0 }
                .filter { $0.width < 0.38 && $0.midX < firstDayBoundary }
                .map(\.midX)
            let leftCenters = cluster1DCenters(values: leftXs, tolerance: max(0.032, step * 0.35))
            let centers = leftCenters + dayCenters
            return (centers, matchedHeaderLines.max(), leftCenters.count)
        }

        let narrowBoxes = visualLines.flatMap { $0 }.filter { $0.width < 0.45 }
        let widths = narrowBoxes.map(\.width).sorted()
        let medianWidth = widths.isEmpty ? 0.08 : widths[widths.count / 2]
        let tolerance = max(0.035, medianWidth * 0.55)
        let clustered = cluster1DCenters(values: narrowBoxes.map(\.midX), tolerance: tolerance)
        return (clustered, nil, clustered.count >= 8 ? 1 : 0)
    }

    private static func cluster1DCenters(values: [CGFloat], tolerance: CGFloat) -> [CGFloat] {
        guard !values.isEmpty else { return [] }
        let sorted = values.sorted()
        var clusters: [[CGFloat]] = [[sorted[0]]]

        for v in sorted.dropFirst() {
            if var last = clusters.last {
                let mean = last.reduce(0, +) / CGFloat(last.count)
                if abs(v - mean) <= tolerance {
                    last.append(v)
                    clusters[clusters.count - 1] = last
                    continue
                }
            }
            clusters.append([v])
        }

        return clusters.map { cluster in
            cluster.reduce(0, +) / CGFloat(cluster.count)
        }
    }

    private static func nearestColumnIndex(for x: CGFloat, centers: [CGFloat]) -> Int {
        var bestIdx = 0
        var bestDist = CGFloat.greatestFiniteMagnitude
        for (idx, center) in centers.enumerated() {
            let d = abs(x - center)
            if d < bestDist {
                bestDist = d
                bestIdx = idx
            }
        }
        return bestIdx
    }
    #endif

    // MARK: - 2. 文本 / CSV / 制表符 & 网格统一解析

    /// 解析从 Excel / 微信 / OCR 获得的二维排班表文本
    static func parseTableText(
        _ text: String,
        category: StaffCategory,
        weekStartDate: Date
    ) -> [ParsedShiftDraft] {
        let rawLines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .newlines) }
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }

        guard !rawLines.isEmpty else { return [] }
        let grid = rawLines.map(splitColumnsPreservingEmpty)
        return parseTableGrid(grid, category: category, weekStartDate: weekStartDate).drafts
    }

    /// 核心二维网格解析：支持前置序号/分组列、双行表头（星期+日期）、空单元格保留、跨年周日期
    static func parseTableGrid(
        _ grid: [[String]],
        category: StaffCategory,
        weekStartDate: Date
    ) -> (drafts: [ParsedShiftDraft], detectedWeekStart: Date?) {
        let calendar = Calendar.mondayFirst
        let normalizedFallbackStart = calendar.startOfMondayWeek(for: weekStartDate)

        let nonEmptyGrid = grid.filter { row in
            row.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }
        guard !nonEmptyGrid.isEmpty else { return ([], nil) }

        let maxCols = nonEmptyGrid.map(\.count).max() ?? 0
        guard maxCols >= 2 else { return ([], nil) }

        let normalizedGrid = nonEmptyGrid.map { row -> [String] in
            if row.count >= maxCols { return row }
            return row + [String](repeating: "", count: maxCols - row.count)
        }

        // 1. 探测表头行（支持单行表头或“日期行 + 星期行”双行表头）
        let scanRowsCount = min(normalizedGrid.count, 6)
        var headerRowIndices: [Int] = []
        for idx in 0..<scanRowsCount {
            if isHeaderRow(normalizedGrid[idx]) {
                headerRowIndices.append(idx)
            }
        }

        let dataStartIndex = (headerRowIndices.max().map { $0 + 1 }) ?? 0

        // 2. 建立列索引 -> 日期映射
        var dayColumnMap: [Int: Date] = [:]
        var detectedWeekStart: Date?

        if !headerRowIndices.isEmpty {
            let (resolved, detectedStart) = resolveHeaderColumnDates(
                grid: normalizedGrid,
                headerIndices: headerRowIndices,
                fallbackStart: normalizedFallbackStart
            )
            dayColumnMap = resolved
            detectedWeekStart = detectedStart
        }

        if dayColumnMap.isEmpty {
            let assumedFirstDayCol = maxCols >= 9 ? 2 : 1
            let dayCols = Array(assumedFirstDayCol..<min(maxCols, assumedFirstDayCol + 7))
            for (offset, colIdx) in dayCols.enumerated() {
                if let date = calendar.date(byAdding: .day, value: offset, to: normalizedFallbackStart) {
                    dayColumnMap[colIdx] = date
                }
            }
        }

        guard let minDayCol = dayColumnMap.keys.min() else {
            return ([], detectedWeekStart)
        }

        // 3. 智能识别“姓名”列索引（排除“序号”“部门/分组”等左侧辅助列）
        let nameColIdx = detectNameColumnIndex(
            grid: normalizedGrid,
            headerIndices: headerRowIndices,
            dataStartIndex: dataStartIndex,
            firstDayCol: minDayCol
        )

        let sortedDayColumns = dayColumnMap.keys.sorted().prefix(7)
        var results: [ParsedShiftDraft] = []

        for rowIdx in dataStartIndex..<normalizedGrid.count {
            let row = normalizedGrid[rowIdx]
            if isHeaderRow(row) { continue }

            let rawName = nameColIdx < row.count ? row[nameColIdx] : ""
            let cleanedName = cleanPersonName(rawName)
            if cleanedName.isEmpty || isNonPersonRow(cleanedName) { continue }

            let dayTexts = sortedDayColumns.map { col -> String in
                col < row.count ? row[col].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            }
            if dayTexts.allSatisfy(\.isEmpty) { continue }

            for colIdx in sortedDayColumns {
                guard let date = dayColumnMap[colIdx] else { continue }
                let cellText = colIdx < row.count ? row[colIdx] : ""
                let (shiftType, rawLabel) = ShiftType.parse(from: cellText)
                results.append(
                    ParsedShiftDraft(
                        date: date,
                        personName: cleanedName,
                        category: category,
                        shiftType: shiftType,
                        rawShiftLabel: rawLabel
                    )
                )
            }
        }

        return (results, detectedWeekStart)
    }

    private static func splitColumnsPreservingEmpty(_ line: String) -> [String] {
        if line.contains("\t") {
            return line.components(separatedBy: "\t").map { $0.trimmingCharacters(in: .whitespaces) }
        }
        if line.contains(",") {
            return line.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        }
        if line.contains("，") {
            return line.components(separatedBy: "，").map { $0.trimmingCharacters(in: .whitespaces) }
        }
        return line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    private static func normalizeCellText(_ raw: String) -> String {
        let lines = raw
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard let first = lines.first else { return "" }
        return lines.dropFirst().reduce(first) { acc, next in
            mergeCellFragments(acc, next)
        }
    }

    private static func mergeCellFragments(_ existing: String, _ incoming: String) -> String {
        let a = existing.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = incoming.trimmingCharacters(in: .whitespacesAndNewlines)
        if a.isEmpty { return b }
        if b.isEmpty { return a }

        if a.hasSuffix("-") || a.hasSuffix("－") || b.hasPrefix("-") || a.hasSuffix("+") || b.hasPrefix("+") {
            return a + b
        }
        let combinedNoSpace = a + b
        if ShiftType.parse(from: combinedNoSpace).0 != .custom && weekdayOffset(from: a) == nil {
            return combinedNoSpace
        }
        return "\(a) \(b)"
    }

    private static func isHeaderRow(_ cols: [String]) -> Bool {
        let trimmed = cols.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let nonEmpty = trimmed.filter { !$0.isEmpty }
        guard !nonEmpty.isEmpty else { return false }

        let weekdayCount = nonEmpty.filter { weekdayOffset(from: $0, allowStandalone: nonEmpty.count >= 5) != nil }.count
        if weekdayCount >= 3 { return true }

        let dateCount = nonEmpty.filter { extractMonthDayDate(from: $0, reference: .now) != nil }.count
        if dateCount >= 3 { return true }

        let joined = nonEmpty.joined(separator: " ")
        let nameKeywords = ["姓名", "人员", "名字", "员工", "药师", "护士"]
        if nameKeywords.contains(where: { joined.contains($0) }) && nonEmpty.count >= 3 {
            return true
        }
        return false
    }

    private static func isNonPersonRow(_ firstCell: String) -> Bool {
        let trimmed = firstCell.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        if trimmed.allSatisfy({ $0.isNumber || $0 == "." || $0 == "、" }) { return true }
        let skip = ["合计", "总计", "备注", "说明", "制表", "审核", "日期", "星期", "班次", "人数", "统计", "签字", "盘点"]
        return skip.contains { trimmed.contains($0) }
    }

    private static func cleanPersonName(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }
        let pattern = #"^\d{1,2}[\.\、\s]+(.+)$"#
        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let nameRange = Range(match.range(at: 1), in: text) {
            text = String(text[nameRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text
    }

    private static func detectNameColumnIndex(
        grid: [[String]],
        headerIndices: [Int],
        dataStartIndex: Int,
        firstDayCol: Int
    ) -> Int {
        if firstDayCol <= 0 { return 0 }
        if firstDayCol == 1 { return 0 }

        let nameHeaders = ["姓名", "人员", "名字", "员工", "药师", "护士", "name"]
        for rIdx in headerIndices where rIdx < grid.count {
            for cIdx in 0..<min(firstDayCol, grid[rIdx].count) {
                let cell = grid[rIdx][cIdx].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if nameHeaders.contains(where: { cell.contains($0) }) {
                    return cIdx
                }
            }
        }

        let ignoreHeaders = ["序号", "编号", "no", "id", "组别", "分组", "部门", "岗位", "职务", "备注"]
        var bestCol = firstDayCol - 1
        var bestScore = Int.min

        for cIdx in 0..<firstDayCol {
            var score = 0
            for rIdx in headerIndices where rIdx < grid.count && cIdx < grid[rIdx].count {
                let h = grid[rIdx][cIdx].lowercased()
                if ignoreHeaders.contains(where: { h.contains($0) }) {
                    score -= 100
                }
            }

            let values = grid.dropFirst(dataStartIndex)
                .compactMap { $0.indices.contains(cIdx) ? cleanPersonName($0[cIdx]) : nil }
                .filter { !$0.isEmpty }

            guard !values.isEmpty else { continue }

            let numericCount = values.filter { $0.allSatisfy(\.isNumber) }.count
            if numericCount * 2 >= values.count {
                score -= 80
            }

            let uniqueCount = Set(values).count
            score += uniqueCount * 10

            let typicalNameLenCount = values.filter { (2...4).contains($0.count) && !isNonPersonRow($0) }.count
            score += typicalNameLenCount * 5

            if score > bestScore {
                bestScore = score
                bestCol = cIdx
            }
        }
        return bestCol
    }

    private static func resolveHeaderColumnDates(
        grid: [[String]],
        headerIndices: [Int],
        fallbackStart: Date
    ) -> (mapping: [Int: Date], detectedWeekStart: Date?) {
        let calendar = Calendar.mondayFirst
        let colCount = grid.first?.count ?? 0
        guard colCount > 0 else { return ([:], nil) }

        var explicitDatesByCol: [Int: Date] = [:]
        var weekdayOffsetsByCol: [Int: Int] = [:]

        for rIdx in headerIndices where rIdx < grid.count {
            let row = grid[rIdx]
            let standaloneCount = row.filter { standaloneWeekdayOffset(from: $0) != nil }.count
            for colIdx in 0..<min(colCount, row.count) {
                let cell = row[colIdx].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cell.isEmpty else { continue }

                if explicitDatesByCol[colIdx] == nil,
                   let parsedDate = extractMonthDayDate(from: cell, reference: fallbackStart) {
                    explicitDatesByCol[colIdx] = parsedDate
                }
                if weekdayOffsetsByCol[colIdx] == nil,
                   let wd = weekdayOffset(from: cell, allowStandalone: standaloneCount >= 4) {
                    weekdayOffsetsByCol[colIdx] = wd
                }
            }
        }

        var resolvedWeekStart = fallbackStart
        var detectedStart: Date?
        if let firstCol = explicitDatesByCol.keys.sorted().first,
           let firstDate = explicitDatesByCol[firstCol] {
            if let wd = weekdayOffsetsByCol[firstCol] {
                let monday = calendar.date(byAdding: .day, value: -wd, to: firstDate) ?? calendar.startOfMondayWeek(for: firstDate)
                resolvedWeekStart = calendar.startOfDay(for: monday)
            } else {
                resolvedWeekStart = calendar.startOfMondayWeek(for: firstDate)
            }
            detectedStart = resolvedWeekStart
        }

        var mapping: [Int: Date] = [:]
        let allHeaderDayCols = Set(explicitDatesByCol.keys).union(weekdayOffsetsByCol.keys).sorted()
        guard let minDayCol = allHeaderDayCols.first else {
            return ([:], detectedStart)
        }

        for colIdx in minDayCol..<colCount {
            if let explicit = explicitDatesByCol[colIdx] {
                mapping[colIdx] = explicit
            } else if let wd = weekdayOffsetsByCol[colIdx],
                      let date = calendar.date(byAdding: .day, value: wd, to: resolvedWeekStart) {
                mapping[colIdx] = date
            }
        }

        if mapping.count >= 4 && mapping.count < 7 {
            let sortedCols = mapping.keys.sorted()
            if let firstC = sortedCols.first,
               let firstD = mapping[firstC] {
                for offset in 0..<7 {
                    let targetCol = firstC + offset
                    if targetCol < colCount, mapping[targetCol] == nil,
                       let date = calendar.date(byAdding: .day, value: offset, to: firstD) {
                        mapping[targetCol] = date
                    }
                }
            }
        }

        let trimmedKeys = mapping.keys.sorted().prefix(7)
        var finalMapping: [Int: Date] = [:]
        for key in trimmedKeys {
            finalMapping[key] = mapping[key]
        }
        return (finalMapping, detectedStart)
    }

    private static func weekdayOffset(from text: String, allowStandalone: Bool = false) -> Int? {
        let lower = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let keywords: [(String, Int)] = [
            ("星期一", 0), ("周一", 0), ("mon", 0),
            ("星期二", 1), ("周二", 1), ("tue", 1),
            ("星期三", 2), ("周三", 2), ("wed", 2),
            ("星期四", 3), ("周四", 3), ("thu", 3),
            ("星期五", 4), ("周五", 4), ("fri", 4),
            ("星期六", 5), ("周六", 5), ("sat", 5),
            ("星期日", 6), ("星期天", 6), ("周日", 6), ("周天", 6), ("sun", 6)
        ]
        if let matched = keywords.first(where: { lower.contains($0.0) }) {
            return matched.1
        }
        if allowStandalone {
            return standaloneWeekdayOffset(from: text)
        }
        return nil
    }

    private static func standaloneWeekdayOffset(from text: String) -> Int? {
        switch text.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "一": return 0
        case "二": return 1
        case "三": return 2
        case "四": return 3
        case "五": return 4
        case "六": return 5
        case "日", "天": return 6
        default: return nil
        }
    }

    private static func formatGridAsTSV(_ grid: [[String]]) -> String {
        grid.map { row in row.joined(separator: "\t") }
            .joined(separator: "\n")
    }

    /// 提取如 "2026. 11. 30"、"2026-12-01"、"12/7"、"12-07"、"12.7"、"12月7日" 等日期
    private static func extractMonthDayDate(from text: String, reference: Date) -> Date? {
        let cleaned = text.replacingOccurrences(
            of: #"\s*([/\-\.年月日])\s*"#,
            with: "$1",
            options: .regularExpression
        )
        let calendar = Calendar.mondayFirst

        // 1. 优先匹配含 4 位完整年份的日期（如 2026.11.30 / 2026-12-01 / 2026年11月30日）
        let fullPattern = #"(\d{4})[/\-年\.](\d{1,2})[/\-月\.](\d{1,2})"#
        if let regex = try? NSRegularExpression(pattern: fullPattern),
           let match = regex.firstMatch(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned)),
           let yRange = Range(match.range(at: 1), in: cleaned),
           let mRange = Range(match.range(at: 2), in: cleaned),
           let dRange = Range(match.range(at: 3), in: cleaned),
           let year = Int(cleaned[yRange]),
           let month = Int(cleaned[mRange]),
           let day = Int(cleaned[dRange]),
           (2000...2100).contains(year),
           (1...12).contains(month),
           (1...31).contains(day) {
            return calendar.date(from: DateComponents(year: year, month: month, day: day))
        }

        // 2. 回退匹配无年份月日（如 12/7、12-07、12.7、12月7日）
        let shortPattern = #"(?<!\d)(\d{1,2})[/\-月\.](\d{1,2})(?!\d)"#
        guard let regex = try? NSRegularExpression(pattern: shortPattern),
              let match = regex.firstMatch(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned)),
              let mRange = Range(match.range(at: 1), in: cleaned),
              let dRange = Range(match.range(at: 2), in: cleaned),
              let month = Int(cleaned[mRange]),
              let day = Int(cleaned[dRange]),
              (1...12).contains(month),
              (1...31).contains(day) else {
            return nil
        }

        let year = calendar.component(.year, from: reference)
        let candidates = [year - 1, year, year + 1].compactMap {
            calendar.date(from: DateComponents(year: $0, month: month, day: day))
        }
        return candidates.min { abs($0.timeIntervalSince(reference)) < abs($1.timeIntervalSince(reference)) }
    }
}

private extension Collection {
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
