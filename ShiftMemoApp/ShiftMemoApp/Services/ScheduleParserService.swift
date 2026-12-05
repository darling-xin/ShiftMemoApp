import Foundation
#if canImport(UIKit)
import UIKit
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
            return "未能从排班表中解析出人员与班次，建议改用表格复制文本或调整图片清晰度。"
        }
    }
}

/// 排班表解析服务：支持苹果 Vision 图片 OCR 表格重建 + Excel/微信粘贴文本/CSV 解析
enum ScheduleParserService {

    // MARK: - 1. 图片 OCR 识别（支持周排班表截图/拍照）

    #if canImport(UIKit) && canImport(Vision)
    static func parseImage(
        _ image: UIImage,
        category: StaffCategory,
        weekStartDate: Date
    ) async throws -> (drafts: [ParsedShiftDraft], rawRecognizedTable: String) {
        guard let cgImage = image.cgImage else {
            throw ScheduleParseError.imageDecodingFailed
        }

        let boxes = try await recognizeTextBoxes(cgImage: cgImage)
        guard !boxes.isEmpty else {
            throw ScheduleParseError.noRecognizedRows
        }

        // 将 Vision 识别的坐标块按行聚类（Y 轴相近归为同一行，再按 X 轴从左到右排序）
        let rows = clusterIntoRows(boxes: boxes, rowTolerance: 0.018)
        let tableText = rows
            .map { row in row.map(\.text).joined(separator: "\t") }
            .joined(separator: "\n")

        let drafts = parseTableText(tableText, category: category, weekStartDate: weekStartDate)
        return (drafts, tableText)
    }

    private struct OCRBox {
        let text: String
        let minX: CGFloat
        let midY: CGFloat
    }

