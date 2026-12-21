// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

import ActivityKit
import AppIntents
import Foundation
import ScalkCore
import WidgetKit
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Intent Errors

/// Localized errors surfaced cleanly to Siri, Spotlight, and Shortcuts.
public enum ScalkIntentError: Error, Sendable, CustomLocalizedStringResourceConvertible {
    case emptyExpression
    case invalidInput(String)
    case evaluationFailed(String)

    public var localizedStringResource: LocalizedStringResource {
        switch self {
        case .emptyExpression:
            return "Please provide an expression to calculate."
        case .invalidInput(let message):
            return "\(message)"
        case .evaluationFailed(let message):
            return "\(message)"
        }
    }
}

// MARK: - Headless ScalkCore FFI Evaluator

private struct HeadlessEvalWireJSON: Decodable, Sendable {
    let ok: Bool
    let primary: String?
    let secondary: String?
    let secondaryIsExact: Bool?
    let exact: Bool?
    let error: String?

    enum CodingKeys: String, CodingKey {
        case ok
        case primary
        case secondary
        case secondaryIsExact = "secondary_is_exact"
        case exact
        case error
    }
}

private struct HeadlessEvalOutcome: Sendable {
    let ok: Bool
    let primary: String
    let secondaryPreview: String?
    let exact: Bool
    let error: String?
}

/// Lock-guarded persistent `ScalkEngine` wrapper shared across headless Siri, Shortcuts,
/// and Control Center invocations (reuses one engine via `scalk_engine_reset()`).
private final class HeadlessEngineBox: @unchecked Sendable {
    private let lock = NSLock()
    private var engine: OpaquePointer?

    init() {
        self.engine = scalk_engine_new()
    }

    deinit {
        if let engine {
            scalk_engine_free(engine)
        }
    }

    func evalJSON(expression: String, exactMode: Bool, angleDeg: Bool = false) -> Data? {
        lock.lock()
        defer { lock.unlock() }

        if engine == nil {
            engine = scalk_engine_new()
        }
        guard let engine else { return nil }

        scalk_engine_reset(engine)
        scalk_engine_configure(engine, exactMode, angleDeg, 12, 0, true)

        let personalLibrary = ScalkPersonalLibraryStore.load()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !personalLibrary.isEmpty,
           let libPtr = personalLibrary.withCString({ scalk_eval_buffer_json(engine, $0) }) {
            scalk_string_free(libPtr)
        }

        guard let rawPtr = expression.withCString({ scalk_eval_json(engine, $0) }) else {
            return nil
        }
        defer { scalk_string_free(rawPtr) }
        return Data(bytes: rawPtr, count: strlen(rawPtr))
    }
}

/// Swift 6 concurrency-safe in-process bridge over `ScalkCore` C FFI.
/// Compiled into both `ScalkApp` and `ScalkWidgets`, reusing a single lock-guarded `ScalkEngine`.
private enum ScalkHeadlessCore: Sendable {
    private static let sharedEngine = HeadlessEngineBox()

    static func evaluate(expression: String, exactMode: Bool, angleDeg: Bool = false) -> HeadlessEvalOutcome {
        guard let data = sharedEngine.evalJSON(expression: expression, exactMode: exactMode, angleDeg: angleDeg) else {
            return HeadlessEvalOutcome(
                ok: false,
                primary: "",
                secondaryPreview: nil,
                exact: exactMode,
                error: "No response from scalk core."
            )
        }

        guard let decoded = try? JSONDecoder().decode(HeadlessEvalWireJSON.self, from: data) else {
            return HeadlessEvalOutcome(
                ok: false,
                primary: "",
                secondaryPreview: nil,
                exact: exactMode,
                error: "Malformed evaluation response from scalk core."
            )
        }

        let secondaryPreview: String?
        if let rawSec = decoded.secondary?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawSec.isEmpty,
           !isRadixLiteral(rawSec) {
            if rawSec.hasPrefix("=") || rawSec.hasPrefix("≈") || rawSec.hasPrefix("~") || rawSec.contains("∠") {
                secondaryPreview = rawSec
            } else {
                let prefix = (decoded.secondaryIsExact == true) ? "= " : "≈ "
                secondaryPreview = "\(prefix)\(rawSec)"
            }
        } else {
            secondaryPreview = nil
        }

        return HeadlessEvalOutcome(
            ok: decoded.ok,
            primary: decoded.primary ?? "",
            secondaryPreview: secondaryPreview,
            exact: decoded.exact ?? exactMode,
            error: decoded.error
        )
    }

