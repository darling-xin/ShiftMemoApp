import Foundation
#if canImport(UIKit)
import UIKit
import ImageIO
import CoreImage
import CoreGraphics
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
/// - 第一层：网格像素检测 + 逐格裁剪识别（彻底消除跨线粘连、彩色底纹漏字及单字“下”漏识）
/// - 第二层：iOS 26+ Apple Vision 原生表格结构识别 (RecognizeDocumentsRequest)
/// - 第三层：通用二维坐标网格重建 (列锚点对齐 + 粘连词元拆分 + 空单元格保留)
/// - 同时支持 Excel / 微信制表符 / CSV 文本直接解析
enum ScheduleParserService {

    private static let ocrCustomWords: [String] = [
        "正1", "正2", "正3", "正4", "正",
        "正-分处方", "早八点半", "早班", "中班", "夜班",
        "摆药-艾办", "调配", "加药-住院", "01机-住院",
        "中1", "中2", "中3",
        "夜", "夜辅", "夜辅1", "夜辅2", "下",
        "休", "调休", "公休", "年假", "请假", "实习生",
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
        let uprightCG = normalizedUprightCGImage(from: image)
        guard let cgImage = uprightCG ?? resolvedCGImage(from: image) else {
            throw ScheduleParseError.imageDecodingFailed
        }
        let orientation: CGImagePropertyOrientation = (uprightCG != nil)
            ? .up
            : cgImageOrientation(for: image.imageOrientation)

        // 第一层：有边框表格像素网格逐格裁剪识别（彻底防止跨单元格粘连与单字漏识）
        if orientation == .up,
           let gridResult = await recognizeWithPixelGridCells(
               cgImage: cgImage,
               category: category,
               weekStartDate: weekStartDate
           ), !gridResult.drafts.isEmpty {
            return gridResult
        }

        // 第二层：iOS 26+ 原生表格结构识别（适合斜拍或弱边框表格）
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            if let nativeResult = try? await recognizeWithDocumentTables(
                cgImage: cgImage,
                orientation: orientation,
                category: category,
                weekStartDate: weekStartDate
            ), !nativeResult.drafts.isEmpty {
                return nativeResult
            }
        }
        #endif

        // 第三层：通用二维坐标列锚点网格重建（兼容 iOS 17–25 及无边框截图）
        let boxes = try await recognizeTextBoxes(cgImage: cgImage, orientation: orientation)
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

