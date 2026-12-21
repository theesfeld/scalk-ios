// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

import Charts
import Foundation
import Observation
import SwiftUI

// MARK: - Parsed Parametric / Financial Table Model

/// Parsed structured `(x, f(x), ...)` or financial schedule (`amort`/`invest`) tabular data.
public struct ScalkParsedFunctionTable: Sendable, Equatable {
    public enum TableKind: String, Sendable, Equatable {
        case generic
        case amortization
        case investment
    }

    public enum SummaryAccent: String, Sendable, Equatable {
        case accent
        case ok
        case warn
        case unit
    }

    public struct SummaryMetric: Identifiable, Sendable, Equatable {
        public let id: String
        public let title: String
        public let value: String
        public let copyValue: String
        public let accent: SummaryAccent

        public init(
            id: String,
            title: String,
            value: String,
            copyValue: String,
            accent: SummaryAccent
        ) {
            self.id = id
            self.title = title
            self.value = value
            self.copyValue = copyValue
            self.accent = accent
        }
    }

    public struct StackedAreaPoint: Identifiable, Sendable {
        public let id: Int
        public let x: Double
        public let baseEnd: Double
        public let topEnd: Double
        public let overlayLine: Double?
    }

    public let headers: [String]
    public let rows: [[String]]
    public let kind: TableKind
    public let summaryMetrics: [SummaryMetric]

    public init(
        headers: [String],
        rows: [[String]],
        kind: TableKind = .generic,
        summaryMetrics: [SummaryMetric] = []
    ) {
        self.headers = headers
        self.rows = rows
        self.kind = kind
        self.summaryMetrics = summaryMetrics
    }

    public var columnCount: Int { headers.count }
    public var rowCount: Int { rows.count }

