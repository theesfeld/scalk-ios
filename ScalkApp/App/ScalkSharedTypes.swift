import ActivityKit
import Foundation
import Security
import SwiftUI

/// Constants shared across `ScalkApp` and `ScalkWidgets`.
public enum ScalkAppConstants: Sendable {
    public static let bundleID = "com.theesfeld.scalk"
    public static let widgetBundleID = "com.theesfeld.scalk.widgets"
    public static let sharedKeychainSuffix = "com.theesfeld.scalk.shared"
    public static let sharedKeychainService = "com.theesfeld.scalk.widget.snapshot"
    public static let sharedKeychainAccount = "latest_snapshot_v1"
    public static let sharedSnapshotKey = "scalk.widget.snapshot.v1"
    public static let widgetKindQuick = "com.theesfeld.scalk.widget.quick"
    public static let widgetKindControl = "com.theesfeld.scalk.control.open"
    public static let openURL = URL(string: "scalk://open")!
    public static let handoffActivityType = "com.theesfeld.scalk.notebook"
    public static let islandUserDismissedKey = "scalk.island.userDismissedAt"
    public static let pinDynamicIslandPrefKey = "scalk.pref.pinDynamicIsland"
    public static let copyleftNotice = "🄯 COPYLEFT 2027 william@theesfeld.net"
}

/// User-selectable lifecycle mode for the Dynamic Island & Lock Screen Live Activity.
public enum ScalkDynamicIslandMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case manual
    case auto
    case off

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .manual: return "Manual"
        case .auto: return "Auto"
        case .off: return "Off"
        }
    }

    /// ActivityKit `staleDate` duration before the Live Activity visibly dims as stale.
    public var staleIntervalSeconds: TimeInterval {
        switch self {
        case .manual: return 45 * 60
        case .auto: return 15
        case .off: return 0
        }
    }

    public var summaryText: String {
        switch self {
        case .manual:
            return "Hold any answer (or open λ scalk ▾) to pin it in the Dynamic Island (dims after 45 min)."
        case .auto:
            return "Shows your latest answer in the Dynamic Island for ~15 seconds when you switch apps, then fades away."
        case .off:
            return "Dynamic Island Live Activity is turned off."
        }
    }
}

/// Single valid tape answer stored inside the Live Activity ring buffer (max 5 items, < 1.5 KB total).
public struct ScalkIslandAnswerItem: Codable, Hashable, Sendable {
    public var expression: String
    public var primaryResult: String
    public var secondaryPreview: String?
    public var compactText: String
    public var alternateCopyLabel: String?
    public var alternateCopyValue: String?

    public init(
        expression: String,
        primaryResult: String,
        secondaryPreview: String? = nil,
        compactText: String? = nil,
        alternateCopyLabel: String? = nil,
        alternateCopyValue: String? = nil
    ) {
        self.expression = expression
        self.primaryResult = primaryResult
        self.secondaryPreview = secondaryPreview
        self.compactText = compactText ?? ScalkCompactResultFormatter.compactText(
            primary: primaryResult,
            secondary: secondaryPreview
        )
        if let alternateCopyLabel, let alternateCopyValue, !alternateCopyValue.isEmpty {
            self.alternateCopyLabel = alternateCopyLabel
            self.alternateCopyValue = alternateCopyValue
        } else if let alt = ScalkCompactResultFormatter.alternateCopy(
            primary: primaryResult,
            secondary: secondaryPreview
        ) {
            self.alternateCopyLabel = alt.label
            self.alternateCopyValue = alt.value
        } else {
            self.alternateCopyLabel = nil
            self.alternateCopyValue = nil
        }
    }
}

/// Pure-Swift formatter producing strict <= 7-character Dynamic Island compact trailing strings
/// (zero mid-digit ellipsis truncation) and smart secondary clipboard payloads (`Copy ≈` / `Copy #`).
public enum ScalkCompactResultFormatter: Sendable {
    public static let maxCompactCharacters = 7

    /// Produces a crisp <= 7-character compact trailing string for the Dynamic Island pill.
    public static func compactText(primary: String, secondary: String?) -> String {
        let trimmed = primary
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "0" }

