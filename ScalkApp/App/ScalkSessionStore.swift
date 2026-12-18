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
    public var sourceLine: Int?

    public init(
        id: UUID = UUID(),
        expression: String,
        isComment: Bool = false,
        result: ScalkEvalResult? = nil,
        timestamp: Date = Date(),
        sourceLine: Int? = nil
    ) {
        self.id = id
        self.expression = expression
        self.isComment = isComment
        self.result = result
        self.timestamp = timestamp
        self.sourceLine = sourceLine
    }
}

private struct AppliedEngineConfig: Equatable, Sendable {
    let exactMode: Bool
    let angleDeg: Bool
    let displayDigits: Int
    let formatMode: Int
}

private struct TapeUndoSnapshot: Sendable {
    let notebookID: UUID
    let bufferText: String
    let inputText: String
    let entries: [TapeEntry]
    let label: String
}

// MARK: - Observable Session Store

/// Main-actor session store coordinating the Rust math engine, scratchpad tape, live previews,
/// reactive tape editing, 2D plot sampling, multi-notebook I/O, iCloud Drive folder sync, Handoff,
/// App Group WidgetKit snapshots, and Dynamic Island Live Activities.
@Observable
@MainActor
public final class ScalkSessionStore {
    public static let undoAutoDismissDuration: Duration = .milliseconds(4500)

    @ObservationIgnored private let bridge: ScalkBridge
    @ObservationIgnored private let documentIO: ScalkDocumentIO
    @ObservationIgnored private let liveActivity: LiveActivityManager
    @ObservationIgnored private var statusDismissTask: Task<Void, Never>?
    @ObservationIgnored private var undoDismissTask: Task<Void, Never>?
    @ObservationIgnored private var widgetSyncTask: Task<Void, Never>?
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored private var catalogLoadTask: Task<Void, Never>?
    @ObservationIgnored private var lastPreferences: AppPreferences?
    @ObservationIgnored private var lastPalette: ScalkPalette?
    @ObservationIgnored private var lastAppliedEngineConfig: AppliedEngineConfig?
    @ObservationIgnored private var hasEvaluatedCurrentBuffer = false
    @ObservationIgnored private var hasFreshValidEvalInSession = false
    @ObservationIgnored private var userDismissedIslandInSession = false
    @ObservationIgnored private var lastObservedExternalDismissTimestamp: Double = 0
    @ObservationIgnored private var undoSnapshot: TapeUndoSnapshot?

    public private(set) var notebooks: [ScalkNotebook]
    public private(set) var activeNotebookID: UUID
    public private(set) var entries: [TapeEntry] = []
    public var inputText: String = "" {
        didSet {
            guard !isUpdatingInputTextInternally else { return }
            let endOffset = inputText.count
            if cursorOffset != endOffset {
                cursorOffset = endOffset
            }
        }
    }
    public var cursorOffset: Int = 0 {
        didSet {
            let clamped = min(max(cursorOffset, 0), inputText.count)
            if clamped != cursorOffset {
                cursorOffset = clamped
            }
        }
    }
    public var isCursorScrubbing: Bool = false
    public var bufferText: String = "" {
        didSet {
            guard !isSyncingBuffer else { return }
            syncActiveNotebookBuffer(bufferText)
            schedulePersistActiveNotebook()
        }
    }
    public var isScratchpadMode: Bool = false
    public private(set) var lastResult: ScalkEvalResult?
    public private(set) var lastError: String?
    public private(set) var catalog: ScalkCatalog = .empty
    public private(set) var userBindings: [ScalkUserBinding] = []
    public var previewResult: ScalkEvalResult? = nil
    public private(set) var canUndoClear: Bool = false
    public private(set) var lastUndoLabel: String? = nil
    public private(set) var statusMessage: String?
    public private(set) var linkedSyncFolderName: String?
    public private(set) var lastSyncDate: Date?

    @ObservationIgnored private var isSyncingBuffer = false
    @ObservationIgnored private var isUpdatingInputTextInternally = false

    public var isLiveActivityPinned: Bool {
        liveActivity.isActive
    }

    public var isLiveActivitySupported: Bool {
        liveActivity.isSupported
    }

    public var hasValidTapeAnswer: Bool {
        entries.contains { !$0.isComment && $0.result?.ok == true }
    }

    public var activeNotebook: ScalkNotebook {
        notebooks.first(where: { $0.id == activeNotebookID })
            ?? notebooks.first
            ?? ScalkNotebook(title: "Scratchpad")
    }

    public init(
        bridge: ScalkBridge = ScalkBridge(),
        documentIO: ScalkDocumentIO = ScalkDocumentIO(),
        liveActivity: LiveActivityManager = .shared,
        preferences: AppPreferences? = nil
    ) {
        self.bridge = bridge
        self.documentIO = documentIO
        self.liveActivity = liveActivity
        self.lastPreferences = preferences
        self.linkedSyncFolderName = documentIO.syncFolderName
        self.lastObservedExternalDismissTimestamp = UserDefaults.standard.double(
            forKey: ScalkAppConstants.islandUserDismissedKey
        )

        if let preferences {
            let cfg = AppliedEngineConfig(
                exactMode: preferences.exactMode,
                angleDeg: preferences.angleDeg,
                displayDigits: preferences.displayDigits,
                formatMode: preferences.formatMode
            )
            bridge.configure(
                exactMode: cfg.exactMode,
                degMode: cfg.angleDeg,
                displayDigits: cfg.displayDigits,
                formatMode: cfg.formatMode,
                prettyUnits: true
            )
            self.lastAppliedEngineConfig = cfg
        }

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

        self.isSyncingBuffer = true
        self.bufferText = self.activeNotebook.bufferText
        self.isSyncingBuffer = false

        if !self.bufferText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self.evaluateBuffer(markFreshSessionEval: false)
        } else {
            self.hasEvaluatedCurrentBuffer = true
        }

        self.liveActivity.onExternalDismiss = { [weak self] in
            guard let self else { return }
            self.userDismissedIslandInSession = true
            self.lastPreferences?.pinDynamicIsland = false
        }