    /// RFC 4180 CSV export string (raw unformatted values).
    public var csvString: String {
        var lines: [String] = []
        lines.reserveCapacity(rows.count + 1)
        lines.append(headers.map(Self.csvEscape).joined(separator: ","))
        for row in rows {
            lines.append(row.map(Self.csvEscape).joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }

    public struct PlotSeries: Identifiable, Sendable {
        public let id: Int
        public let name: String
        public let points: [PlotPoint]
    }

    public struct PlotPoint: Identifiable, Sendable {
        public let id: Int
        public let x: Double
        public let y: Double
    }

    /// Extracts plottable `(x, y)` series using column 0 as `x` and columns `1...` as `y` series.
    public var plotSeries: [PlotSeries] {
        guard columnCount >= 2, rowCount >= 2 else { return [] }
        var result: [PlotSeries] = []
        for col in 1..<columnCount {
            var pts: [PlotPoint] = []
            pts.reserveCapacity(rowCount)
            for (rowIdx, row) in rows.enumerated() {
                guard row.count > col,
                      let x = Self.parseNumeric(row[0]), x.isFinite,
                      let y = Self.parseNumeric(row[col]), y.isFinite
                else {
                    continue
                }
                pts.append(PlotPoint(id: rowIdx, x: x, y: y))
            }
            if pts.count >= 2 {
                let name = col < headers.count ? headers[col] : "y\(col)"
                result.append(PlotSeries(id: col, name: name, points: pts))
            }
        }
        return result
    }

    /// Builds stacked payoff/growth `AreaMark` series for `amort(...)` and `invest(...)` schedules.
    public var financialStackedPoints: [StackedAreaPoint] {
        guard kind != .generic, rowCount >= 2 else { return [] }
        let lowerHeaders = headers.map { $0.lowercased() }

        switch kind {
        case .amortization:
            let princIdx = lowerHeaders.firstIndex(where: { $0.contains("princ") }) ?? 2
            let intIdx = lowerHeaders.firstIndex(where: { $0.contains("int") }) ?? 3
            let balIdx = lowerHeaders.firstIndex(where: { $0.contains("bal") }) ?? 4

            var pts: [StackedAreaPoint] = []
            pts.reserveCapacity(rowCount)
            var cumPrincipal = 0.0
            var cumInterest = 0.0

            for (idx, row) in rows.enumerated() {
                guard row.count > max(princIdx, intIdx),
                      let x = Self.parseNumeric(row[0]), x.isFinite,
                      let p = Self.parseNumeric(row[princIdx]), p.isFinite,
                      let i = Self.parseNumeric(row[intIdx]), i.isFinite
                else {
                    continue
                }
                cumPrincipal += max(0, p)
                cumInterest += max(0, i)
                let balance = row.count > balIdx ? Self.parseNumeric(row[balIdx]) : nil
                pts.append(
                    StackedAreaPoint(
                        id: idx,
                        x: x,
                        baseEnd: cumPrincipal,
                        topEnd: cumPrincipal + cumInterest,
                        overlayLine: balance
                    )
                )
            }
            return pts.count >= 2 ? pts : []

        case .investment:
            let contribIdx = lowerHeaders.firstIndex(where: { $0.contains("contrib") }) ?? 1
            let growthIdx = lowerHeaders.firstIndex(where: { $0.contains("grow") || $0.contains("gain") }) ?? 2
            let balIdx = lowerHeaders.firstIndex(where: { $0.contains("bal") || $0.contains("total") }) ?? 3

            var pts: [StackedAreaPoint] = []
            pts.reserveCapacity(rowCount)
            for (idx, row) in rows.enumerated() {
                guard row.count > max(contribIdx, growthIdx),
                      let x = Self.parseNumeric(row[0]), x.isFinite,
                      let contributed = Self.parseNumeric(row[contribIdx]), contributed.isFinite,
                      let growth = Self.parseNumeric(row[growthIdx]), growth.isFinite
                else {
                    continue
                }
                let base = max(0, contributed)
                let balance = (row.count > balIdx ? Self.parseNumeric(row[balIdx]) : nil) ?? (base + growth)
                let top = max(base, balance)
                pts.append(
                    StackedAreaPoint(
                        id: idx,
                        x: x,
                        baseEnd: base,
                        topEnd: top,
                        overlayLine: balance
                    )
                )
            }
            return pts.count >= 2 ? pts : []

        case .generic:
            return []
        }
    }

    public var isPlottable: Bool {
        !financialStackedPoints.isEmpty || !plotSeries.isEmpty
    }

    /// Detects and parses `table(...)`, `amort(...)`, and `invest(...)` results.
    public static func parse(expression: String, result: ScalkEvalResult?) -> ScalkParsedFunctionTable? {
        guard let res = result, res.ok else { return nil }

        let typeLower = res.typeName.lowercased()
        let exprTrimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let isExplicitTableType = typeLower == "table"
        let isTableExpression = exprTrimmed.hasPrefix("table(")
            || exprTrimmed.hasPrefix("(table ")
            || exprTrimmed.contains("= table(")
            || exprTrimmed.contains(" (table ")
        let isAmortExpression = exprTrimmed.hasPrefix("amort(")
            || exprTrimmed.hasPrefix("(amort ")
            || exprTrimmed.contains("= amort(")
            || exprTrimmed.contains(" (amort ")
        let isInvestExpression = exprTrimmed.hasPrefix("invest(")
            || exprTrimmed.hasPrefix("(invest ")
            || exprTrimmed.contains("= invest(")
            || exprTrimmed.contains(" (invest ")

        guard isExplicitTableType || isTableExpression || isAmortExpression || isInvestExpression else {
            return nil
        }

        let candidates: [String] = [res.primary, res.copyAscii, res.secondary ?? ""]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var rawParsed: ScalkParsedFunctionTable?

        // 1. JSON structured table payload (`{"headers":[...],"rows":[[...]]}`)
        for text in candidates where text.hasPrefix("{") && text.hasSuffix("}") {
            if let parsed = parseJSONTable(text) {
                rawParsed = parsed
                break
            }
        }

        // 2. Pipe or tab delimited multi-line table (`x | f(x)\n0 | 0\n...`)
        if rawParsed == nil {
            for text in candidates where text.contains("\n") && (text.contains("|") || text.contains("\t")) {
                if let parsed = parseDelimitedTable(text) {
                    rawParsed = parsed
                    break
                }
            }
        }

        // 3. Bracketed 2D matrix / vector-of-rows (`[[0 0] [1 1] ...]` or `[[0, 0], [1, 1]]`)
        if rawParsed == nil {
            for text in candidates where text.hasPrefix("[[") && text.hasSuffix("]") {
                if let parsed = parseBracketedRows(text) {
                    rawParsed = parsed
                    break
                }
            }
        }

        // 4. Multi-line whitespace-aligned rows when type is explicitly `table`
        if rawParsed == nil && isExplicitTableType {
            for text in candidates where text.contains("\n") {
                if let parsed = parseWhitespaceTable(text) {
                    rawParsed = parsed
                    break
                }
            }
        }

        guard let base = rawParsed else { return nil }

        let detectedKind = detectTableKind(
            isAmortExpression: isAmortExpression,
            isInvestExpression: isInvestExpression,
            headers: base.headers,
            secondary: res.secondary
        )
        let metrics = extractSummaryMetrics(
            kind: detectedKind,
            headers: base.headers,
            rows: base.rows,
            secondary: res.secondary
        )

        return ScalkParsedFunctionTable(
            headers: base.headers,
            rows: base.rows,
            kind: detectedKind,
            summaryMetrics: metrics
        )
    }

    // MARK: - Financial Schedule Detection & Summary Extraction

    private static func detectTableKind(
        isAmortExpression: Bool,
        isInvestExpression: Bool,
        headers: [String],
        secondary: String?
    ) -> TableKind {
        if isAmortExpression { return .amortization }
        if isInvestExpression { return .investment }

        let lowerHeaders = Set(headers.map { $0.lowercased() })
        if lowerHeaders.contains("principal") && lowerHeaders.contains("interest") && lowerHeaders.contains("balance") {
            return .amortization
        }
        if lowerHeaders.contains("contributed") && (lowerHeaders.contains("growth") || lowerHeaders.contains("gain")) && lowerHeaders.contains("balance") {
            return .investment
        }

        if let sec = secondary?.lowercased() {
            if sec.contains("pmt:") && sec.contains("int:") { return .amortization }
            if sec.contains("final:") && sec.contains("gain:") { return .investment }
        }

        return .generic
    }

    private static func extractSummaryMetrics(
        kind: TableKind,
        headers: [String],
        rows: [[String]],
        secondary: String?
    ) -> [SummaryMetric] {
        guard kind != .generic else { return [] }

        // Parse key: value pairs separated by `·` or `|` in `res.secondary`
        var parsedPairs: [(key: String, value: String)] = []
        if let sec = secondary, !sec.isEmpty {
            let parts = sec
                .components(separatedBy: "·")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            for part in parts {
                if let colon = part.firstIndex(of: ":") {
                    let k = String(part[..<colon]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let v = String(part[part.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !k.isEmpty, !v.isEmpty {
                        parsedPairs.append((k, v))
                    }
                }
            }
        }

        func valueForKey(matching prefixes: [String]) -> String? {
            for pair in parsedPairs {
                let lower = pair.key.lowercased()
                if prefixes.contains(where: { lower.hasPrefix($0) }) {
                    return pair.value
                }
            }
            return nil
        }

        let lowerHeaders = headers.map { $0.lowercased() }

        switch kind {
        case .amortization:
            var metrics: [SummaryMetric] = []

            let pmtValue: String? = valueForKey(matching: ["pmt", "payment", "monthly"]) ?? {
                let idx = lowerHeaders.firstIndex(where: { $0.contains("pay") || $0.contains("pmt") }) ?? 1
                return rows.first.flatMap { $0.count > idx ? $0[idx] : nil }
            }()
            if let pmt = pmtValue {
                metrics.append(
                    SummaryMetric(
                        id: "amort-pmt",
                        title: "Monthly Payment",
                        value: pmt,
                        copyValue: firstNumericToken(in: pmt) ?? pmt,
                        accent: .accent
                    )
                )
            }

            let intValue: String? = valueForKey(matching: ["int", "interest"]) ?? {
                let idx = lowerHeaders.firstIndex(where: { $0.contains("int") }) ?? 3
                let sum = rows.compactMap { $0.count > idx ? parseNumeric($0[idx]) : nil }.reduce(0, +)
                return sum > 0 ? String(format: "%.2f", sum) : nil
            }()
            if let totalInt = intValue {
                metrics.append(
                    SummaryMetric(
                        id: "amort-int",
                        title: "Total Interest",
                        value: totalInt,
                        copyValue: firstNumericToken(in: totalInt) ?? totalInt,
                        accent: .warn
                    )
                )
            }

            if let saved = valueForKey(matching: ["saved", "saving"]) {
                metrics.append(
                    SummaryMetric(
                        id: "amort-saved",
                        title: "Saved",
                        value: saved,
                        copyValue: firstNumericToken(in: saved) ?? saved,
                        accent: .ok
                    )
                )
            }

            return metrics

        case .investment:
            var metrics: [SummaryMetric] = []

            let finalValue: String? = valueForKey(matching: ["final", "balance"]) ?? {
                let idx = lowerHeaders.firstIndex(where: { $0.contains("bal") }) ?? 3
                return rows.last.flatMap { $0.count > idx ? $0[idx] : nil }
            }()
            if let finalBal = finalValue {
                metrics.append(
                    SummaryMetric(
                        id: "invest-final",
                        title: "Final Balance",
                        value: finalBal,
                        copyValue: firstNumericToken(in: finalBal) ?? finalBal,
                        accent: .ok
                    )
                )
            }

            let gainValue: String? = valueForKey(matching: ["gain", "growth"]) ?? {
                let idx = lowerHeaders.firstIndex(where: { $0.contains("grow") || $0.contains("gain") }) ?? 2
                return rows.last.flatMap { $0.count > idx ? $0[idx] : nil }
            }()
            if let gain = gainValue {
                metrics.append(
                    SummaryMetric(
                        id: "invest-gain",
                        title: "Total Gain",
                        value: gain,
                        copyValue: firstNumericToken(in: gain) ?? gain,
                        accent: .accent
                    )
                )
            }

            if let contribIdx = lowerHeaders.firstIndex(where: { $0.contains("contrib") }),
               let lastContrib = rows.last.flatMap({ $0.count > contribIdx ? $0[contribIdx] : nil }),
               !lastContrib.isEmpty {
                metrics.append(
                    SummaryMetric(
                        id: "invest-contrib",
                        title: "Contributed",
                        value: lastContrib,
                        copyValue: firstNumericToken(in: lastContrib) ?? lastContrib,
                        accent: .unit
                    )
                )
            }

            return metrics

        case .generic:
            return []
        }
    }

    private static func firstNumericToken(in raw: String) -> String? {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = cleaned.split(whereSeparator: { $0.isWhitespace }).first else { return nil }
        let token = String(first).replacingOccurrences(of: "+", with: "")
        return parseNumeric(token) != nil ? token : nil
    }

    // MARK: - Parsers

    private static func parseJSONTable(_ raw: String) -> ScalkParsedFunctionTable? {
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawRows = obj["rows"] as? [[Any]],
              !rawRows.isEmpty
        else {
            return nil
        }

        let rows: [[String]] = rawRows.map { row in
            row.map(stringifyJSONCell)
        }
        let colCount = rows.map(\.count).max() ?? 0
        guard colCount >= 2 else { return nil }

        let headers: [String]
        if let rawHeaders = obj["headers"] as? [Any], rawHeaders.count == colCount {
            headers = rawHeaders.map(stringifyJSONCell)
        } else {
            headers = defaultHeaders(columnCount: colCount)
        }

        let normalized = normalizeRows(rows, columnCount: colCount)
        guard !normalized.isEmpty else { return nil }
        return ScalkParsedFunctionTable(headers: headers, rows: normalized)
    }

    private static func stringifyJSONCell(_ cell: Any) -> String {
        if let s = cell as? String { return s }
        if let n = cell as? NSNumber { return n.stringValue }
        return String(describing: cell)
    }

    private static func parseDelimitedTable(_ raw: String) -> ScalkParsedFunctionTable? {
        let delimiter: Character = raw.contains("|") ? "|" : "\t"
        let lines = raw
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var parsedRows: [[String]] = []
        for line in lines {
            // Skip Markdown / ASCII rule rows (`---+---`, `|---|---|`)
            let stripped = line.replacingOccurrences(of: "|", with: "")
                .replacingOccurrences(of: "-", with: "")
                .replacingOccurrences(of: ":", with: "")
                .replacingOccurrences(of: "+", with: "")
                .replacingOccurrences(of: "─", with: "")
                .trimmingCharacters(in: .whitespaces)
            if stripped.isEmpty { continue }

            var trimmedLine = line
            if delimiter == "|" {
                if trimmedLine.hasPrefix("|") { trimmedLine.removeFirst() }
                if trimmedLine.hasSuffix("|") { trimmedLine.removeLast() }
            }
            let cells = trimmedLine
                .split(separator: delimiter, omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            if cells.count >= 2 {
                parsedRows.append(cells)
            }
        }

        guard parsedRows.count >= 2 else { return nil }
        return buildTable(from: parsedRows)
    }

    private static func parseBracketedRows(_ raw: String) -> ScalkParsedFunctionTable? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("["), trimmed.hasSuffix("]") else { return nil }
        let inner = String(trimmed.dropFirst().dropLast())

        var rawRows: [[String]] = []
        var depth = 0
        var current = ""
        var inString = false
        var escaped = false

        for ch in inner {
            if escaped {
                if depth > 0 { current.append(ch) }
                escaped = false
                continue
            }
            if ch == "\\" && inString {
                if depth > 0 { current.append(ch) }
                escaped = true
                continue
            }
            if ch == "\"" {
                inString.toggle()
                if depth > 0 { current.append(ch) }
                continue
            }
            if !inString {
                if ch == "[" {
                    if depth == 0 {
                        current = ""
                    } else {
                        current.append(ch)
                    }
                    depth += 1
                    continue
                } else if ch == "]" {
                    depth -= 1
                    if depth == 0 {
                        let cells = splitRowCells(current)
                        if cells.count >= 2 {
                            rawRows.append(cells)
                        }
                        current = ""
                        if rawRows.count >= 512 { break }
                        continue
                    } else if depth > 0 {
                        current.append(ch)
                        continue
                    }
                }
            }
            if depth > 0 {
                current.append(ch)
            }
        }

        guard !rawRows.isEmpty else { return nil }
        return buildTable(from: rawRows)
    }

    private static func parseWhitespaceTable(_ raw: String) -> ScalkParsedFunctionTable? {
        let lines = raw
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var rows: [[String]] = []
        for line in lines {
            if line.allSatisfy({ $0 == "-" || $0 == "─" || $0 == " " || $0 == "=" }) { continue }
            let cells = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            if cells.count >= 2 {
                rows.append(cells)
            }
        }
        guard rows.count >= 2 else { return nil }
        return buildTable(from: rows)
    }

    private static func splitRowCells(_ rowBody: String) -> [String] {
        // Respect quoted strings, commas, and whitespace separators
        var cells: [String] = []
        var current = ""
        var inQuotes = false
        var parenDepth = 0

        let usesCommas = rowBody.contains(",")

        for ch in rowBody {
            if ch == "\"" {
                inQuotes.toggle()
                continue
            }
            if !inQuotes {
                if ch == "(" || ch == "[" { parenDepth += 1 }
                else if ch == ")" || ch == "]" { parenDepth = max(0, parenDepth - 1) }

                let isSeparator = parenDepth == 0 && (usesCommas ? (ch == ",") : ch.isWhitespace)
                if isSeparator {
                    let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        cells.append(trimmed)
                    }
                    current = ""
                    continue
                }
            }
            current.append(ch)
        }

        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty {
            cells.append(tail)
        }
        return cells
    }

    private static func buildTable(from rawRows: [[String]]) -> ScalkParsedFunctionTable? {
        guard !rawRows.isEmpty else { return nil }
        let colCount = rawRows.map(\.count).max() ?? 0
        guard colCount >= 2 else { return nil }

        let firstRowIsHeader: Bool = {
            guard rawRows.count >= 2 else { return false }
            let first = rawRows[0]
            return first.allSatisfy { parseNumeric($0) == nil }
        }()

        let headers: [String]
        let dataRows: [[String]]
        if firstRowIsHeader {
            headers = normalizeRow(rawRows[0], columnCount: colCount)
            dataRows = normalizeRows(Array(rawRows.dropFirst()), columnCount: colCount)
        } else {
            headers = defaultHeaders(columnCount: colCount)
            dataRows = normalizeRows(rawRows, columnCount: colCount)
        }

        guard !dataRows.isEmpty else { return nil }
        return ScalkParsedFunctionTable(headers: headers, rows: dataRows)
    }

    private static func defaultHeaders(columnCount: Int) -> [String] {
        if columnCount == 2 {
            return ["x", "f(x)"]
        }
        var result = ["x"]
        for i in 1..<columnCount {
            result.append("f\(i)(x)")
        }
        return result
    }

    private static func normalizeRow(_ row: [String], columnCount: Int) -> [String] {
        if row.count == columnCount { return row }
        if row.count > columnCount { return Array(row.prefix(columnCount)) }
        return row + Array(repeating: "", count: columnCount - row.count)
    }

    private static func normalizeRows(_ rows: [[String]], columnCount: Int) -> [[String]] {
        rows.map { normalizeRow($0, columnCount: columnCount) }
    }

    private static func csvEscape(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }

    public static func parseNumeric(_ raw: String) -> Double? {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "$", with: "")
        guard !cleaned.isEmpty else { return nil }
        if let d = Double(cleaned), d.isFinite {
            return d
        }
        // Leading numeric token before unit (e.g. `12.5 kW`)
        if let first = cleaned.split(whereSeparator: { $0.isWhitespace }).first {
            let head = String(first)
            if let d = Double(head), d.isFinite {
                return d
            }
            if let slash = head.firstIndex(of: "/"),
               head.firstIndex(of: "/") == head.lastIndex(of: "/") {
                let numStr = String(head[..<slash])
                let denStr = String(head[head.index(after: slash)...])
                if let num = Double(numStr), let den = Double(denStr), den != 0 {
                    let ratio = num / den
                    return ratio.isFinite ? ratio : nil
                }
            }
        }
        return nil
    }
}

// MARK: - Cached Plot Series & Isolated Trace State

private struct CachedTablePlotData: Sendable {
    let financialStackedPoints: [ScalkParsedFunctionTable.StackedAreaPoint]
    let plotSeries: [ScalkParsedFunctionTable.PlotSeries]
    let isPlottable: Bool

    let stackedXLo: Double
    let stackedXHi: Double
    let stackedYHi: Double

    let genericXLo: Double
    let genericXHi: Double
    let genericYRawLo: Double
    let genericYRawHi: Double
    let genericYLo: Double
    let genericYHi: Double

    static func build(from table: ScalkParsedFunctionTable) -> CachedTablePlotData {
        let stacked: [ScalkParsedFunctionTable.StackedAreaPoint] =
            table.kind != .generic ? table.financialStackedPoints : []
        let series: [ScalkParsedFunctionTable.PlotSeries] =
            stacked.isEmpty ? table.plotSeries : []
        let plottable = !stacked.isEmpty || !series.isEmpty

        let stackedXLo: Double
        let stackedXHi: Double
        let stackedYHi: Double
        if !stacked.isEmpty {
            let xLo = stacked.map(\.x).min() ?? 0
            let xHi = max(xLo + 1e-6, stacked.map(\.x).max() ?? 1)
            let yMax = max(
                stacked.map(\.topEnd).max() ?? 1,
                stacked.compactMap(\.overlayLine).max() ?? 1
            )
            stackedXLo = xLo
            stackedXHi = xHi
            stackedYHi = yMax <= 0 ? 1.0 : yMax * 1.12
        } else {
            stackedXLo = 0
            stackedXHi = 1
            stackedYHi = 1
        }

        let genericXLo: Double
        let genericXHi: Double
        let genericYRawLo: Double
        let genericYRawHi: Double
        let genericYLo: Double
        let genericYHi: Double
        if !series.isEmpty {
            var xMin = Double.greatestFiniteMagnitude
            var xMax = -Double.greatestFiniteMagnitude
            var yMin = Double.greatestFiniteMagnitude
            var yMax = -Double.greatestFiniteMagnitude
            for s in series {
                for pt in s.points {
                    if pt.x < xMin { xMin = pt.x }
                    if pt.x > xMax { xMax = pt.x }
                    if pt.y < yMin { yMin = pt.y }
                    if pt.y > yMax { yMax = pt.y }
                }
            }
            genericXLo = xMin.isFinite ? xMin : 0
            genericXHi = max(genericXLo + 1e-6, xMax.isFinite ? xMax : 1)
            genericYRawLo = yMin.isFinite ? yMin : 0
            genericYRawHi = yMax.isFinite ? yMax : 1
            let yPad = abs(genericYRawHi - genericYRawLo) < 1e-9
                ? max(1.0, abs(genericYRawLo) * 0.2)
                : (genericYRawHi - genericYRawLo) * 0.14
            genericYLo = genericYRawLo - yPad
            genericYHi = genericYRawHi + yPad
        } else {
            genericXLo = 0
            genericXHi = 1
            genericYRawLo = 0
            genericYRawHi = 1
            genericYLo = 0
            genericYHi = 1
        }

        return CachedTablePlotData(
            financialStackedPoints: stacked,
            plotSeries: series,
            isPlottable: plottable,
            stackedXLo: stackedXLo,
            stackedXHi: stackedXHi,
            stackedYHi: stackedYHi,
            genericXLo: genericXLo,
            genericXHi: genericXHi,
            genericYRawLo: genericYRawLo,
            genericYRawHi: genericYRawHi,
            genericYLo: genericYLo,
            genericYHi: genericYHi
        )
    }
}

/// Isolated `@Observable` trace state so 120Hz scrubbing only invalidates the tiny readout header
/// and `.chartOverlay` trace line — never `FunctionTableCardView`, `tableGridBody`, or the Chart marks.
@Observable
@MainActor
private final class TablePlotTraceState {
    var tracedIndex: Int?
}

// MARK: - Parametric & Financial Schedule Table Card View

/// Scrollable monospaced table card rendered inside `TapeRowCardView` for `table(...)`,
/// `amort(...)`, and `invest(...)` results, featuring headline financial summary pills,
/// tap-to-copy cells, 1-tap CSV export, and an inline toggleable Swift Charts plot.
public struct FunctionTableCardView: View {
    let table: ScalkParsedFunctionTable
    let palette: ScalkPalette
    let fontChoice: ScalkFontChoice
    let thousandsSeparator: ScalkThousandsSeparator
    let haptics: HapticsEngine
    let onCopyValue: @MainActor (String, String) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @ScaledMetric(relativeTo: .caption) private var estimatedRowHeight: CGFloat = 34
    @ScaledMetric(relativeTo: .body) private var maxTableHeight: CGFloat = 240

    @State private var showPlot = false
    @State private var cachedPlotData: CachedTablePlotData

    public init(
        table: ScalkParsedFunctionTable,
        palette: ScalkPalette,
        fontChoice: ScalkFontChoice,
        thousandsSeparator: ScalkThousandsSeparator,
        haptics: HapticsEngine,
        onCopyValue: @escaping @MainActor (String, String) -> Void
    ) {
        self.table = table
        self.palette = palette
        self.fontChoice = fontChoice
        self.thousandsSeparator = thousandsSeparator
        self.haptics = haptics
        self.onCopyValue = onCopyValue
        self._cachedPlotData = State(initialValue: CachedTablePlotData.build(from: table))
    }

    private var isHighContrastActive: Bool {
        palette.isHighContrast || colorSchemeContrast == .increased
    }

    private var seriesPalette: [Color] {
        [palette.accent, palette.ok, palette.tokKeyword, palette.warn, palette.tokUnit]
    }

    private var cardBadgeTitle: String {
        switch table.kind {
        case .amortization:
            return "Amortization · \(table.rowCount) mo"
        case .investment:
            return "Growth · \(table.rowCount) yr"
        case .generic:
            return "\(table.rowCount)×\(table.columnCount) table"
        }
    }

    private var cardBadgeIcon: String {
        switch table.kind {
        case .amortization: return "house.fill"
        case .investment: return "chart.line.uptrend.xyaxis"
        case .generic: return "tablecells"
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            headerBar

            if !table.summaryMetrics.isEmpty {
                headlineSummaryPillsRow
            }

            if showPlot && cachedPlotData.isPlottable {
                FunctionTablePlotView(
                    table: table,
                    plotData: cachedPlotData,
                    palette: palette,
                    fontChoice: fontChoice,
                    isHighContrastActive: isHighContrastActive,
                    seriesPalette: seriesPalette
                )
                .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
            }

            tableGridBody
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(palette.bgCanvas.opacity(palette.isDark ? 0.72 : 0.92))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    isHighContrastActive ? palette.borderControl : palette.borderSubtle.opacity(0.75),
                    lineWidth: isHighContrastActive ? 1.6 : 1
                )
        )
        .onChange(of: table) { _, newTable in
            cachedPlotData = CachedTablePlotData.build(from: newTable)
        }
    }

    // MARK: - Header Bar

    private var headerBar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: cardBadgeIcon)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.accent)
                Text(cardBadgeTitle)
                    .scalkMonoFont(fontChoice, size: 10.5, weight: .semibold, relativeTo: .caption2)
                    .foregroundStyle(palette.fgMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            Spacer(minLength: 4)

            if cachedPlotData.isPlottable {
                Button {
                    haptics.utilityTap()
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.24)) {
                        showPlot.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: table.kind == .generic ? "chart.xyaxis.line" : "chart.line.uptrend.xyaxis")
                            .font(.caption2.weight(.semibold))
                        Text(showPlot ? "Hide Plot" : "Plot")
                            .font(.caption2.weight(.bold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(
                        showPlot
                            ? (palette.isDark ? palette.bgCanvas : Color.white)
                            : palette.accent
                    )
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(
                        Capsule().fill(showPlot ? palette.accent : palette.bgSurface)
                    )
                    .overlay(
                        Capsule().strokeBorder(
                            isHighContrastActive ? palette.borderControl : palette.accent.opacity(0.45),
                            lineWidth: isHighContrastActive ? 1.5 : 1
                        )
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showPlot ? "Hide table plot" : "Plot schedule values")
            }

            Button {
                haptics.evalSuccess()
                onCopyValue(table.csvString, "Copied CSV (\(table.rowCount) rows)")
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "doc.on.doc")
                        .font(.caption2.weight(.semibold))
                    Text("Copy CSV")
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(palette.fgPrimary)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Capsule().fill(palette.bgSurface))
                .overlay(
                    Capsule().strokeBorder(
                        isHighContrastActive ? palette.borderControl : palette.borderSubtle,
                        lineWidth: isHighContrastActive ? 1.5 : 1
                    )
                )
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Copy table as CSV")
        }
    }

    // MARK: - Headline Summary Pills (`amort` / `invest`)

    private var headlineSummaryPillsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(table.summaryMetrics) { metric in
                    let tint = color(for: metric.accent)
                    let formattedVal = ScalkNumberDisplayFormatter.format(
                        metric.value,
                        style: thousandsSeparator
                    )
                    Button {
                        haptics.evalSuccess()
                        onCopyValue(metric.copyValue, "Copied \(metric.title): \(formattedVal)")
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(metric.title.uppercased())
                                .scalkMonoFont(fontChoice, size: 9, weight: .bold, relativeTo: .caption2)
                                .foregroundStyle(palette.fgMuted.opacity(isHighContrastActive ? 0.95 : 0.8))
                                .lineLimit(1)
                            Text(formattedVal)
                                .scalkMonoFont(fontChoice, size: 12.5, weight: .bold, relativeTo: .caption)
                                .monospacedDigit()
                                .foregroundStyle(tint)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(palette.bgSurface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(
                                    isHighContrastActive ? palette.borderControl : tint.opacity(0.45),
                                    lineWidth: isHighContrastActive ? 1.5 : 1
                                )
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(metric.title) \(formattedVal), tap to copy")
                }
            }
        }
    }

    private func color(for accent: ScalkParsedFunctionTable.SummaryAccent) -> Color {
        switch accent {
        case .accent: palette.accent
        case .ok: palette.ok
        case .warn: palette.warn
        case .unit: palette.tokUnit
        }
    }

    // MARK: - Scrollable Monospaced Grid

    @ViewBuilder
    private var tableGridBody: some View {
        let needsHorizontalScroll = table.columnCount > 3
        let minColWidth: CGFloat = needsHorizontalScroll ? 92 : 0
        let computedHeight = min(maxTableHeight, CGFloat(table.rowCount) * estimatedRowHeight + 8)

        let gridContent = VStack(spacing: 0) {
            // Column header row
            HStack(spacing: 0) {
                ForEach(Array(table.headers.enumerated()), id: \.offset) { colIdx, header in
                    Text(header)
                        .scalkMonoFont(fontChoice, size: 11, weight: .bold, relativeTo: .caption2)
                        .foregroundStyle(colIdx == 0 ? palette.accent : palette.ok)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(
                            minWidth: minColWidth,
                            maxWidth: .infinity,
                            alignment: colIdx == 0 ? .leading : .trailing
                        )
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .accessibilityAddTraits(.isHeader)
                }
            }
            .background(palette.bgSurface.opacity(0.95))

            Rectangle()
                .fill(isHighContrastActive ? palette.borderControl : palette.borderSubtle.opacity(0.75))
                .frame(height: isHighContrastActive ? 1.4 : 1)

            // Scrollable data rows
            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(spacing: 0) {
                    ForEach(Array(table.rows.enumerated()), id: \.offset) { rowIdx, row in
                        HStack(spacing: 0) {
                            ForEach(Array(row.enumerated()), id: \.offset) { colIdx, cell in
                                let displayCell = ScalkNumberDisplayFormatter.format(
                                    cell,
                                    style: thousandsSeparator
                                )
                                Button {
                                    haptics.evalSuccess()
                                    onCopyValue(cell, "Copied \(cell)")
                                } label: {
                                    Text(displayCell)
                                        .scalkMonoFont(
                                            fontChoice,
                                            size: 12,
                                            weight: colIdx == 0 ? .medium : .semibold,
                                            relativeTo: .caption
                                        )
                                        .monospacedDigit()
                                        .foregroundStyle(colIdx == 0 ? palette.fgMuted : palette.fgPrimary)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                        .frame(
                                            minWidth: minColWidth,
                                            maxWidth: .infinity,
                                            alignment: colIdx == 0 ? .leading : .trailing
                                        )
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 6)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(colIdx < table.headers.count ? table.headers[colIdx] : "col \(colIdx)") \(cell), tap to copy")
                            }
                        }
                        .background(rowIdx.isMultiple(of: 2) ? Color.clear : palette.bgSurface.opacity(0.42))
                    }
                }
            }
            .frame(maxHeight: computedHeight)
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    isHighContrastActive ? palette.borderControl : palette.borderSubtle.opacity(0.65),
                    lineWidth: isHighContrastActive ? 1.5 : 0.9
                )
        )

        if needsHorizontalScroll {
            ScrollView(.horizontal, showsIndicators: true) {
                gridContent
            }
        } else {
            gridContent
        }
    }

    fileprivate static func compactNumber(_ value: Double) -> String {
        if abs(value) < 1e-12 { return "0" }
        if abs(value.rounded() - value) < 1e-6 && abs(value) < 1e5 {
            return String(format: "%.0f", value)
        }
        return String(format: "%.4g", value)
    }
}