    static func persistSnapshot(
        expression: String,
        outcome: HeadlessEvalOutcome,
        previous: ScalkWidgetSnapshot
    ) {
        let updated = ScalkWidgetSnapshot(
            expression: expression,
            primaryResult: outcome.primary,
            secondaryPreview: outcome.secondaryPreview,
            notebookName: previous.notebookName,
            themeBgHex: previous.themeBgHex,
            themeFgHex: previous.themeFgHex,
            outputAccentHex: previous.isError ? "#A6E3A1" : previous.outputAccentHex,
            isDark: previous.isDark,
            exactMode: previous.exactMode,
            isError: false,
            updatedAt: Date(),
            thousandsSeparator: previous.thousandsSeparator,
            angleDeg: previous.angleDeg,
            unitTokHex: previous.unitTokHex
        )
        updated.saveToAppGroup()
        WidgetCenter.shared.reloadTimelines(ofKind: ScalkAppConstants.widgetKindQuick)
    }

    static func isRadixLiteral(_ raw: String) -> Bool {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasPrefix("=") || s.hasPrefix("≈") || s.hasPrefix("~") {
            s = String(s.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if s.hasPrefix("-") || s.hasPrefix("+") {
            s.removeFirst()
        }
        return s.hasPrefix("0x") || s.hasPrefix("0b") || s.hasPrefix("0o")
    }

    static func formatScalar(_ value: Double) -> String {
        if value.rounded() == value && abs(value) < 1e15 {
            return String(Int64(value))
        }
        return String(value)
    }

    static func formatUnitToken(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains(where: { $0.isWhitespace || $0 == "\"" || $0 == "\\" }) {
            let escaped = trimmed
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            return "\"\(escaped)\""
        }
        return trimmed
    }
}

// MARK: - Launch Intent (Lock Screen, Control Center, Action Button & Siri)

/// AppIntent launching scalk directly from Lock Screen, Control Center, Action Button, or Siri.
/// Uses modern iOS 26 `supportedModes` + `authenticationPolicy` so Lock Screen taps prompt Face ID cleanly.
public struct OpenScalkIntent: AppIntent {
    public static let title: LocalizedStringResource = "Open scalk"
    public static let description = IntentDescription(
        "Launch the scalk exact symbolic and scientific calculator immediately."
    )
    public static let supportedModes: IntentModes = .foreground
    public static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    public init() {}

    public func perform() async throws -> some IntentResult {
        .result()
    }
}

/// AppIntent opening `scalk://open` directly from the Control Center / Lock Screen "Quick Calculate" control.
public struct QuickCalculateScalkIntent: AppIntent {
    public static let title: LocalizedStringResource = "Quick Calculate"
    public static let description = IntentDescription(
        "Open scalk directly to the scratchpad via scalk://open for a quick calculation."
    )
    public static let supportedModes: IntentModes = .foreground
    public static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    public init() {}

    public func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(ScalkAppConstants.openURL))
    }
}

// MARK: - Headless Siri, Spotlight & Shortcuts Math Intents

/// Evaluates any scalk prefix/infix/symbolic/unit expression directly in-process via `ScalkCore` C FFI
/// without opening the app UI, updates the shared widget snapshot, and speaks/returns the result.
public struct EvaluateScalkIntent: AppIntent {
    public static let title: LocalizedStringResource = "Calculate with scalk"
    public static let description = IntentDescription(
        "Evaluate an exact rational, symbolic, scientific, or physical unit expression using scalk without opening the app."
    )
    public static let supportedModes: IntentModes = .background

    @Parameter(
        title: "Expression",
        description: "A scalk expression such as * 5 6, / 355 226, or cv 100 fpm m/s."
    )
    public var expression: String

    public static var parameterSummary: some ParameterSummary {
        Summary("Calculate \(\.$expression) with scalk")
    }

    public init() {
        self.expression = ""
    }

    public init(expression: String) {
        self.expression = expression
    }