    private static func normalizedUprightCGImage(from image: UIImage) -> CGImage? {
        if image.imageOrientation == .up {
            return resolvedCGImage(from: image)
        }
        let pixelScale = max(image.scale, 1.0)
        let pixelSize = CGSize(
            width: (image.size.width * pixelScale).rounded(),
            height: (image.size.height * pixelScale).rounded()
        )
        guard pixelSize.width >= 1, pixelSize.height >= 1 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: pixelSize, format: format)
        let rendered = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: pixelSize))
        }
        return rendered.cgImage
    }

    private static func resolvedCGImage(from image: UIImage) -> CGImage? {
        if let cg = image.cgImage { return cg }
        if let ci = image.ciImage {
            return CIContext().createCGImage(ci, from: ci.extent)
        }
        return nil
    }

    private static func cgImageOrientation(for uiOrientation: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch uiOrientation {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }

    // MARK: Layer 1 — 像素网格检测 + 逐格裁剪精准 OCR

    private struct GrayscaleBuffer: Sendable {
        let width: Int
        let height: Int
        let pixels: [UInt8]
    }

    private struct CellInkAnalysis: Sendable {
        let interiorRect: CGRect
        let bgGray: UInt8
        let inkCount: Int
    }

    private struct LineScore {
        let ratio: Double
        let maxContig: Int
    }

    private static func recognizeWithPixelGridCells(
        cgImage: CGImage,
        category: StaffCategory,
        weekStartDate: Date
    ) async -> ScheduleParseResult? {
        guard let buffer = makeGrayscaleBuffer(from: cgImage),
              let (rowBounds, colBounds) = detectPixelTableGrid(in: buffer) else {
            return nil
        }

        let rowCount = rowBounds.count - 1
        let colCount = colBounds.count - 1
        guard rowCount >= 3, colCount >= 6 else { return nil }

        var grid = [[String]](repeating: [String](repeating: "", count: colCount), count: rowCount)
        var jobs: [(r: Int, c: Int, ink: CellInkAnalysis)] = []
        jobs.reserveCapacity(rowCount * colCount)

        for r in 0..<rowCount {
            for c in 0..<colCount {
                let ink = analyzeCellInk(
                    buffer: buffer,
                    x0: colBounds[c],
                    y0: rowBounds[r],
                    x1: colBounds[c + 1],
                    y1: rowBounds[r + 1]
                )
                if ink.inkCount >= 5 {
                    jobs.append((r, c, ink))
                }
            }
        }

        guard !jobs.isEmpty else { return nil }

        let maxConcurrency = 4
        await withTaskGroup(of: (Int, Int, String).self) { group in
            var inFlight = 0
            for job in jobs {
                if inFlight >= maxConcurrency, let done = await group.next() {
                    grid[done.0][done.1] = done.2
                    inFlight -= 1
                }
                group.addTask {
                    let recognized = recognizeSingleCell(
                        cgImage: cgImage,
                        buffer: buffer,
                        analysis: job.ink
                    )
                    return (job.r, job.c, recognized)
                }
                inFlight += 1
            }
            for await done in group {
                grid[done.0][done.1] = done.2
            }
        }

        let nonEmptyGrid = grid.filter { row in
            row.contains { !$0.isEmpty }
        }
        let parsed = parseTableGrid(nonEmptyGrid, category: category, weekStartDate: weekStartDate)
        guard !parsed.drafts.isEmpty else { return nil }

        let tsv = formatGridAsTSV(nonEmptyGrid)
        let personCount = Set(parsed.drafts.map(\.personName)).count
        return ScheduleParseResult(
            drafts: parsed.drafts,
            rawRecognizedTable: tsv,
            detectedWeekStart: parsed.detectedWeekStart,
            recognitionMethod: "网格逐格精准识别",
            personCount: personCount
        )
    }

    private static func makeGrayscaleBuffer(from cgImage: CGImage) -> GrayscaleBuffer? {
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return nil }
        var pixels = [UInt8](repeating: 255, count: width * height)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        let ok = pixels.withUnsafeMutableBytes { ptr -> Bool in
            guard let base = ptr.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: width,
                      space: colorSpace,
                      bitmapInfo: CGImageAlphaInfo.none.rawValue
                  ) else {
                return false
            }
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? GrayscaleBuffer(width: width, height: height, pixels: pixels) : nil
    }

    private static func detectPixelTableGrid(
        in buffer: GrayscaleBuffer
    ) -> (rowBounds: [Int], colBounds: [Int])? {
        let w = buffer.width
        let h = buffer.height
        guard w >= 120, h >= 80 else { return nil }
        let px = buffer.pixels
        let gap = max(4, min(8, Int(Double(min(w, h)) * 0.008)))

        func scoreHorizontalLines(x0: Int, x1: Int) -> [LineScore] {
            let span = max(1, x1 - x0)
            var scores = [LineScore](repeating: LineScore(ratio: 0, maxContig: 0), count: h)
            guard h >= 3 else { return scores }
            for y in 1..<(h - 1) {
                let base = y * w
                let yU1 = max(0, y - 1) * w
                let yD1 = min(h - 1, y + 1) * w
                let yU2 = max(0, y - 2) * w
                let yD2 = min(h - 1, y + 2) * w
                var count = 0
                var curRun = 0
                var gapSinceLast = 0
                var maxRun = 0
                for x in x0..<x1 {
                    let v = Int(px[base + x])
                    let isLine = v < 232 && (
                        v < 180
                        || (Int(px[yU2 + x]) - v >= 8 && Int(px[yD2 + x]) - v >= 8)
                        || (Int(px[yU1 + x]) - v >= 10 && Int(px[yD1 + x]) - v >= 10)
                    )
                    if isLine {
                        count += 1
                        curRun += 1 + gapSinceLast
                        gapSinceLast = 0
                        if curRun > maxRun { maxRun = curRun }
                    } else if curRun > 0 {
                        gapSinceLast += 1
                        if gapSinceLast > 2 {
                            curRun = 0
                            gapSinceLast = 0
                        }
                    }
                }
                scores[y] = LineScore(ratio: Double(count) / Double(span), maxContig: maxRun)
            }
            return scores
        }

        func scoreVerticalLines(y0: Int, y1: Int) -> [LineScore] {
            let span = max(1, y1 - y0)
            var scores = [LineScore](repeating: LineScore(ratio: 0, maxContig: 0), count: w)
            guard w >= 3 else { return scores }
            for x in 1..<(w - 1) {
                let xL1 = max(0, x - 1)
                let xR1 = min(w - 1, x + 1)
                let xL2 = max(0, x - 2)
                let xR2 = min(w - 1, x + 2)
                var count = 0
                var curRun = 0
                var gapSinceLast = 0
                var maxRun = 0
                for y in y0..<y1 {
                    let row = y * w
                    let v = Int(px[row + x])
                    let isLine = v < 232 && (
                        v < 180
                        || (Int(px[row + xL2]) - v >= 8 && Int(px[row + xR2]) - v >= 8)
                        || (Int(px[row + xL1]) - v >= 10 && Int(px[row + xR1]) - v >= 10)
                    )
                    if isLine {
                        count += 1
                        curRun += 1 + gapSinceLast
                        gapSinceLast = 0
                        if curRun > maxRun { maxRun = curRun }
                    } else if curRun > 0 {
                        gapSinceLast += 1
                        if gapSinceLast > 2 {
                            curRun = 0
                            gapSinceLast = 0
                        }
                    }
                }
                scores[x] = LineScore(ratio: Double(count) / Double(span), maxContig: maxRun)
            }
            return scores
        }

        func clusterPeakLines(scores: [LineScore], ratioThresh: Double, minContig: Int) -> [Int] {
            var indices: [Int] = []
            for idx in scores.indices {
                if scores[idx].ratio >= ratioThresh && scores[idx].maxContig >= minContig {
                    indices.append(idx)
                }
            }
            guard let first = indices.first else { return [] }
            var groups: [[Int]] = [[first]]
            for idx in indices.dropFirst() {
                if let lastGroup = groups.last, let prev = lastGroup.last, idx - prev <= gap {
                    groups[groups.count - 1].append(idx)
                } else {
                    groups.append([idx])
                }
            }
            return groups.compactMap { group in
                group.max { lhs, rhs in
                    if scores[lhs].ratio != scores[rhs].ratio {
                        return scores[lhs].ratio < scores[rhs].ratio
                    }
                    return scores[lhs].maxContig < scores[rhs].maxContig
                }
            }
        }

        func fillMissedLines(_ lines: [Int], scores: [LineScore], minRatio: Double) -> [Int] {
            guard lines.count >= 3 else { return lines }
            let diffs = zip(lines, lines.dropFirst()).map { $1 - $0 }.sorted()
            let med = Double(diffs[diffs.count / 2])
            guard med >= 8 else { return lines }
            var result = [lines[0]]
            for nxt in lines.dropFirst() {
                let prev = result[result.count - 1]
                let d = Double(nxt - prev)
                if d >= 1.75 * med && d <= 2.25 * med {
                    let mid = (prev + nxt) / 2
                    let win = max(4, Int(d * 0.12))
                    let lo = max(prev + 4, mid - win)
                    let hi = min(nxt - 4, mid + win)
                    if lo <= hi,
                       let best = (lo...hi).max(by: { scores[$0].ratio < scores[$1].ratio }),
                       scores[best].ratio >= minRatio {
                        result.append(best)
                    }
                }
                result.append(nxt)
            }
            return result
        }

        // Pass 1: 全图初探表格主边界
        let hScores1 = scoreHorizontalLines(x0: 0, x1: w)
        let vScores1 = scoreVerticalLines(y0: 0, y1: h)
        let hl1 = clusterPeakLines(
            scores: hScores1,
            ratioThresh: 0.35,
            minContig: max(40, Int(Double(w) * 0.15))
        )
        let vl1 = clusterPeakLines(
            scores: vScores1,
            ratioThresh: 0.30,
            minContig: max(36, Int(Double(h) * 0.15))
        )
        guard hl1.count >= 4, vl1.count >= 5 else { return nil }

        // Pass 2: 仅在表格跨度内精检并区分真实连续框线与文字笔画
        let y0 = hl1[0]
        let y1 = hl1[hl1.count - 1]
        let x0 = vl1[0] > 30 ? 0 : vl1[0]
        let x1 = (w - vl1[vl1.count - 1]) > 30 ? w : vl1[vl1.count - 1]
        let spanW = max(1, x1 - x0)
        let spanH = max(1, y1 - y0)

        let hScores2 = scoreHorizontalLines(x0: x0, x1: x1)
        let vScores2 = scoreVerticalLines(y0: y0, y1: y1)
        var hl = clusterPeakLines(
            scores: hScores2,
            ratioThresh: 0.50,
            minContig: max(40, Int(Double(spanW) * 0.22))
        )
        var vl = clusterPeakLines(
            scores: vScores2,
            ratioThresh: 0.50,
            minContig: max(36, Int(Double(spanH) * 0.22))
        )
        hl = fillMissedLines(hl, scores: hScores2, minRatio: 0.25)
        vl = fillMissedLines(vl, scores: vScores2, minRatio: 0.25)

        guard hl.count >= 2, vl.count >= 2 else { return nil }

        let rowDiffs = zip(hl, hl.dropFirst()).map { $1 - $0 }.sorted()
        let colDiffs = zip(vl, vl.dropFirst()).map { $1 - $0 }.sorted()
        let medRowH = rowDiffs[rowDiffs.count / 2]
        let medColW = colDiffs[colDiffs.count / 2]

        // 截图贴边裁剪时补齐外侧边缘列/行
        if vl[0] > max(28, Int(Double(medColW) * 0.45)) {
            let inkRows = (0..<(hl.count - 1)).filter { r in
                analyzeCellInk(buffer: buffer, x0: 0, y0: hl[r], x1: vl[0], y1: hl[r + 1]).inkCount >= 5
            }.count
            if inkRows >= 2 { vl.insert(0, at: 0) }
        }
        if let lastV = vl.last, (w - lastV) > max(28, Int(Double(medColW) * 0.45)) {
            let inkRows = (0..<(hl.count - 1)).filter { r in
                analyzeCellInk(buffer: buffer, x0: lastV, y0: hl[r], x1: w, y1: hl[r + 1]).inkCount >= 5
            }.count
            if inkRows >= 2 { vl.append(w) }
        }
        if hl[0] > max(16, Int(Double(medRowH) * 0.45)) {
            let inkCols = (0..<(vl.count - 1)).filter { c in
                analyzeCellInk(buffer: buffer, x0: vl[c], y0: 0, x1: vl[c + 1], y1: hl[0]).inkCount >= 5
            }.count
            if inkCols >= 2 { hl.insert(0, at: 0) }
        }
        if let lastH = hl.last, (h - lastH) > max(16, Int(Double(medRowH) * 0.45)) {
            let inkCols = (0..<(vl.count - 1)).filter { c in
                analyzeCellInk(buffer: buffer, x0: vl[c], y0: lastH, x1: vl[c + 1], y1: h).inkCount >= 5
            }.count
            if inkCols >= 2 { hl.append(h) }
        }

        guard hl.count >= 4, hl.count <= 81, vl.count >= 7, vl.count <= 17 else { return nil }
        return (hl, vl)
    }

    private static func analyzeCellInk(
        buffer: GrayscaleBuffer,
        x0: Int,
        y0: Int,
        x1: Int,
        y1: Int
    ) -> CellInkAnalysis {
        let cellW = x1 - x0
        let cellH = y1 - y0
        let padX = max(2, min(4, cellW / 14))
        let padY = max(2, min(4, cellH / 10))
        let ix0 = x0 + padX
        let iy0 = y0 + padY
        let ix1 = x1 - padX
        let iy1 = y1 - padY
        guard ix1 - ix0 >= 6, iy1 - iy0 >= 4 else {
            return CellInkAnalysis(interiorRect: .zero, bgGray: 255, inkCount: 0)
        }

        let w = buffer.width
        let px = buffer.pixels
        var edgeVals: [UInt8] = []
        edgeVals.reserveCapacity((ix1 - ix0) * 2)
        let topRow = iy0 * w
        let botRow = (iy1 - 1) * w
        for x in ix0..<ix1 {
            edgeVals.append(px[topRow + x])
            edgeVals.append(px[botRow + x])
        }
        edgeVals.sort()
        let bgGray = edgeVals[min(edgeVals.count - 1, (edgeVals.count * 3) / 4)]

        var inkCount = 0
        let bgInt = Int(bgGray)
        for y in iy0..<iy1 {
            let row = y * w
            for x in ix0..<ix1 {
                if bgInt - Int(px[row + x]) >= 38 {
                    inkCount += 1
                }
            }
        }

        let rect = CGRect(x: ix0, y: iy0, width: ix1 - ix0, height: iy1 - iy0)
        return CellInkAnalysis(interiorRect: rect, bgGray: bgGray, inkCount: inkCount)
    }

    private static func recognizeSingleCell(
        cgImage: CGImage,
        buffer: GrayscaleBuffer,
        analysis: CellInkAnalysis
    ) -> String {
        guard let cropped = cgImage.cropping(to: analysis.interiorRect) else { return "" }

        let scale = max(2.0, min(3.0, 72.0 / max(analysis.interiorRect.height, 1.0)))
        let pad: CGFloat = 20
        let drawW = analysis.interiorRect.width * scale
        let drawH = analysis.interiorRect.height * scale
        let outW = max(1, Int((drawW + pad * 2).rounded()))
        let outH = max(1, Int((drawH + pad * 2).rounded()))

        let colorSpace = CGColorSpaceCreateDeviceGray()
        if let ctx = CGContext(
            data: nil,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: outW,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) {
            ctx.setFillColor(UIColor(white: CGFloat(analysis.bgGray) / 255.0, alpha: 1.0).cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: outW, height: outH))
            ctx.interpolationQuality = .high
            ctx.draw(cropped, in: CGRect(x: pad, y: pad, width: drawW, height: drawH))
            if let paddedCG = ctx.makeImage() {
                let first = performCellTextRequest(on: paddedCG, minimumTextHeight: 0.04)
                if !first.isEmpty { return first }
            }
        }

        // 单字/浅色底纹补救：3x 高对比二值化白底黑字重试（解决孤立“下”“正”偶发漏识）
        if let binaryCG = makeHighContrastCellCGImage(buffer: buffer, analysis: analysis) {
            return performCellTextRequest(on: binaryCG, minimumTextHeight: 0.01)
        }
        return ""
    }

    private static func makeHighContrastCellCGImage(
        buffer: GrayscaleBuffer,
        analysis: CellInkAnalysis
    ) -> CGImage? {
        let ix0 = Int(analysis.interiorRect.minX)
        let iy0 = Int(analysis.interiorRect.minY)
        let iw = Int(analysis.interiorRect.width)
        let ih = Int(analysis.interiorRect.height)
        guard iw > 0, ih > 0 else { return nil }

        let scale = 3
        let pad = 28
        let scaledW = iw * scale
        let scaledH = ih * scale
        let outW = scaledW + pad * 2
        let outH = scaledH + pad * 2

        var outPixels = [UInt8](repeating: 255, count: outW * outH)
        let bgInt = Int(analysis.bgGray)
        let bw = buffer.width
        let px = buffer.pixels

        for sy in 0..<ih {
            let srcRow = (iy0 + sy) * bw
            for sx in 0..<iw {
                let isInk = (bgInt - Int(px[srcRow + ix0 + sx])) >= 34
                if isInk {
                    let dstY0 = pad + sy * scale
                    let dstX0 = pad + sx * scale
                    for dy in 0..<scale {
                        let dstRow = (dstY0 + dy) * outW
                        for dx in 0..<scale {
                            outPixels[dstRow + dstX0 + dx] = 0
                        }
                    }
                }
            }
        }

        let colorSpace = CGColorSpaceCreateDeviceGray()
        return outPixels.withUnsafeMutableBytes { ptr -> CGImage? in
            guard let base = ptr.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: outW,
                      height: outH,
                      bitsPerComponent: 8,
                      bytesPerRow: outW,
                      space: colorSpace,
                      bitmapInfo: CGImageAlphaInfo.none.rawValue
                  ) else {
                return nil
            }
            return ctx.makeImage()
        }
    }

    private static func performCellTextRequest(on cgImage: CGImage, minimumTextHeight: Float) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = false
        request.minimumTextHeight = minimumTextHeight
        request.customWords = ocrCustomWords

        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return ""
        }
        let observations = request.results ?? []
        guard !observations.isEmpty else { return "" }

        let sorted = observations.sorted { lhs, rhs in
            let ly = 1.0 - lhs.boundingBox.midY
            let ry = 1.0 - rhs.boundingBox.midY
            if abs(ly - ry) > min(lhs.boundingBox.height, rhs.boundingBox.height) * 0.45 {
                return ly < ry
            }
            return lhs.boundingBox.minX < rhs.boundingBox.minX
        }

        var merged = ""
        for obs in sorted {
            guard let top = obs.topCandidates(1).first else { continue }
            let part = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !part.isEmpty else { continue }
            merged = mergeCellFragments(merged, part)
        }
        return merged
    }

    // MARK: Layer 2 — iOS 26+ RecognizeDocumentsRequest 原生表格提取

    #if compiler(>=6.2)
    @available(iOS 26.0, *)
    private static func recognizeWithDocumentTables(
        cgImage: CGImage,
        orientation: CGImagePropertyOrientation,
        category: StaffCategory,
        weekStartDate: Date
    ) async throws -> ScheduleParseResult? {
        var request = RecognizeDocumentsRequest()
        request.textRecognitionOptions.recognitionLanguages = [
            Locale.Language(identifier: "zh-Hans"),
            Locale.Language(identifier: "en-US")
        ]
        request.textRecognitionOptions.useLanguageCorrection = true
        request.textRecognitionOptions.minimumTextHeightFraction = 0.008
        request.textRecognitionOptions.customWords = ocrCustomWords

        let observations = try await request.perform(on: cgImage, orientation: orientation)
        let tables = observations.flatMap { $0.document.tables }
        guard !tables.isEmpty else { return nil }

        // 优先选择列数 >= 5 且单元格总数最多的主排班表
        let sortedTables = tables.sorted { lhs, rhs in
            let lhsHasWeekCols = lhs.columns.count >= 5
            let rhsHasWeekCols = rhs.columns.count >= 5
            if lhsHasWeekCols != rhsHasWeekCols { return lhsHasWeekCols }
            return (lhs.rows.count * lhs.columns.count) > (rhs.rows.count * rhs.columns.count)
        }

        for table in sortedTables {
            let rowCount = table.rows.count
            let colCount = table.columns.count
            guard rowCount >= 2, colCount >= 2 else { continue }

            var grid = [[String]](repeating: [String](repeating: "", count: colCount), count: rowCount)

            for r in 0..<rowCount {
                for c in 0..<colCount {
                    guard let cell = table.cell(row: r, col: c),
                          cell.rowRange.lowerBound == r,
                          cell.columnRange.lowerBound == c else {
                        continue
                    }

                    let transcript = cell.content.text.transcript
                    if cell.rowRange.count > 1 && cell.columnRange.count == 1 {
                        let lines = transcript
                            .components(separatedBy: .newlines)
                            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .filter { !$0.isEmpty }
                        if lines.count == cell.rowRange.count {
                            for (offset, lineText) in lines.enumerated() where (r + offset) < rowCount {
                                grid[r + offset][c] = normalizeCellText(lineText)
                            }
                        } else {
                            let compact = transcript.replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: " ", with: "")
                            let tokens = splitMergedShiftTokens(compact)
                            if tokens.count == cell.rowRange.count {
                                for (offset, tok) in tokens.enumerated() where (r + offset) < rowCount {
                                    grid[r + offset][c] = tok
                                }
                            } else {
                                grid[r][c] = normalizeCellText(transcript)
                            }
                        }
                    } else if cell.columnRange.count > 1 && cell.rowRange.count == 1 {
                        let cleaned = normalizeCellText(transcript)
                        let tokens = splitMergedShiftTokens(cleaned)
                        if tokens.count == cell.columnRange.count {
                            for (offset, tok) in tokens.enumerated() where (c + offset) < colCount {
                                grid[r][c + offset] = tok
                            }
                        } else {
                            grid[r][c] = cleaned
                        }
                    } else {
                        grid[r][c] = normalizeCellText(transcript)
                    }
                }
            }

            let nonEmptyGrid = grid.filter { row in row.contains { !$0.isEmpty } }

            // 质量检查：如果数据格仍大量出现多个班次粘连（如“正-分处方早八点半”），放弃本表让 Layer 3 处理
            let mergedCellCount = nonEmptyGrid.dropFirst(min(nonEmptyGrid.count, 2)).reduce(0) { total, row in
                total + row.filter { splitMergedShiftTokens($0).count >= 2 }.count
            }
            if mergedCellCount >= 2 { continue }

            let parsed = parseTableGrid(nonEmptyGrid, category: category, weekStartDate: weekStartDate)
            if !parsed.drafts.isEmpty {
                let tsv = formatGridAsTSV(nonEmptyGrid)
                let personCount = Set(parsed.drafts.map(\.personName)).count
                return ScheduleParseResult(
                    drafts: parsed.drafts,
                    rawRecognizedTable: tsv,
                    detectedWeekStart: parsed.detectedWeekStart,
                    recognitionMethod: "Vision 表格结构识别",
                    personCount: personCount
                )
            }
        }
        return nil
    }
    #endif

    // MARK: Layer 3 — 通用二维坐标识别 + 多单元格拆分 + 列锚点对齐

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

    /// 如果 Vision 把横向多个单元格合并为同一条观察结果，按词元精准拆分为独立单元格框（支持无空格粘连班次词元）
    private static func splitCandidateIntoBoxes(
        candidate: VNRecognizedText,
        fallbackRect: CGRect
    ) -> [OCRBox] {
        let str = candidate.string
        let topDownMinY = 1.0 - fallbackRect.maxY
        let topDownMaxY = 1.0 - fallbackRect.minY

        let wsRanges = nonWhitespaceTokenRanges(in: str)
        var effectiveRanges = wsRanges
        var forcedSplit = false

        if wsRanges.count == 1 && fallbackRect.width > 0.16 {
            let glued = splitKnownShiftTokenRanges(in: str)
            if glued.count >= 2 {
                effectiveRanges = glued
                forcedSplit = true
            }
        } else if wsRanges.count >= 2 {
            var expanded: [Range<String.Index>] = []
            for r in wsRanges {
                let sub = String(str[r])
                let glued = splitKnownShiftTokenRanges(in: sub)
                if glued.count >= 2 {
                    forcedSplit = true
                    for gr in glued {
                        let startOff = sub.distance(from: sub.startIndex, to: gr.lowerBound)
                        let endOff = sub.distance(from: sub.startIndex, to: gr.upperBound)
                        let sIdx = str.index(r.lowerBound, offsetBy: startOff)
                        let eIdx = str.index(r.lowerBound, offsetBy: endOff)
                        expanded.append(sIdx..<eIdx)
                    }
                } else {
                    expanded.append(r)
                }
            }
            effectiveRanges = expanded
        }

        guard effectiveRanges.count >= 2 else {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            return [OCRBox(
                text: trimmed,
                minX: fallbackRect.minX,
                maxX: fallbackRect.maxX,
                minY: topDownMinY,
                maxY: topDownMaxY
            )]
        }

        let tokens = effectiveRanges.map { String(str[$0]) }
        let looksLikeMultiCell = forcedSplit
            || fallbackRect.width > 0.20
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
        rects.reserveCapacity(effectiveRanges.count)
        for range in effectiveRanges {
            if let rectObs = try? candidate.boundingBox(for: range) {
                rects.append(rectObs.boundingBox)
            } else {
                rects.append(.zero)
            }
        }

        let distinctMinXs = Set(rects.filter { $0.width > 0 }.map { Int(($0.minX * 1000).rounded()) })
        if distinctMinXs.count >= effectiveRanges.count {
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

        // 回退：当整行宽度较大但 Vision 未给出分字坐标时，按字符位置比例切分 X 区间
        if fallbackRect.width > 0.16 || forcedSplit {
            let totalUTF16 = max(str.utf16.count, 1)
            return zip(tokens, effectiveRanges).map { token, range in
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

        // 1. 自适应视觉行聚类（结合垂直重叠与中心线距离）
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

        // 2. 基于表头星期/日期探测全局列中心坐标
        let (columnCenters, headerEndLineIdx, firstDayColIdx) = discoverColumnCenters(in: visualLines)
        guard !columnCenters.isEmpty else {
            return visualLines.map { $0.map(\.text) }
        }

        let colCount = columnCenters.count

        // 3. 将每个视觉行的框精准落位到固定列槽（保留空单元格，绝不左移错位）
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

        // 4. 合并单元格内换行文字（如 “摆药-\n艾办” 跨成两行，左列姓名槽为空）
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
                // 相邻日期副表头行（如第一行 周一~周日，第二行 12/7~12/13）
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
                // 纯日期表头行（如仅有 12/7 ~ 12/13，没有“周一~周日”文字）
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

        // 回退：表头被裁剪或非标准格式时，对所有窄单元格 X 坐标聚类出列锚点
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

        // 1. 探测表头行（支持单行表头或“星期行 + 日期行”双行表头）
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

        // 若未检测到明确表头日期，按非空首列推断星期列（常见 8 列：姓名+7天 或 9列：序号+姓名+7天）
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

            // 若这一行几乎全是标题/说明文本而无任何有效列数据，跳过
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

    private static let orderedShiftSplitTokens: [String] = [
        "正-分处方", "正－分处方", "正一分处方", "正分处方",
        "摆药-艾办", "摆药－艾办", "摆药一艾办", "摆药艾办",
        "加药-住院", "加药－住院", "加药一住院", "加药住院",
        "01机-住院", "01机－住院", "01机一住院", "01机住院",
        "早八点半",
        "夜辅1", "夜辅2", "夜辅",
        "调配", "调休", "公休", "年假", "请假",
        "早班", "中班", "夜班",
        "正1", "正2", "正3", "正4",
        "中1", "中2", "中3",
        "正", "夜", "下", "休"
    ]

    private static let knownCompoundShiftCodes: Set<String> = [
        "正-分处方", "正－分处方", "正一分处方", "正分处方",
        "早八点半", "早班", "中班", "夜班",
        "摆药-艾办", "加药-住院", "01机-住院",
        "调配", "调休", "公休", "年假", "请假",
        "夜辅", "夜辅1", "夜辅2"
    ]

    private static func splitKnownShiftTokenRanges(in str: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        var idx = str.startIndex
        while idx < str.endIndex {
            let ch = str[idx]
            if ch.isWhitespace || ch == "|" || ch == "｜" || ch == "/" || ch == "," || ch == "，" {
                idx = str.index(after: idx)
                continue
            }
            if let matchedToken = orderedShiftSplitTokens.first(where: { str[idx...].hasPrefix($0) }) {
                let end = str.index(idx, offsetBy: matchedToken.count)
                ranges.append(idx..<end)
                idx = end
            } else {
                return []
            }
        }
        return ranges.count >= 2 ? ranges : []
    }

    private static func splitMergedShiftTokens(_ text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let wsParts = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        if wsParts.count >= 2 && wsParts.allSatisfy({ ShiftType.parse(from: $0).0 != .custom }) {
            var expanded: [String] = []
            for part in wsParts {
                let subRanges = splitKnownShiftTokenRanges(in: part)
                if subRanges.count >= 2 {
                    expanded.append(contentsOf: subRanges.map { String(part[$0]) })
                } else {
                    expanded.append(part)
                }
            }
            return expanded
        }
        let ranges = splitKnownShiftTokenRanges(in: trimmed)
        return ranges.map { String(trimmed[$0]) }
    }

    private static func mergeCellFragments(_ existing: String, _ incoming: String) -> String {
        let a = existing.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = incoming.trimmingCharacters(in: .whitespacesAndNewlines)
        if a.isEmpty { return b }
        if b.isEmpty { return a }

        // 仅在明确的连字符折行或已知复合班型词组拆分时无空格拼接，防止把相邻单元格或上下行误粘成“正休休休”
        if a.hasSuffix("-") || a.hasSuffix("－") || b.hasPrefix("-") || b.hasPrefix("－") {
            return a + b
        }
        let combinedNoSpace = a + b
        if knownCompoundShiftCodes.contains(combinedNoSpace) {
            return combinedNoSpace
        }
        if ["正", "中", "夜", "夜辅"].contains(a),
           b.count == 1,
           ["1", "2", "3", "4", "班", "辅"].contains(b) {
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
        let skip = ["合计", "总计", "备注", "说明", "制表", "审核", "日期", "星期", "班次", "人数", "统计", "签字"]
        return skip.contains { trimmed.contains($0) }
    }

    private static func cleanPersonName(_ raw: String) -> String {
        let noiseSet = CharacterSet(charactersIn: "|｜:：·•.,，;；、-_/'\"\\")
            .union(.whitespacesAndNewlines)
        var text = raw.trimmingCharacters(in: noiseSet)
        guard !text.isEmpty else { return "" }
        // 去掉姓名开头可能黏连的序号前缀（如 "1.张三"、"02、李四"、"3 王五"）
        let pattern = #"^\d{1,2}[\.\、\s]+(.+)$"#
        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let nameRange = Range(match.range(at: 1), in: text) {
            text = String(text[nameRange]).trimmingCharacters(in: noiseSet)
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

        // 1. 优先根据表头文字精确匹配姓名列
        let nameHeaders = ["姓名", "人员", "名字", "员工", "药师", "护士", "name"]
        for rIdx in headerIndices where rIdx < grid.count {
            for cIdx in 0..<min(firstDayCol, grid[rIdx].count) {
                let cell = grid[rIdx][cIdx].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if nameHeaders.contains(where: { cell.contains($0) }) {
                    return cIdx
                }
            }
        }

        // 2. 无明确姓名表头时，按数据行特征评分（惩罚纯数字序号列与高重复分组列）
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

        // 先收集表头各列中的明确日期（如 12/7、12月7日）及星期偏移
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

        // 若有明确日期，计算准确的周一起始日期并推算整周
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

        // 综合星期偏移与明确日期构建列映射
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

        // 若只识别出了部分列（>= 4 列），按列顺序补齐中间缺失的日期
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

        // 只保留最多连续 7 个日期列，忽略右侧“合计/备注”列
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

    /// 提取如 "12/7"、"12-07"、"12.7"、"12月7日" 等日期
    private static func extractMonthDayDate(from text: String, reference: Date) -> Date? {
        let pattern = #"(\d{1,2})[/\-月\.](\d{1,2})"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let mRange = Range(match.range(at: 1), in: text),
              let dRange = Range(match.range(at: 2), in: text),
              let month = Int(text[mRange]),
              let day = Int(text[dRange]),
              (1...12).contains(month),
              (1...31).contains(day) else {
            return nil
        }

        let calendar = Calendar.mondayFirst
        let year = calendar.component(.year, from: reference)
        // 跨年周（如 12/29 - 1/4）：在前一年/当年/后一年中选与所选周最接近的日期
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