// MARK: - Isolated Table Plot Child View (Snapped Index + Overlay Trace Line)

private struct FunctionTablePlotView: View {
    let table: ScalkParsedFunctionTable
    let plotData: CachedTablePlotData
    let palette: ScalkPalette
    let fontChoice: ScalkFontChoice
    let isHighContrastActive: Bool
    let seriesPalette: [Color]

    @State private var traceState = TablePlotTraceState()

    var body: some View {
        Group {
            if !plotData.financialStackedPoints.isEmpty && table.kind != .generic {
                financialStackedPlotView(points: plotData.financialStackedPoints)
            } else {
                genericLinePlotView(seriesList: plotData.plotSeries)
            }
        }
        .onChange(of: table) { _, _ in
            traceState.tracedIndex = nil
        }
    }

    private func financialStackedPlotView(points: [ScalkParsedFunctionTable.StackedAreaPoint]) -> some View {
        let isAmort = table.kind == .amortization
        let baseName = isAmort ? "Principal Paid" : "Contributed"
        let topName = isAmort ? "Interest Paid" : "Growth"
        let baseColor = isAmort ? palette.ok : palette.accent
        let topColor = isAmort ? palette.warn : palette.ok
        let xUnitLabel = table.headers.first ?? (isAmort ? "Mo" : "Yr")

        let accessibilitySummary: String = {
            if let last = points.last {
                if isAmort {
                    return "Stacked loan payoff area chart across \(points.count) periods. Cumulative principal \(FunctionTableCardView.compactNumber(last.baseEnd)), cumulative interest \(FunctionTableCardView.compactNumber(max(0, last.topEnd - last.baseEnd)))."
                } else {
                    return "Stacked investment growth area chart across \(points.count) periods. Contributed \(FunctionTableCardView.compactNumber(last.baseEnd)), final balance \(FunctionTableCardView.compactNumber(last.topEnd))."
                }
            }
            return "Stacked financial schedule area chart"
        }()

        return VStack(alignment: .leading, spacing: 6) {
            FinancialPlotHeaderView(
                points: points,
                isAmort: isAmort,
                xUnitLabel: xUnitLabel,
                baseName: baseName,
                topName: topName,
                baseColor: baseColor,
                topColor: topColor,
                palette: palette,
                fontChoice: fontChoice,
                traceState: traceState
            )

            Chart {
                // Layer 1 (Bottom stacked area): Principal Paid (amort) or Contributed (invest)
                ForEach(points) { pt in
                    AreaMark(
                        x: .value(xUnitLabel, pt.x),
                        yStart: .value("BaseStart", 0.0),
                        yEnd: .value(baseName, pt.baseEnd),
                        series: .value("Layer", baseName)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [baseColor.opacity(0.45), baseColor.opacity(0.14)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                }

                // Layer 2 (Top stacked area): Cumulative Interest (amort) or Compound Growth (invest)
                ForEach(points) { pt in
                    AreaMark(
                        x: .value(xUnitLabel, pt.x),
                        yStart: .value("TopStart", pt.baseEnd),
                        yEnd: .value(topName, pt.topEnd),
                        series: .value("Layer", topName)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [topColor.opacity(0.5), topColor.opacity(0.18)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                }

                // Crisp top contour line
                ForEach(points) { pt in
                    LineMark(
                        x: .value(xUnitLabel, pt.x),
                        y: .value("Total", pt.topEnd),
                        series: .value("Outline", "Total")
                    )
                    .foregroundStyle(topColor)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }

                // Declining Remaining Balance curve for amortization
                if isAmort {
                    ForEach(points) { pt in
                        if let bal = pt.overlayLine {
                            LineMark(
                                x: .value(xUnitLabel, pt.x),
                                y: .value("Balance", bal),
                                series: .value("Outline", "Balance")
                            )
                            .foregroundStyle(palette.accent)
                            .lineStyle(StrokeStyle(lineWidth: 2, dash: [4, 3]))
                        }
                    }
                }
            }
            .chartXScale(domain: plotData.stackedXLo...plotData.stackedXHi)
            .chartYScale(domain: 0...plotData.stackedYHi)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        .foregroundStyle(palette.borderSubtle.opacity(0.6))
                    AxisValueLabel {
                        if let d = value.as(Double.self) {
                            Text(FunctionTableCardView.compactNumber(d))
                                .scalkMonoFont(fontChoice, size: 9.5, weight: .regular, relativeTo: .caption2)
                                .foregroundStyle(palette.fgMuted)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        .foregroundStyle(palette.borderSubtle.opacity(0.6))
                    AxisValueLabel {
                        if let d = value.as(Double.self) {
                            Text(FunctionTableCardView.compactNumber(d))
                                .scalkMonoFont(fontChoice, size: 9.5, weight: .regular, relativeTo: .caption2)
                                .foregroundStyle(palette.fgMuted)
                        }
                    }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    ZStack {
                        Rectangle()
                            .fill(Color.clear)
                            .contentShape(Rectangle())
                            .highPriorityGesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { value in
                                        guard !points.isEmpty, let plotFrame = proxy.plotFrame else { return }
                                        let frame = geo[plotFrame]
                                        let localX = min(max(0, value.location.x - frame.origin.x), frame.width)
                                        if let val: Double = proxy.value(atX: localX),
                                           let nearestIdx = Self.nearestStackedIndex(in: points, to: val),
                                           traceState.tracedIndex != nearestIdx {
                                            traceState.tracedIndex = nearestIdx
                                        }
                                    }
                            )

                        if let plotFrame = proxy.plotFrame {
                            TablePlotTraceLineOverlayView(
                                proxy: proxy,
                                plotRect: geo[plotFrame],
                                traceState: traceState,
                                lineColor: palette.fgMuted.opacity(0.75),
                                xValueForIndex: { idx in
                                    points.indices.contains(idx) ? points[idx].x : nil
                                }
                            )
                        }
                    }
                }
            }
            .frame(height: 156)
            .padding(6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(palette.bgSurface.opacity(0.65))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isHighContrastActive ? palette.borderControl : palette.borderSubtle.opacity(0.5),
                        lineWidth: isHighContrastActive ? 1.4 : 0.8
                    )
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilitySummary)
        }
    }

    private func genericLinePlotView(seriesList: [ScalkParsedFunctionTable.PlotSeries]) -> some View {
        let seriesNames = seriesList.map(\.name).joined(separator: ", ")
        let accessibilitySummary = "Line chart of \(seriesNames) over \(table.rowCount) rows, \(table.headers.first ?? "x") from \(FunctionTableCardView.compactNumber(plotData.genericXLo)) to \(FunctionTableCardView.compactNumber(plotData.genericXHi)), values from \(FunctionTableCardView.compactNumber(plotData.genericYRawLo)) to \(FunctionTableCardView.compactNumber(plotData.genericYRawHi))."
        let firstSeriesPoints = seriesList.first?.points ?? []

        return VStack(alignment: .leading, spacing: 4) {
            GenericPlotHeaderView(
                seriesList: seriesList,
                xHeader: table.headers.first ?? "x",
                palette: palette,
                fontChoice: fontChoice,
                seriesPalette: seriesPalette,
                traceState: traceState
            )

            Chart {
                if plotData.genericYLo <= 0 && plotData.genericYHi >= 0 {
                    RuleMark(y: .value("Zero", 0.0))
                        .foregroundStyle(palette.borderControl.opacity(0.55))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                }

                ForEach(Array(seriesList.enumerated()), id: \.element.id) { idx, series in
                    let color = seriesPalette[idx % seriesPalette.count]
                    ForEach(series.points) { pt in
                        LineMark(
                            x: .value("x", pt.x),
                            y: .value(series.name, pt.y),
                            series: .value("Series", series.name)
                        )
                        .foregroundStyle(color)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

                        if series.points.count <= 40 {
                            PointMark(
                                x: .value("x", pt.x),
                                y: .value(series.name, pt.y)
                            )
                            .foregroundStyle(color)
                            .symbolSize(24)
                        }
                    }
                }
            }
            .chartXScale(domain: plotData.genericXLo...plotData.genericXHi)
            .chartYScale(domain: plotData.genericYLo...plotData.genericYHi)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        .foregroundStyle(palette.borderSubtle.opacity(0.6))
                    AxisValueLabel {
                        if let d = value.as(Double.self) {
                            Text(FunctionTableCardView.compactNumber(d))
                                .scalkMonoFont(fontChoice, size: 9.5, weight: .regular, relativeTo: .caption2)
                                .foregroundStyle(palette.fgMuted)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        .foregroundStyle(palette.borderSubtle.opacity(0.6))
                    AxisValueLabel {
                        if let d = value.as(Double.self) {
                            Text(FunctionTableCardView.compactNumber(d))
                                .scalkMonoFont(fontChoice, size: 9.5, weight: .regular, relativeTo: .caption2)
                                .foregroundStyle(palette.fgMuted)
                        }
                    }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    ZStack {
                        Rectangle()
                            .fill(Color.clear)
                            .contentShape(Rectangle())
                            .highPriorityGesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { value in
                                        guard !firstSeriesPoints.isEmpty, let plotFrame = proxy.plotFrame else { return }
                                        let frame = geo[plotFrame]
                                        let localX = min(max(0, value.location.x - frame.origin.x), frame.width)
                                        if let val: Double = proxy.value(atX: localX),
                                           let nearestIdx = Self.nearestPlotPointIndex(in: firstSeriesPoints, to: val),
                                           traceState.tracedIndex != nearestIdx {
                                            traceState.tracedIndex = nearestIdx
                                        }
                                    }
                            )

                        if let plotFrame = proxy.plotFrame {
                            TablePlotTraceLineOverlayView(
                                proxy: proxy,
                                plotRect: geo[plotFrame],
                                traceState: traceState,
                                lineColor: palette.fgMuted.opacity(0.65),
                                xValueForIndex: { idx in
                                    firstSeriesPoints.indices.contains(idx) ? firstSeriesPoints[idx].x : nil
                                }
                            )
                        }
                    }
                }
            }
            .frame(height: 144)
            .padding(6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(palette.bgSurface.opacity(0.65))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isHighContrastActive ? palette.borderControl : palette.borderSubtle.opacity(0.5),
                        lineWidth: isHighContrastActive ? 1.4 : 0.8
                    )
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilitySummary)
        }
    }

