// SPDX-License-Identifier: GPL-3.0-or-later
// 🄯 COPYLEFT 2027 william@theesfeld.net — scalk for iOS & iPadOS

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
        s = replaceRegex(in: s, pattern: #"(?i)\bBTU/hr\b"#, with: "BTU/h")

        // Strip currency symbols immediately before numbers (e.g., "$1,482.35", "-$50.00", "€ 25")
        s = replaceRegex(in: s, pattern: #"[$€£¥]\s*(?=[0-9.])"#, with: "")

        // Strip thousands-separator commas inside numbers while preserving function/vector commas
        var previous = ""
        var iterations = 0
        while s != previous && iterations < 6 {
            previous = s
            s = replaceRegex(in: s, pattern: #"(?<=\d),(?=\d{3}(?!\d))"#, with: "")
            iterations += 1
        }

        // Collapse repeated horizontal spaces
        s = replaceRegex(in: s, pattern: #"[ \t]{2,}"#, with: " ")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func replaceRegex(in text: String, pattern: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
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

private enum ScalkActionEvaluator: Sendable {
    static func evaluate(expression: String, exactMode: Bool) -> ScalkActionEvalOutcome {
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

        guard let engine = scalk_engine_new() else {
            return ScalkActionEvalOutcome(
                ok: false,
                primary: "",
                secondaryPreview: nil,
                exact: exactMode,
                error: "Unable to initialize the scalk math engine."
            )
        }
        defer { scalk_engine_free(engine) }

        scalk_engine_configure(engine, exactMode, false, 12, 0, true)

        if trimmed.contains("\n") {
            return evaluateBuffer(engine: engine, buffer: trimmed, exactMode: exactMode)
        }
        return evaluateSingle(engine: engine, expression: trimmed, exactMode: exactMode)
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

        let jsonString: String = {
            defer { scalk_string_free(rawPtr) }
            return String(cString: rawPtr)
        }()

        guard let data = jsonString.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(ActionEvalWireJSON.self, from: data)
        else {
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

        let jsonString: String = {
            defer { scalk_string_free(rawPtr) }
            return String(cString: rawPtr)
        }()

        guard let data = jsonString.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(ActionBufferWireJSON.self, from: data)
        else {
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
    var accentHex: String
    var outcome: ScalkActionEvalOutcome?
    var copiedFeedback: String?

    private var feedbackResetTask: Task<Void, Never>?

    init() {
        let snapshot = ScalkWidgetSnapshot.loadFromAppGroup()
        self.exactMode = snapshot.exactMode
        self.accentHex = snapshot.outputAccentHex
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
        evaluate()
    }

    func evaluate() {
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            outcome = nil
            return
        }
        outcome = ScalkActionEvaluator.evaluate(expression: trimmed, exactMode: exactMode)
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
    @FocusState private var isExpressionFocused: Bool

    private var accentColor: Color {
        Color.scalkHex(model.accentHex, fallback: .accentColor)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    expressionCard
                    resultCard
                    actionButtons
                }
                .padding(16)
            }
            .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("Calculate in scalk")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: 4) {
                        Text("λ")
                            .font(.system(.headline, design: .monospaced, weight: .bold))
                            .foregroundStyle(accentColor)
                        Text("scalk")
                            .font(.system(.subheadline, design: .monospaced, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityHidden(true)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onDone()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .onChange(of: model.expression) { _, _ in
            model.evaluate()
        }
        .onChange(of: model.exactMode) { _, _ in
            model.evaluate()
        }
    }

    private var expressionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("EXPRESSION")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    model.exactMode.toggle()
                } label: {
                    Text(model.exactMode ? "Exact" : "Decimal")
                        .font(.system(.caption, design: .monospaced, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(accentColor.opacity(0.16), in: Capsule())
                        .foregroundStyle(accentColor)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Toggle exact rational or decimal mode")
            }

            HStack(alignment: .top, spacing: 8) {
                TextField("Enter expression…", text: $model.expression, axis: .vertical)
                    .font(.system(.body, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .lineLimit(1...6)
                    .focused($isExpressionFocused)
                    .submitLabel(.done)
                    .onSubmit {
                        isExpressionFocused = false
                        model.evaluate()
                    }

                if !model.expression.isEmpty {
                    Button {
                        model.expression = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear expression")
                }
            }
            .padding(12)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color(uiColor: .separator).opacity(0.35), lineWidth: 1)
            )
        }
    }

    private var resultCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.isLoading {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Evaluating selection…")
                        .font(.system(.subheadline, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            } else if let outcome = model.outcome {
                if outcome.ok {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("; =>")
                                .font(.system(.callout, design: .monospaced, weight: .medium))
                                .foregroundStyle(.secondary)
                            Text(outcome.primary)
                                .font(.system(.title2, design: .monospaced, weight: .bold))
                                .monospacedDigit()
                                .contentTransition(.numericText())
                                .foregroundStyle(accentColor)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        if let secondary = outcome.secondaryPreview, !secondary.isEmpty {
                            Text(secondary)
                                .font(.system(.subheadline, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .padding(.leading, 44)
                        }
                    }
                    .padding(16)
                } else if let error = outcome.error, !error.isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        Text("; !")
                            .font(.system(.callout, design: .monospaced, weight: .bold))
                            .foregroundStyle(.red)
                        Text(error)
                            .font(.system(.subheadline, design: .monospaced))
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(16)
                }
            } else {
                Text("Type or edit a math expression above to calculate offline with scalk.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
        }
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    (model.outcome?.ok == true ? accentColor : Color(uiColor: .separator)).opacity(0.32),
                    lineWidth: 1
                )
        )
    }

    private var actionButtons: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    model.copyPrimary()
                } label: {
                    Label(
                        model.copiedFeedback == "Copied" ? "Copied" : "Copy",
                        systemImage: model.copiedFeedback == "Copied" ? "checkmark" : "doc.on.doc"
                    )
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(accentColor)
                .disabled(model.outcome?.ok != true)

                if let alt = model.alternateCopy {
                    let isAltCopied = model.copiedFeedback == "Copied ≈" || model.copiedFeedback == "Copied #"
                    Button {
                        model.copyAlternate()
                    } label: {
                        Label(
                            isAltCopied ? (model.copiedFeedback ?? alt.label) : alt.label,
                            systemImage: isAltCopied ? "checkmark" : "number"
                        )
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                    }
                    .buttonStyle(.bordered)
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
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.bordered)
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
