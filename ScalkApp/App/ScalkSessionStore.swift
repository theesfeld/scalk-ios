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

private struct AppliedEngineConfig: Equatable {
    let exactMode: Bool
    let angleDeg: Bool
    let displayDigits: Int
    let formatMode: Int
}

private struct TapeUndoSnapshot {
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
    @ObservationIgnored private let bridge: ScalkBridge
    @ObservationIgnored private let documentIO: ScalkDocumentIO
    @ObservationIgnored private let liveActivity: LiveActivityManager
    @ObservationIgnored private var statusDismissTask: Task<Void, Never>?
    @ObservationIgnored private var widgetSyncTask: Task<Void, Never>?
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored private var catalogLoadTask: Task<Void, Never>?
    @ObservationIgnored private var lastPreferences: AppPreferences?
    @ObservationIgnored private var lastPalette: ScalkPalette?
    @ObservationIgnored private var lastAppliedEngineConfig: AppliedEngineConfig?
    @ObservationIgnored private var hasEvaluatedCurrentBuffer = false
    @ObservationIgnored private var undoSnapshot: TapeUndoSnapshot?

    public private(set) var notebooks: [ScalkNotebook]
    public private(set) var activeNotebookID: UUID
    public private(set) var entries: [TapeEntry] = []
    public var inputText: String = ""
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
        liveActivity: LiveActivityManager = .shared,
        preferences: AppPreferences? = nil
    ) {
        self.bridge = bridge
        self.documentIO = documentIO
        self.liveActivity = liveActivity
        self.lastPreferences = preferences
        self.linkedSyncFolderName = documentIO.syncFolderName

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
            self.evaluateBuffer()
        } else {
            self.hasEvaluatedCurrentBuffer = true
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
        clearPreview()
    }

    public func clearTape() {
        clearTapeWithUndo()
    }

    public func clearTapeWithUndo() {
        if bufferText.isEmpty && entries.isEmpty && inputText.isEmpty {
            return
        }
        undoSnapshot = TapeUndoSnapshot(
            notebookID: activeNotebookID,
            bufferText: bufferText,
            inputText: inputText,
            entries: entries,
            label: "Tape cleared"
        )
        canUndoClear = true
        lastUndoLabel = "Tape cleared"

        inputText = ""
        clearPreview()
        entries = []
        lastResult = nil
        lastError = nil
        userBindings = []
        bridge.reset()
        setBufferTextInternal("")
        hasEvaluatedCurrentBuffer = true
        persistActiveNotebook()
        showStatus("Tape cleared")
    }

    public func undoLastClear() {
        guard let snapshot = undoSnapshot,
              snapshot.notebookID == activeNotebookID
        else {
            dismissUndo()
            return
        }

        undoSnapshot = nil
        canUndoClear = false
        lastUndoLabel = nil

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
        } else {
            evaluateBuffer()
        }
        persistActiveNotebook()
        showStatus("Restored")
    }

    public func dismissUndo() {
        undoSnapshot = nil
        canUndoClear = false
        lastUndoLabel = nil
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
            previewResult = nil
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
        let expr = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !expr.isEmpty else { return nil }
        let res = evaluateExpression(expr)
        if res.ok {
            inputText = ""
            clearPreview()
        }
        return res
    }

    @discardableResult
    public func evaluateExpression(_ expr: String) -> ScalkEvalResult {
        let trimmed = expr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .failure("Empty expression", kind: "syntax")
        }

        let nextLineNumber = bufferText.isEmpty ? 1 : bufferText.components(separatedBy: "\n").count + 1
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
        } else {
            lastError = result.error ?? "Evaluation error"
        }

        if let prefs = lastPreferences, let palette = lastPalette {
            syncWidgetAndLiveActivity(preferences: prefs, palette: palette)
        }
        return result
    }

    /// Read-only full-buffer evaluation preserving existing `TapeEntry` UUIDs by index so SwiftUI
    /// diffing and expanded inline plot cards remain stable during live variable scrubbing.
    public func evaluateBuffer() {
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
        } else if let lastErr = mapped.reversed().compactMap(\.result).first(where: { !$0.ok }) {
            lastError = lastErr.error
        } else {
            lastResult = nil
            lastError = nil
        }

        if let prefs = lastPreferences, let palette = lastPalette {
            syncWidgetAndLiveActivity(preferences: prefs, palette: palette)
        }
    }

    /// Updates a single tape entry's expression in-place, recalculates the full tape reactively,
    /// refreshes `userBindings`, and schedules a debounced dirty-only save.
    public func updateEntryExpression(at id: UUID, newExpression: String) {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        let cleaned = newExpression
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }

        let updatedBuffer = replaceBufferLines(forEntryAt: idx, with: cleaned)
        entries[idx].expression = cleaned
        setBufferTextInternal(updatedBuffer)
        evaluateBuffer()
        schedulePersistActiveNotebook()
    }

    /// Deletes a single tape entry with Undo support, preserving IDs of all remaining entries.
    public func deleteEntry(id: UUID) {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }

        undoSnapshot = TapeUndoSnapshot(
            notebookID: activeNotebookID,
            bufferText: bufferText,
            inputText: inputText,
            entries: entries,
            label: "Entry deleted"
        )
        canUndoClear = true
        lastUndoLabel = "Entry deleted"

        let updatedBuffer = replaceBufferLines(forEntryAt: idx, with: nil)
        entries.remove(at: idx)
        setBufferTextInternal(updatedBuffer)

        if updatedBuffer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            entries = []
            lastResult = nil
            lastError = nil
            userBindings = []
            bridge.reset()
            hasEvaluatedCurrentBuffer = true
        } else {
            evaluateBuffer()
        }
        persistActiveNotebook()
        showStatus("Entry deleted")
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

    public func selectNotebook(_ id: UUID) {
        guard let target = notebooks.first(where: { $0.id == id }) else { return }
        flushPersistence()
        if undoSnapshot?.notebookID != target.id {
            dismissUndo()
        }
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
            userBindings = []
            clearPreview()
            bridge.reset()
            hasEvaluatedCurrentBuffer = true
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
        syncLinkedFolder()
        if let name = linkedSyncFolderName {
            showStatus("Linked \(name)")
        }
    }

    public func unlinkSyncFolder() {
        documentIO.unlinkSyncFolder()
        linkedSyncFolderName = nil
        showStatus("Folder unlinked")
    }

    public func syncLinkedFolder() {
        guard documentIO.syncFolderName != nil else { return }
        flushPersistence()
        do {
            let merged = try documentIO.syncWithLinkedFolder(localNotebooks: notebooks)
            notebooks = merged
            lastSyncDate = Date()
            if let current = notebooks.first(where: { $0.id == activeNotebookID }) {
                if current.bufferText != bufferText {
                    setBufferTextInternal(current.bufferText)
                    if current.bufferText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        entries = []
                        lastResult = nil
                        lastError = nil
                        userBindings = []
                        bridge.reset()
                    } else {
                        evaluateBuffer()
                    }
                }
            } else if let first = notebooks.first {
                selectNotebook(first.id)
            }
            showStatus("Synced with \(linkedSyncFolderName ?? "iCloud Drive")")
        } catch {
            lastError = error.localizedDescription
            showStatus("Sync failed")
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

    public func showStatus(_ message: String) {
        statusMessage = message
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

    private func clearPreview() {
        previewTask?.cancel()
        previewTask = nil
        previewResult = nil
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

    private func schedulePersistActiveNotebook() {
        documentIO.scheduleSave(notebooks)
    }

    private static func isCommentLine(_ trimmed: String) -> Bool {
        trimmed.hasPrefix(";") || trimmed.hasPrefix("#") || trimmed.hasPrefix("//")
    }
}