    private static func nearestStackedIndex(
        in points: [ScalkParsedFunctionTable.StackedAreaPoint],
        to targetX: Double
    ) -> Int? {
        guard !points.isEmpty else { return nil }
        var bestIdx = 0
        var bestDist = abs(points[0].x - targetX)
        for i in 1..<points.count {
            let d = abs(points[i].x - targetX)
            if d < bestDist {
                bestDist = d
                bestIdx = i
            }
        }
        return bestIdx
    }

    private static func nearestPlotPointIndex(
        in points: [ScalkParsedFunctionTable.PlotPoint],
        to targetX: Double
    ) -> Int? {
        guard !points.isEmpty else { return nil }
        var bestIdx = 0
        var bestDist = abs(points[0].x - targetX)
        for i in 1..<points.count {
            let d = abs(points[i].x - targetX)
            if d < bestDist {
                bestDist = d
                bestIdx = i
            }
        }
        return bestIdx
    }
}

private struct FinancialPlotHeaderView: View {
    let points: [ScalkParsedFunctionTable.StackedAreaPoint]
    let isAmort: Bool
    let xUnitLabel: String
    let baseName: String
    let topName: String
    let baseColor: Color
    let topColor: Color
    let palette: ScalkPalette
    let fontChoice: ScalkFontChoice
    let traceState: TablePlotTraceState