        // Function / matrix / vector tokens
        if trimmed.hasPrefix("#<fn") || trimmed.hasPrefix("λ") {
            return "fn"
        }
        if trimmed.hasPrefix("[[") {
            return "mat"
        }
        if trimmed.hasPrefix("[") {
            return trimmed.count <= maxCompactCharacters ? trimmed : "vec"
        }

        // Exact short fit (e.g. "30", "5/2", "1482.35", "355/226", "420 cfm", "-42.5")
        if trimmed.count <= maxCompactCharacters {
            return trimmed
        }

        // Complex / symbolic / non-numeric algebraic expressions (e.g. "2*x + cos(x)")
        if isSymbolicOrComposite(trimmed) {
            return trimmed.contains("x") || trimmed.contains("t") ? "f(x)" : "expr"
        }

        // Split leading value token and optional unit suffix (e.g. "52752792631/15000000000 kW" or "1240.55 BTU/hr")
        let (valueToken, unitToken) = splitValueAndUnit(trimmed)
        let isRational = valueToken.contains("/")

        // Resolve a numeric magnitude (from secondary preview if exact rational, or parsed directly)
        let numericValue: Double? = {
            if isRational {
                if let secNum = extractLeadingDouble(from: secondary) {
                    return secNum
                }
                return parseRationalDouble(valueToken)
            }
            if let direct = parsePlainDouble(valueToken) {
                return direct
            }
            return extractLeadingDouble(from: secondary)
        }()

        if let val = numericValue, val.isFinite {
            let prefix = isRational ? "≈" : ""
            let unitCompact = compactUnit(unitToken)

            // Try keeping compact unit attached (no space) when it fits comfortably in <= 7 chars
            if let unitCompact, !unitCompact.isEmpty {
                let budgetWithUnit = maxCompactCharacters - prefix.count - unitCompact.count
                if budgetWithUnit >= 3 {
                    let numStr = formatCompactNumber(val, maxChars: budgetWithUnit)
                    if prefix.count + numStr.count + unitCompact.count <= maxCompactCharacters {
                        return prefix + numStr + unitCompact
                    }
                }
            }

            // Otherwise show clean number (full unit & exact value appear in Expanded view)
            let budget = max(3, maxCompactCharacters - prefix.count)
            let numStr = formatCompactNumber(val, maxChars: budget)
            return prefix + numStr
        }

        // Hex / octal / binary integer literal > 7 chars -> compact scientific from secondary if available
        if valueToken.lowercased().hasPrefix("0x")
            || valueToken.lowercased().hasPrefix("0o")
            || valueToken.lowercased().hasPrefix("0b") {
            return String(valueToken.prefix(maxCompactCharacters))
        }

