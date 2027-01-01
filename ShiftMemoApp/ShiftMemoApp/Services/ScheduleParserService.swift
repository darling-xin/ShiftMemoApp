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
/// - 第一层（主引擎）：PixelBand 像素级表格线框探测（兼容双横分组线与深色截图黑边）+ 3 段式高清逐格 RGB/对比度/锚点前缀 OCR
/// - 第二层（兜底引擎）：针对无边框截图的 2× 放大二维坐标列锚点网格重建（移除会造成跨格粘连的 RecognizeDocumentsRequest）
/// - 同时支持 Excel / 微信制表符 / CSV 文本直接解析
enum ScheduleParserService {

    private static let ocrCustomWords: [String] = [
        "正1", "正2", "正3", "正4", "正",
        "正1+夜辅", "正2+夜辅", "正3+夜辅", "摆药-艾办+夜辅",
        "正-分处方", "正-做报表", "正3-点机器", "早八点半",
        "摆药-艾办", "调配", "加药-住院", "01机-住院",
        "早班", "中班", "夜班",
        "中1", "中2", "中3",
        "夜", "夜辅", "夜辅1", "夜辅2", "下",
        "休", "补休", "调休", "公休", "年假", "请假", "计生假", "产假", "培训",
        "盘点", "元旦节", "实习生",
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

        // 第一层：有边框表格 PixelBand 网格探测 + 逐格 3 段式高清 OCR
        if let buffer = makePixelImageBuffer(from: cgImage),
           let (hBands, vBands) = detectPixelTableGrid(in: buffer) {
            let rawCellGrid = await recognizeCellsInGrid(
                cgImage: cgImage,
                buffer: buffer,
                hBands: hBands,
                vBands: vBands
            )
            let splitGrid = splitMergedHeaderColumns(rawCellGrid)
            let nonEmptyGrid = splitGrid.filter { row in
                row.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            }
            let parsed = parseTableGrid(nonEmptyGrid, category: category, weekStartDate: weekStartDate)
            if !parsed.drafts.isEmpty {
                let tsv = formatGridAsTSV(nonEmptyGrid)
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

        // 第二层：无明显框线时的 2× 放大二维坐标列锚点网格重建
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
        let pixelScale = max(image.scale, 1.0)
        let pixelW = max(Int((image.size.width * pixelScale).rounded()), 1)
        let pixelH = max(Int((image.size.height * pixelScale).rounded()), 1)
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
        guard h < 1100 else { return nil }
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

    // MARK: Layer 1 — PixelBand 像素级表格线框探测与 3 段式高清逐格 OCR

    private struct PixelBand: Sendable {
        var min: Int
        var max: Int
    }

    private struct PixelImageBuffer: Sendable {
        let width: Int
        let height: Int
        let rgba: [UInt8]
        let luma: [UInt8]
    }

    private struct CellInkAnalysis: Sendable {
        let interiorRect: CGRect
        let tightRect: CGRect
        let bgR: Int
        let bgG: Int
        let bgB: Int
        let bgY: Int
        let inkCount: Int
    }

    private struct LineScore {
        let ratio: Double
        let maxContig: Int
        let spanStart: Int
        let spanEnd: Int
    }

    private static func makePixelImageBuffer(from cgImage: CGImage) -> PixelImageBuffer? {
        let w = cgImage.width
        let h = cgImage.height
        guard w > 0, h > 0 else { return nil }

        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ok = rgba.withUnsafeMutableBytes { ptr -> Bool in
            guard let base = ptr.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: w,
                      height: h,
                      bitsPerComponent: 8,
                      bytesPerRow: w * 4,
                      space: colorSpace,
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                  ) else {
                return false
            }
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }

        var luma = [UInt8](repeating: 255, count: w * h)
        for i in 0..<(w * h) {
            let p = i * 4
            let r = Int(rgba[p])
            let g = Int(rgba[p + 1])
            let b = Int(rgba[p + 2])
            luma[i] = UInt8((77 * r + 150 * g + 29 * b) >> 8)
        }
        return PixelImageBuffer(width: w, height: h, rgba: rgba, luma: luma)
    }

    private static func detectPixelTableGrid(
        in buffer: PixelImageBuffer
    ) -> (hBands: [PixelBand], vBands: [PixelBand])? {
        let w = buffer.width
        let h = buffer.height
        guard w >= 120, h >= 80 else { return nil }

        let px = buffer.luma
        let mergeDist = max(8, Int(Double(min(w, h)) * 0.016))
        let maxSolidThickness = 14

        func scoreHorizontalLines(x0: Int, x1: Int) -> [LineScore] {
            let span = max(1, x1 - x0)
            var scores = [LineScore](
                repeating: LineScore(ratio: 0, maxContig: 0, spanStart: x0, spanEnd: x0),
                count: h
            )
            guard h >= 3 else { return scores }
            for y in 1..<(h - 1) {
                let base = y * w
                let u1 = max(0, y - 1) * w
                let d1 = min(h - 1, y + 1) * w
                let u2 = max(0, y - 2) * w
                let d2 = min(h - 1, y + 2) * w
                var count = 0
                var curRun = 0
                var curStart = x0
                var gapSinceLast = 0
                var maxRun = 0
                var bestS = x0
                var bestE = x0

                for x in x0..<x1 {
                    let v = Int(px[base + x])
                    let isLine = v < 232 && (
                        v < 185
                        || (Int(px[u2 + x]) - v >= 8 && Int(px[d2 + x]) - v >= 8)
                        || (Int(px[u1 + x]) - v >= 10 && Int(px[d1 + x]) - v >= 10)
                    )
                    if isLine {
                        if curRun == 0 { curStart = x }
                        count += 1
                        curRun += 1 + gapSinceLast
                        gapSinceLast = 0
                        if curRun > maxRun {
                            maxRun = curRun
                            bestS = curStart
                            bestE = x
                        }
                    } else if curRun > 0 {
                        gapSinceLast += 1
                        if gapSinceLast > 2 {
                            curRun = 0
                            gapSinceLast = 0
                        }
                    }
                }
                scores[y] = LineScore(
                    ratio: Double(count) / Double(span),
                    maxContig: maxRun,
                    spanStart: bestS,
                    spanEnd: bestE
                )
            }
            return scores
        }

        func scoreVerticalLines(y0: Int, y1: Int) -> [LineScore] {
            let span = max(1, y1 - y0)
            var scores = [LineScore](
                repeating: LineScore(ratio: 0, maxContig: 0, spanStart: y0, spanEnd: y0),
                count: w
            )
            guard w >= 3 else { return scores }
            for x in 1..<(w - 1) {
                let l1 = max(0, x - 1)
                let r1 = min(w - 1, x + 1)
                let l2 = max(0, x - 2)
                let r2 = min(w - 1, x + 2)
                var count = 0
                var curRun = 0
                var curStart = y0
                var gapSinceLast = 0
                var maxRun = 0
                var bestS = y0
                var bestE = y0

                for y in y0..<y1 {
                    let row = y * w
                    let v = Int(px[row + x])
                    let isLine = v < 232 && (
                        v < 185
                        || (Int(px[row + l2]) - v >= 8 && Int(px[row + r2]) - v >= 8)
                        || (Int(px[row + l1]) - v >= 10 && Int(px[row + r1]) - v >= 10)
                    )
                    if isLine {
                        if curRun == 0 { curStart = y }
                        count += 1
                        curRun += 1 + gapSinceLast
                        gapSinceLast = 0
                        if curRun > maxRun {
                            maxRun = curRun
                            bestS = curStart
                            bestE = y
                        }
                    } else if curRun > 0 {
                        gapSinceLast += 1
                        if gapSinceLast > 2 {
                            curRun = 0
                            gapSinceLast = 0
                        }
                    }
                }
                scores[x] = LineScore(
                    ratio: Double(count) / Double(span),
                    maxContig: maxRun,
                    spanStart: bestS,
                    spanEnd: bestE
                )
            }
            return scores
        }

        func clusterBands(scores: [LineScore], ratioThresh: Double, minContig: Int) -> [PixelBand] {
            var indices: [Int] = []
            for idx in scores.indices {
                if scores[idx].ratio >= ratioThresh && scores[idx].maxContig >= minContig {
                    indices.append(idx)
                }
            }
            guard let first = indices.first else { return [] }

            // 1. 先按连续像素 (idx - prev == 1) 聚合，剔除厚度 > 14px 的深色纯背景块（如深色模式微信上下黑边）
            var contiguous: [PixelBand] = [PixelBand(min: first, max: first)]
            for idx in indices.dropFirst() {
                if idx - contiguous[contiguous.count - 1].max == 1 {
                    contiguous[contiguous.count - 1].max = idx
                } else {
                    contiguous.append(PixelBand(min: idx, max: idx))
                }
            }
            let thinBlocks = contiguous.filter { ($0.max - $0.min + 1) <= maxSolidThickness }
            guard let firstThin = thinBlocks.first else { return [] }

            // 2. 再合并邻近双线（如 Excel 分组双横线 [282, 289]）为单个 PixelBand，避免产生伪行与残留黑线
            var merged: [PixelBand] = [firstThin]
            for block in thinBlocks.dropFirst() {
                if block.min - merged[merged.count - 1].max <= mergeDist {
                    merged[merged.count - 1].max = block.max
                } else {
                    merged.append(block)
                }
            }
            return merged
        }

        func fillMissedVerticalBands(
            _ bands: [PixelBand],
            scores: [LineScore],
            minRatio: Double
        ) -> [PixelBand] {
            guard bands.count >= 3 else { return bands }
            let diffs = zip(bands, bands.dropFirst()).map { $1.min - $0.max }.sorted()
            let medColW = Double(diffs[diffs.count / 2])
            guard medColW >= 24 else { return bands }

            var out: [PixelBand] = [bands[0]]
            for next in bands.dropFirst() {
                let prev = out[out.count - 1]
                let gap = next.min - prev.max
                if Double(gap) >= medColW * 1.45 {
                    let estParts = max(2, Int((Double(gap) / medColW).rounded()))
                    let remainingBudget = max(1, 17 - out.count)
                    let k = min(estParts, remainingBudget)
                    if k >= 2 {
                        let win = max(4, Int(Double(gap) * 0.14))
                        for step in 1..<k {
                            let expected = prev.max + Int((Double(gap) * Double(step) / Double(k)).rounded())
                            let lo = max(prev.max + 12, expected - win)
                            let hi = min(next.min - 12, expected + win)
                            if lo <= hi,
                               let bestIdx = (lo...hi).max(by: { scores[$0].ratio < scores[$1].ratio }),
                               scores[bestIdx].ratio >= minRatio {
                                out.append(PixelBand(min: bestIdx, max: bestIdx))
                            } else if expected > prev.max + 12 && expected < next.min - 12 {
                                out.append(PixelBand(min: expected, max: expected))
                            }
                        }
                    }
                }
                out.append(next)
            }
            return out
        }

        func fillMissedHorizontalBands(
            _ bands: [PixelBand],
            scores: [LineScore],
            minRatio: Double
        ) -> [PixelBand] {
            guard bands.count >= 3 else { return bands }
            let diffs = zip(bands, bands.dropFirst()).map { $1.min - $0.max }.sorted()
            let medRowH = Double(diffs[diffs.count / 2])
            guard medRowH >= 12 else { return bands }

            var out: [PixelBand] = [bands[0]]
            for next in bands.dropFirst() {
                let prev = out[out.count - 1]
                let gap = next.min - prev.max
                if Double(gap) >= medRowH * 1.75 && Double(gap) <= medRowH * 3.3 {
                    let k = max(2, Int((Double(gap) / medRowH).rounded()))
                    let win = max(4, Int(Double(gap) * 0.12))
                    for step in 1..<k {
                        let expected = prev.max + Int((Double(gap) * Double(step) / Double(k)).rounded())
                        let lo = max(prev.max + 8, expected - win)
                        let hi = min(next.min - 8, expected + win)
                        if lo <= hi,
                           let bestIdx = (lo...hi).max(by: { scores[$0].ratio < scores[$1].ratio }),
                           scores[bestIdx].ratio >= minRatio {
                            out.append(PixelBand(min: bestIdx, max: bestIdx))
                        }
                    }
                }
                out.append(next)
            }
            return out
        }

        // Pass 1: 全图扫描水平线，定位表格外接水平与垂直跨度
        let hScores1 = scoreHorizontalLines(x0: 0, x1: w)
        let hBands1 = clusterBands(
            scores: hScores1,
            ratioThresh: 0.35,
            minContig: max(40, Int(Double(w) * 0.15))
        )
        guard hBands1.count >= 4 else { return nil }

        var starts: [Int] = []
        var ends: [Int] = []
        for band in hBands1 {
            for y in band.min...band.max {
                if hScores1[y].ratio >= 0.35 {
                    starts.append(hScores1[y].spanStart)
                    ends.append(hScores1[y].spanEnd)
                }
            }
        }
        guard !starts.isEmpty, !ends.isEmpty else { return nil }
        starts.sort()
        ends.sort()
        let tLeft = starts[starts.count / 2]
        let tRight = ends[ends.count / 2]
        guard tRight - tLeft >= 80 else { return nil }

        // Pass 2: 严格在表格水平范围内精细扫描全部水平线
        let hScores2 = scoreHorizontalLines(x0: tLeft, x1: min(w, tRight + 1))
        var hBands = clusterBands(
            scores: hScores2,
            ratioThresh: 0.45,
            minContig: max(40, Int(Double(tRight - tLeft) * 0.22))
        )
        hBands = cleanBands(hBands, minCellGap: 12)
        hBands = fillMissedHorizontalBands(hBands, scores: hScores2, minRatio: 0.18)
        guard hBands.count >= 4 else { return nil }

        // Pass 3: 扫描垂直分隔线（表体范围：跳过顶部 1~2 行合并横幅/节假日行以免稀释竖线得分）
        let tTop = hBands.first!.min
        let tBot = hBands.last!.max
        guard tBot - tTop >= 60 else { return nil }

        let bodyTop = hBands.count >= 7 ? hBands[min(2, hBands.count - 3)].min : tTop
        let bodyBot = tBot
        let bodySpanH = max(1, bodyBot - bodyTop)

        let vScores = scoreVerticalLines(y0: bodyTop, y1: min(h, bodyBot + 1))
        var vBands = clusterBands(
            scores: vScores,
            ratioThresh: 0.42,
            minContig: max(30, Int(Double(bodySpanH) * 0.20))
        ).filter { $0.max >= tLeft - 6 && $0.min <= tRight + 6 }

        // 补全左右可能被漏掉的外框线
        let tableW = tRight - tLeft
        if let firstV = vBands.first, firstV.min - tLeft > Int(Double(tableW) * 0.04) {
            vBands.insert(PixelBand(min: tLeft, max: tLeft), at: 0)
        }
        if let lastV = vBands.last, tRight - lastV.max > Int(Double(tableW) * 0.04) {
            vBands.append(PixelBand(min: tRight, max: tRight))
        }

        vBands = cleanBands(vBands, minCellGap: 20)
        vBands = fillMissedVerticalBands(vBands, scores: vScores, minRatio: 0.14)
        vBands = cleanBands(vBands, minCellGap: 20)

        // 若截图贴边裁剪导致最外侧列/行无边框线，检测外侧墨迹并补齐
        if hBands.count >= 2 && vBands.count >= 2 {
            let rowDiffs = zip(hBands, hBands.dropFirst()).map { $1.min - $0.max }.sorted()
            let colDiffs = zip(vBands, vBands.dropFirst()).map { $1.min - $0.max }.sorted()
            let medRowH = rowDiffs[rowDiffs.count / 2]
            let medColW = colDiffs[colDiffs.count / 2]

            if vBands[0].min > max(28, Int(Double(medColW) * 0.45)) {
                let inkRows = (0..<(hBands.count - 1)).filter { r in
                    analyzeCellInk(
                        buffer: buffer,
                        x0: 0,
                        y0: hBands[r].max,
                        x1: vBands[0].min,
                        y1: hBands[r + 1].min
                    ).inkCount >= 4
                }.count
                if inkRows >= 2 {
                    vBands.insert(PixelBand(min: 0, max: 0), at: 0)
                }
            }
            if let lastV = vBands.last, (w - lastV.max) > max(28, Int(Double(medColW) * 0.45)) {
                let inkRows = (0..<(hBands.count - 1)).filter { r in
                    analyzeCellInk(
                        buffer: buffer,
                        x0: lastV.max,
                        y0: hBands[r].max,
                        x1: w,
                        y1: hBands[r + 1].min
                    ).inkCount >= 4
                }.count
                if inkRows >= 2 {
                    vBands.append(PixelBand(min: w, max: w))
                }
            }
            if hBands[0].min > max(16, Int(Double(medRowH) * 0.45)) {
                let inkCols = (0..<(vBands.count - 1)).filter { c in
                    analyzeCellInk(
                        buffer: buffer,
                        x0: vBands[c].max,
                        y0: 0,
                        x1: vBands[c + 1].min,
                        y1: hBands[0].min
                    ).inkCount >= 4
                }.count
                if inkCols >= 2 {
                    hBands.insert(PixelBand(min: 0, max: 0), at: 0)
                }
            }
            if let lastH = hBands.last, (h - lastH.max) > max(16, Int(Double(medRowH) * 0.45)) {
                let inkCols = (0..<(vBands.count - 1)).filter { c in
                    analyzeCellInk(
                        buffer: buffer,
                        x0: vBands[c].max,
                        y0: lastH.max,
                        x1: vBands[c + 1].min,
                        y1: h
                    ).inkCount >= 4
                }.count
                if inkCols >= 2 {
                    hBands.append(PixelBand(min: h, max: h))
                }
            }
        }

        let rowCount = hBands.count - 1
        let colCount = vBands.count - 1
        guard (3...80).contains(rowCount), (5...16).contains(colCount) else {
            return nil
        }
        return (hBands, vBands)
    }

    private static func cleanBands(_ bands: [PixelBand], minCellGap: Int) -> [PixelBand] {
        guard bands.count >= 2 else { return bands }
        var out: [PixelBand] = [bands[0]]
        for band in bands.dropFirst() {
            if band.min - out[out.count - 1].max < minCellGap {
                out[out.count - 1].max = max(out[out.count - 1].max, band.max)
            } else {
                out.append(band)
            }
        }
        return out
    }

    private static func analyzeCellInk(
        buffer: PixelImageBuffer,
        x0: Int,
        y0: Int,
        x1: Int,
        y1: Int
    ) -> CellInkAnalysis {
        let cellW = x1 - x0
        let cellH = y1 - y0
        let padX = max(2, min(4, cellW / 14))
        let padY = max(2, min(4, cellH / 10))
        let ix0 = max(0, x0 + padX)
        let iy0 = max(0, y0 + padY)
        let ix1 = min(buffer.width, x1 - padX)
        let iy1 = min(buffer.height, y1 - padY)
        guard ix1 - ix0 >= 6, iy1 - iy0 >= 4 else {
            return CellInkAnalysis(
                interiorRect: .zero,
                tightRect: .zero,
                bgR: 255, bgG: 255, bgB: 255, bgY: 255,
                inkCount: 0
            )
        }

        let w = buffer.width
        let rgba = buffer.rgba
        let luma = buffer.luma

        var edgeR: [UInt8] = []
        var edgeG: [UInt8] = []
        var edgeB: [UInt8] = []
        var edgeY: [UInt8] = []
        let cap = (ix1 - ix0) * 2 + (iy1 - iy0) * 2
        edgeR.reserveCapacity(cap)
        edgeG.reserveCapacity(cap)
        edgeB.reserveCapacity(cap)
        edgeY.reserveCapacity(cap)

        func appendEdge(x: Int, y: Int) {
            let idx = y * w + x
            let p = idx * 4
            edgeR.append(rgba[p])
            edgeG.append(rgba[p + 1])
            edgeB.append(rgba[p + 2])
            edgeY.append(luma[idx])
        }

        for x in ix0..<ix1 {
            appendEdge(x: x, y: iy0)
            appendEdge(x: x, y: iy1 - 1)
        }
        for y in iy0..<iy1 {
            appendEdge(x: ix0, y: y)
            appendEdge(x: ix1 - 1, y: y)
        }

        edgeR.sort()
        edgeG.sort()
        edgeB.sort()
        edgeY.sort()
        let p75 = min(edgeR.count - 1, (edgeR.count * 3) / 4)
        let bgR = Int(edgeR[p75])
        let bgG = Int(edgeG[p75])
        let bgB = Int(edgeB[p75])
        let bgY = Int(edgeY[p75])

        var inkCount = 0
        var minX = ix1
        var minY = iy1
        var maxX = ix0
        var maxY = iy0

        for y in iy0..<iy1 {
            let row = y * w
            for x in ix0..<ix1 {
                let idx = row + x
                let p = idx * 4
                let dr = abs(Int(rgba[p]) - bgR)
                let dg = abs(Int(rgba[p + 1]) - bgG)
                let db = abs(Int(rgba[p + 2]) - bgB)
                let dy = bgY - Int(luma[idx])
                let diff = max(max(dr, dg), max(db, dy))
                if diff >= 26 {
                    inkCount += 1
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }

        let interiorRect = CGRect(x: ix0, y: iy0, width: ix1 - ix0, height: iy1 - iy0)
        guard inkCount >= 4, minX <= maxX, minY <= maxY else {
            return CellInkAnalysis(
                interiorRect: interiorRect,
                tightRect: interiorRect,
                bgR: bgR, bgG: bgG, bgB: bgB, bgY: bgY,
                inkCount: inkCount
            )
        }

        let tx0 = max(ix0, minX - 10)
        let ty0 = max(iy0, minY - 10)
        let tx1 = min(ix1, maxX + 11)
        let ty1 = min(iy1, maxY + 11)
        let tightRect = CGRect(x: tx0, y: ty0, width: max(1, tx1 - tx0), height: max(1, ty1 - ty0))

        return CellInkAnalysis(
            interiorRect: interiorRect,
            tightRect: tightRect,
            bgR: bgR, bgG: bgG, bgB: bgB, bgY: bgY,
            inkCount: inkCount
        )
    }

    private static func recognizeCellsInGrid(
        cgImage: CGImage,
        buffer: PixelImageBuffer,
        hBands: [PixelBand],
        vBands: [PixelBand]
    ) async -> [[String]] {
        let rowCount = hBands.count - 1
        let colCount = vBands.count - 1
        var grid = Array(repeating: Array(repeating: "", count: colCount), count: rowCount)
        var tasks: [(row: Int, col: Int, ink: CellInkAnalysis)] = []
        tasks.reserveCapacity(rowCount * colCount)

        for r in 0..<rowCount {
            for c in 0..<colCount {
                let ink = analyzeCellInk(
                    buffer: buffer,
                    x0: vBands[c].max,
                    y0: hBands[r].max,
                    x1: vBands[c + 1].min,
                    y1: hBands[r + 1].min
                )
                if ink.inkCount >= 4 {
                    tasks.append((r, c, ink))
                }
            }
        }

        guard !tasks.isEmpty else { return grid }

        let maxConcurrent = 4
        await withTaskGroup(of: (Int, Int, String).self) { group in
            var nextIdx = 0
            while nextIdx < min(maxConcurrent, tasks.count) {
                let item = tasks[nextIdx]
                nextIdx += 1
                group.addTask {
                    let text = recognizeSingleCell(cgImage: cgImage, analysis: item.ink)
                    return (item.row, item.col, text)
                }
            }

            while let (r, c, text) = await group.next() {
                grid[r][c] = text
                if nextIdx < tasks.count {
                    let item = tasks[nextIdx]
                    nextIdx += 1
                    group.addTask {
                        let text = recognizeSingleCell(cgImage: cgImage, analysis: item.ink)
                        return (item.row, item.col, text)
                    }
                }
            }
        }

        return grid
    }

    private static func hasMeaningfulGlyph(_ text: String) -> Bool {
        let borderNoise = CharacterSet(charactersIn: "|｜:：·•.,，;；'\"\\/")
            .union(.whitespacesAndNewlines)
        return !text.trimmingCharacters(in: borderNoise).isEmpty
    }

    /// 3 段式单格识别：
    /// 1) Tight RGB 平滑放大（~96px 高）+ 语言校正
    /// 2) 4× 平滑 RGB 放大后软斜坡对比度拉伸（diff <= 12 -> 白, diff >= 46 -> 黑）
    /// 3) 对孤立低笔画单字（如“下”“休”“正”）增加左侧锚点前缀“班次 ”强制触发 Vision 文本行检测
    private static func recognizeSingleCell(
        cgImage: CGImage,
        analysis: CellInkAnalysis
    ) -> String {
        // Pass 1: Tight RGB Smooth Upscale
        if let pass1CG = makeTightRGBUpscaledCell(cgImage: cgImage, analysis: analysis) {
            let text1 = performCellTextRequest(on: pass1CG, usesLanguageCorrection: true)
            if hasMeaningfulGlyph(text1) {
                return text1
            }
        }

        // Pass 2: Smooth 4× Contrast-Stretched Rescue
        guard let pass2CG = makeSmoothContrastStretchedCell(cgImage: cgImage, analysis: analysis) else {
            return ""
        }
        let text2 = performCellTextRequest(on: pass2CG, usesLanguageCorrection: false)
        if hasMeaningfulGlyph(text2) {
            return text2
        }

        // Pass 3: Anchor-Prefix Single-Glyph Rescue
        guard analysis.inkCount >= 8,
              let anchoredCG = makeAnchorPrefixRescueCell(glyphImage: pass2CG) else {
            return ""
        }
        let raw3 = performCellTextRequest(on: anchoredCG, usesLanguageCorrection: true)
        return stripAnchorPrefix(from: raw3)
    }

    private static func makeTightRGBUpscaledCell(
        cgImage: CGImage,
        analysis: CellInkAnalysis
    ) -> CGImage? {
        guard let cropped = cgImage.cropping(to: analysis.tightRect) else { return nil }
        let srcW = cropped.width
        let srcH = cropped.height
        guard srcW > 0, srcH > 0 else { return nil }

        let scale = max(2.0, min(4.0, 96.0 / max(Double(srcH), 1.0)))
        let pad = 28
        let scaledW = max(1, Int((Double(srcW) * scale).rounded()))
        let scaledH = max(1, Int((Double(srcH) * scale).rounded()))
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

        ctx.setFillColor(
            red: CGFloat(analysis.bgR) / 255.0,
            green: CGFloat(analysis.bgG) / 255.0,
            blue: CGFloat(analysis.bgB) / 255.0,
            alpha: 1.0
        )
        ctx.fill(CGRect(x: 0, y: 0, width: outW, height: outH))
        ctx.interpolationQuality = .high
        ctx.draw(cropped, in: CGRect(x: pad, y: pad, width: scaledW, height: scaledH))
        return ctx.makeImage()
    }

    private static func makeSmoothContrastStretchedCell(
        cgImage: CGImage,
        analysis: CellInkAnalysis
    ) -> CGImage? {
        guard let cropped = cgImage.cropping(to: analysis.tightRect) else { return nil }
        let srcW = cropped.width
        let srcH = cropped.height
        guard srcW > 0, srcH > 0 else { return nil }

        let scale = 4
        let upW = srcW * scale
        let upH = srcH * scale
        var upRGBA = [UInt8](repeating: 255, count: upW * upH * 4)

        let rgbSpace = CGColorSpaceCreateDeviceRGB()
        let drawOK = upRGBA.withUnsafeMutableBytes { ptr -> Bool in
            guard let base = ptr.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: upW,
                      height: upH,
                      bitsPerComponent: 8,
                      bytesPerRow: upW * 4,
                      space: rgbSpace,
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                  ) else {
                return false
            }
            ctx.setFillColor(
                red: CGFloat(analysis.bgR) / 255.0,
                green: CGFloat(analysis.bgG) / 255.0,
                blue: CGFloat(analysis.bgB) / 255.0,
                alpha: 1.0
            )
            ctx.fill(CGRect(x: 0, y: 0, width: upW, height: upH))
            ctx.interpolationQuality = .high
            ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: upW, height: upH))
            return true
        }
        guard drawOK else { return nil }

        let pad = 32
        let outW = upW + pad * 2
        let outH = upH + pad * 2
        var grayOut = [UInt8](repeating: 255, count: outW * outH)

        let bgR = analysis.bgR
        let bgG = analysis.bgG
        let bgB = analysis.bgB
        let bgY = analysis.bgY

        for sy in 0..<upH {
            let srcRow = sy * upW * 4
            let dstRow = (sy + pad) * outW + pad
            for sx in 0..<upW {
                let p = srcRow + sx * 4
                let r = Int(upRGBA[p])
                let g = Int(upRGBA[p + 1])
                let b = Int(upRGBA[p + 2])
                let y = (77 * r + 150 * g + 29 * b) >> 8
                let diff = max(max(abs(r - bgR), abs(g - bgG)), max(abs(b - bgB), bgY - y))
                let outVal: UInt8
                if diff <= 12 {
                    outVal = 255
                } else if diff >= 46 {
                    outVal = 0
                } else {
                    let t = Double(diff - 12) / 34.0
                    outVal = UInt8(max(0, min(255, Int(((1.0 - t) * 255.0).rounded()))))
                }
                grayOut[dstRow + sx] = outVal
            }
        }

        let graySpace = CGColorSpaceCreateDeviceGray()
        return grayOut.withUnsafeMutableBytes { ptr -> CGImage? in
            guard let base = ptr.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: outW,
                      height: outH,
                      bitsPerComponent: 8,
                      bytesPerRow: outW,
                      space: graySpace,
                      bitmapInfo: CGImageAlphaInfo.none.rawValue
                  ) else {
                return nil
            }
            return ctx.makeImage()
        }
    }