    var body: some View {
        if let idx = traceState.tracedIndex, points.indices.contains(idx) {
            let nearest = points[idx]
            HStack(spacing: 8) {
                Text("\(xUnitLabel) \(FunctionTableCardView.compactNumber(nearest.x))")
                    .scalkMonoFont(fontChoice, size: 10.5, weight: .bold, relativeTo: .caption2)
                    .foregroundStyle(palette.fgPrimary)
                Text("\(baseName): \(FunctionTableCardView.compactNumber(nearest.baseEnd))")
                    .scalkMonoFont(fontChoice, size: 10.5, weight: .semibold, relativeTo: .caption2)
                    .foregroundStyle(baseColor)
                Text("\(topName): \(FunctionTableCardView.compactNumber(max(0, nearest.topEnd - nearest.baseEnd)))")
                    .scalkMonoFont(fontChoice, size: 10.5, weight: .semibold, relativeTo: .caption2)
                    .foregroundStyle(topColor)
                if isAmort, let bal = nearest.overlayLine {
                    Text("Bal: \(FunctionTableCardView.compactNumber(bal))")
                        .scalkMonoFont(fontChoice, size: 10.5, weight: .semibold, relativeTo: .caption2)
                        .foregroundStyle(palette.accent)
                }
                Spacer(minLength: 0)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
        } else {
            HStack(spacing: 10) {
                legendDot(color: baseColor, title: baseName)
                legendDot(color: topColor, title: topName)
                if isAmort {
                    legendDot(color: palette.accent, title: "Balance")
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func legendDot(color: Color, title: String) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(title)
                .scalkMonoFont(fontChoice, size: 10, weight: .semibold, relativeTo: .caption2)
                .foregroundStyle(palette.fgMuted)
                .lineLimit(1)
        }
    }
}

private struct GenericPlotHeaderView: View {
    let seriesList: [ScalkParsedFunctionTable.PlotSeries]
    let xHeader: String
    let palette: ScalkPalette
    let fontChoice: ScalkFontChoice
    let seriesPalette: [Color]
    let traceState: TablePlotTraceState

    var body: some View {
        if let idx = traceState.tracedIndex,
           let firstSeries = seriesList.first,
           firstSeries.points.indices.contains(idx) {
            let nearest = firstSeries.points[idx]
            HStack(spacing: 8) {
                Text("\(xHeader) = \(FunctionTableCardView.compactNumber(nearest.x))")
                    .scalkMonoFont(fontChoice, size: 10.5, weight: .semibold, relativeTo: .caption2)
                    .foregroundStyle(palette.accent)
                ForEach(Array(seriesList.prefix(3).enumerated()), id: \.element.id) { sIdx, series in
                    if series.points.indices.contains(idx) && abs(series.points[idx].x - nearest.x) < 1e-9 {
                        Text("\(series.name) = \(FunctionTableCardView.compactNumber(series.points[idx].y))")
                            .scalkMonoFont(fontChoice, size: 10.5, weight: .bold, relativeTo: .caption2)
                            .foregroundStyle(seriesPalette[sIdx % seriesPalette.count])
                    } else if let match = series.points.min(by: { abs($0.x - nearest.x) < abs($1.x - nearest.x) }) {
                        Text("\(series.name) = \(FunctionTableCardView.compactNumber(match.y))")
                            .scalkMonoFont(fontChoice, size: 10.5, weight: .bold, relativeTo: .caption2)
                            .foregroundStyle(seriesPalette[sIdx % seriesPalette.count])
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }
}

private struct TablePlotTraceLineOverlayView: View {
    let proxy: ChartProxy
    let plotRect: CGRect
    let traceState: TablePlotTraceState
    let lineColor: Color
    let xValueForIndex: (Int) -> Double?

    var body: some View {
        if let idx = traceState.tracedIndex,
           let snappedX = xValueForIndex(idx),
           let xPos = proxy.position(forX: snappedX),
           xPos.isFinite {
            Path { path in
                path.move(to: CGPoint(x: xPos, y: 0))
                path.addLine(to: CGPoint(x: xPos, y: plotRect.height))
            }
            .stroke(lineColor, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            .frame(width: plotRect.width, height: plotRect.height)
            .clipped()
            .position(x: plotRect.midX, y: plotRect.midY)
            .allowsHitTesting(false)
        }
    }
}