        return trimmed.contains("x") ? "f(x)" : "expr"
    }

    /// Computes a single smart secondary clipboard action when the primary result isn't already a
    /// bare decimal number suitable for pasting into Excel, Banking, or Venmo:
    /// - Exact rational (`355/226`, `52752792631/15000000000 kW`) -> `("Copy ≈", "1.5707963268")`
    /// - Unit-bearing decimal/int (`0.508 m/s`, `412.5 CFM`) -> `("Copy #", "0.508")`
    /// - Plain number (`30`, `1482.35`, `-9.81`) -> `nil`
    public static func alternateCopy(primary: String, secondary: String?) -> (label: String, value: String)? {
        let trimmed = primary
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("#<fn"),
              !trimmed.hasPrefix("["),
              !isSymbolicOrComposite(trimmed)
        else {
            return nil
        }

        let (valueToken, unitToken) = splitValueAndUnit(trimmed)

        // Case 1: Exact rational (with or without unit) -> offer clean bare decimal ("Copy ≈")
        if valueToken.contains("/") {
            if let secNumToken = extractLeadingNumericString(from: secondary) {
                return ("Copy ≈", secNumToken)
            }
            if let approx = parseRationalDouble(valueToken), approx.isFinite {
                return ("Copy ≈", formatFullDecimal(approx))
            }
            return nil
        }

        // Case 2: Non-rational unit-bearing value -> offer bare number without units ("Copy #")
        if let unitToken, !unitToken.isEmpty, parsePlainDouble(valueToken) != nil {
            return ("Copy #", valueToken)
        }

        return nil
    }

    // MARK: - Formatting Helpers

    private static func splitValueAndUnit(_ text: String) -> (value: String, unit: String?) {
        // Check for whitespace-separated unit (e.g. "0.508 m/s", "52752792631/15000000000 kW", "72 °F")
        if let spaceIdx = text.firstIndex(where: { $0.isWhitespace }) {
            let head = String(text[..<spaceIdx]).trimmingCharacters(in: .whitespaces)
            let tail = String(text[spaceIdx...]).trimmingCharacters(in: .whitespaces)
            if !head.isEmpty, !tail.isEmpty, isNumericOrRationalToken(head) {
                return (head, tail)
            }
        }
        return (text, nil)
    }

    private static func isNumericOrRationalToken(_ token: String) -> Bool {
        if parsePlainDouble(token) != nil { return true }
        if token.contains("/") {
            return parseRationalDouble(token) != nil
        }
        return false
    }

    private static func isSymbolicOrComposite(_ text: String) -> Bool {
        let (head, tail) = splitValueAndUnit(text)
        if isNumericOrRationalToken(head) {
            // If there's a trailing unit, make sure it isn't an algebraic operator like "+ 2*x" or "+ 3i"
            guard let tail else { return false }
            if tail.hasPrefix("+") || tail.hasPrefix("-") || tail.hasPrefix("−") || tail.hasPrefix("±") {
                return true
            }
            if tail.contains("=") || tail.contains("(") || tail.contains("*") {
                return true
            }
            return false
        }
        let lower = head.lowercased()
        if lower.hasPrefix("0x") || lower.hasPrefix("0o") || lower.hasPrefix("0b") {
            return false
        }
        return true
    }

    private static func parsePlainDouble(_ token: String) -> Double? {
        let normalized = token
            .replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return nil }
        return Double(normalized)
    }

    private static func parseRationalDouble(_ token: String) -> Double? {
        let parts = token
            .replacingOccurrences(of: "−", with: "-")
            .split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2,
              let num = Double(parts[0].trimmingCharacters(in: .whitespaces)),
              let den = Double(parts[1].trimmingCharacters(in: .whitespaces)),
              den != 0
        else {
            return nil
        }
        let val = num / den
        return val.isFinite ? val : nil
    }

    private static func extractLeadingNumericString(from secondary: String?) -> String? {
        guard var raw = secondary?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        for prefix in ["≈ ", "= ", "~= ", "~ "] {
            if raw.hasPrefix(prefix) {
                raw = String(raw.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                break
            }
        }
        let firstToken = raw.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? raw
        let normalized = firstToken.replacingOccurrences(of: "−", with: "-")
        guard !normalized.lowercased().hasPrefix("0x"),
              !normalized.lowercased().hasPrefix("0o"),
              !normalized.lowercased().hasPrefix("0b"),
              Double(normalized) != nil
        else {
            return nil
        }
        return normalized
    }

    private static func extractLeadingDouble(from secondary: String?) -> Double? {
        guard let token = extractLeadingNumericString(from: secondary) else { return nil }
        return Double(token)
    }

    private static func compactUnit(_ unit: String?) -> String? {
        guard let unit = unit?.trimmingCharacters(in: .whitespacesAndNewlines), !unit.isEmpty else {
            return nil
        }
        let noSpaces = unit.replacingOccurrences(of: " ", with: "")
        return noSpaces.count <= 3 ? noSpaces : nil
    }

    private static func formatCompactNumber(_ value: Double, maxChars: Int) -> String {
        if value == 0 { return "0" }
        let absVal = abs(value)
        let isNeg = value < 0
        let signStr = isNeg ? "-" : ""

        // Very large or very small -> clean compact scientific notation (e.g. "1.27e30", "4.21e-8")
        if absVal >= 1e6 || (absVal > 0 && absVal < 1e-3) {
            return formatCompactScientific(value, maxChars: maxChars)
        }

        // Fixed-point rounding fitting inside `maxChars`
        let intDigits = absVal >= 1 ? Int(floor(log10(absVal))) + 1 : 1
        let signChars = isNeg ? 1 : 0
        let availForInt = maxChars - signChars

        if intDigits > availForInt {
            return formatCompactScientific(value, maxChars: maxChars)
        }

        // Room for decimal point + fractional digits
        let fracBudget = max(0, availForInt - intDigits - 1)
        if fracBudget == 0 {
            let rounded = value.rounded()
            if abs(rounded) >= pow(10.0, Double(availForInt)) {
                return formatCompactScientific(value, maxChars: maxChars)
            }
            return String(format: "%.0f", rounded)
        }

        let formatted = trimTrailingFractionZeros(String(format: "%.\(fracBudget)f", value))
        if formatted.count <= maxChars {
            return formatted
        }
        return signStr + formatCompactScientific(absVal, maxChars: max(3, maxChars - signChars))
    }

    private static func formatCompactScientific(_ value: Double, maxChars: Int) -> String {
        guard value != 0, value.isFinite else { return "0" }
        let isNeg = value < 0
        let absVal = abs(value)
        let exponent = Int(floor(log10(absVal)))
        let mantissa = absVal / pow(10.0, Double(exponent))

        let expSuffix = "e\(exponent)"
        let signStr = isNeg ? "-" : ""
        let mantissaBudget = max(1, maxChars - signStr.count - expSuffix.count)

        if mantissaBudget <= 2 {
            var rounded = Int(mantissa.rounded())
            var adjExp = exponent
            if rounded >= 10 {
                rounded = 1
                adjExp += 1
            }
            return "\(signStr)\(rounded)e\(adjExp)"
        }

        let decimals = max(0, min(3, mantissaBudget - 2))
        var mStr = trimTrailingFractionZeros(String(format: "%.\(decimals)f", mantissa))
        if mStr == "10" || mStr.hasPrefix("10.") {
            return "\(signStr)1e\(exponent + 1)"
        }
        let candidate = "\(signStr)\(mStr)\(expSuffix)"
        if candidate.count <= maxChars {
            return candidate
        }
        // Fallback: drop 1 decimal place
        let shorterDecimals = max(0, decimals - 1)
        mStr = trimTrailingFractionZeros(String(format: "%.\(shorterDecimals)f", mantissa))
        return "\(signStr)\(mStr)\(expSuffix)"
    }

    private static func trimTrailingFractionZeros(_ str: String) -> String {
        guard str.contains(".") else { return str }
        var s = str
        while s.last == "0" {
            s.removeLast()
        }
        if s.last == "." {
            s.removeLast()
        }
        if s == "-0" { return "0" }
        return s
    }

    private static func formatFullDecimal(_ value: Double) -> String {
        let formatted = String(format: "%.10g", value)
        return trimTrailingFractionZeros(formatted)
    }
}