        startLazyCatalogLoad()
    }

    // MARK: - Catalog Lazy Loading

    private func startLazyCatalogLoad() {
        catalogLoadTask?.cancel()
        catalogLoadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let loaded = await self.bridge.catalogAsync()
            guard !Task.isCancelled else { return }
            if self.catalog.functions.isEmpty {
                self.catalog = loaded
            }
        }
    }

    /// Ensures the function/unit/constant catalog is populated, falling back synchronously if still loading.
    public func ensureCatalogLoaded() {
        guard catalog.functions.isEmpty else { return }
        catalogLoadTask?.cancel()
        catalog = bridge.catalog()
    }

    // MARK: - Keypad Input Helpers & Cursor Editing

    /// Moves the input cursor to `offset`, clamped to `0...inputText.count`.
    public func setCursorOffset(_ offset: Int) {
        let clamped = min(max(offset, 0), inputText.count)
        if cursorOffset != clamped {
            cursorOffset = clamped
        }
    }

    /// Moves the input cursor by `delta` characters, returning `true` iff the cursor actually moved.
    @discardableResult
    public func moveCursor(by delta: Int) -> Bool {
        guard delta != 0 else { return false }
        let current = clampedCursorOffset
        let next = min(max(current + delta, 0), inputText.count)
        guard next != current else { return false }
        cursorOffset = next
        return true
    }

    /// Inserts a keypad digit, symbol, or tapped snippet at `cursorOffset` with smart spacing so
    /// distinct tokens (e.g. `ans` + `5`, `5` + `30`, `5` + `pi`, `(+ 1 2)` + `5`) never glue
    /// together while multi-digit numbers (`56`), decimals (`5.2`), fractions (`5/2`), and
    /// exponents (`10^3`) stay seamless.
    public func appendToken(_ token: String) {
        guard !token.isEmpty else { return }
        dismissUndo()

        let (prefix, suffix, _) = splitInputAtCursor()

        if token == " " {
            if !prefix.isEmpty, prefix.last?.isWhitespace == false {
                setInputTextAtCursor(prefix + " " + suffix, cursor: prefix.count + 1)
            }
            if lastError != nil { lastError = nil }
            return
        }

        var toInsert = token
        if let first = toInsert.first, first.isWhitespace {
            if prefix.isEmpty || prefix.last?.isWhitespace == true {
                toInsert = String(toInsert.drop(while: { $0.isWhitespace }))
            }
            guard !toInsert.isEmpty else {
                if lastError != nil { lastError = nil }
                return
            }
        } else if shouldInsertSpaceBeforeToken(toInsert, precedingText: prefix) {
            toInsert = " " + toInsert
        }

        setInputTextAtCursor(prefix + toInsert + suffix, cursor: prefix.count + toInsert.count)
        if lastError != nil {
            lastError = nil
        }
    }

    /// Inserts a standalone value or expression snippet (such as a tapped tape result) at
    /// `cursorOffset`, always separating it from preceding operands with a space so tokens never glue.
    public func insertSnippet(_ snippet: String) {
        let trimmedLeading = String(snippet.drop(while: { $0.isWhitespace }))
        guard !trimmedLeading.isEmpty else { return }
        dismissUndo()
        let (prefix, suffix, _) = splitInputAtCursor()
        let leadingSpace: String
        if let last = prefix.last, !last.isWhitespace, last != "(", last != "[", last != "{" {
            leadingSpace = " "
        } else {
            leadingSpace = ""
        }
        let inserted = leadingSpace + trimmedLeading
        setInputTextAtCursor(prefix + inserted + suffix, cursor: prefix.count + inserted.count)
        if lastError != nil {
            lastError = nil
        }
    }

    /// Inserts a prefix operator at `cursorOffset` with automatic trailing space so `* 5 6` flows naturally.
    public func appendOperator(_ op: String) {
        dismissUndo()
        let normalized: String
        switch op {
        case "×", "*": normalized = "*"
        case "÷", "/": normalized = "/"
        case "−", "-": normalized = "-"
        case "+": normalized = "+"
        case "^": normalized = "^"
        default: normalized = op.trimmingCharacters(in: .whitespaces)
        }

        let (prefix, suffix, _) = splitInputAtCursor()
        let leadingSpace: String
        if let last = prefix.last, !last.isWhitespace, last != "(", last != "[" {
            leadingSpace = " "
        } else {
            leadingSpace = ""
        }
        let inserted = leadingSpace + normalized + " "
        setInputTextAtCursor(prefix + inserted + suffix, cursor: prefix.count + inserted.count)
        if lastError != nil {
            lastError = nil
        }
    }

    public func insertSmartParens() {
        dismissUndo()
        let (prefix, suffix, _) = splitInputAtCursor()
        let openCount = inputText.filter { $0 == "(" }.count
        let closeCount = inputText.filter { $0 == ")" }.count
        let inserted: String
        if openCount > closeCount, let last = prefix.last, last != "(", !last.isWhitespace {
            inserted = ")"
        } else {
            if let last = prefix.last, !last.isWhitespace, last != "(", last != "[" {
                inserted = " ("
            } else {
                inserted = "("
            }
        }
        setInputTextAtCursor(prefix + inserted + suffix, cursor: prefix.count + inserted.count)
        if lastError != nil {
            lastError = nil
        }
    }

    public func insertAns() {
        dismissUndo()
        let (prefix, suffix, _) = splitInputAtCursor()
        let leadingSpace: String
        if let last = prefix.last, !last.isWhitespace, last != "(", last != "[" {
            leadingSpace = " "
        } else {
            leadingSpace = ""
        }
        let inserted = leadingSpace + "ans"
        setInputTextAtCursor(prefix + inserted + suffix, cursor: prefix.count + inserted.count)
        if lastError != nil {
            lastError = nil
        }
    }

    public func insertSpace() {
        dismissUndo()
        let (prefix, suffix, _) = splitInputAtCursor()
        if prefix.isEmpty || prefix.last == " " {
            return
        }
        setInputTextAtCursor(prefix + " " + suffix, cursor: prefix.count + 1)
    }

    /// Deletes one logical unit immediately before `cursorOffset`: if the text before the cursor
    /// ends with a standalone prefix operator plus its auto-inserted trailing space (e.g. `"+ "`,
    /// `"(+ "`, `"5 + "`), removes both in a single tap.
    public func backspace() {
        let (prefix, suffix, offset) = splitInputAtCursor()
        guard !prefix.isEmpty else { return }

        if prefix.hasSuffix(" ") {
            let withoutTrailingSpace = prefix.dropLast()
            if let opChar = withoutTrailingSpace.last, Self.isAutoSpacedOperator(opChar) {
                let beforeOp = withoutTrailingSpace.dropLast()
                let isStandaloneOperator = beforeOp.isEmpty
                    || beforeOp.last?.isWhitespace == true
                    || beforeOp.last == "("
                    || beforeOp.last == "["
                if isStandaloneOperator {
                    let newPrefix = String(beforeOp)
                    setInputTextAtCursor(newPrefix + suffix, cursor: max(0, offset - 2))
                    if lastError != nil {
                        lastError = nil
                    }
                    return
                }
            }
        }

        let newPrefix = String(prefix.dropLast())
        setInputTextAtCursor(newPrefix + suffix, cursor: max(0, offset - 1))
        if lastError != nil {
            lastError = nil
        }
    }

    public func clearInput() {
        setInputTextAtCursor("", cursor: 0)
        if lastError != nil {
            lastError = nil
        }
        clearPreview()
    }

    public func clearTape() {
        clearTapeWithUndo()
    }

    public func clearTapeWithUndo() {
        if bufferText.isEmpty && entries.isEmpty && inputText.isEmpty {
            return
        }
        let snapshot = TapeUndoSnapshot(
            notebookID: activeNotebookID,
            bufferText: bufferText,
            inputText: inputText,
            entries: entries,
            label: "Tape cleared"
        )

        inputText = ""
        clearPreview()
        entries = []
        lastResult = nil
        lastError = nil
        userBindings = []
        bridge.reset()
        setBufferTextInternal("")
        hasEvaluatedCurrentBuffer = true
        hasFreshValidEvalInSession = false
        liveActivity.stopAll()
        lastPreferences?.pinDynamicIsland = false
        persistActiveNotebook()
        armUndoBanner(snapshot: snapshot)
        syncWidgetIfConfigured()
    }

    public func undoLastClear() {
        guard let snapshot = undoSnapshot,
              snapshot.notebookID == activeNotebookID
        else {
            dismissUndo()
            return
        }

        dismissUndo()

        entries = snapshot.entries
        inputText = snapshot.inputText
        setBufferTextInternal(snapshot.bufferText)

        if snapshot.bufferText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            entries = []
            lastResult = nil
            lastError = nil
            userBindings = []
            bridge.reset()
            hasEvaluatedCurrentBuffer = true
            syncWidgetIfConfigured()
        } else {
            evaluateBuffer()
        }
        persistActiveNotebook()
        showStatus("Restored")
    }

    public func dismissUndo() {
        undoDismissTask?.cancel()
        undoDismissTask = nil
        undoSnapshot = nil
        if canUndoClear {
            canUndoClear = false
        }
        if lastUndoLabel != nil {
            lastUndoLabel = nil
        }
    }

    // MARK: - Live Preview & Plot Sampling

    /// Evaluates an expression synchronously in a non-mutating overlay frame (ideal for Unit Converter live preview).
    public func evalPreview(_ expr: String) -> ScalkEvalResult {
        bridge.evalPreview(expr)
    }

    /// Requests a debounced (90ms) off-main non-mutating live preview for the input bar.
    /// Leaves `previewResult` as `nil` when `text` is empty, a comment, or produces an error.
    public func requestLivePreview(for text: String) {
        previewTask?.cancel()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !Self.isCommentLine(trimmed) else {
            if previewResult != nil {
                previewResult = nil
            }
            return
        }

        previewTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled, let self else { return }
            let result = await self.bridge.evalPreviewAsync(trimmed)
            guard !Task.isCancelled else { return }
            if result.ok, !result.primary.isEmpty {
                self.previewResult = result
            } else {
                self.previewResult = nil
            }
        }
    }

    /// Samples a 1-argument function or expression across `[xMin, xMax]` for inline Swift Charts plotting.
    /// Non-finite values (domain errors / asymptotes) are mapped to `y == nil` so line segments break cleanly.
    public func sampleFunctionForPlot(
        expr: String,
        varName: String = "x",
        xMin: Double = -10.0,
        xMax: Double = 10.0,
        count: Int = 240
    ) -> [(x: Double, y: Double?)] {
        bridge.sampleFunction(
            expr: expr,
            variable: varName,
            xMin: xMin,
            xMax: xMax,
            count: count
        )
    }

    /// Async off-main variant of `sampleFunctionForPlot` for fluid pan/zoom updates.
    public func sampleFunctionForPlotAsync(
        expr: String,
        varName: String = "x",
        xMin: Double = -10.0,
        xMax: Double = 10.0,
        count: Int = 240
    ) async -> [(x: Double, y: Double?)] {
        await bridge.sampleFunctionAsync(
            expr: expr,
            variable: varName,
            xMin: xMin,
            xMax: xMax,
            count: count
        )
    }

    // MARK: - Evaluation & Reactive Tape Editing

    @discardableResult
    public func evaluateCurrentInput() -> ScalkEvalResult? {
        dismissUndo()
        let expr = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !expr.isEmpty else {
            if !inputText.isEmpty {
                setInputTextAtCursor("", cursor: 0)
                clearPreview()
            }
            if lastError != nil {
                lastError = nil
            }
            return nil
        }
        let res = evaluateExpression(expr)
        if res.ok {
            setInputTextAtCursor("", cursor: 0)
            clearPreview()
        }
        return res
    }

    /// Evaluates the current input and copies the answer to the clipboard on success, or copies
    /// `lastResult` directly when the input bar is empty.
    @discardableResult
    public func evaluateAndCopyCurrentInput() -> ScalkEvalResult? {
        let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            if !inputText.isEmpty {
                setInputTextAtCursor("", cursor: 0)
                clearPreview()
            }
            if let last = lastResult, last.ok {
                let payload = last.copyAscii.isEmpty ? last.primary : last.copyAscii
                copyText(payload, label: "Copied \(last.primary)")
                return last
            }
            return nil
        }

        guard let res = evaluateCurrentInput() else { return nil }
        if res.ok {
            let payload = res.copyAscii.isEmpty ? res.primary : res.copyAscii
            copyText(payload, label: "Copied \(res.primary)")
        }
        return res
    }

    @discardableResult
    public func evaluateExpression(_ expr: String) -> ScalkEvalResult {
        let trimmed = expr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .failure("Empty expression", kind: "syntax")
        }
        dismissUndo()

        let nextLineNumber: Int
        if bufferText.isEmpty {
            nextLineNumber = 1
        } else if bufferText.hasSuffix("\n") {
            nextLineNumber = bufferText.components(separatedBy: "\n").count
        } else {
            nextLineNumber = bufferText.components(separatedBy: "\n").count + 1
        }

        let comment = Self.isCommentLine(trimmed)
        if comment {
            let entry = TapeEntry(
                expression: trimmed,
                isComment: true,
                result: nil,
                sourceLine: nextLineNumber
            )
            entries.append(entry)
            appendToBuffer(trimmed)
            persistActiveNotebook()
            return ScalkEvalResult(ok: true, primary: trimmed, typeName: "comment")
        }

        let result = bridge.eval(trimmed)

        // Pressing `=` repeatedly on the same failing expression updates the trailing error row
        // in place instead of spamming duplicate error rows onto the tape.
        if !result.ok,
           let lastIdx = entries.indices.last,
           !entries[lastIdx].isComment,
           entries[lastIdx].expression == trimmed,
           entries[lastIdx].result?.ok == false {
            entries[lastIdx].result = result
            entries[lastIdx].timestamp = Date()
            lastError = result.error ?? "Evaluation error"
            syncWidgetIfConfigured()
            return result
        }

        let entry = TapeEntry(
            expression: trimmed,
            isComment: false,
            result: result,
            sourceLine: nextLineNumber
        )
        entries.append(entry)
        appendToBuffer(trimmed)
        hasEvaluatedCurrentBuffer = true
        refreshUserBindings()
        persistActiveNotebook()

        if result.ok {
            lastResult = result
            lastError = nil
            hasFreshValidEvalInSession = true
            userDismissedIslandInSession = false
        } else {
            lastError = result.error ?? "Evaluation error"
        }

        syncWidgetIfConfigured()
        return result
    }

    /// Read-only full-buffer evaluation preserving existing `TapeEntry` UUIDs by index so SwiftUI
    /// diffing and expanded inline plot cards remain stable during live variable scrubbing.
    public func evaluateBuffer(markFreshSessionEval: Bool = true) {
        let existingEntries = entries
        let response = bridge.evalBuffer(bufferText)
        let mapped: [TapeEntry] = response.entries.enumerated().map { idx, item in
            let stableID: UUID
            let preservedTimestamp: Date
            if idx < existingEntries.count {
                stableID = existingEntries[idx].id
                preservedTimestamp = existingEntries[idx].timestamp
            } else {
                stableID = UUID()
                preservedTimestamp = Date()
            }
            return TapeEntry(
                id: stableID,
                expression: item.source,
                isComment: item.isComment,
                result: item.result,
                timestamp: preservedTimestamp,
                sourceLine: item.line > 0 ? item.line : (idx + 1)
            )
        }
        entries = mapped
        hasEvaluatedCurrentBuffer = true
        refreshUserBindings()

        if let ans = response.ans, ans.ok {
            lastResult = ans
            lastError = nil
            if markFreshSessionEval {
                hasFreshValidEvalInSession = true
                userDismissedIslandInSession = false
            }
        } else {
            lastResult = mapped.reversed().compactMap(\.result).first(where: { $0.ok })
            lastError = mapped.reversed().compactMap(\.result).first(where: { !$0.ok })?.error
            if markFreshSessionEval, lastResult != nil {
                hasFreshValidEvalInSession = true
                userDismissedIslandInSession = false
            }
        }

        syncWidgetIfConfigured()
    }

    /// Updates a single tape entry's expression in-place, recalculates the full tape reactively,
    /// refreshes `userBindings`, and schedules a debounced dirty-only save.
    public func updateEntryExpression(at id: UUID, newExpression: String) {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        let cleaned = newExpression
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned != entries[idx].expression else { return }

        dismissUndo()
        let updatedBuffer = replaceBufferLines(forEntryAt: idx, with: cleaned)
        entries[idx].expression = cleaned
        setBufferTextInternal(updatedBuffer)
        evaluateBuffer()
        schedulePersistActiveNotebook()
    }

    /// Deletes a single tape entry with auto-dismissing Undo support, preserving IDs of remaining entries.
    public func deleteEntry(id: UUID) {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }

        let snapshot = TapeUndoSnapshot(
            notebookID: activeNotebookID,
            bufferText: bufferText,
            inputText: inputText,
            entries: entries,
            label: "Entry deleted"
        )

        let updatedBuffer = replaceBufferLines(forEntryAt: idx, with: nil)
        entries.remove(at: idx)

        if updatedBuffer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            setBufferTextInternal("")
            entries = []
            lastResult = nil
            lastError = nil
            userBindings = []
            bridge.reset()
            hasEvaluatedCurrentBuffer = true
            syncWidgetIfConfigured()
        } else {
            setBufferTextInternal(updatedBuffer)
            evaluateBuffer()
        }
        persistActiveNotebook()
        armUndoBanner(snapshot: snapshot)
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

    /// Applies engine preferences without triggering redundant launch evaluations or disk writes.
    public func applyPreferences(_ prefs: AppPreferences) {
        lastPreferences = prefs
        let nextConfig = AppliedEngineConfig(
            exactMode: prefs.exactMode,
            angleDeg: prefs.angleDeg,
            displayDigits: prefs.displayDigits,
            formatMode: prefs.formatMode
        )

        if nextConfig == lastAppliedEngineConfig && hasEvaluatedCurrentBuffer {
            return
        }

        lastAppliedEngineConfig = nextConfig
        bridge.configure(
            exactMode: nextConfig.exactMode,
            degMode: nextConfig.angleDeg,
            displayDigits: nextConfig.displayDigits,
            formatMode: nextConfig.formatMode,
            prettyUnits: true
        )
        if !bufferText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            evaluateBuffer()
        } else {
            hasEvaluatedCurrentBuffer = true
        }
    }

    // MARK: - Multi-Notebook Management

    public func createNotebook(title: String? = nil) {
        flushPersistence()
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

    public func selectNotebook(_ id: UUID, forceReload: Bool = false) {
        guard let target = notebooks.first(where: { $0.id == id }) else { return }
        dismissUndo()
        if !forceReload, id == activeNotebookID, target.bufferText == bufferText {
            return
        }
        flushPersistence()
        activeNotebookID = target.id
        inputText = ""
        clearPreview()
        lastError = nil
        lastResult = nil
        userBindings = []
        entries = []
        bridge.reset()
        setBufferTextInternal(target.bufferText)
        if target.bufferText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            hasEvaluatedCurrentBuffer = true
            syncWidgetIfConfigured()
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
        if undoSnapshot?.notebookID == id {
            dismissUndo()
        }
        notebooks.remove(at: idx)
        if notebooks.isEmpty {
            dismissUndo()
            let fresh = ScalkNotebook(title: "Scratchpad", bufferText: "")
            notebooks = [fresh]
            activeNotebookID = fresh.id
            inputText = ""
            setBufferTextInternal("")
            entries = []
            lastResult = nil
            lastError = nil
            userBindings = []
            clearPreview()
            bridge.reset()
            hasEvaluatedCurrentBuffer = true
            syncWidgetIfConfigured()
        } else if activeNotebookID == id {
            selectNotebook(notebooks[0].id)
        }
        documentIO.saveNotebooks(notebooks)
    }

    // MARK: - Persistence & iCloud Drive Sync Folder

    public func flushPersistence() {
        documentIO.saveNotebooks(notebooks)
        documentIO.flushPendingSaves()
    }

    public func linkSyncFolder(url: URL) throws {
        flushPersistence()
        try documentIO.linkSyncFolder(url: url)
        linkedSyncFolderName = documentIO.syncFolderName
        let synced = syncLinkedFolder()
        if synced, let name = linkedSyncFolderName {
            showStatus("Linked \(name)")
        }
    }

    public func unlinkSyncFolder() {
        documentIO.unlinkSyncFolder()
        linkedSyncFolderName = nil
        showStatus("Folder unlinked")
    }

    @discardableResult
    public func syncLinkedFolder() -> Bool {
        guard documentIO.syncFolderName != nil else { return false }
        flushPersistence()
        do {
            let merged = try documentIO.syncWithLinkedFolder(localNotebooks: notebooks)
            notebooks = merged
            lastSyncDate = Date()
            if let current = notebooks.first(where: { $0.id == activeNotebookID }) {
                if current.bufferText != bufferText {
                    dismissUndo()
                    setBufferTextInternal(current.bufferText)
                    if current.bufferText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        entries = []
                        lastResult = nil
                        lastError = nil
                        userBindings = []
                        bridge.reset()
                        hasEvaluatedCurrentBuffer = true
                        syncWidgetIfConfigured()
                    } else {
                        evaluateBuffer()
                    }
                }
            } else if let first = notebooks.first {
                selectNotebook(first.id)
            }
            showStatus("Synced with \(linkedSyncFolderName ?? "iCloud Drive")")
            return true
        } catch {
            lastError = error.localizedDescription
            showStatus("Sync failed")
            return false
        }
    }

    // MARK: - Import / Export

    public func exportDocument(format: ScalkExportFormat) -> ScalkExportDocument {
        flushPersistence()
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

    // MARK: - Handoff (`NSUserActivity`)

    public func populateUserActivity(_ activity: NSUserActivity) {
        let current = activeNotebook
        activity.title = current.title
        activity.isEligibleForHandoff = true
        activity.userInfo = [
            "notebookID": current.id.uuidString,
            "notebookTitle": current.title,
            "bufferText": bufferText,
            "inputText": inputText
        ]
        activity.needsSave = true
    }

    public func makeUserActivity() -> NSUserActivity {
        let activity = NSUserActivity(activityType: ScalkAppConstants.handoffActivityType)
        populateUserActivity(activity)
        return activity
    }

    public func restoreFromUserActivity(_ activity: NSUserActivity) {
        guard activity.activityType == ScalkAppConstants.handoffActivityType,
              let info = activity.userInfo
        else { return }

        let title = (info["notebookTitle"] as? String) ?? activity.title ?? "Handoff"
        let handoffBuffer = (info["bufferText"] as? String) ?? ""
        let handoffInput = (info["inputText"] as? String) ?? ""

        if let idString = info["notebookID"] as? String,
           let id = UUID(uuidString: idString),
           let idx = notebooks.firstIndex(where: { $0.id == id }) {
            if !handoffBuffer.isEmpty && notebooks[idx].bufferText != handoffBuffer {
                notebooks[idx].bufferText = handoffBuffer
                notebooks[idx].updatedAt = Date()
            }
            selectNotebook(id)
            inputText = handoffInput
            persistActiveNotebook()
            showStatus("Continued \(notebooks[idx].title)")
            return
        }

        if !handoffBuffer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            importText(handoffBuffer, title: title)
            inputText = handoffInput
            showStatus("Continued \(title)")
        } else if !handoffInput.isEmpty {
            inputText = handoffInput
            showStatus("Continued from Handoff")
        }
    }

    // MARK: - Widgets, Dynamic Island, Clipboard, Status & Deep Links

    public func toggleLiveActivity(preferences: AppPreferences, palette: ScalkPalette) {
        lastPreferences = preferences
        lastPalette = palette

        if liveActivity.isActive {
            liveActivity.stopAll()
            preferences.pinDynamicIsland = false
            userDismissedIslandInSession = true
            showStatus("Dynamic Island dismissed")
            return
        }

        guard preferences.dynamicIslandMode != .off else {
            showStatus("Enable Dynamic Island in Settings")
            return
        }

        guard let state = buildValidActivityState(
            preferences: preferences,
            palette: palette,
            isAutoSession: false
        ) else {
            showStatus("Evaluate an expression first")
            return
        }

        userDismissedIslandInSession = false
        let staleDate = Date().addingTimeInterval(ScalkDynamicIslandMode.manual.staleIntervalSeconds)
        liveActivity.startOrUpdate(
            notebookName: activeNotebook.title,
            state: state,
            staleDate: staleDate
        )
        preferences.pinDynamicIsland = liveActivity.isActive
        showStatus(liveActivity.isActive ? "Pinned to Dynamic Island" : "Live Activities unavailable")
    }

    public func handleDynamicIslandModeChanged(preferences: AppPreferences, palette: ScalkPalette) {
        lastPreferences = preferences
        lastPalette = palette

        switch preferences.dynamicIslandMode {
        case .off:
            liveActivity.stopAll()
            preferences.pinDynamicIsland = false
            userDismissedIslandInSession = false
        case .manual:
            if liveActivity.isActive,
               let state = buildValidActivityState(preferences: preferences, palette: palette, isAutoSession: false) {
                let staleDate = Date().addingTimeInterval(ScalkDynamicIslandMode.manual.staleIntervalSeconds)
                liveActivity.updateIfActive(state: state, staleDate: staleDate)
            }
        case .auto:
            userDismissedIslandInSession = false
            if hasFreshValidEvalInSession {
                syncWidgetAndLiveActivity(preferences: preferences, palette: palette)
            }
        }
    }

    public func handleSceneBecameActive(preferences: AppPreferences) {
        lastPreferences = preferences
        liveActivity.cancelScheduledAutoDismiss()
        let externalTs = UserDefaults.standard.double(forKey: ScalkAppConstants.islandUserDismissedKey)
        if externalTs > lastObservedExternalDismissTimestamp {
            lastObservedExternalDismissTimestamp = externalTs
            userDismissedIslandInSession = true
            preferences.pinDynamicIsland = false
        }
        liveActivity.endIfStale()
        if !liveActivity.isActive && preferences.pinDynamicIsland {
            preferences.pinDynamicIsland = false
        }
    }

    public func handleSceneDidEnterBackground(preferences: AppPreferences) {
        lastPreferences = preferences
        if liveActivity.isActive
            && preferences.dynamicIslandMode == .auto
            && !preferences.pinDynamicIsland {
            liveActivity.scheduleAutoDismiss(after: ScalkDynamicIslandMode.auto.staleIntervalSeconds)
        }
    }

    public func flushLiveActivityIfActive() {
        widgetSyncTask?.cancel()
        widgetSyncTask = nil
        guard let preferences = lastPreferences, let palette = lastPalette else { return }

        if liveActivity.isActive {
            guard preferences.dynamicIslandMode != .off else {
                liveActivity.stopAll()
                preferences.pinDynamicIsland = false
                return
            }
            if let state = buildValidActivityState(
                preferences: preferences,
                palette: palette,
                isAutoSession: preferences.dynamicIslandMode == .auto && !preferences.pinDynamicIsland
            ) {
                let interval = (preferences.dynamicIslandMode == .auto && !preferences.pinDynamicIsland)
                    ? ScalkDynamicIslandMode.auto.staleIntervalSeconds
                    : ScalkDynamicIslandMode.manual.staleIntervalSeconds
                liveActivity.updateIfActiveImmediately(
                    state: state,
                    staleDate: Date().addingTimeInterval(interval)
                )
            }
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

    /// Formats a widget / Dynamic Island secondary preview strictly respecting the user's 4
    /// individual preview toggles (`showDecimalPreview`, `showHexPreview`, `showOctalPreview`,
    /// `showBinaryPreview`) so radix literals like `0x1e` never leak when disabled and rational
    /// previews like `= 2.5` / `≈ 1.5708` are never double-prefixed.
    public static func formattedWidgetSecondaryPreview(
        for result: ScalkEvalResult?,
        preferences: AppPreferences
    ) -> String? {
        guard let res = result, res.ok else { return nil }

        let rawSec = res.secondary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawTer = res.tertiary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if !rawSec.isEmpty {
            let cleanedSec = stripPreviewPrefix(rawSec)
            if isRadixLiteral(cleanedSec) {
                return formattedRadixWidgetPreview(
                    primaryRadix: cleanedSec,
                    tertiaryRadix: rawTer.isEmpty ? nil : stripPreviewPrefix(rawTer),
                    preferences: preferences
                )
            }

            guard preferences.showDecimalPreview else { return nil }
            if rawSec.hasPrefix("≈") || rawSec.hasPrefix("=") || rawSec.hasPrefix("~") || rawSec.contains("∠") {
                return rawSec
            }
            let prefix = res.secondaryIsExact ? "= " : "≈ "
            return "\(prefix)\(rawSec)"
        }

        if !rawTer.isEmpty {
            let cleanedTer = stripPreviewPrefix(rawTer)
            if isRadixLiteral(cleanedTer) {
                return formattedRadixWidgetPreview(
                    primaryRadix: cleanedTer,
                    tertiaryRadix: nil,
                    preferences: preferences
                )
            }
            return preferences.showDecimalPreview ? rawTer : nil
        }

        return nil
    }

    private func performWidgetAndLiveActivitySync(preferences: AppPreferences, palette: ScalkPalette) {
        let latestEntry = entries.last(where: { !$0.isComment })
        let expr = latestEntry?.expression ?? "; ready"
        let res = latestEntry?.result
        let isErr = (res?.ok == false)
        let primary = isErr ? (res?.error ?? "Error") : (res?.primary ?? "0")
        let secondary = Self.formattedWidgetSecondaryPreview(for: res, preferences: preferences)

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

        let externalTs = UserDefaults.standard.double(forKey: ScalkAppConstants.islandUserDismissedKey)
        if externalTs > lastObservedExternalDismissTimestamp {
            lastObservedExternalDismissTimestamp = externalTs
            userDismissedIslandInSession = true
            preferences.pinDynamicIsland = false
        }

        if preferences.dynamicIslandMode == .off {
            if liveActivity.isActive {
                liveActivity.stopAll()
                preferences.pinDynamicIsland = false
            }
            return
        }

        let isAutoSession = (preferences.dynamicIslandMode == .auto && !preferences.pinDynamicIsland)
        guard let state = buildValidActivityState(
            preferences: preferences,
            palette: palette,
            isAutoSession: isAutoSession
        ) else {
            return
        }

        let staleInterval = isAutoSession
            ? ScalkDynamicIslandMode.auto.staleIntervalSeconds
            : ScalkDynamicIslandMode.manual.staleIntervalSeconds
        let staleDate = Date().addingTimeInterval(staleInterval)

        if liveActivity.isActive {
            liveActivity.updateIfActive(state: state, staleDate: staleDate)
        } else if preferences.dynamicIslandMode == .auto
                    && hasFreshValidEvalInSession
                    && !userDismissedIslandInSession {
            liveActivity.startOrUpdate(
                notebookName: activeNotebook.title,
                state: state,
                staleDate: staleDate
            )
        }
    }

    public func copyText(_ text: String, label: String = "Copied") {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #endif
        showStatus(label)
    }

    public func showStatus(_ message: String) {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        dismissUndo()
        statusMessage = trimmed
        statusDismissTask?.cancel()
        statusDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1600))
            guard !Task.isCancelled else { return }
            self?.statusMessage = nil
        }
    }

    public func handleDeepLink(_ url: URL) {
        if url.isFileURL {
            do {
                try importNotebook(from: url)
            } catch {
                lastError = error.localizedDescription
                showStatus("Unable to open file")
            }
            return
        }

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

    private func armUndoBanner(snapshot: TapeUndoSnapshot) {
        clearStatus()
        undoSnapshot = snapshot
        canUndoClear = true
        lastUndoLabel = snapshot.label
        undoDismissTask?.cancel()
        undoDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.undoAutoDismissDuration)
            guard !Task.isCancelled else { return }
            self?.dismissUndo()
        }
    }

    private func clearStatus() {
        statusDismissTask?.cancel()
        statusDismissTask = nil
        if statusMessage != nil {
            statusMessage = nil
        }
    }

    private func syncWidgetIfConfigured() {
        if let prefs = lastPreferences, let palette = lastPalette {
            syncWidgetAndLiveActivity(preferences: prefs, palette: palette)
        }
    }

    private func clearPreview() {
        previewTask?.cancel()
        previewTask = nil
        if previewResult != nil {
            previewResult = nil
        }
    }

    private var clampedCursorOffset: Int {
        min(max(cursorOffset, 0), inputText.count)
    }

    private func splitInputAtCursor() -> (prefix: String, suffix: String, offset: Int) {
        let offset = clampedCursorOffset
        let idx = inputText.index(inputText.startIndex, offsetBy: offset)
        return (String(inputText[..<idx]), String(inputText[idx...]), offset)
    }

    private func setInputTextAtCursor(_ text: String, cursor: Int) {
        let clamped = min(max(cursor, 0), text.count)
        isUpdatingInputTextInternally = true
        inputText = text
        isUpdatingInputTextInternally = false
        cursorOffset = clamped
    }

    private func shouldInsertSpaceBeforeToken(_ token: String, precedingText: String) -> Bool {
        guard let last = precedingText.last, let first = token.first else { return false }
        if last.isWhitespace || first.isWhitespace { return false }
        if last == "(" || last == "[" || last == "{" || last == "'" || last == "\"" { return false }
        if first == ")" || first == "]" || first == "}" || first == "," || first == ";" { return false }

        if token.count == 1 {
            if first == "." || first == "/" || first == "^" {
                return false
            }
            if first.isNumber {
                if last == ")" || last == "]" || last == "}" {
                    return true
                }
                if Self.endsWithIdentifierWord(precedingText) && !Self.endsWithScientificExponentPrefix(precedingText) {
                    return true
                }
                return false
            }
            if first.isLetter {
                return last.isNumber || last.isLetter || last == ")" || last == "]"
            }
            return false
        }

        if last == "-" || last == "+" || last == "*" || last == "/" || last == "^" {
            return false
        }
        return true
    }

    private static func endsWithIdentifierWord(_ text: String) -> Bool {
        guard let last = text.last else { return false }
        return last.isLetter || last == "_"
    }

    private static func endsWithScientificExponentPrefix(_ text: String) -> Bool {
        guard text.count >= 2,
              let last = text.last,
              last == "e" || last == "E"
        else {
            return false
        }
        let prev = text[text.index(before: text.index(before: text.endIndex))]
        return prev.isNumber
    }

    private static func isAutoSpacedOperator(_ ch: Character) -> Bool {
        switch ch {
        case "+", "-", "*", "/", "^", "×", "÷", "−":
            return true
        default:
            return false
        }
    }

    private static func stripPreviewPrefix(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["≈ ", "= ", "~= ", "~ "] {
            if s.hasPrefix(prefix) {
                s = String(s.dropFirst(prefix.count))
                break
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isRadixLiteral(_ value: String) -> Bool {
        let lower = value.lowercased()
        let unsigned = lower.hasPrefix("-") || lower.hasPrefix("+")
            ? String(lower.dropFirst())
            : lower
        return unsigned.hasPrefix("0x") || unsigned.hasPrefix("0o") || unsigned.hasPrefix("0b")
    }

    private static func parseRadixLiteral(_ value: String) -> (isNegative: Bool, magnitude: UInt64)? {
        let lower = value.lowercased()
        let isNegative = lower.hasPrefix("-")
        let body = (isNegative || lower.hasPrefix("+")) ? String(lower.dropFirst()) : lower
        if body.hasPrefix("0x"), let mag = UInt64(body.dropFirst(2), radix: 16) {
            return (isNegative, mag)
        }
        if body.hasPrefix("0o"), let mag = UInt64(body.dropFirst(2), radix: 8) {
            return (isNegative, mag)
        }
        if body.hasPrefix("0b"), let mag = UInt64(body.dropFirst(2), radix: 2) {
            return (isNegative, mag)
        }
        return nil
    }

    private static func formattedRadixWidgetPreview(
        primaryRadix: String,
        tertiaryRadix: String?,
        preferences: AppPreferences
    ) -> String? {
        var parts: [String] = []
        let parsed = parseRadixLiteral(primaryRadix)

        if preferences.showHexPreview {
            let lower = primaryRadix.lowercased()
            let unsigned = (lower.hasPrefix("-") || lower.hasPrefix("+")) ? String(lower.dropFirst()) : lower
            if unsigned.hasPrefix("0x") {
                parts.append(primaryRadix)
            } else if let parsed {
                parts.append((parsed.isNegative ? "-0x" : "0x") + String(parsed.magnitude, radix: 16))
            }
        }

        if preferences.showOctalPreview {
            let lower = primaryRadix.lowercased()
            let unsigned = (lower.hasPrefix("-") || lower.hasPrefix("+")) ? String(lower.dropFirst()) : lower
            if unsigned.hasPrefix("0o") {
                parts.append(primaryRadix)
            } else if let parsed {
                parts.append((parsed.isNegative ? "-0o" : "0o") + String(parsed.magnitude, radix: 8))
            }
        }

        if preferences.showBinaryPreview {
            let lower = primaryRadix.lowercased()
            let unsigned = (lower.hasPrefix("-") || lower.hasPrefix("+")) ? String(lower.dropFirst()) : lower
            if unsigned.hasPrefix("0b") {
                parts.append(primaryRadix)
            } else if let tertiaryRadix {
                let terLower = tertiaryRadix.lowercased()
                let terUnsigned = (terLower.hasPrefix("-") || terLower.hasPrefix("+"))
                    ? String(terLower.dropFirst())
                    : terLower
                if terUnsigned.hasPrefix("0b") {
                    parts.append(tertiaryRadix)
                } else if let parsed, parsed.magnitude <= 65_535 {
                    parts.append((parsed.isNegative ? "-0b" : "0b") + String(parsed.magnitude, radix: 2))
                }
            } else if let parsed, parsed.magnitude <= 65_535 {
                parts.append((parsed.isNegative ? "-0b" : "0b") + String(parsed.magnitude, radix: 2))
            }
        }

        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func refreshUserBindings() {
        userBindings = bridge.userBindings()
    }

    private func replaceBufferLines(forEntryAt idx: Int, with replacement: String?) -> String {
        var lines = bufferText.components(separatedBy: "\n")
        let entry = entries[idx]
        let oldLineCount = max(1, entry.expression.components(separatedBy: "\n").count)

        if let sourceLine = entry.sourceLine,
           sourceLine >= 1,
           sourceLine - 1 < lines.count {
            let startIdx = sourceLine - 1
            let endIdx = min(lines.count, startIdx + oldLineCount)
            if oldLineCount == 1,
               let replacement,
               let exprRange = lines[startIdx].range(of: entry.expression),
               lines[startIdx].trimmingCharacters(in: .whitespaces) != entry.expression {
                lines[startIdx].replaceSubrange(exprRange, with: replacement)
            } else if let replacement {
                lines.replaceSubrange(startIdx..<endIdx, with: replacement.components(separatedBy: "\n"))
            } else {
                lines.removeSubrange(startIdx..<endIdx)
            }
            return lines.joined(separator: "\n")
        }

        if idx < lines.count && entries.count == lines.count {
            if let replacement {
                lines[idx] = replacement
            } else {
                lines.remove(at: idx)
            }
            return lines.joined(separator: "\n")
        }

        var rebuilt = entries.map(\.expression)
        if let replacement {
            rebuilt[idx] = replacement
        } else {
            rebuilt.remove(at: idx)
        }
        return rebuilt.joined(separator: "\n")
    }

    /// Builds a Live Activity `ContentState` strictly from the last 5 **valid** (`result.ok == true`)
    /// tape entries so transient syntax/eval errors, empty tapes, or `; ready` never pollute the Island.
    private func buildValidActivityState(
        preferences: AppPreferences,
        palette: ScalkPalette,
        isAutoSession: Bool
    ) -> ScalkActivityAttributes.ContentState? {
        let validEntries = entries.filter { entry in
            !entry.isComment && entry.result?.ok == true
        }
        guard !validEntries.isEmpty else { return nil }

        let recentWindow = Array(validEntries.suffix(5))
        let historyItems: [ScalkIslandAnswerItem] = recentWindow.compactMap { entry in
            guard let res = entry.result, res.ok else { return nil }
            let secondary = Self.formattedWidgetSecondaryPreview(for: res, preferences: preferences)
            return ScalkIslandAnswerItem(
                expression: entry.expression,
                primaryResult: res.primary,
                secondaryPreview: secondary
            )
        }
        guard let latest = historyItems.last else { return nil }

        return ScalkActivityAttributes.ContentState(
            expression: latest.expression,
            primaryResult: latest.primaryResult,
            secondaryPreview: latest.secondaryPreview,
            compactText: latest.compactText,
            alternateCopyLabel: latest.alternateCopyLabel,
            alternateCopyValue: latest.alternateCopyValue,
            history: historyItems,
            selectedIndex: historyItems.count - 1,
            accentHex: palette.okHex,
            bgHex: palette.bgCanvasHex,
            fgHex: palette.fgPrimaryHex,
            isError: false,
            isAutoSession: isAutoSession,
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

    private func schedulePersistActiveNotebook() {
        documentIO.scheduleSave(notebooks)
    }

    private static func isCommentLine(_ trimmed: String) -> Bool {
        trimmed.hasPrefix(";") || trimmed.hasPrefix("#") || trimmed.hasPrefix("//")
    }
}