    public func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ScalkIntentError.emptyExpression
        }

        let previous = ScalkWidgetSnapshot.loadFromAppGroup()
        let outcome = ScalkHeadlessCore.evaluate(
            expression: trimmed,
            exactMode: previous.exactMode,
            angleDeg: previous.angleDeg
        )

        guard outcome.ok else {
            throw ScalkIntentError.evaluationFailed(outcome.error ?? "Evaluation failed.")
        }

        ScalkHeadlessCore.persistSnapshot(
            expression: trimmed,
            outcome: outcome,
            previous: previous
        )

        let dialogText: String
        if let secondary = outcome.secondaryPreview, !secondary.isEmpty {
            dialogText = "\(outcome.primary) (\(secondary))"
        } else {
            dialogText = outcome.primary
        }

        return .result(
            value: outcome.primary,
            dialog: IntentDialog(stringLiteral: dialogText)
        )
    }
}

/// Converts physical quantities (SI, Imperial, HVAC, affine temperatures, compound units) in-process via `ScalkCore`.
public struct ConvertUnitsIntent: AppIntent {
    public static let title: LocalizedStringResource = "Convert Units with scalk"
    public static let description = IntentDescription(
        "Convert a numeric value between physical units (such as fpm to m/s or degF to degC) using scalk."
    )
    public static let supportedModes: IntentModes = .background

    @Parameter(title: "Value", description: "Numeric amount to convert.")
    public var value: Double

    @Parameter(title: "From Unit", description: "Source unit symbol or name (e.g. fpm, degF, psi).")
    public var fromUnit: String

    @Parameter(title: "To Unit", description: "Target unit symbol or name (e.g. m/s, degC, kPa).")
    public var toUnit: String

    public static var parameterSummary: some ParameterSummary {
        Summary("Convert \(\.$value) \(\.$fromUnit) to \(\.$toUnit)")
    }

    public init() {
        self.value = 1
        self.fromUnit = "m"
        self.toUnit = "ft"
    }

    public init(value: Double, fromUnit: String, toUnit: String) {
        self.value = value
        self.fromUnit = fromUnit
        self.toUnit = toUnit
    }

    public func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        guard value.isFinite else {
            throw ScalkIntentError.invalidInput("Value must be a finite number.")
        }

        let cleanedFrom = fromUnit.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedTo = toUnit.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedFrom.isEmpty, !cleanedTo.isEmpty else {
            throw ScalkIntentError.invalidInput("Both source and target units are required.")
        }

        let scalarToken = ScalkHeadlessCore.formatScalar(value)
        let fromToken = ScalkHeadlessCore.formatUnitToken(cleanedFrom)
        let toToken = ScalkHeadlessCore.formatUnitToken(cleanedTo)
        let expr = "cv \(scalarToken) \(fromToken) \(toToken)"

        let previous = ScalkWidgetSnapshot.loadFromAppGroup()
        let outcome = ScalkHeadlessCore.evaluate(
            expression: expr,
            exactMode: previous.exactMode,
            angleDeg: previous.angleDeg
        )

        guard outcome.ok else {
            throw ScalkIntentError.evaluationFailed(outcome.error ?? "Unit conversion failed.")
        }

        ScalkHeadlessCore.persistSnapshot(
            expression: expr,
            outcome: outcome,
            previous: previous
        )

        let dialogText: String
        if let secondary = outcome.secondaryPreview, !secondary.isEmpty {
            dialogText = "\(scalarToken) \(cleanedFrom) is \(outcome.primary) (\(secondary))"
        } else {
            dialogText = "\(scalarToken) \(cleanedFrom) is \(outcome.primary)"
        }

        return .result(
            value: outcome.primary,
            dialog: IntentDialog(stringLiteral: dialogText)
        )
    }
}

// MARK: - Interactive Widget & Dynamic Island Intents

/// Applies a 1-tap quick transform (`+15%`, `+18%`, `/2`, `degF->degC`, `USD->EUR`, `in->mm`)
/// to the latest shared widget result via `ScalkHeadlessCore`, saves the updated snapshot,
/// reloads `ScalkQuickWidget`, and copies the new answer to the clipboard.
public struct QuickTransformResultIntent: AppIntent {
    public static let title: LocalizedStringResource = "Quick Transform scalk Result"
    public static let description = IntentDescription(
        "Apply a quick percentage, division, or unit transform to the latest scalk widget result and copy the new answer."
    )
    public static let supportedModes: IntentModes = .background