/// Lightweight snapshot persisted to the shared App Group container for WidgetKit & Live Activities.
public struct ScalkWidgetSnapshot: Codable, Hashable, Sendable {
    public var expression: String
    public var primaryResult: String
    public var secondaryPreview: String?
    public var notebookName: String
    public var themeBgHex: String
    public var themeFgHex: String
    public var outputAccentHex: String
    public var isDark: Bool
    public var exactMode: Bool
    public var isError: Bool
    public var updatedAt: Date

    public init(
        expression: String,
        primaryResult: String,
        secondaryPreview: String? = nil,
        notebookName: String = "Scratchpad",
        themeBgHex: String = "#16161E",
        themeFgHex: String = "#C0CAF5",
        outputAccentHex: String = "#A6E3A1",
        isDark: Bool = true,
        exactMode: Bool = true,
        isError: Bool = false,
        updatedAt: Date = Date()
    ) {
        self.expression = expression
        self.primaryResult = primaryResult
        self.secondaryPreview = secondaryPreview
        self.notebookName = notebookName
        self.themeBgHex = themeBgHex
        self.themeFgHex = themeFgHex
        self.outputAccentHex = outputAccentHex
        self.isDark = isDark
        self.exactMode = exactMode
        self.isError = isError
        self.updatedAt = updatedAt
    }

