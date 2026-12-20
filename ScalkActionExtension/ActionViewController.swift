// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

import Foundation
import Observation
import ScalkCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Text Sanitizer

/// Normalizes real-world copied text (currency, thousands commas, Unicode operators,
/// temperature symbols, and multi-line number lists) into clean scalk expressions.
private enum ScalkActionSanitizer: Sendable {
    private static let btuRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?i)\bBTU/hr\b"#
    )
    private static let currencyRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"[$€£¥]\s*(?=[0-9.])"#
    )
    private static let thousandsCommaRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?<=\d),(?=\d{3}(?!\d))"#
    )
    private static let multiSpaceRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"[ \t]{2,}"#
    )

    static func sanitize(_ raw: String) -> String {
        let normalizedNewlines = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{200B}", with: "")
            .replacingOccurrences(of: "\u{FEFF}", with: "")

        let lines = normalizedNewlines
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard !lines.isEmpty else { return "" }

        if lines.count >= 2 {
            let numericLines = lines.compactMap { parseStandaloneNumberLine($0) }
            if numericLines.count == lines.count {
                return "(+ \(numericLines.joined(separator: " ")))"
            }
            return lines.map { sanitizeLine($0) }.joined(separator: "\n")
        }

        return sanitizeLine(lines[0])
    }

    private static func parseStandaloneNumberLine(_ line: String) -> String? {
        var cleaned = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("•") || cleaned.hasPrefix("·") {
            cleaned = String(cleaned.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        cleaned = sanitizeLine(cleaned)
            .replacingOccurrences(of: " ", with: "")
        guard !cleaned.isEmpty else { return nil }
        // Reject scientific notation ambiguity or trailing operators; accept pure signed decimal/int literals.
        guard let value = Double(cleaned), value.isFinite else { return nil }
        // Ensure the string contains at least one ASCII digit and no letters like "nan"/"inf"
        guard cleaned.contains(where: { $0.isASCII && $0.isNumber }),
              !cleaned.lowercased().contains("inf"),
              !cleaned.lowercased().contains("nan")
        else {
            return nil
        }
        return cleaned
    }

    private static func sanitizeLine(_ input: String) -> String {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }

        // Unicode operators & punctuation -> ASCII scalk syntax
        let replacements: [(String, String)] = [
            ("×", "*"),
            ("✕", "*"),
            ("✖", "*"),
            ("÷", "/"),
            ("−", "-"),
            ("–", "-"),
            ("—", "-"),
            ("“", "\""),
            ("”", "\""),
            ("‘", "'"),
            ("’", "'"),
            ("℉", " degF"),
            ("℃", " degC"),
            ("°F", " degF"),
            ("°C", " degC"),
            ("°f", " degF"),
            ("°c", " degC"),
        ]
        for (target, replacement) in replacements {
            s = s.replacingOccurrences(of: target, with: replacement)
        }

        // Normalize BTU/hr -> BTU/h (case-insensitive)
        s = replaceRegex(in: s, regex: btuRegex, with: "BTU/h")

        // Strip currency symbols immediately before numbers (e.g., "$1,482.35", "-$50.00", "€ 25")
        s = replaceRegex(in: s, regex: currencyRegex, with: "")

        // Strip thousands-separator commas inside numbers while preserving function/vector commas
        var previous = ""
        var iterations = 0
        while s != previous && iterations < 6 {
            previous = s
            s = replaceRegex(in: s, regex: thousandsCommaRegex, with: "")
            iterations += 1
        }

        // Collapse repeated horizontal spaces
        s = replaceRegex(in: s, regex: multiSpaceRegex, with: " ")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func replaceRegex(in text: String, regex: NSRegularExpression?, with template: String) -> String {
        guard let regex else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }
}

// MARK: - In-Process ScalkCore FFI Evaluator

private struct ActionEvalWireJSON: Decodable, Sendable {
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

private struct ActionBufferEntryWireJSON: Decodable, Sendable {
    let isComment: Bool?
    let result: ActionEvalWireJSON?

    enum CodingKeys: String, CodingKey {
        case isComment = "is_comment"
        case result
    }
}

private struct ActionBufferWireJSON: Decodable, Sendable {
    let ok: Bool
    let entries: [ActionBufferEntryWireJSON]?
    let ans: ActionEvalWireJSON?
}

private struct ScalkActionEvalOutcome: Equatable, Sendable {
    let ok: Bool
    let primary: String
    let secondaryPreview: String?
    let exact: Bool
    let error: String?
}

/// Persistent lock-guarded `ScalkEngine` wrapper for the Action Extension.
/// Reuses one Rust engine instance across keystrokes via `scalk_engine_reset()` and frees on `deinit`.
private final class ScalkActionEvaluator: @unchecked Sendable {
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

    func evaluate(expression: String, exactMode: Bool, angleDeg: Bool) -> ScalkActionEvalOutcome {
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ScalkActionEvalOutcome(
                ok: false,
                primary: "",
                secondaryPreview: nil,
                exact: exactMode,
                error: nil
            )
        }

        lock.lock()
        defer { lock.unlock() }

        if engine == nil {
            engine = scalk_engine_new()
        }
        guard let engine else {
            return ScalkActionEvalOutcome(
                ok: false,
                primary: "",
                secondaryPreview: nil,
                exact: exactMode,
                error: "Unable to initialize the scalk math engine."
            )
        }

        scalk_engine_reset(engine)
        scalk_engine_configure(engine, exactMode, angleDeg, 12, 0, true)

        let personalLibrary = ScalkPersonalLibraryStore.load()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !personalLibrary.isEmpty,
           let libPtr = personalLibrary.withCString({ scalk_eval_buffer_json(engine, $0) }) {
            scalk_string_free(libPtr)
        }

        if trimmed.contains("\n") {
            return Self.evaluateBuffer(engine: engine, buffer: trimmed, exactMode: exactMode)
        }
        return Self.evaluateSingle(engine: engine, expression: trimmed, exactMode: exactMode)
    }

    private static func evaluateSingle(
        engine: OpaquePointer,
        expression: String,
        exactMode: Bool
    ) -> ScalkActionEvalOutcome {
        guard let rawPtr = expression.withCString({ scalk_eval_json(engine, $0) }) else {
            return ScalkActionEvalOutcome(
                ok: false,
                primary: "",
                secondaryPreview: nil,
                exact: exactMode,
                error: "No response from scalk core."
            )
        }

        let data: Data = {
            defer { scalk_string_free(rawPtr) }
            return Data(bytes: rawPtr, count: strlen(rawPtr))
        }()

        guard let decoded = try? JSONDecoder().decode(ActionEvalWireJSON.self, from: data) else {
            return ScalkActionEvalOutcome(
                ok: false,
                primary: "",
                secondaryPreview: nil,
                exact: exactMode,
                error: "Malformed evaluation response."
            )
        }

        return outcome(from: decoded, fallbackExact: exactMode)
    }

    private static func evaluateBuffer(
        engine: OpaquePointer,
        buffer: String,
        exactMode: Bool
    ) -> ScalkActionEvalOutcome {
        guard let rawPtr = buffer.withCString({ scalk_eval_buffer_json(engine, $0) }) else {
            return ScalkActionEvalOutcome(
                ok: false,
                primary: "",
                secondaryPreview: nil,
                exact: exactMode,
                error: "No response from scalk core."
            )
        }

        let data: Data = {
            defer { scalk_string_free(rawPtr) }
            return Data(bytes: rawPtr, count: strlen(rawPtr))
        }()

        guard let decoded = try? JSONDecoder().decode(ActionBufferWireJSON.self, from: data) else {
            return ScalkActionEvalOutcome(
                ok: false,
                primary: "",
                secondaryPreview: nil,
                exact: exactMode,
                error: "Malformed evaluation response."
            )
        }

        if let ans = decoded.ans, ans.ok {
            return outcome(from: ans, fallbackExact: exactMode)
        }
        if let lastError = decoded.entries?.reversed().compactMap(\.result).first(where: { !$0.ok }) {
            return outcome(from: lastError, fallbackExact: exactMode)
        }
        return ScalkActionEvalOutcome(
            ok: false,
            primary: "",
            secondaryPreview: nil,
            exact: exactMode,
            error: "No evaluable expression found."
        )
    }

    private static func outcome(from wire: ActionEvalWireJSON, fallbackExact: Bool) -> ScalkActionEvalOutcome {
        let secondaryPreview = formatSecondary(
            raw: wire.secondary,
            isExact: wire.secondaryIsExact ?? false
        )
        return ScalkActionEvalOutcome(
            ok: wire.ok,
            primary: wire.primary ?? "",
            secondaryPreview: secondaryPreview,
            exact: wire.exact ?? fallbackExact,
            error: wire.error
        )
    }

    private static func formatSecondary(raw: String?, isExact: Bool) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              !isRadixLiteral(trimmed)
        else {
            return nil
        }

        if trimmed.hasPrefix("=")
            || trimmed.hasPrefix("≈")
            || trimmed.hasPrefix("~")
            || trimmed.hasPrefix("±")
            || trimmed.contains("∠")
            || trimmed.contains("h ")
            || trimmed.contains("m ") {
            return trimmed
        }
        guard let firstChar = trimmed.first,
              firstChar.isNumber || firstChar == "-" || firstChar == "+" || firstChar == "."
        else {
            return trimmed
        }
        let prefix = isExact ? "= " : "≈ "
        return "\(prefix)\(trimmed)"
    }

    private static func isRadixLiteral(_ raw: String) -> Bool {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasPrefix("=") || s.hasPrefix("≈") || s.hasPrefix("~") {
            s = String(s.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if s.hasPrefix("-") || s.hasPrefix("+") {
            s.removeFirst()
        }
        return s.hasPrefix("0x") || s.hasPrefix("0b") || s.hasPrefix("0o")
    }
}

// MARK: - View Model

@MainActor
@Observable
private final class ScalkActionViewModel {
    var expression: String = ""
    var isLoading: Bool = true
    var exactMode: Bool
    var angleDeg: Bool
    var themeBgHex: String
    var themeFgHex: String
    var outputAccentHex: String
    var isDark: Bool
    var notebookName: String
    var thousandsSeparator: ScalkThousandsSeparator
    var outcome: ScalkActionEvalOutcome?
    var copiedFeedback: String?

    private let evaluator = ScalkActionEvaluator()
    private var evalTask: Task<Void, Never>?
    private var evalGeneration: UInt64 = 0
    private var feedbackResetTask: Task<Void, Never>?

    init() {
        let snapshot = ScalkWidgetSnapshot.loadFromAppGroup()
        self.exactMode = snapshot.exactMode
        self.angleDeg = snapshot.angleDeg
        self.themeBgHex = snapshot.themeBgHex
        self.themeFgHex = snapshot.themeFgHex
        self.outputAccentHex = snapshot.outputAccentHex
        self.isDark = snapshot.isDark
        self.notebookName = snapshot.notebookName
        self.thousandsSeparator = snapshot.thousandsSeparator
    }

    var formattedPrimaryResult: String {
        guard let outcome, outcome.ok else { return "" }
        return ScalkNumberDisplayFormatter.format(outcome.primary, style: thousandsSeparator)
    }

    var formattedSecondaryPreview: String? {
        guard let secondary = outcome?.secondaryPreview, !secondary.isEmpty else { return nil }
        return ScalkNumberDisplayFormatter.format(secondary, style: thousandsSeparator)
    }

    var alternateCopy: (label: String, value: String)? {
        guard let outcome, outcome.ok, !outcome.primary.isEmpty else { return nil }
        return ScalkCompactResultFormatter.alternateCopy(
            primary: outcome.primary,
            secondary: outcome.secondaryPreview
        )
    }

    var deepLinkURL: URL {
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ScalkAppConstants.openURL }
        var components = URLComponents()
        components.scheme = "scalk"
        components.host = "eval"
        components.queryItems = [URLQueryItem(name: "expr", value: trimmed)]
        return components.url ?? ScalkAppConstants.openURL
    }

    func applyExtractedText(_ raw: String?) {
        isLoading = false
        let sanitized = ScalkActionSanitizer.sanitize(raw ?? "")
        expression = sanitized
        evaluate(immediate: true)
    }

    func evaluate(immediate: Bool = false) {
        evalTask?.cancel()
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            evalGeneration &+= 1
            outcome = nil
            return
        }

        evalGeneration &+= 1
        let generation = evalGeneration
        let exact = exactMode
        let deg = angleDeg
        let engine = evaluator

        evalTask = Task { @MainActor [weak self] in
            if !immediate {
                try? await Task.sleep(for: .milliseconds(80))
                guard !Task.isCancelled else { return }
            }
            let result = await Task.detached(priority: .userInitiated) {
                engine.evaluate(expression: trimmed, exactMode: exact, angleDeg: deg)
            }.value
            guard !Task.isCancelled, let self, self.evalGeneration == generation else { return }
            self.outcome = result
        }
    }

    func copyPrimary() {
        guard let outcome, outcome.ok, !outcome.primary.isEmpty else { return }
        UIPasteboard.general.string = outcome.primary
        triggerCopyFeedback("Copied")
    }

    func copyAlternate() {
        guard let alt = alternateCopy else { return }
        UIPasteboard.general.string = alt.value
        let label = alt.label == "Copy ≈" ? "Copied ≈" : "Copied #"
        triggerCopyFeedback(label)
    }

    func cancelTasks() {
        evalTask?.cancel()
        evalTask = nil
        feedbackResetTask?.cancel()
        feedbackResetTask = nil
    }

    private func triggerCopyFeedback(_ label: String) {
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.success)
        copiedFeedback = label
        feedbackResetTask?.cancel()
        feedbackResetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1600))
            guard !Task.isCancelled else { return }
            self?.copiedFeedback = nil
        }
    }
}

