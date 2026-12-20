// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

import Foundation
import ScalkCore

// MARK: - Evaluation & Catalog Models

public struct ScalkEvalResult: Codable, Sendable, Hashable {
    public let ok: Bool
    public let primary: String
    public let copyAscii: String
    public let copyScalar: String
    public let secondary: String?
    public let tertiary: String?
    public let secondaryIsExact: Bool
    public let typeName: String
    public let exact: Bool
    public let error: String?
    public let errorKind: String?

    enum CodingKeys: String, CodingKey {
        case ok
        case primary
        case copyAscii = "copy_ascii"
        case copyScalar = "copy_scalar"
        case secondary
        case tertiary
        case secondaryIsExact = "secondary_is_exact"
        case typeName = "type"
        case exact
        case error
        case errorKind = "kind"
    }

    public init(
        ok: Bool,
        primary: String = "",
        copyAscii: String = "",
        copyScalar: String = "",
        secondary: String? = nil,
        tertiary: String? = nil,
        secondaryIsExact: Bool = false,
        typeName: String = "",
        exact: Bool = false,
        error: String? = nil,
        errorKind: String? = nil
    ) {
        self.ok = ok
        self.primary = primary
        self.copyAscii = copyAscii
        self.copyScalar = copyScalar
        self.secondary = secondary
        self.tertiary = tertiary
        self.secondaryIsExact = secondaryIsExact
        self.typeName = typeName
        self.exact = exact
        self.error = error
        self.errorKind = errorKind
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.ok = try c.decodeIfPresent(Bool.self, forKey: .ok) ?? false
        self.primary = try c.decodeIfPresent(String.self, forKey: .primary) ?? ""
        self.copyAscii = try c.decodeIfPresent(String.self, forKey: .copyAscii) ?? ""
        self.copyScalar = try c.decodeIfPresent(String.self, forKey: .copyScalar) ?? ""
        self.secondary = try c.decodeIfPresent(String.self, forKey: .secondary)
        self.tertiary = try c.decodeIfPresent(String.self, forKey: .tertiary)
        self.secondaryIsExact = try c.decodeIfPresent(Bool.self, forKey: .secondaryIsExact) ?? false
        self.typeName = try c.decodeIfPresent(String.self, forKey: .typeName) ?? ""
        self.exact = try c.decodeIfPresent(Bool.self, forKey: .exact) ?? false
        self.error = try c.decodeIfPresent(String.self, forKey: .error)
        self.errorKind = try c.decodeIfPresent(String.self, forKey: .errorKind)
    }

    public static func failure(_ message: String, kind: String = "eval") -> ScalkEvalResult {
        ScalkEvalResult(ok: false, error: message, errorKind: kind)
    }
}

public struct ScalkBufferEntry: Codable, Sendable, Hashable {
    public let line: Int
    public let source: String
    public let isComment: Bool
    public let result: ScalkEvalResult?

    enum CodingKeys: String, CodingKey {
        case line
        case source
        case isComment = "is_comment"
        case result
    }

    public init(line: Int, source: String, isComment: Bool, result: ScalkEvalResult?) {
        self.line = line
        self.source = source
        self.isComment = isComment
        self.result = result
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.line = try c.decodeIfPresent(Int.self, forKey: .line) ?? 0
        self.source = try c.decodeIfPresent(String.self, forKey: .source) ?? ""
        self.isComment = try c.decodeIfPresent(Bool.self, forKey: .isComment) ?? false
        self.result = try c.decodeIfPresent(ScalkEvalResult.self, forKey: .result)
    }
}

public struct ScalkBufferEvalResponse: Codable, Sendable, Hashable {
    public let ok: Bool
    public let entries: [ScalkBufferEntry]
    public let ans: ScalkEvalResult?

    public init(ok: Bool, entries: [ScalkBufferEntry], ans: ScalkEvalResult?) {
        self.ok = ok
        self.entries = entries
        self.ans = ans
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.ok = try c.decodeIfPresent(Bool.self, forKey: .ok) ?? false
        self.entries = try c.decodeIfPresent([ScalkBufferEntry].self, forKey: .entries) ?? []
        self.ans = try c.decodeIfPresent(ScalkEvalResult.self, forKey: .ans)
    }
}

