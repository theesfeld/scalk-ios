// SPDX-License-Identifier: GPL-3.0-or-later
// 🄯 COPYLEFT 2027 william@theesfeld.net — scalk for iOS & iPadOS

import Foundation
import Observation
import SwiftUI
import WidgetKit
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Scratchpad Tape Entry

public struct TapeEntry: Identifiable, Sendable, Hashable {
    public let id: UUID
    public var expression: String
    public var isComment: Bool
    public var result: ScalkEvalResult?
    public var timestamp: Date

    public init(
        id: UUID = UUID(),
        expression: String,
        isComment: Bool = false,
        result: ScalkEvalResult? = nil,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.expression = expression
        self.isComment = isComment
        self.result = result
        self.timestamp = timestamp
    }
}

// MARK: - Observable Session Store

/// Main-actor session store coordinating the Rust math engine, scratchpad tape, multi-notebook I/O,
/// App Group WidgetKit snapshots, and Dynamic Island Live Activities.
@Observable
@MainActor
public final class ScalkSessionStore {
    @ObservationIgnored private let bridge: ScalkBridge
    @ObservationIgnored private let documentIO: ScalkDocumentIO
    @ObservationIgnored private let liveActivity: LiveActivityManager
    @ObservationIgnored private var statusDismissTask: Task<Void, Never>?
    @ObservationIgnored private var widgetSyncTask: Task<Void, Never>?
    @ObservationIgnored private var lastPreferences: AppPreferences?
    @ObservationIgnored private var lastPalette: ScalkPalette?

    public private(set) var notebooks: [ScalkNotebook]
    public private(set) var activeNotebookID: UUID
    public private(set) var entries: [TapeEntry] = []
    public var inputText: String = ""
    public var bufferText: String = "" {
        didSet {
            guard !isSyncingBuffer else { return }
            syncActiveNotebookBuffer(bufferText)
        }
    }
    public var isScratchpadMode: Bool = false
    public private(set) var lastResult: ScalkEvalResult?
    public private(set) var lastError: String?
    public private(set) var catalog: ScalkCatalog
    public private(set) var statusMessage: String?

    @ObservationIgnored private var isSyncingBuffer = false

    public var isLiveActivityPinned: Bool {
        liveActivity.isActive
    }

    public var isLiveActivitySupported: Bool {
        liveActivity.isSupported
    }

    public var activeNotebook: ScalkNotebook {
        notebooks.first(where: { $0.id == activeNotebookID })
            ?? notebooks.first
            ?? ScalkNotebook(title: "Scratchpad")
    }