// MARK: - SwiftUI Extension View

private struct ScalkActionExtensionView: View {
    @Bindable var model: ScalkActionViewModel
    let onOpenInScalk: @MainActor (URL, @escaping @MainActor @Sendable (URL) -> Void) -> Void
    let onDone: @MainActor () -> Void

    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @FocusState private var isExpressionFocused: Bool

    private var useSolidFallback: Bool {
        reduceTransparency || colorSchemeContrast == .increased
    }

    private var bgColor: Color {
        Color.scalkHex(
            model.themeBgHex,
            fallback: model.isDark
                ? Color(red: 0.086, green: 0.086, blue: 0.118)
                : Color(red: 0.96, green: 0.96, blue: 0.98)
        )
    }

    private var fgColor: Color {
        Color.scalkHex(model.themeFgHex, fallback: model.isDark ? .white : .black)
    }

    private var accentColor: Color {
        Color.scalkHex(model.outputAccentHex, fallback: .accentColor)
    }

    private var errorColor: Color {
        Color.scalkHex(model.isDark ? "#F7768E" : "#C62828", fallback: .red)
    }

    private var cardSurfaceColor: Color {
        if useSolidFallback {
            return model.isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.06)
        }
        return model.isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.04)
    }

    private var cardBorderColor: Color {
        fgColor.opacity(useSolidFallback ? 0.34 : 0.16)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    expressionCard
                    resultCard
                    actionDock
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(bgColor.ignoresSafeArea())
            .navigationTitle("Calculate in scalk")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(bgColor, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: 4) {
                        Text("λ")
                            .font(.scalkWidgetMono(size: 17, weight: .bold))
                            .foregroundStyle(accentColor)
                        Text("scalk")
                            .font(.scalkWidgetMono(size: 14, weight: .semibold))
                            .foregroundStyle(fgColor.opacity(0.78))
                    }
                    .accessibilityHidden(true)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        isExpressionFocused = false
                        onDone()
                    }
                    .font(.scalkWidgetMono(size: 14, weight: .semibold))
                    .foregroundStyle(accentColor)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        isExpressionFocused = false
                        model.evaluate(immediate: true)
                    }
                    .font(.scalkWidgetMono(size: 14, weight: .semibold))
                    .foregroundStyle(accentColor)
                }
            }
        }
        .preferredColorScheme(model.isDark ? .dark : .light)
        .onChange(of: model.expression) { _, _ in
            model.evaluate(immediate: false)
        }
        .onChange(of: model.exactMode) { _, _ in
            model.evaluate(immediate: true)
        }
    }

    private var expressionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("EXPRESSION")
                    .font(.scalkWidgetMono(size: 11, weight: .semibold))
                    .foregroundStyle(fgColor.opacity(0.62))
                Spacer()
                Button {
                    model.exactMode.toggle()
                } label: {
                    Text(model.exactMode ? "Exact" : "Decimal")
                        .font(.scalkWidgetMono(size: 11, weight: .semibold))
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .modifier(
                            ActionGlassSurfaceModifier(
                                shape: Capsule(),
                                tint: accentColor.opacity(model.isDark ? 0.22 : 0.16),
                                solidFill: cardSurfaceColor,
                                borderColor: accentColor.opacity(0.42),
                                isDark: model.isDark,
                                interactive: true,
                                useSolidFallback: useSolidFallback
                            )
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Toggle exact rational or decimal mode")
                .accessibilityValue(model.exactMode ? "Exact" : "Decimal")
            }

            HStack(alignment: .center, spacing: 4) {
                TextField(
                    "",
                    text: $model.expression,
                    prompt: Text("Enter expression…").foregroundStyle(fgColor.opacity(0.42)),
                    axis: .vertical
                )
                .font(.scalkWidgetMono(size: 16, weight: .regular))
                .foregroundStyle(fgColor)
                .tint(accentColor)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .lineLimit(1...6)
                .focused($isExpressionFocused)
                .submitLabel(.done)
                .onSubmit {
                    isExpressionFocused = false
                    model.evaluate(immediate: true)
                }
                .padding(.vertical, 6)

                if !model.expression.isEmpty {
                    Button {
                        model.expression = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(fgColor.opacity(0.55))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear expression")
                }
            }
            .frame(minHeight: 44)
            .padding(.leading, 12)
            .padding(.trailing, model.expression.isEmpty ? 12 : 4)
            .padding(.vertical, 4)
            .background(cardSurfaceColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(cardBorderColor, lineWidth: useSolidFallback ? 1.5 : 1)
            )
        }
    }

    private var resultCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.isLoading {
                HStack(spacing: 10) {
                    ProgressView()
                        .tint(accentColor)
                    Text("Evaluating selection…")
                        .font(.scalkWidgetMono(size: 14, weight: .regular))
                        .foregroundStyle(fgColor.opacity(0.68))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            } else if let outcome = model.outcome {
                if outcome.ok {
                    let secondary = model.formattedSecondaryPreview
                    let combinedResultLabel: String = {
                        if let secondary, !secondary.isEmpty {
                            return "Result, \(model.formattedPrimaryResult), \(secondary)"
                        }
                        return "Result, \(model.formattedPrimaryResult)"
                    }()
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("; =>")
                                .font(.scalkWidgetMono(size: 14, weight: .medium))
                                .foregroundStyle(fgColor.opacity(0.52))
                                .accessibilityHidden(true)
                            Text(model.formattedPrimaryResult)
                                .font(.scalkWidgetMono(size: 22, weight: .bold))
                                .contentTransition(reduceMotion ? .identity : .numericText())
                                .foregroundStyle(accentColor)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        if let secondary, !secondary.isEmpty {
                            Text(secondary)
                                .font(.scalkWidgetMono(size: 14, weight: .regular))
                                .foregroundStyle(fgColor.opacity(0.72))
                                .textSelection(.enabled)
                                .padding(.leading, 44)
                        }
                    }
                    .padding(16)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(combinedResultLabel)
                } else if let error = outcome.error, !error.isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        Text("; !")
                            .font(.scalkWidgetMono(size: 14, weight: .bold))
                            .foregroundStyle(errorColor)
                            .accessibilityHidden(true)
                        Text(error)
                            .font(.scalkWidgetMono(size: 14, weight: .regular))
                            .foregroundStyle(errorColor)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(16)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Error, \(error)")
                }
            } else {
                Text("Type or edit a math expression above to calculate offline with scalk.")
                    .font(.scalkWidgetMono(size: 13, weight: .regular))
                    .foregroundStyle(fgColor.opacity(0.62))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
        }
        .background(cardSurfaceColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    (model.outcome?.ok == true ? accentColor : fgColor)
                        .opacity(useSolidFallback ? 0.55 : 0.30),
                    lineWidth: useSolidFallback ? 1.5 : 1
                )
        )
    }

    @ViewBuilder
    private var actionDock: some View {
        if useSolidFallback {
            actionDockContent
        } else {
            GlassEffectContainer(spacing: 10) {
                actionDockContent
            }
        }
    }

    private var actionDockContent: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let isCopyEnabled = model.outcome?.ok == true
        let isPrimaryCopied = model.copiedFeedback == "Copied"
        let secondaryTint = fgColor.opacity(model.isDark ? 0.08 : 0.05)

        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    model.copyPrimary()
                } label: {
                    Label(
                        isPrimaryCopied ? "Copied" : "Copy",
                        systemImage: isPrimaryCopied ? "checkmark" : "doc.on.doc"
                    )
                    .font(.scalkWidgetMono(size: 14, weight: .semibold))
                    .foregroundStyle(isCopyEnabled ? accentColor : fgColor.opacity(0.35))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .contentShape(shape)
                    .modifier(
                        ActionGlassSurfaceModifier(
                            shape: shape,
                            tint: accentColor.opacity(
                                isCopyEnabled ? (isPrimaryCopied ? 0.34 : 0.24) : 0.06
                            ),
                            solidFill: isCopyEnabled ? accentColor.opacity(0.22) : cardSurfaceColor,
                            borderColor: isCopyEnabled ? accentColor.opacity(0.65) : cardBorderColor,
                            isDark: model.isDark,
                            interactive: isCopyEnabled,
                            useSolidFallback: useSolidFallback
                        )
                    )
                }
                .buttonStyle(.plain)
                .disabled(!isCopyEnabled)

                if let alt = model.alternateCopy {
                    let isAltCopied = model.copiedFeedback == "Copied ≈" || model.copiedFeedback == "Copied #"
                    Button {
                        model.copyAlternate()
                    } label: {
                        Label(
                            isAltCopied ? (model.copiedFeedback ?? alt.label) : alt.label,
                            systemImage: isAltCopied ? "checkmark" : "number"
                        )
                        .font(.scalkWidgetMono(size: 14, weight: .semibold))
                        .foregroundStyle(isAltCopied ? accentColor : fgColor)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .contentShape(shape)
                        .modifier(
                            ActionGlassSurfaceModifier(
                                shape: shape,
                                tint: isAltCopied ? accentColor.opacity(0.26) : secondaryTint,
                                solidFill: isAltCopied ? accentColor.opacity(0.20) : cardSurfaceColor,
                                borderColor: isAltCopied ? accentColor.opacity(0.6) : cardBorderColor,
                                isDark: model.isDark,
                                interactive: true,
                                useSolidFallback: useSolidFallback
                            )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            Button {
                let targetURL = model.deepLinkURL
                let envOpenURL = openURL
                onOpenInScalk(targetURL) { url in
                    envOpenURL(url)
                }
            } label: {
                Label("Open in scalk", systemImage: "arrow.up.forward.app")
                    .font(.scalkWidgetMono(size: 14, weight: .semibold))
                    .foregroundStyle(fgColor)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .contentShape(shape)
                    .modifier(
                        ActionGlassSurfaceModifier(
                            shape: shape,
                            tint: secondaryTint,
                            solidFill: cardSurfaceColor,
                            borderColor: cardBorderColor,
                            isDark: model.isDark,
                            interactive: true,
                            useSolidFallback: useSolidFallback
                        )
                    )
            }
            .buttonStyle(.plain)
        }
    }
}