public struct CatalogEntry: Identifiable, Codable, Sendable, Hashable {
    public let id: String
    public let name: String
    public let signature: String
    public let category: String
    public let summary: String
    public let snippet: String
    public let symbol: String?
    public let pretty: String?
    public let dimension: String?
    public let unit: String?
    public let uncertainty: String?

    public init(
        id: String,
        name: String,
        signature: String,
        category: String,
        summary: String,
        snippet: String,
        symbol: String? = nil,
        pretty: String? = nil,
        dimension: String? = nil,
        unit: String? = nil,
        uncertainty: String? = nil
    ) {
        self.id = id
        self.name = name
        self.signature = signature
        self.category = category
        self.summary = summary
        self.snippet = snippet
        self.symbol = symbol
        self.pretty = pretty
        self.dimension = dimension
        self.unit = unit
        self.uncertainty = uncertainty
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedID = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        let decodedName = try c.decodeIfPresent(String.self, forKey: .name) ?? decodedID
        self.id = decodedID.isEmpty ? decodedName : decodedID
        self.name = decodedName
        self.signature = try c.decodeIfPresent(String.self, forKey: .signature) ?? decodedName
        self.category = try c.decodeIfPresent(String.self, forKey: .category) ?? "General"
        self.summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        self.snippet = try c.decodeIfPresent(String.self, forKey: .snippet) ?? decodedID
        self.symbol = try c.decodeIfPresent(String.self, forKey: .symbol)
        self.pretty = try c.decodeIfPresent(String.self, forKey: .pretty)
        self.dimension = try c.decodeIfPresent(String.self, forKey: .dimension)
        self.unit = try c.decodeIfPresent(String.self, forKey: .unit)
        self.uncertainty = try c.decodeIfPresent(String.self, forKey: .uncertainty)
    }
}

public struct CatalogElement: Identifiable, Codable, Sendable, Hashable {
    public var id: Int { number }
    public let number: Int
    public let symbol: String
    public let name: String
    public let mass: Double
    public let category: String
    public let group: Int?
    public let period: Int?

    public init(
        number: Int,
        symbol: String,
        name: String,
        mass: Double,
        category: String,
        group: Int? = nil,
        period: Int? = nil
    ) {
        self.number = number
        self.symbol = symbol
        self.name = name
        self.mass = mass
        self.category = category
        self.group = group
        self.period = period
    }
}

public struct ScalkCatalog: Codable, Sendable, Hashable {
    public let units: [CatalogEntry]
    public let functions: [CatalogEntry]
    public let constants: [CatalogEntry]
    public let elements: [CatalogElement]

    public init(
        units: [CatalogEntry],
        functions: [CatalogEntry],
        constants: [CatalogEntry],
        elements: [CatalogElement]
    ) {
        self.units = units
        self.functions = functions
        self.constants = constants
        self.elements = elements
    }

    public static let empty = ScalkCatalog(units: [], functions: [], constants: [], elements: [])

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.units = try c.decodeIfPresent([CatalogEntry].self, forKey: .units) ?? []
        self.functions = try c.decodeIfPresent([CatalogEntry].self, forKey: .functions) ?? []
        self.constants = try c.decodeIfPresent([CatalogEntry].self, forKey: .constants) ?? []
        self.elements = try c.decodeIfPresent([CatalogElement].self, forKey: .elements) ?? []
    }
}

public struct ScalkUserBinding: Identifiable, Codable, Sendable, Hashable {
    public var id: String { "\(kind):\(name)" }
    public let name: String
    public let kind: String
    public let signature: String
    public let preview: String

    public var isFunction: Bool {
        kind == "function"
    }

    public init(
        name: String,
        kind: String,
        signature: String,
        preview: String
    ) {
        self.name = name
        self.kind = kind
        self.signature = signature
        self.preview = preview
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedName = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.name = decodedName
        self.kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? "variable"
        self.signature = try c.decodeIfPresent(String.self, forKey: .signature) ?? decodedName
        self.preview = try c.decodeIfPresent(String.self, forKey: .preview) ?? ""
    }
}