    public static let placeholder = ScalkWidgetSnapshot(
        expression: "/ 355 226",
        primaryResult: "355/226",
        secondaryPreview: "≈ 1.5707963268",
        notebookName: "Scratchpad",
        themeBgHex: "#16161E",
        themeFgHex: "#C0CAF5",
        outputAccentHex: "#A6E3A1",
        isDark: true,
        exactMode: true,
        isError: false,
        updatedAt: Date()
    )

    private static var sharedAccessGroup: String? {
        guard let prefix = Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String,
              !prefix.isEmpty,
              prefix != ".",
              !prefix.contains("$(")
        else {
            return nil
        }
        return "\(prefix)\(ScalkAppConstants.sharedKeychainSuffix)"
    }

    public static func loadFromAppGroup() -> ScalkWidgetSnapshot {
        if let group = sharedAccessGroup,
           let data = readKeychain(accessGroup: group),
           let decoded = try? JSONDecoder().decode(ScalkWidgetSnapshot.self, from: data) {
            return decoded
        }
        if let data = readKeychain(accessGroup: nil),
           let decoded = try? JSONDecoder().decode(ScalkWidgetSnapshot.self, from: data) {
            return decoded
        }
        if let data = UserDefaults.standard.data(forKey: ScalkAppConstants.sharedSnapshotKey),
           let decoded = try? JSONDecoder().decode(ScalkWidgetSnapshot.self, from: data) {
            return decoded
        }
        return .placeholder
    }

    public func saveToAppGroup() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        if let group = Self.sharedAccessGroup {
            let status = Self.upsertKeychain(data, accessGroup: group)
            if status == errSecSuccess {
                return
            }
            if status != errSecMissingEntitlement {
                UserDefaults.standard.set(data, forKey: ScalkAppConstants.sharedSnapshotKey)
                return
            }
        }
        let fallbackStatus = Self.upsertKeychain(data, accessGroup: nil)
        if fallbackStatus != errSecSuccess {
            UserDefaults.standard.set(data, forKey: ScalkAppConstants.sharedSnapshotKey)
        }
    }

    private static func upsertKeychain(_ data: Data, accessGroup: String?) -> OSStatus {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: ScalkAppConstants.sharedKeychainService,
            kSecAttrAccount as String: ScalkAppConstants.sharedKeychainAccount,
        ]
        if let accessGroup {
            query[kSecAttrAccessGroup as String] = accessGroup
        }
        var insert = query
        insert[kSecValueData as String] = data
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(insert as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let attrs: [String: Any] = [
                kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ]
            return SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
        }
        return status
    }

    private static func readKeychain(accessGroup: String?) -> Data? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: ScalkAppConstants.sharedKeychainService,
            kSecAttrAccount as String: ScalkAppConstants.sharedKeychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        if let accessGroup {
            query[kSecAttrAccessGroup as String] = accessGroup
        }
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
    }
}