    private static func recognizeTextBoxes(cgImage: CGImage) async throws -> [OCRBox] {
        try await withCheckedThrowingContinuation { continuation in
            let request = VNRecognizeTextRequest { request, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                let observations = request.results as? [VNRecognizedTextObservation] ?? []
                let mapped: [OCRBox] = observations.compactMap { obs in
                    guard let top = obs.topCandidates(1).first else { return nil }
                    let box = obs.boundingBox
                    // Vision 坐标系原点在左下角，转换为顶部向下递增便于按阅读顺序排列
                    let topDownY = 1.0 - box.midY
                    return OCRBox(text: top.string.trimmingCharacters(in: .whitespacesAndNewlines),
                                  minX: box.minX,
                                  midY: topDownY)
                }
                continuation.resume(returning: mapped)
            }
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["zh-Hans", "en-US"]
            request.usesLanguageCorrection = true

            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do {
                try handler.perform([request])
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    private static func clusterIntoRows(boxes: [OCRBox], rowTolerance: CGFloat) -> [[OCRBox]] {
        let sorted = boxes.sorted { $0.midY < $1.midY }
        var rows: [[OCRBox]] = []

        for box in sorted {
            if var lastRow = rows.last, !lastRow.isEmpty {
                let avgY = lastRow.map(\.midY).reduce(0, +) / CGFloat(lastRow.count)
                if abs(avgY - box.midY) <= rowTolerance {
                    lastRow.append(box)
                    rows[rows.count - 1] = lastRow.sorted { $0.minX < $1.minX }
                    continue
                }
            }
            rows.append([box])
        }
        return rows
    }
    #endif

    // MARK: - 2. 文本 / CSV / 制表符排班表解析

    /// 解析从 Excel / 微信 / OCR 获得的二维排班表
    /// 支持格式示例：
    /// 姓名, 周一, 周二, 周三, 周四, 周五, 周六, 周日
    /// 张伟, 早班, 早班, 中班, 休, 夜班, 休, 早班
    static func parseTableText(
        _ text: String,
        category: StaffCategory,
        weekStartDate: Date
    ) -> [ParsedShiftDraft] {
        let calendar = Calendar.mondayFirst
        let normalizedStart = calendar.startOfMondayWeek(for: weekStartDate)

        let rawLines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard !rawLines.isEmpty else { return [] }

        // 去掉“序号”列：若某行首格为纯数字，则丢弃首格
        let tokenizedRows = rawLines.map(splitColumns).map { row -> [String] in
            if let first = row.first, !first.isEmpty, first.allSatisfy(\.isNumber), row.count > 2 {
                return Array(row.dropFirst())
            }
            if let first = row.first, first == "序号", row.count > 2 {
                return Array(row.dropFirst())
            }
            return row
        }
        var columnDates: [Int: Date] = [:]
        var dataStartIndex = 0

        // 在前 5 行中查找含星期/日期的表头行（跳过“XX科排班表”之类的标题行）
        if let headerIndex = tokenizedRows.prefix(5).firstIndex(where: isHeaderRow) {
            columnDates = resolveHeaderDates(tokenizedRows[headerIndex], fallbackStart: normalizedStart)
            dataStartIndex = headerIndex + 1
        }

        // 若未检测到表头日期，则默认第 1..7 列对应 weekStartDate 起连续 7 天
        if columnDates.isEmpty {
            for col in 1...7 {
                if let date = calendar.date(byAdding: .day, value: col - 1, to: normalizedStart) {
                    columnDates[col] = date
                }
            }
        }

        var results: [ParsedShiftDraft] = []
        for row in tokenizedRows.dropFirst(dataStartIndex) {
            guard row.count >= 2 else { continue }
            let name = row[0].trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty || isNonPersonRow(name) || isHeaderRow(row) { continue }

            // 只取 7 天（周一 ~ 周日），多余列（如“备注”“合计”）忽略
            for colIndex in 1..<min(row.count, 8) {
                let date = columnDates[colIndex]
                    ?? calendar.date(byAdding: .day, value: colIndex - 1, to: normalizedStart)
                    ?? normalizedStart
                let cellText = row[colIndex]
                let (shiftType, rawLabel) = ShiftType.parse(from: cellText)
                results.append(
                    ParsedShiftDraft(
                        date: date,
                        personName: name,
                        category: category,
                        shiftType: shiftType,
                        rawShiftLabel: rawLabel
                    )
                )
            }
        }
        return results
    }

    private static func splitColumns(_ line: String) -> [String] {
        if line.contains("\t") {
            return line.components(separatedBy: "\t").map { $0.trimmingCharacters(in: .whitespaces) }
        }
        if line.contains(",") {
            return line.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        }
        if line.contains("，") {
            return line.components(separatedBy: "，").map { $0.trimmingCharacters(in: .whitespaces) }
        }
        // 多空格分列
        return line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    private static func isHeaderRow(_ cols: [String]) -> Bool {
        let joined = cols.joined(separator: " ")
        let keywords = ["姓名", "人员", "名字", "周一", "周二", "星期", "Mon", "Tue"]
        return keywords.contains { joined.localizedCaseInsensitiveContains($0) }
    }

    private static func isNonPersonRow(_ firstCell: String) -> Bool {
        let skip = ["合计", "备注", "说明", "制表", "部门", "日期", "星期"]
        return skip.contains { firstCell.contains($0) }
    }

    private static func resolveHeaderDates(_ header: [String], fallbackStart: Date) -> [Int: Date] {
        let calendar = Calendar.mondayFirst
        var mapping: [Int: Date] = [:]
        let weekdayKeywords: [(String, Int)] = [
            ("周一", 0), ("星期一", 0), ("mon", 0),
            ("周二", 1), ("星期二", 1), ("tue", 1),
            ("周三", 2), ("星期三", 2), ("wed", 2),
            ("周四", 3), ("星期四", 3), ("thu", 3),
            ("周五", 4), ("星期五", 4), ("fri", 4),
            ("周六", 5), ("星期六", 5), ("sat", 5),
            ("周日", 6), ("周天", 6), ("星期日", 6), ("星期天", 6), ("sun", 6)
        ]

        for (idx, title) in header.enumerated() where idx > 0 {
            let lower = title.lowercased()
            if let matched = weekdayKeywords.first(where: { lower.contains($0.0) }) {
                if let date = calendar.date(byAdding: .day, value: matched.1, to: fallbackStart) {
                    mapping[idx] = date
                }
            } else if let parsedDate = extractMonthDayDate(from: title, reference: fallbackStart) {
                mapping[idx] = parsedDate
            } else if let offsetDate = calendar.date(byAdding: .day, value: idx - 1, to: fallbackStart) {
                mapping[idx] = offsetDate
            }
        }
        return mapping
    }

    /// 提取如 "12/7"、"12-07"、"12月7日" 等日期
    private static func extractMonthDayDate(from text: String, reference: Date) -> Date? {
        let pattern = #"(\d{1,2})[/\-月](\d{1,2})"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let mRange = Range(match.range(at: 1), in: text),
              let dRange = Range(match.range(at: 2), in: text),
              let month = Int(text[mRange]),
              let day = Int(text[dRange]) else {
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