public struct ScalkToggleCommentResult: Codable, Sendable, Hashable {
    public let text: String
    public let cursorByte: Int
    public let commented: Bool
    public let replaceStart: Int
    public let replaceEnd: Int
    public let replacement: String

    enum CodingKeys: String, CodingKey {
        case text
        case cursorByte = "cursor_byte"
        case commented
        case replaceStart = "replace_start"
        case replaceEnd = "replace_end"
        case replacement
    }

    public init(
        text: String,
        cursorByte: Int,
        commented: Bool,
        replaceStart: Int,
        replaceEnd: Int,
        replacement: String
    ) {
        self.text = text
        self.cursorByte = cursorByte
        self.commented = commented
        self.replaceStart = replaceStart
        self.replaceEnd = replaceEnd
        self.replacement = replacement
    }
}

public struct ScalkPlotFeaturePoint: Identifiable, Codable, Hashable, Sendable {
    public var id: String { "\(kind ?? "pt")_\(x)" }
    public let x: Double
    public let y: Double
    public let kind: String?

    enum CodingKeys: String, CodingKey {
        case x
        case y
        case kind
    }

    public init(x: Double, y: Double, kind: String? = nil) {
        self.x = x
        self.y = y
        self.kind = kind
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 0
        self.y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 0
        self.kind = try c.decodeIfPresent(String.self, forKey: .kind)
    }
}

public typealias ScalkFnPoint = ScalkPlotFeaturePoint

public struct ScalkPlotSample: Identifiable, Codable, Hashable, Sendable {
    public var id: String { "\(x)_\(y)" }
    public let x: Double
    public let y: Double

    enum CodingKeys: String, CodingKey {
        case x
        case y
    }

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 0
        self.y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 0
    }
}

public struct ScalkFnAnalysis: Codable, Hashable, Sendable {
    public let ok: Bool
    public let roots: [ScalkPlotFeaturePoint]
    public let extrema: [ScalkPlotFeaturePoint]
    public let yIntercept: Double?
    public let integral: Double?
    public let derivSamples: [ScalkPlotSample]

    public static let empty = ScalkFnAnalysis(
        ok: false,
        roots: [],
        extrema: [],
        yIntercept: nil,
        integral: nil,
        derivSamples: []
    )

    enum CodingKeys: String, CodingKey {
        case ok
        case roots
        case extrema
        case yIntercept = "y_intercept"
        case integral
        case derivSamples = "deriv_samples"
    }

    public init(
        ok: Bool,
        roots: [ScalkPlotFeaturePoint] = [],
        extrema: [ScalkPlotFeaturePoint] = [],
        yIntercept: Double? = nil,
        integral: Double? = nil,
        derivSamples: [ScalkPlotSample] = []
    ) {
        self.ok = ok
        self.roots = roots
        self.extrema = extrema
        self.yIntercept = yIntercept
        self.integral = integral
        self.derivSamples = derivSamples
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.ok = try c.decodeIfPresent(Bool.self, forKey: .ok) ?? false
        let rawRoots = try c.decodeIfPresent([ScalkPlotFeaturePoint].self, forKey: .roots) ?? []
        self.roots = rawRoots.filter { $0.x.isFinite && $0.y.isFinite }
        let rawExtrema = try c.decodeIfPresent([ScalkPlotFeaturePoint].self, forKey: .extrema) ?? []
        self.extrema = rawExtrema.filter { $0.x.isFinite && $0.y.isFinite }
        if let y0 = try c.decodeIfPresent(Double.self, forKey: .yIntercept), y0.isFinite {
            self.yIntercept = y0
        } else {
            self.yIntercept = nil
        }
        if let area = try c.decodeIfPresent(Double.self, forKey: .integral), area.isFinite {
            self.integral = area
        } else {
            self.integral = nil
        }
        let rawDeriv = try c.decodeIfPresent([ScalkPlotSample].self, forKey: .derivSamples) ?? []
        self.derivSamples = rawDeriv.filter { $0.x.isFinite && $0.y.isFinite }
    }
}

// MARK: - Thread-Safe Swift 6 Rust FFI Bridge

/// Lock-protected, `Sendable` wrapper over the pure-Rust `scalk-core` C ABI (`ScalkCore.xcframework`).
public final class ScalkBridge: @unchecked Sendable {
    private static let personalLibrarySentinel = "; --- __scalk_personal_library_end__"