private struct ActionGlassSurfaceModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let tint: Color
    let solidFill: Color
    let borderColor: Color
    let isDark: Bool
    let interactive: Bool
    let useSolidFallback: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if useSolidFallback {
            content
                .background(solidFill, in: shape)
                .overlay(
                    shape.strokeBorder(borderColor, lineWidth: 1.5)
                )
        } else {
            let base = Glass.regular.tint(tint)
            let resolved = interactive ? base.interactive() : base
            content
                .glassEffect(resolved, in: shape)
                .overlay {
                    if !isDark {
                        shape
                            .strokeBorder(
                                LinearGradient(
                                    stops: [
                                        .init(color: Color.white.opacity(0.75), location: 0.0),
                                        .init(color: Color.white.opacity(0.16), location: 0.45),
                                        .init(color: borderColor.opacity(0.55), location: 1.0),
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.85
                            )
                            .allowsHitTesting(false)
                    }
                }
        }
    }
}

// MARK: - Action Extension Principal View Controller

/// Principal view controller for the `"Calculate in scalk"` iOS Action Extension.
/// Evaluates selected text 100% offline via `ScalkCore.xcframework` with zero app-group entitlements.
public final class ActionViewController: UIViewController {
    private let viewModel = ScalkActionViewModel()
    private var extractionTask: Task<Void, Never>?