    private static func makeAnchorPrefixRescueCell(glyphImage: CGImage) -> CGImage? {
        let prefix = "班次 "
        let font = UIFont.systemFont(ofSize: 44, weight: .medium)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor.black
        ]
        let prefixSize = (prefix as NSString).size(withAttributes: attrs)
        let leftPad: CGFloat = 24
        let rightPad: CGFloat = 28
        let glyphW = CGFloat(glyphImage.width)
        let glyphH = CGFloat(glyphImage.height)
        let outH = max(glyphH + 16, 120)
        let outW = max(leftPad + prefixSize.width + 6 + glyphW + rightPad, 220)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: outW, height: outH), format: format)
        let rendered = renderer.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: outW, height: outH))

            let textY = (outH - prefixSize.height) * 0.5
            (prefix as NSString).draw(at: CGPoint(x: leftPad, y: textY), withAttributes: attrs)

            let glyphX = leftPad + prefixSize.width + 6
            let glyphY = (outH - glyphH) * 0.5
            UIImage(cgImage: glyphImage).draw(in: CGRect(x: glyphX, y: glyphY, width: glyphW, height: glyphH))
        }
        return rendered.cgImage
    }

    private static func stripAnchorPrefix(from raw: String) -> String {
        let trimmed = raw
            .replacingOccurrences(of: "\n", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        var result = trimmed
        for prefix in ["班次", "班吹", "班", "次"] {
            if result.hasPrefix(prefix) {
                result = String(result.dropFirst(prefix.count))
                if prefix == "班次" { break }
            }
        }
        let noise = CharacterSet(charactersIn: ":：|｜·•.,，;；-_'\"\\/ ")
            .union(.whitespacesAndNewlines)
        result = result.trimmingCharacters(in: noise)
        return result
    }

    private static func performCellTextRequest(
        on cgImage: CGImage,
        usesLanguageCorrection: Bool
    ) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = usesLanguageCorrection
        request.minimumTextHeight = 0.0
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

        let lines = sorted.compactMap { $0.topCandidates(1).first?.string }
        return normalizeCellText(lines.joined(separator: "\n"))
    }

    /// 若像素网格探测漏掉了某条极浅竖线导致表头一格同时包含两个星期或日期，则自动拆分为多列，防止后续列整体左移
    private static func splitMergedHeaderColumns(_ grid: [[String]]) -> [[String]] {
        guard !grid.isEmpty else { return grid }
        let maxCols = grid.map(\.count).max() ?? 0
        guard maxCols >= 2 else { return grid }

        let normalized = grid.map { row in
            row.count >= maxCols ? row : row + [String](repeating: "", count: maxCols - row.count)
        }
        let headerScan = min(4, normalized.count)
        var splitCounts = [Int](repeating: 1, count: maxCols)

        for col in 0..<maxCols {
            for r in 0..<headerScan {
                let cell = normalized[r][col]
                let wTokens = countWeekdayTokens(in: cell)
                let dTokens = countDateTokens(in: cell)
                let needed = max(wTokens, dTokens)
                if needed >= 2 && needed > splitCounts[col] {
                    splitCounts[col] = needed
                }
            }
        }

        guard splitCounts.contains(where: { $0 >= 2 }) else {
            return normalized
        }

        return normalized.map { row in
            var newRow: [String] = []
            for col in 0..<maxCols {
                let k = splitCounts[col]
                let cell = row[col].trimmingCharacters(in: .whitespacesAndNewlines)
                if k <= 1 {
                    newRow.append(cell)
                    continue
                }
                let wsParts = cell.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                if wsParts.count == k {
                    newRow.append(contentsOf: wsParts)
                } else {
                    let shiftParts = splitMergedShiftTokens(cell)
                    if shiftParts.count == k {
                        newRow.append(contentsOf: shiftParts)
                    } else if wsParts.count >= 2 {
                        let padded = Array(wsParts.prefix(k)) + [String](repeating: "", count: max(0, k - wsParts.count))
                        newRow.append(contentsOf: padded)
                    } else {
                        newRow.append(cell)
                        newRow.append(contentsOf: [String](repeating: "", count: k - 1))
                    }
                }
            }
            return newRow
        }
    }

    private static func countWeekdayTokens(in text: String) -> Int {
        let pattern = #"星期[一二三四五六日天]|周[一二三四五六日天]"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return 0 }
        return regex.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
    }

    private static func countDateTokens(in text: String) -> Int {
        let cleaned = text.replacingOccurrences(
            of: #"\s*([/\-\.年月日])\s*"#,
            with: "$1",
            options: .regularExpression
        )
        let fullPattern = #"\d{4}[/\-年\.]\d{1,2}[/\-月\.]\d{1,2}"#
        if let regex = try? NSRegularExpression(pattern: fullPattern) {
            let count = regex.numberOfMatches(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned))
            if count >= 2 { return count }
        }
        let shortPattern = #"(?<!\d)\d{1,2}[/\-月\.]\d{1,2}(?!\d)"#
        if let regex = try? NSRegularExpression(pattern: shortPattern) {
            return regex.numberOfMatches(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned))
        }
        return 0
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
            request.minimumTextHeight = 0.006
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
        let cal = Calendar.mondayFirst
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

            let datePairs: [(slot: Int, x: CGFloat)] = line.compactMap { box in
                guard let date = extractMonthDayDate(from: box.text, reference: .now) else { return nil }
                let weekday = cal.component(.weekday, from: date)
                let slot = (weekday - 2 + 7) % 7
                return (slot, box.midX)
            }

            if lineDaySlots.count >= 3 {
                matchedHeaderLines.append(lineIdx)
                for item in lineDaySlots {
                    daySlotXs[item.slot, default: []].append(item.x)
                }
            }
            if datePairs.count >= 3 {
                if !matchedHeaderLines.contains(lineIdx) {
                    matchedHeaderLines.append(lineIdx)
                }
                for item in datePairs {
                    daySlotXs[item.slot, default: []].append(item.x)
                }
            }
        }

        if daySlotXs.count >= 4 {
            var observedCenters: [Int: CGFloat] = [:]
            for (slot, xs) in daySlotXs {
                let sorted = xs.sorted()
                observedCenters[slot] = sorted[sorted.count / 2]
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
                if let exact = observedCenters[slot], abs(exact - (x0 + CGFloat(slot) * step)) <= step * 0.28 {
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

    /// 核心二维网格解析：支持前置序号/分组列、双行表头（星期+4位年份/月日日期）、多数表决列锚定、空单元格保留、跨年周日期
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

        // 2. 基于表头星期与日期的多数表决锁定列索引 -> 日期映射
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

    private static let orderedShiftSplitTokens: [String] = [
        "摆药-艾办+夜辅", "摆药－艾办＋夜辅",
        "正1+夜辅", "正2+夜辅", "正3+夜辅",
        "正-分处方", "正－分处方", "正一分处方", "正分处方",
        "正-做报表", "正3-点机器",
        "摆药-艾办", "摆药－艾办", "摆药一艾办", "摆药艾办",
        "加药-住院", "加药－住院", "加药一住院", "加药住院",
        "01机-住院", "01机－住院", "01机一住院", "01机住院",
        "早八点半",
        "夜辅1", "夜辅2", "夜辅",
        "计生假", "调配", "补休", "调休", "公休", "年假", "请假", "产假", "培训",
        "早班", "中班", "夜班",
        "正1", "正2", "正3", "正4",
        "中1", "中2", "中3",
        "正", "夜", "下", "休"
    ]

    private static let knownCompoundShiftCodes: Set<String> = [
        "正1+夜辅", "正2+夜辅", "正3+夜辅", "摆药-艾办+夜辅",
        "正-分处方", "正－分处方", "正一分处方", "正分处方",
        "正-做报表", "正3-点机器",
        "早八点半", "早班", "中班", "夜班",
        "摆药-艾办", "加药-住院", "01机-住院",
        "计生假", "调配", "补休", "调休", "公休", "年假", "请假", "产假", "培训",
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

        if a.hasSuffix("-") || a.hasSuffix("－") || b.hasPrefix("-") || b.hasPrefix("－")
            || a.hasSuffix("+") || a.hasSuffix("＋") || b.hasPrefix("+") || b.hasPrefix("＋") {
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
        let skip = [
            "合计", "总计", "备注", "说明", "制表", "审核", "日期", "星期",
            "班次", "人数", "统计", "签字", "盘点", "元旦", "春节", "清明",
            "五一", "端午", "中秋", "国庆", "节假", "排班表"
        ]
        return skip.contains { trimmed.contains($0) }
    }

    private static func cleanPersonName(_ raw: String) -> String {
        let noiseSet = CharacterSet(charactersIn: "|｜:：·•.,，;；、-_/'\"\\")
            .union(.whitespacesAndNewlines)
        var text = raw.trimmingCharacters(in: noiseSet)
        guard !text.isEmpty else { return "" }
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

    /// 多数表决锁定“周一”所在列索引及周一起始日期，彻底消除因单个日期/星期误识导致整周左右偏移 1 天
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

        // 综合星期与日期的 (colIdx, slot 0...6) 投票计算 mondayCol
        var votes: [Int: (total: Int, dateVotes: Int)] = [:]
        for (col, wd) in weekdayOffsetsByCol {
            let cand = col - wd
            var cur = votes[cand] ?? (0, 0)
            cur.total += 1
            votes[cand] = cur
        }
        for (col, date) in explicitDatesByCol {
            let wd = (calendar.component(.weekday, from: date) - 2 + 7) % 7
            let cand = col - wd
            var cur = votes[cand] ?? (0, 0)
            cur.total += 1
            cur.dateVotes += 1
            votes[cand] = cur
        }

        guard !votes.isEmpty else {
            return ([:], nil)
        }

        let bestMondayCol = votes.max { lhs, rhs in
            if lhs.value.total != rhs.value.total {
                return lhs.value.total < rhs.value.total
            }
            if lhs.value.dateVotes != rhs.value.dateVotes {
                return lhs.value.dateVotes < rhs.value.dateVotes
            }
            let lhsValid = lhs.key >= 0 && lhs.key <= max(0, colCount - 7)
            let rhsValid = rhs.key >= 0 && rhs.key <= max(0, colCount - 7)
            if lhsValid != rhsValid { return !lhsValid }
            return lhs.key > rhs.key
        }!.key

        // 基于与多数票一致的日期推算准确周一起始日期（取中位数避免单格错字带偏整周）
        var weekStartCandidates: [Date] = []
        for (col, date) in explicitDatesByCol {
            let wd = (calendar.component(.weekday, from: date) - 2 + 7) % 7
            if col - wd == bestMondayCol,
               let monday = calendar.date(byAdding: .day, value: -wd, to: date) {
                weekStartCandidates.append(calendar.startOfDay(for: monday))
            }
        }
        if weekStartCandidates.isEmpty {
            for (_, date) in explicitDatesByCol {
                weekStartCandidates.append(calendar.startOfMondayWeek(for: date))
            }
        }

        let resolvedWeekStart: Date
        let detectedStart: Date?
        if !weekStartCandidates.isEmpty {
            let sorted = weekStartCandidates.sorted()
            resolvedWeekStart = sorted[sorted.count / 2]
            detectedStart = resolvedWeekStart
        } else {
            resolvedWeekStart = fallbackStart
            detectedStart = nil
        }

        // 确定性映射连续 7 列 [mondayCol, mondayCol + 6]
        var mapping: [Int: Date] = [:]
        for offset in 0..<7 {
            let colIdx = bestMondayCol + offset
            guard colIdx >= 0 && colIdx < colCount else { continue }
            if let date = calendar.date(byAdding: .day, value: offset, to: resolvedWeekStart) {
                mapping[colIdx] = date
            }
        }

        return (mapping, detectedStart)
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

    /// 提取如 "2026.12.28"、"2026. 11. 30"、"2027.01.01"、"2026-12-01"、"12/7"、"12-07"、"12.7"、"12月7日" 等日期
    private static func extractMonthDayDate(from text: String, reference: Date) -> Date? {
        let cleaned = text.replacingOccurrences(
            of: #"\s*([/\-\.年月日])\s*"#,
            with: "$1",
            options: .regularExpression
        )
        let calendar = Calendar.mondayFirst

        // 1. 优先匹配含 4 位完整年份的日期（如 2026.12.28 / 2026.11.30 / 2027.01.01）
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

        // 2. 回退匹配无年份月日（严格前后非数字边界，避免把 2026.12 错配成 26.12）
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