    @Parameter(title: "Transform")
    public var transform: String

    public init() {
        self.transform = "+15%"
    }

    public init(transform: String) {
        self.transform = transform
    }

    public static func buildExpression(
        primaryResult: String,
        transform: String
    ) -> (evalExpr: String, displayExpr: String)? {
        let trimmedPrimary = primaryResult.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPrimary.isEmpty,
              !trimmedPrimary.hasPrefix("#<"),
              !trimmedPrimary.hasPrefix("[")
        else {
            return nil
        }

        let normalizedPrimary = trimmedPrimary
            .replacingOccurrences(of: "°F", with: "degF")
            .replacingOccurrences(of: "°C", with: "degC")
            .replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: "Ω", with: "Ohm")
            .replacingOccurrences(of: "μ", with: "u")

        let split = ScalkCompactResultFormatter.splitUnitSuffix(from: normalizedPrimary)
        let rawValue = split.value
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "\u{2009}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawValue.isEmpty else { return nil }

        let unitPart = split.unit?.trimmingCharacters(in: .whitespacesAndNewlines)
        let kind = transform.trimmingCharacters(in: .whitespacesAndNewlines)

        switch kind {
        case "+15%", "+18%":
            let pct = String(kind.dropFirst())
            if let unitPart, !unitPart.isEmpty {
                let unitToken = ScalkHeadlessCore.formatUnitToken(unitPart)
                return ("(u (\(rawValue)) \(unitToken)) + \(pct)", "\(trimmedPrimary) + \(pct)")
            }
            return ("(\(rawValue)) + \(pct)", "\(rawValue) + \(pct)")

        case "/2", "÷2":
            if let unitPart, !unitPart.isEmpty {
                let unitToken = ScalkHeadlessCore.formatUnitToken(unitPart)
                return ("(u (\(rawValue)) \(unitToken)) / 2", "\(trimmedPrimary) / 2")
            }
            return ("(\(rawValue)) / 2", "\(rawValue) / 2")

        case "degF->degC":
            return ("cv (\(rawValue)) degF degC", "\(rawValue) °F -> °C")

        case "USD->EUR":
            return ("cv (\(rawValue)) USD EUR", "\(rawValue) USD -> EUR")

        case "in->mm":
            return ("cv (\(rawValue)) in mm", "\(rawValue) in -> mm")

        default:
            let arrowParts = kind.components(separatedBy: "->")
            if arrowParts.count == 2 {
                let fromU = arrowParts[0].trimmingCharacters(in: .whitespacesAndNewlines)
                let toU = arrowParts[1].trimmingCharacters(in: .whitespacesAndNewlines)
                if !fromU.isEmpty, !toU.isEmpty {
                    let fromTok = ScalkHeadlessCore.formatUnitToken(fromU)
                    let toTok = ScalkHeadlessCore.formatUnitToken(toU)
                    return ("cv (\(rawValue)) \(fromTok) \(toTok)", "\(rawValue) \(fromU) -> \(toU)")
                }
            }
            return nil
        }
    }

    public func perform() async throws -> some IntentResult {
        let previous = ScalkWidgetSnapshot.loadFromAppGroup()
        guard !previous.isError,
              let built = Self.buildExpression(
                primaryResult: previous.primaryResult,
                transform: transform
              )
        else {
            return .result()
        }

        let outcome = ScalkHeadlessCore.evaluate(
            expression: built.evalExpr,
            exactMode: previous.exactMode,
            angleDeg: previous.angleDeg
        )

        guard outcome.ok, !outcome.primary.isEmpty else {
            return .result()
        }

        ScalkHeadlessCore.persistSnapshot(
            expression: built.displayExpr,
            outcome: outcome,
            previous: previous
        )

        #if canImport(UIKit)
        let copied = outcome.primary
        await MainActor.run {
            UIPasteboard.general.string = copied
        }
        #endif

        return .result()
    }
}