    public override func viewDidLoad() {
        super.viewDidLoad()

        let rootView = ScalkActionExtensionView(
            model: viewModel,
            onOpenInScalk: { [weak self] url, fallbackOpenURL in
                self?.openInScalk(url: url, fallbackOpenURL: fallbackOpenURL)
            },
            onDone: { [weak self] in
                self?.completeExtension()
            }
        )

        let hostingController = UIHostingController(rootView: rootView)
        addChild(hostingController)
        hostingController.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hostingController.view)
        NSLayoutConstraint.activate([
            hostingController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hostingController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hostingController.view.topAnchor.constraint(equalTo: view.topAnchor),
            hostingController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        hostingController.didMove(toParent: self)

        extractSelectedText()
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        extractionTask?.cancel()
        viewModel.cancelTasks()
    }

    private func extractSelectedText() {
        extractionTask?.cancel()
        extractionTask = Task { @MainActor [weak self] in
            guard let self else { return }
            guard let extensionItems = self.extensionContext?.inputItems as? [NSExtensionItem] else {
                self.viewModel.applyExtractedText(nil)
                return
            }
            let extracted = await Self.extractText(from: extensionItems)
            guard !Task.isCancelled else { return }
            self.viewModel.applyExtractedText(extracted)
        }
    }

    @MainActor
    private static func extractText(from items: [NSExtensionItem]) async -> String? {
        let preferredTypes = [
            UTType.plainText.identifier,
            UTType.text.identifier,
        ]

        for item in items {
            if let attachments = item.attachments {
                for provider in attachments {
                    for typeID in preferredTypes where provider.hasItemConformingToTypeIdentifier(typeID) {
                        if let text = await loadText(from: provider, typeIdentifier: typeID),
                           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            return text
                        }
                    }
                }
            }
            if let contentText = item.attributedContentText?.string,
               !contentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return contentText
            }
        }
        return nil
    }

    @MainActor
    private static func loadText(from provider: NSItemProvider, typeIdentifier: String) async -> String? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, _ in
                let extracted: String?
                if let text = item as? String {
                    extracted = text
                } else if let attributed = item as? NSAttributedString {
                    extracted = attributed.string
                } else if let data = item as? Data,
                          let decoded = String(data: data, encoding: .utf8) {
                    extracted = decoded
                } else if let url = item as? URL {
                    extracted = url.isFileURL
                        ? (try? String(contentsOf: url, encoding: .utf8))
                        : url.absoluteString
                } else {
                    extracted = nil
                }
                continuation.resume(returning: extracted)
            }
        }
    }

    @MainActor
    private func openInScalk(
        url: URL,
        fallbackOpenURL: @escaping @MainActor @Sendable (URL) -> Void
    ) {
        guard let context = extensionContext else {
            fallbackOpenURL(url)
            return
        }
        context.open(url) { [weak self] opened in
            Task { @MainActor in
                if !opened {
                    fallbackOpenURL(url)
                    try? await Task.sleep(for: .milliseconds(150))
                }
                self?.completeExtension()
            }
        }
    }

    @MainActor
    private func completeExtension() {
        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }
}