/// ActivityKit attributes for the scalk Dynamic Island & Lock Screen Live Activity.
public struct ScalkActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        public var expression: String
        public var primaryResult: String
        public var secondaryPreview: String?
        public var compactText: String
        public var alternateCopyLabel: String?
        public var alternateCopyValue: String?
        public var history: [ScalkIslandAnswerItem]
        public var selectedIndex: Int
        public var copiedFeedbackLabel: String?
        public var copiedFeedbackUntil: Date?
        public var accentHex: String
        public var bgHex: String
        public var fgHex: String
        public var isError: Bool
        public var isAutoSession: Bool
        public var updatedAt: Date

        public init(
            expression: String,
            primaryResult: String,
            secondaryPreview: String? = nil,
            compactText: String? = nil,
            alternateCopyLabel: String? = nil,
            alternateCopyValue: String? = nil,
            history: [ScalkIslandAnswerItem] = [],
            selectedIndex: Int? = nil,
            copiedFeedbackLabel: String? = nil,
            copiedFeedbackUntil: Date? = nil,
            accentHex: String = "#A6E3A1",
            bgHex: String = "#16161E",
            fgHex: String = "#C0CAF5",
            isError: Bool = false,
            isAutoSession: Bool = false,
            updatedAt: Date = Date()
        ) {
            let resolvedCompact = compactText ?? ScalkCompactResultFormatter.compactText(
                primary: primaryResult,
                secondary: secondaryPreview
            )
            let resolvedAltLabel: String?
            let resolvedAltValue: String?
            if let alternateCopyLabel, let alternateCopyValue, !alternateCopyValue.isEmpty {
                resolvedAltLabel = alternateCopyLabel
                resolvedAltValue = alternateCopyValue
            } else if let alt = ScalkCompactResultFormatter.alternateCopy(
                primary: primaryResult,
                secondary: secondaryPreview
            ) {
                resolvedAltLabel = alt.label
                resolvedAltValue = alt.value
            } else {
                resolvedAltLabel = nil
                resolvedAltValue = nil
            }

            let resolvedHistory: [ScalkIslandAnswerItem]
            if history.isEmpty {
                resolvedHistory = [
                    ScalkIslandAnswerItem(
                        expression: expression,
                        primaryResult: primaryResult,
                        secondaryPreview: secondaryPreview,
                        compactText: resolvedCompact,
                        alternateCopyLabel: resolvedAltLabel,
                        alternateCopyValue: resolvedAltValue
                    )
                ]
            } else {
                resolvedHistory = Array(history.suffix(5))
            }

            let maxIndex = max(0, resolvedHistory.count - 1)
            let clampedIndex = min(max(selectedIndex ?? maxIndex, 0), maxIndex)

            self.expression = expression
            self.primaryResult = primaryResult
            self.secondaryPreview = secondaryPreview
            self.compactText = resolvedCompact
            self.alternateCopyLabel = resolvedAltLabel
            self.alternateCopyValue = resolvedAltValue
            self.history = resolvedHistory
            self.selectedIndex = clampedIndex
            self.copiedFeedbackLabel = copiedFeedbackLabel
            self.copiedFeedbackUntil = copiedFeedbackUntil
            self.accentHex = accentHex
            self.bgHex = bgHex
            self.fgHex = fgHex
            self.isError = isError
            self.isAutoSession = isAutoSession
            self.updatedAt = updatedAt
        }

        public var hasHistoryNavigation: Bool {
            history.count > 1
        }

        public var isSteppedBack: Bool {
            history.count > 1 && selectedIndex < history.count - 1
        }

        public var canStepBackward: Bool {
            selectedIndex > 0
        }

        public var canStepForward: Bool {
            selectedIndex < history.count - 1
        }

        public var historyPositionLabel: String {
            "\(selectedIndex + 1)/\(max(1, history.count))"
        }

        public func activeCopiedFeedback(now: Date = Date()) -> String? {
            guard let label = copiedFeedbackLabel, !label.isEmpty else { return nil }
            if let until = copiedFeedbackUntil, now > until {
                return nil
            }
            return label
        }

        /// Returns a new `ContentState` stepped by `delta` (`-1` older, `+1` newer) through `history`.
        public func stepped(by delta: Int) -> ContentState {
            guard !history.isEmpty else { return self }
            let clamped = min(max(selectedIndex + delta, 0), history.count - 1)
            guard clamped != selectedIndex else { return self }
            let item = history[clamped]
            var next = self
            next.selectedIndex = clamped
            next.expression = item.expression
            next.primaryResult = item.primaryResult
            next.secondaryPreview = item.secondaryPreview
            next.compactText = item.compactText
            next.alternateCopyLabel = item.alternateCopyLabel
            next.alternateCopyValue = item.alternateCopyValue
            next.copiedFeedbackLabel = nil
            next.copiedFeedbackUntil = nil
            return next
        }
    }

    public var notebookName: String

    public init(notebookName: String = "Scratchpad") {
        self.notebookName = notebookName
    }
}

public extension Color {
    /// Parses a `#RRGGBB` or `RRGGBB` hex string into a SwiftUI `Color`.
    static func scalkHex(_ hex: String, fallback: Color = .primary) -> Color {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        }
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else {
            return fallback
        }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }
}