    public init(
        bridge: ScalkBridge = ScalkBridge(),
        documentIO: ScalkDocumentIO = ScalkDocumentIO(),
        liveActivity: LiveActivityManager = .shared
    ) {
        self.bridge = bridge
        self.documentIO = documentIO
        self.liveActivity = liveActivity

        let loaded = documentIO.loadNotebooks()
        if loaded.isEmpty {
            let initial = ScalkNotebook(title: "Scratchpad", bufferText: "")
            let initialList = [initial]
            self.notebooks = initialList
            self.activeNotebookID = initial.id
            documentIO.saveNotebooks(initialList)
        } else {
            self.notebooks = loaded
            self.activeNotebookID = loaded[0].id
        }

        self.catalog = bridge.catalog()
        self.isSyncingBuffer = true
        self.bufferText = self.activeNotebook.bufferText
        self.isSyncingBuffer = false

        if !self.bufferText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self.evaluateBuffer()
        }
    }

    // MARK: - Keypad Input Helpers

    public func appendToken(_ token: String) {
        inputText.append(token)
        lastError = nil
    }

    /// Inserts a prefix operator with automatic trailing space so `* 5 6` flows naturally.
    public func appendOperator(_ op: String) {
        let normalized: String
        switch op {
        case "×", "*": normalized = "*"
        case "÷", "/": normalized = "/"
        case "−", "-": normalized = "-"
        case "+": normalized = "+"
        case "^": normalized = "^"
        default: normalized = op.trimmingCharacters(in: .whitespaces)
        }

        if let last = inputText.last, !last.isWhitespace, last != "(" {
            inputText.append(" ")
        }
        inputText.append(normalized)
        inputText.append(" ")
        lastError = nil
    }

    public func insertSmartParens() {
        let openCount = inputText.filter { $0 == "(" }.count
        let closeCount = inputText.filter { $0 == ")" }.count
        if openCount > closeCount, let last = inputText.last, last != "(", !last.isWhitespace {
            inputText.append(")")
        } else {
            if let last = inputText.last, !last.isWhitespace, last != "(" {
                inputText.append(" ")
            }
            inputText.append("(")
        }
        lastError = nil
    }

    public func insertAns() {
        if let last = inputText.last, !last.isWhitespace, last != "(" {
            inputText.append(" ")
        }
        inputText.append("ans")
        lastError = nil
    }

    public func insertSpace() {
        if inputText.isEmpty || inputText.last == " " {
            return
        }
        inputText.append(" ")
    }

    public func backspace() {
        guard !inputText.isEmpty else { return }
        inputText.removeLast()
        lastError = nil
    }

    public func clearInput() {
        inputText = ""
        lastError = nil
    }

    public func clearTape() {
        inputText = ""
        entries = []
        lastResult = nil
        lastError = nil
        bridge.reset()
        setBufferTextInternal("")
        persistActiveNotebook()
        showStatus("Tape cleared")
    }

    // MARK: - Evaluation

    @discardableResult
    public func evaluateCurrentInput() -> ScalkEvalResult? {
        let expr = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !expr.isEmpty else { return nil }
        let res = evaluateExpression(expr)
        if res.ok {
            inputText = ""
        }
        return res
    }

    @discardableResult
    public func evaluateExpression(_ expr: String) -> ScalkEvalResult {
        let trimmed = expr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .failure("Empty expression", kind: "syntax")
        }

        let comment = Self.isCommentLine(trimmed)
        if comment {
            let entry = TapeEntry(expression: trimmed, isComment: true, result: nil)
            entries.append(entry)
            appendToBuffer(trimmed)
            persistActiveNotebook()
            return ScalkEvalResult(ok: true, primary: trimmed, typeName: "comment")
        }

        let result = bridge.eval(trimmed)
        let entry = TapeEntry(expression: trimmed, isComment: false, result: result)
        entries.append(entry)
        appendToBuffer(trimmed)
        persistActiveNotebook()

        if result.ok {
            lastResult = result
            lastError = nil
        } else {
            lastError = result.error ?? "Evaluation error"
        }

        if let prefs = lastPreferences, let palette = lastPalette {
            syncWidgetAndLiveActivity(preferences: prefs, palette: palette)
        }
        return result
    }

    public func evaluateBuffer() {
        let response = bridge.evalBuffer(bufferText)
        let mapped: [TapeEntry] = response.entries.map { item in
            TapeEntry(
                expression: item.source,
                isComment: item.isComment,
                result: item.result
            )
        }
        entries = mapped

        if let ans = response.ans, ans.ok {
            lastResult = ans
            lastError = nil
        } else if let lastErr = mapped.reversed().compactMap(\.result).first(where: { !$0.ok }) {
            lastError = lastErr.error
        } else {
            lastError = nil
        }

        persistActiveNotebook()
        if let prefs = lastPreferences, let palette = lastPalette {
            syncWidgetAndLiveActivity(preferences: prefs, palette: palette)
        }
    }

    public func toggleCommentInBuffer(selection: NSRange? = nil) {
        let source = bufferText
        let startByte: Int
        let endByte: Int

        if let selection, let range = Range(selection, in: source) {
            startByte = source.utf8.distance(from: source.startIndex, to: range.lowerBound)
            endByte = source.utf8.distance(from: source.startIndex, to: range.upperBound)
        } else {
            startByte = 0
            endByte = source.utf8.count
        }

        let toggled = ScalkBridge.toggleComment(
            buffer: source,
            selStart: startByte,
            selEnd: endByte
        )
        setBufferTextInternal(toggled.text)
        persistActiveNotebook()
    }

    public func applyPreferences(_ prefs: AppPreferences) {
        lastPreferences = prefs
        bridge.configure(
            exactMode: prefs.exactMode,
            degMode: prefs.angleDeg,
            displayDigits: prefs.displayDigits,
            formatMode: prefs.formatMode,
            prettyUnits: true
        )
        if !bufferText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            evaluateBuffer()
        }
    }

    // MARK: - Multi-Notebook Management

    public func createNotebook(title: String? = nil) {
        let resolvedTitle: String
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolvedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            resolvedTitle = "Notebook \(notebooks.count + 1)"
        }
        let nb = ScalkNotebook(title: resolvedTitle, bufferText: "", updatedAt: Date())
        notebooks.insert(nb, at: 0)
        selectNotebook(nb.id)
        documentIO.saveNotebooks(notebooks)
        showStatus("Created \(resolvedTitle)")
    }

    public func selectNotebook(_ id: UUID) {
        guard let target = notebooks.first(where: { $0.id == id }) else { return }
        activeNotebookID = target.id
        inputText = ""
        lastError = nil
        lastResult = nil
        bridge.reset()
        setBufferTextInternal(target.bufferText)
        if target.bufferText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            entries = []
        } else {
            evaluateBuffer()
        }
    }

    public func renameNotebook(_ id: UUID, to title: String) {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty,
              let idx = notebooks.firstIndex(where: { $0.id == id })
        else { return }
        notebooks[idx].title = cleaned
        notebooks[idx].updatedAt = Date()
        documentIO.saveNotebooks(notebooks)
    }

    public func deleteNotebook(_ id: UUID) {
        guard let idx = notebooks.firstIndex(where: { $0.id == id }) else { return }
        notebooks.remove(at: idx)
        if notebooks.isEmpty {
            let fresh = ScalkNotebook(title: "Scratchpad", bufferText: "")
            notebooks = [fresh]
            activeNotebookID = fresh.id
            setBufferTextInternal("")
            entries = []
            lastResult = nil
            lastError = nil
            bridge.reset()
        } else if activeNotebookID == id {
            selectNotebook(notebooks[0].id)
        }
        documentIO.saveNotebooks(notebooks)
    }

    // MARK: - Import / Export

    public func exportDocument(format: ScalkExportFormat) -> ScalkExportDocument {
        let title = activeNotebook.title
        let payload: String
        switch format {
        case .scalk:
            payload = bufferText
        case .markdown:
            payload = bridge.exportMarkdown(buffer: bufferText, sourceName: title)
        case .json:
            payload = bridge.exportSessionJSON(buffer: bufferText, sourceName: title)
        case .csv:
            payload = bridge.exportCSV(buffer: bufferText)
        }
        return ScalkExportDocument(content: payload, format: format)
    }

    public func importNotebook(from url: URL) throws {
        let imported = try documentIO.readImportedFile(at: url)
        importText(imported.content, title: imported.title)
    }

    public func importText(_ text: String, title: String) {
        let cleanedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let nb = ScalkNotebook(
            title: cleanedTitle.isEmpty ? "Imported" : cleanedTitle,
            bufferText: text,
            updatedAt: Date()
        )
        notebooks.insert(nb, at: 0)
        selectNotebook(nb.id)
        documentIO.saveNotebooks(notebooks)
        showStatus("Imported \(nb.title)")
    }

    // MARK: - Widgets, Dynamic Island, Clipboard & Deep Links

    public func toggleLiveActivity(preferences: AppPreferences, palette: ScalkPalette) {
        lastPreferences = preferences
        lastPalette = palette

        if liveActivity.isActive {
            liveActivity.stopAll()
            preferences.pinDynamicIsland = false
            showStatus("Dynamic Island unpinned")
        } else {
            let state = buildActivityState(palette: palette)
            liveActivity.startOrUpdate(notebookName: activeNotebook.title, state: state)
            preferences.pinDynamicIsland = liveActivity.isActive
            showStatus(liveActivity.isActive ? "Pinned to Dynamic Island" : "Live Activities unavailable")
        }
    }

    public func syncWidgetAndLiveActivity(preferences: AppPreferences, palette: ScalkPalette) {
        lastPreferences = preferences
        lastPalette = palette

        widgetSyncTask?.cancel()
        widgetSyncTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled, let self else { return }
            self.performWidgetAndLiveActivitySync(preferences: preferences, palette: palette)
        }
    }

    private func performWidgetAndLiveActivitySync(preferences: AppPreferences, palette: ScalkPalette) {

        let latestEntry = entries.last(where: { !$0.isComment })
        let expr = latestEntry?.expression ?? "* 5 6"
        let res = latestEntry?.result
        let isErr = (res?.ok == false)
        let primary = isErr ? (res?.error ?? "Error") : (res?.primary ?? "0")
        let secondary: String?
        if let sec = res?.secondary, !sec.isEmpty {
            let prefix = (res?.secondaryIsExact == true) ? "= " : "≈ "
            secondary = "\(prefix)\(sec)"
        } else {
            secondary = nil
        }

        // Sync AppPreferences shared App Group state + ScalkWidgetSnapshot.
        preferences.updateSharedState(
            expression: expr,
            answer: primary,
            secondaryPreview: secondary ?? "",
            isError: isErr,
            palette: palette
        )

        let snapshot = ScalkWidgetSnapshot(
            expression: expr,
            primaryResult: primary,
            secondaryPreview: secondary,
            notebookName: activeNotebook.title,
            themeBgHex: palette.bgCanvasHex,
            themeFgHex: palette.fgPrimaryHex,
            outputAccentHex: isErr ? palette.errHex : palette.okHex,
            isDark: palette.isDark,
            exactMode: preferences.exactMode,
            isError: isErr,
            updatedAt: Date()
        )
        snapshot.saveToAppGroup()
        WidgetCenter.shared.reloadTimelines(ofKind: ScalkAppConstants.widgetKindQuick)

        if liveActivity.isActive || preferences.pinDynamicIsland {
            let state = buildActivityState(palette: palette)
            if liveActivity.isActive {
                liveActivity.updateIfActive(state: state)
            } else if preferences.pinDynamicIsland {
                liveActivity.startOrUpdate(notebookName: activeNotebook.title, state: state)
            }
        }
    }

    public func copyText(_ text: String, label: String = "Copied") {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #endif
        showStatus(label)
    }

    public func handleDeepLink(_ url: URL) {
        guard url.scheme?.lowercased() == "scalk" else { return }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return
        }
        if url.host?.lowercased() == "eval",
           let expr = components.queryItems?.first(where: { $0.name == "expr" })?.value,
           !expr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            evaluateExpression(expr)
        }
    }

    // MARK: - Internal Helpers

    private func buildActivityState(palette: ScalkPalette) -> ScalkActivityAttributes.ContentState {
        let latestEntry = entries.last(where: { !$0.isComment })
        let expr = latestEntry?.expression ?? "* 5 6"
        let res = latestEntry?.result
        let isErr = (res?.ok == false)
        let primary = isErr ? (res?.error ?? "Error") : (res?.primary ?? "0")
        let secondary: String?
        if let sec = res?.secondary, !sec.isEmpty {
            let prefix = (res?.secondaryIsExact == true) ? "= " : "≈ "
            secondary = "\(prefix)\(sec)"
        } else {
            secondary = nil
        }

        return ScalkActivityAttributes.ContentState(
            expression: expr,
            primaryResult: primary,
            secondaryPreview: secondary,
            accentHex: isErr ? palette.errHex : palette.okHex,
            bgHex: palette.bgCanvasHex,
            fgHex: palette.fgPrimaryHex,
            isError: isErr,
            updatedAt: Date()
        )
    }

    private func appendToBuffer(_ line: String) {
        let updated: String
        if bufferText.isEmpty {
            updated = line
        } else if bufferText.hasSuffix("\n") {
            updated = bufferText + line
        } else {
            updated = bufferText + "\n" + line
        }
        setBufferTextInternal(updated)
    }

    private func setBufferTextInternal(_ text: String) {
        isSyncingBuffer = true
        bufferText = text
        isSyncingBuffer = false
        syncActiveNotebookBuffer(text)
    }

    private func syncActiveNotebookBuffer(_ text: String) {
        guard let idx = notebooks.firstIndex(where: { $0.id == activeNotebookID }) else { return }
        notebooks[idx].bufferText = text
        notebooks[idx].updatedAt = Date()
    }

    private func persistActiveNotebook() {
        documentIO.saveNotebooks(notebooks)
    }

    private func showStatus(_ message: String) {
        statusMessage = message
        statusDismissTask?.cancel()
        statusDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1600))
            guard !Task.isCancelled else { return }
            self?.statusMessage = nil
        }
    }

    private static func isCommentLine(_ trimmed: String) -> Bool {
        trimmed.hasPrefix(";") || trimmed.hasPrefix("#") || trimmed.hasPrefix("//")
    }
}