    private let lock = NSLock()
    private var engine: OpaquePointer?
    private var personalLibrarySource: String = ""

    public init() {
        self.engine = scalk_engine_new()
    }

    deinit {
        lock.lock()
        let ptr = engine
        engine = nil
        lock.unlock()
        if let ptr {
            scalk_engine_free(ptr)
        }
    }

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        guard let engine else { return }
        scalk_engine_reset(engine)
        applyPersonalLibraryLocked(engine: engine)
    }

    /// Configures global personal library definitions (constants, custom units, helper functions)
    /// that are evaluated silently whenever the engine resets or evaluates a notebook buffer.
    public func setPersonalLibrary(_ source: String) {
        let normalized = source
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        lock.lock()
        personalLibrarySource = normalized
        lock.unlock()
    }

    public func configure(
        exactMode: Bool,
        degMode: Bool,
        displayDigits: Int,
        formatMode: Int,
        prettyUnits: Bool = true
    ) {
        lock.lock()
        defer { lock.unlock() }
        guard let engine else { return }
        let digits = UInt32(max(1, min(displayDigits, 50)))
        let fmt = UInt8(max(0, min(formatMode, 3)))
        scalk_engine_configure(engine, exactMode, degMode, digits, fmt, prettyUnits)
    }

    /// Updates per-engine currency exchange rates relative to `USD = 1.0` from a JSON object
    /// such as `{"EUR":0.92,"GBP":0.79}`. Returns `true` when applied cleanly by `scalk-core`.
    @discardableResult
    public func setFXRatesJSON(_ json: String) -> Bool {
        let trimmed = json.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        lock.lock()
        defer { lock.unlock() }
        guard let engine else { return false }
        return trimmed.withCString { cJson in
            scalk_set_fx_rates_json(engine, cJson)
        }
    }

    /// Resets per-engine currency exchange rates back to bundled offline reference rates.
    public func resetFXRates() {
        lock.lock()
        defer { lock.unlock() }
        guard let engine else { return }
        scalk_reset_fx_rates(engine)
    }

    public func eval(_ expr: String) -> ScalkEvalResult {
        let jsonData: Data?
        let engineMissing: Bool
        do {
            lock.lock()
            defer { lock.unlock() }
            if let engine {
                engineMissing = false
                if let raw = expr.withCString({ scalk_eval_json(engine, $0) }) {
                    jsonData = Self.consumeJSONData(raw)
                } else {
                    jsonData = nil
                }
            } else {
                engineMissing = true
                jsonData = nil
            }
        }
        if engineMissing {
            return .failure("Engine unavailable", kind: "eval")
        }
        guard let jsonData else {
            return .failure("Null response from scalk core", kind: "eval")
        }
        guard let decoded = try? JSONDecoder().decode(ScalkEvalResult.self, from: jsonData) else {
            return .failure("Malformed JSON response from scalk core", kind: "io")
        }
        return decoded
    }

    /// Evaluates an expression in a non-mutating read-only overlay frame for live as-you-type previews.
    public func evalPreview(_ expr: String) -> ScalkEvalResult {
        let trimmed = expr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .failure("Empty expression", kind: "syntax")
        }
        let jsonData: Data?
        let engineMissing: Bool
        do {
            lock.lock()
            defer { lock.unlock() }
            if let engine {
                engineMissing = false
                if let raw = trimmed.withCString({ scalk_eval_preview_json(engine, $0) }) {
                    jsonData = Self.consumeJSONData(raw)
                } else {
                    jsonData = nil
                }
            } else {
                engineMissing = true
                jsonData = nil
            }
        }
        if engineMissing {
            return .failure("Engine unavailable", kind: "eval")
        }
        guard let jsonData else {
            return .failure("Null response from scalk core", kind: "eval")
        }
        guard let decoded = try? JSONDecoder().decode(ScalkEvalResult.self, from: jsonData) else {
            return .failure("Malformed JSON response from scalk core", kind: "io")
        }
        return decoded
    }

    public func evalBuffer(_ buffer: String) -> ScalkBufferEvalResponse {
        let jsonData: Data?
        let prefixLineCount: Int
        do {
            lock.lock()
            defer { lock.unlock() }
            if let engine {
                if personalLibrarySource.isEmpty {
                    prefixLineCount = 0
                    if let raw = buffer.withCString({ scalk_eval_buffer_json(engine, $0) }) {
                        jsonData = Self.consumeJSONData(raw)
                    } else {
                        jsonData = nil
                    }
                } else {
                    let prefix = "\(personalLibrarySource)\n\(Self.personalLibrarySentinel)\n"
                    prefixLineCount = prefix.reduce(into: 0) { count, ch in
                        if ch == "\n" { count += 1 }
                    }
                    let combined = prefix + buffer
                    if let raw = combined.withCString({ scalk_eval_buffer_json(engine, $0) }) {
                        jsonData = Self.consumeJSONData(raw)
                    } else {
                        jsonData = nil
                    }
                }
            } else {
                prefixLineCount = 0
                jsonData = nil
            }
        }
        guard let jsonData,
              let decoded = try? JSONDecoder().decode(ScalkBufferEvalResponse.self, from: jsonData)
        else {
            return ScalkBufferEvalResponse(ok: false, entries: [], ans: nil)
        }

        guard prefixLineCount > 0 else {
            return decoded
        }

        // If the personal library itself failed to lex/parse, evaluate the user's buffer standalone
        // so a typo in My Library never breaks an active notebook.
        if !decoded.ok,
           let firstErr = decoded.entries.first(where: { !$0.isComment && $0.result?.ok == false }),
           firstErr.line <= prefixLineCount {
            let fallbackData: Data?
            do {
                lock.lock()
                defer { lock.unlock() }
                if let engine,
                   let raw = buffer.withCString({ scalk_eval_buffer_json(engine, $0) }) {
                    fallbackData = Self.consumeJSONData(raw)
                } else {
                    fallbackData = nil
                }
            }
            if let fallbackData,
               let fallbackDecoded = try? JSONDecoder().decode(ScalkBufferEvalResponse.self, from: fallbackData) {
                return fallbackDecoded
            }
        }

        let filteredEntries: [ScalkBufferEntry] = decoded.entries.compactMap { entry in
            guard entry.line > prefixLineCount else { return nil }
            return ScalkBufferEntry(
                line: entry.line - prefixLineCount,
                source: entry.source,
                isComment: entry.isComment,
                result: entry.result
            )
        }
        let bufferAns = filteredEntries.reversed().compactMap(\.result).first(where: { $0.ok })
        return ScalkBufferEvalResponse(ok: decoded.ok, entries: filteredEntries, ans: bufferAns)
    }

    private func applyPersonalLibraryLocked(engine: OpaquePointer) {
        guard !personalLibrarySource.isEmpty else { return }
        let preamble = "\(personalLibrarySource)\n\(Self.personalLibrarySentinel)\n"
        if let raw = preamble.withCString({ scalk_eval_buffer_json(engine, $0) }) {
            scalk_string_free(raw)
        }
    }

    /// Lists user-defined functions and variables currently bound in the session environment.
    public func userBindings() -> [ScalkUserBinding] {
        let jsonData: Data?
        do {
            lock.lock()
            defer { lock.unlock() }
            if let engine,
               let raw = scalk_list_user_bindings_json(engine) {
                jsonData = Self.consumeJSONData(raw)
            } else {
                jsonData = nil
            }
        }
        guard let jsonData,
              let decoded = try? JSONDecoder().decode([ScalkUserBinding].self, from: jsonData)
        else {
            return []
        }
        return decoded
    }

    /// Samples a 1-variable expression or user function across `[xMin, xMax]`, returning raw `Double`
    /// outputs where non-finite / `NaN` values indicate domain errors or vertical asymptotes.
    public func sampleFunctionValues(
        expr: String,
        variable: String = "x",
        xMin: Double,
        xMax: Double,
        count: Int
    ) -> [Double] {
        let trimmed = expr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              count > 0,
              xMin.isFinite,
              xMax.isFinite,
              xMax > xMin
        else {
            return []
        }
        let clampedCount = min(max(count, 1), 512)
        var outY = [Double](repeating: .nan, count: clampedCount)
        let written: Int
        do {
            lock.lock()
            defer { lock.unlock() }
            if let engine {
                written = outY.withUnsafeMutableBufferPointer { buf in
                    trimmed.withCString { cExpr in
                        variable.withCString { cVar in
                            Int(
                                scalk_sample_fn_f64(
                                    engine,
                                    cExpr,
                                    cVar,
                                    xMin,
                                    xMax,
                                    size_t(clampedCount),
                                    buf.baseAddress
                                )
                            )
                        }
                    }
                }
            } else {
                written = 0
            }
        }
        guard written > 0 else { return [] }
        let actualCount = min(written, clampedCount)
        if actualCount == outY.count {
            return outY
        }
        return Array(outY.prefix(actualCount))
    }

    /// Samples a 1-variable expression or user function across `[xMin, xMax]` into `(x, y?)` pairs.
    /// Domain errors and asymptotes produce `y == nil` so Swift Charts breaks the curve cleanly.
    public func sampleFunction(
        expr: String,
        variable: String = "x",
        xMin: Double,
        xMax: Double,
        count: Int
    ) -> [(x: Double, y: Double?)] {
        let values = sampleFunctionValues(
            expr: expr,
            variable: variable,
            xMin: xMin,
            xMax: xMax,
            count: count
        )
        guard !values.isEmpty else { return [] }
        let n = values.count
        var points: [(x: Double, y: Double?)] = []
        points.reserveCapacity(n)
        if n == 1 {
            let y = values[0].isFinite ? values[0] : nil
            points.append((x: xMin, y: y))
            return points
        }
        let span = xMax - xMin
        let denom = Double(n - 1)
        for i in 0..<n {
            let x = xMin + span * (Double(i) / denom)
            let rawY = values[i]
            points.append((x: x, y: rawY.isFinite ? rawY : nil))
        }
        return points
    }

    /// Analyzes a 1-variable expression or user function over `[xMin, xMax]` via `scalk_analyze_fn_opts_json`,
    /// returning real roots, local extrema, y-intercept, and (when opted in) definite integral and derivative curve samples.
    public func analyzeFunction(
        expr: String,
        variable: String = "x",
        xMin: Double,
        xMax: Double,
        count: Int = 120,
        includeIntegral: Bool = true,
        includeDeriv: Bool = true
    ) -> ScalkFnAnalysis {
        let trimmed = expr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              xMin.isFinite,
              xMax.isFinite,
              xMax > xMin
        else {
            return .empty
        }
        let clampedCount = min(max(count, 2), 512)
        let jsonData: Data?
        do {
            lock.lock()
            defer { lock.unlock() }
            if let engine {
                let raw = trimmed.withCString { cExpr in
                    variable.withCString { cVar in
                        scalk_analyze_fn_opts_json(
                            engine,
                            cExpr,
                            cVar,
                            xMin,
                            xMax,
                            size_t(clampedCount),
                            includeIntegral,
                            includeDeriv
                        )
                    }
                }
                if let raw {
                    jsonData = Self.consumeJSONData(raw)
                } else {
                    jsonData = nil
                }
            } else {
                jsonData = nil
            }
        }
        guard let jsonData,
              let decoded = try? JSONDecoder().decode(ScalkFnAnalysis.self, from: jsonData)
        else {
            return .empty
        }
        return decoded
    }

    public func exportMarkdown(buffer: String, sourceName: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        guard let engine else { return "" }
        let raw = buffer.withCString { cBuf in
            sourceName.withCString { cName in
                scalk_export_markdown(engine, cBuf, cName)
            }
        }
        return Self.consumeOptionalCString(raw)
    }

    public func exportSessionJSON(buffer: String, sourceName: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        guard let engine else { return "{}" }
        let raw = buffer.withCString { cBuf in
            sourceName.withCString { cName in
                scalk_export_session_json(engine, cBuf, cName)
            }
        }
        return Self.consumeOptionalCString(raw)
    }

    public func exportCSV(buffer: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        guard let engine else { return "" }
        let raw = buffer.withCString { scalk_export_csv(engine, $0) }
        return Self.consumeOptionalCString(raw)
    }

    public func catalog() -> ScalkCatalog {
        let jsonData: Data?
        do {
            lock.lock()
            defer { lock.unlock() }
            if let engine, let raw = scalk_catalog_json(engine) {
                jsonData = Self.consumeJSONData(raw)
            } else {
                jsonData = nil
            }
        }
        guard let jsonData,
              let decoded = try? JSONDecoder().decode(ScalkCatalog.self, from: jsonData)
        else {
            return .empty
        }
        return decoded
    }

    // MARK: - Async Off-Main Wrappers

    public func evalAsync(_ expr: String) async -> ScalkEvalResult {
        await Task.detached(priority: .userInitiated) { [self] in
            self.eval(expr)
        }.value
    }

    public func evalBufferAsync(_ buffer: String) async -> ScalkBufferEvalResponse {
        await Task.detached(priority: .userInitiated) { [self] in
            self.evalBuffer(buffer)
        }.value
    }

    public func evalPreviewAsync(_ expr: String) async -> ScalkEvalResult {
        await Task.detached(priority: .userInitiated) { [self] in
            self.evalPreview(expr)
        }.value
    }

    public func catalogAsync() async -> ScalkCatalog {
        await Task.detached(priority: .userInitiated) { [self] in
            self.catalog()
        }.value
    }

    public func userBindingsAsync() async -> [ScalkUserBinding] {
        await Task.detached(priority: .userInitiated) { [self] in
            self.userBindings()
        }.value
    }

    public func sampleFunctionAsync(
        expr: String,
        variable: String = "x",
        xMin: Double,
        xMax: Double,
        count: Int
    ) async -> [(x: Double, y: Double?)] {
        await Task.detached(priority: .userInitiated) { [self] in
            self.sampleFunction(expr: expr, variable: variable, xMin: xMin, xMax: xMax, count: count)
        }.value
    }

    public func analyzeFunctionAsync(
        expr: String,
        variable: String = "x",
        xMin: Double,
        xMax: Double,
        count: Int = 120,
        includeIntegral: Bool = true,
        includeDeriv: Bool = true
    ) async -> ScalkFnAnalysis {
        await Task.detached(priority: .userInitiated) { [self] in
            self.analyzeFunction(
                expr: expr,
                variable: variable,
                xMin: xMin,
                xMax: xMax,
                count: count,
                includeIntegral: includeIntegral,
                includeDeriv: includeDeriv
            )
        }.value
    }

    public static func toggleComment(
        buffer: String,
        selStart: Int,
        selEnd: Int
    ) -> ScalkToggleCommentResult {
        let byteLen = buffer.utf8.count
        let clampedStart = max(0, min(selStart, byteLen))
        let clampedEnd = max(clampedStart, min(selEnd, byteLen))
        guard let raw = buffer.withCString({ cBuf in
            scalk_toggle_comment(cBuf, size_t(clampedStart), size_t(clampedEnd))
        }) else {
            return ScalkToggleCommentResult(
                text: buffer,
                cursorByte: clampedEnd,
                commented: false,
                replaceStart: clampedStart,
                replaceEnd: clampedEnd,
                replacement: ""
            )
        }
        let jsonData = Self.consumeJSONData(raw)
        if let decoded = try? JSONDecoder().decode(ScalkToggleCommentResult.self, from: jsonData) {
            return decoded
        }
        let fallbackText = String(decoding: jsonData, as: UTF8.self)
        return ScalkToggleCommentResult(
            text: fallbackText,
            cursorByte: clampedEnd,
            commented: true,
            replaceStart: clampedStart,
            replaceEnd: clampedEnd,
            replacement: fallbackText
        )
    }

    private static func consumeJSONData(_ ptr: UnsafeMutablePointer<CChar>) -> Data {
        defer { scalk_string_free(ptr) }
        return Data(bytes: ptr, count: Int(strlen(ptr)))
    }

    private static func consumeCString(_ ptr: UnsafeMutablePointer<CChar>) -> String {
        defer { scalk_string_free(ptr) }
        return String(cString: ptr)
    }

    private static func consumeOptionalCString(_ ptr: UnsafeMutablePointer<CChar>?) -> String {
        guard let ptr else { return "" }
        return consumeCString(ptr)
    }
}