/// Copies either the displayed primary answer (`"primary"`) or the smart clean decimal / bare
/// numeric payload (`"alternate"`) directly from the active Dynamic Island state (respecting
/// history stepper position), falling back to the shared widget snapshot for Home Screen widgets.
/// Displays brief `✓ Copied` confirmation directly inside the Live Activity.
public struct CopyLatestResultIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "Copy scalk Result"
    public static let description = IntentDescription(
        "Copy the selected scalk calculation result to the clipboard."
    )
    public static let supportedModes: IntentModes = .background
    public static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Copy Mode")
    public var mode: String

    public init() {
        self.mode = "primary"
    }

    public init(mode: String) {
        self.mode = mode
    }

    public func perform() async throws -> some IntentResult {
        let runningActivities = Activity<ScalkActivityAttributes>.activities.filter {
            $0.activityState == .active || $0.activityState == .stale
        }

        let textToCopy: String
        let feedbackText: String
        if let active = runningActivities.first {
            let state = active.content.state
            if mode == "alternate", let alt = state.alternateCopyValue, !alt.isEmpty {
                textToCopy = alt
                feedbackText = state.alternateCopyLabel == "Copy ≈" ? "Copied ≈" : "Copied #"
            } else {
                textToCopy = state.primaryResult
                feedbackText = "Copied"
            }
        } else {
            textToCopy = ScalkWidgetSnapshot.loadFromAppGroup().primaryResult
            feedbackText = "Copied"
        }

        guard !textToCopy.isEmpty else { return .result() }

        #if canImport(UIKit)
        await MainActor.run {
            UIPasteboard.general.string = textToCopy
        }
        #endif

        // Show crisp transient confirmation right inside the active Dynamic Island / Lock Screen banner
        if !runningActivities.isEmpty {
            let until = Date().addingTimeInterval(2.0)
            for activity in runningActivities {
                var updated = activity.content.state
                updated.copiedFeedbackLabel = feedbackText
                updated.copiedFeedbackUntil = until
                let content = ActivityContent(state: updated, staleDate: activity.content.staleDate)
                await activity.update(content)
            }

            try? await Task.sleep(for: .milliseconds(1500))

            for activity in Activity<ScalkActivityAttributes>.activities
            where activity.activityState == .active || activity.activityState == .stale {
                var cleared = activity.content.state
                if cleared.copiedFeedbackUntil == until {
                    cleared.copiedFeedbackLabel = nil
                    cleared.copiedFeedbackUntil = nil
                    let content = ActivityContent(state: cleared, staleDate: activity.content.staleDate)
                    await activity.update(content)
                }
            }
        }

        return .result()
    }
}

/// Steps backward (`delta = -1`) or forward (`delta = +1`) through the last 5 valid tape answers
/// directly inside the expanded Dynamic Island / Lock Screen Live Activity without launching `scalk`.
public struct StepLiveActivityHistoryIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "Step scalk Island History"
    public static let description = IntentDescription(
        "Step through your recent valid calculation answers directly in the Dynamic Island."
    )
    public static let supportedModes: IntentModes = .background

    @Parameter(title: "Step Delta")
    public var delta: Int

    public init() {
        self.delta = -1
    }

    public init(delta: Int) {
        self.delta = delta
    }

    public func perform() async throws -> some IntentResult {
        for activity in Activity<ScalkActivityAttributes>.activities
        where activity.activityState == .active || activity.activityState == .stale {
            let stepped = activity.content.state.stepped(by: delta)
            if stepped != activity.content.state {
                let content = ActivityContent(state: stepped, staleDate: activity.content.staleDate)
                await activity.update(content)
            }
        }
        return .result()
    }
}

/// Dismisses active `scalk` Dynamic Island and Lock Screen Live Activities right from the expanded Island
/// and clears persisted pin state so the next calculation never silently resurrects it.
public struct UnpinLiveActivityIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "Dismiss scalk Live Activity"
    public static let description = IntentDescription(
        "End the active scalk Dynamic Island and Lock Screen Live Activity."
    )
    public static let supportedModes: IntentModes = .background

    public init() {}

    public func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(false, forKey: ScalkAppConstants.pinDynamicIslandPrefKey)
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: ScalkAppConstants.islandUserDismissedKey)
        for activity in Activity<ScalkActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        return .result()
    }
}
