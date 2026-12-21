// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

import CoreTransferable
import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Custom UTType Registration

public extension UTType {
    static let scalkNotebook = UTType(
        exportedAs: "com.theesfeld.scalk.notebook",
        conformingTo: .plainText
    )
    static let scalkMarkdown = UTType(filenameExtension: "md") ?? .plainText
}

// MARK: - Notebook & Export Models

public struct ScalkSnapshotLine: Identifiable, Codable, Hashable, Sendable {
    public var id: Int
    public var expression: String
    public var primaryResult: String
    public var numericValue: Double?

    public init(
        id: Int,
        expression: String,
        primaryResult: String,
        numericValue: Double? = nil
    ) {
        self.id = id
        self.expression = expression
        self.primaryResult = primaryResult
        self.numericValue = numericValue
    }
}

public struct ScalkNotebookSnapshot: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var bufferText: String
    public var createdAt: Date
    public var lines: [ScalkSnapshotLine]

    public init(
        id: UUID = UUID(),
        name: String,
        bufferText: String,
        createdAt: Date = Date(),
        lines: [ScalkSnapshotLine] = []
    ) {
        self.id = id
        self.name = name
        self.bufferText = bufferText
        self.createdAt = createdAt
        self.lines = lines
    }
}

public struct ScalkNotebook: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    public var title: String
    public var bufferText: String
    public var updatedAt: Date
    public var isPinned: Bool = false
    public var snapshots: [ScalkNotebookSnapshot] = []

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case bufferText
        case updatedAt
        case isPinned
        case snapshots
    }

    public init(
        id: UUID = UUID(),
        title: String = "Scratchpad",
        bufferText: String = "",
        updatedAt: Date = Date(),
        isPinned: Bool = false,
        snapshots: [ScalkNotebookSnapshot] = []
    ) {
        self.id = id
        self.title = title
        self.bufferText = bufferText
        self.updatedAt = updatedAt
        self.isPinned = isPinned
        self.snapshots = snapshots
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.title = try c.decode(String.self, forKey: .title)
        self.bufferText = try c.decodeIfPresent(String.self, forKey: .bufferText) ?? ""
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        self.isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        self.snapshots = try c.decodeIfPresent([ScalkNotebookSnapshot].self, forKey: .snapshots) ?? []
    }

    public var sanitizedFileName: String {
        let base = title
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        let safe = base.isEmpty ? "Scratchpad" : base
        return "\(safe)-\(id.uuidString.prefix(8)).scalk"
    }
}

public enum ScalkExportFormat: String, CaseIterable, Identifiable, Sendable {
    case scalk
    case markdown
    case json
    case csv

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .scalk: "scalk Notebook (.scalk)"
        case .markdown: "Markdown Report (.md)"
        case .json: "Session JSON (.json)"
        case .csv: "Results CSV (.csv)"
        }
    }

    public var shortName: String {
        switch self {
        case .scalk: ".scalk"
        case .markdown: ".md"
        case .json: ".json"
        case .csv: ".csv"
        }
    }

    public var fileExtension: String {
        switch self {
        case .scalk: "scalk"
        case .markdown: "md"
        case .json: "json"
        case .csv: "csv"
        }
    }

    public var contentType: UTType {
        switch self {
        case .scalk: .scalkNotebook
        case .markdown: .scalkMarkdown
        case .json: .json
        case .csv: .commaSeparatedText
        }
    }

    public func suggestedFilename(notebookTitle: String) -> String {
        let cleaned = notebookTitle
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        let stem = cleaned.isEmpty ? "scalk-notebook" : cleaned
        return "\(stem).\(fileExtension)"
    }
}

public struct ScalkExportDocument: Transferable, Sendable {
    public static let exportableContentTypes: [UTType] = [
        .scalkNotebook,
        .scalkMarkdown,
        .json,
        .commaSeparatedText,
        .plainText
    ]

    public var content: String
    public var format: ScalkExportFormat

    public var text: String { content }

    public init(content: String, format: ScalkExportFormat = .scalk) {
        self.content = content
        self.format = format
    }

    public init(text: String, format: ScalkExportFormat = .scalk) {
        self.content = text
        self.format = format
    }

    public static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .scalkNotebook) { doc in
            Data(doc.content.utf8)
        }
        DataRepresentation(exportedContentType: .scalkMarkdown) { doc in
            Data(doc.content.utf8)
        }
        DataRepresentation(exportedContentType: .json) { doc in
            Data(doc.content.utf8)
        }
        DataRepresentation(exportedContentType: .commaSeparatedText) { doc in
            Data(doc.content.utf8)
        }
        DataRepresentation(exportedContentType: .plainText) { doc in
            Data(doc.content.utf8)
        }
    }
}

// MARK: - iCloud Drive & Files Document Persistence

public enum ScalkDocumentIOError: LocalizedError, Sendable {
    case unreadableFile
    case invalidUTF8
    case noLinkedSyncFolder
    case syncFolderUnavailable
    case syncFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unreadableFile: "Unable to read the selected document."
        case .invalidUTF8: "The selected file is not valid UTF-8 text."
        case .noLinkedSyncFolder: "No iCloud Drive or Files sync folder is currently linked."
        case .syncFolderUnavailable: "The linked sync folder could not be accessed. Please re-link it."
        case .syncFailed(let reason): "Folder sync failed: \(reason)"
        }
    }
}

private struct NotebookIndexRecord: Codable, Sendable, Equatable {
    let id: UUID
    let title: String
    let fileName: String
    let updatedAt: Date
    let isPinned: Bool
    let snapshots: [ScalkNotebookSnapshot]

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case fileName
        case updatedAt
        case isPinned
        case snapshots
    }

    init(
        id: UUID,
        title: String,
        fileName: String,
        updatedAt: Date,
        isPinned: Bool = false,
        snapshots: [ScalkNotebookSnapshot] = []
    ) {
        self.id = id
        self.title = title
        self.fileName = fileName
        self.updatedAt = updatedAt
        self.isPinned = isPinned
        self.snapshots = snapshots
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.title = try c.decode(String.self, forKey: .title)
        self.fileName = try c.decode(String.self, forKey: .fileName)
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        self.isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        self.snapshots = try c.decodeIfPresent([ScalkNotebookSnapshot].self, forKey: .snapshots) ?? []
    }
}

private struct SavedNotebookSnapshot: Sendable, Equatable {
    let title: String
    let bufferText: String
    let fileName: String
}

/// Manages local + iCloud Drive notebook persistence, dirty-only debounced saves,
/// Files app import/export, and user-chosen security-scoped folder sync (zero restricted entitlements).
public final class ScalkDocumentIO: @unchecked Sendable {
    private enum SyncKeys {
        static let bookmark = "scalk.syncFolder.bookmark.v1"
        static let folderName = "scalk.syncFolder.name.v1"
    }

    private let rootDirectoryURL: URL
    private let defaults: UserDefaults?
    private let lock = NSLock()
    private let saveQueue = DispatchQueue(label: "com.theesfeld.scalk.documentio.save", qos: .utility)

    private var managedFileNames = Set<String>()
    private var fileNamesByID: [UUID: String] = [:]
    private var savedSnapshots: [UUID: SavedNotebookSnapshot] = [:]
    private var lastSavedRecords: [NotebookIndexRecord]?
    private var hasWrittenIndex = false
    private var isSaveInFlight = false
    private var pendingWorkItem: DispatchWorkItem?
    private var pendingNotebooks: [ScalkNotebook]?
    private var cachedBookmarkData: Data?
    private var cachedSyncFolderName: String?

    public init(baseDirectory: URL? = nil, defaults: UserDefaults? = nil) {
        if let baseDirectory {
            self.rootDirectoryURL = baseDirectory
            self.defaults = defaults
        } else {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            self.rootDirectoryURL = docs.appendingPathComponent("Notebooks", isDirectory: true)
            self.defaults = defaults ?? .standard
        }

        if let store = self.defaults {
            self.cachedBookmarkData = store.data(forKey: SyncKeys.bookmark)
            self.cachedSyncFolderName = store.string(forKey: SyncKeys.folderName)
        }
    }

    public var notebooksDirectoryURL: URL {
        rootDirectoryURL
    }

    public var syncFolderName: String? {
        lock.lock()
        defer { lock.unlock() }
        guard cachedBookmarkData != nil else { return nil }
        return cachedSyncFolderName
    }

    private var indexFileURL: URL {
        rootDirectoryURL.appendingPathComponent(".scalk-index.json", isDirectory: false)
    }

    private func ensureDirectoryExists() {
        let fm = FileManager.default
        if !fm.fileExists(atPath: rootDirectoryURL.path) {
            try? fm.createDirectory(at: rootDirectoryURL, withIntermediateDirectories: true)
        }
    }

    public func loadNotebooks() -> [ScalkNotebook] {
        flushPendingSaves()
        ensureDirectoryExists()
        let fm = FileManager.default
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        var loaded: [ScalkNotebook] = []
        var knownFiles = Set<String>()
        var nextManaged = Set<String>()
        var nextFileNamesByID: [UUID: String] = [:]
        var nextSnapshots: [UUID: SavedNotebookSnapshot] = [:]

        var decodedRecords: [NotebookIndexRecord]?
        let indexData = try? Data(contentsOf: indexFileURL)
        if let indexData,
           let records = try? decoder.decode([NotebookIndexRecord].self, from: indexData) {
            decodedRecords = records
            for rec in records {
                let fileURL = rootDirectoryURL.appendingPathComponent(rec.fileName)
                let text = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
                let nb = ScalkNotebook(
                    id: rec.id,
                    title: rec.title,
                    bufferText: text,
                    updatedAt: rec.updatedAt,
                    isPinned: rec.isPinned,
                    snapshots: rec.snapshots
                )
                loaded.append(nb)
                knownFiles.insert(rec.fileName)
                nextManaged.insert(rec.fileName)
                nextFileNamesByID[rec.id] = rec.fileName
                nextSnapshots[rec.id] = SavedNotebookSnapshot(
                    title: rec.title,
                    bufferText: text,
                    fileName: rec.fileName
                )
            }
        }

        // Discover any `.scalk` files added externally via the Files app or iCloud Drive without overwriting them.
        if let urls = try? fm.contentsOfDirectory(
            at: rootDirectoryURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            for url in urls where url.pathExtension.lowercased() == "scalk" {
                let name = url.lastPathComponent
                guard !knownFiles.contains(name) else { continue }
                if let text = try? String(contentsOf: url, encoding: .utf8) {
                    let modDate = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                        .contentModificationDate ?? Date()
                    let title = url.deletingPathExtension().lastPathComponent
                    let nb = ScalkNotebook(
                        id: UUID(),
                        title: title.isEmpty ? "Imported" : title,
                        bufferText: text,
                        updatedAt: modDate
                    )
                    loaded.append(nb)
                    nextFileNamesByID[nb.id] = name
                    nextSnapshots[nb.id] = SavedNotebookSnapshot(
                        title: nb.title,
                        bufferText: text,
                        fileName: name
                    )
                }
            }
        }

        lock.lock()
        managedFileNames = nextManaged
        fileNamesByID = nextFileNamesByID
        savedSnapshots = nextSnapshots
        lastSavedRecords = decodedRecords
        hasWrittenIndex = (decodedRecords != nil)
        lock.unlock()

        return loaded.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned {
                return lhs.isPinned
            }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    /// Schedules a debounced, dirty-only save on a background utility queue.
    public func scheduleSave(_ notebooks: [ScalkNotebook], debounceMilliseconds: Int = 350) {
        let clampedMs = max(50, debounceMilliseconds)
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let snapshot: [ScalkNotebook]?
            self.lock.lock()
            snapshot = self.pendingNotebooks
            self.pendingNotebooks = nil
            self.pendingWorkItem = nil
            if snapshot != nil {
                self.isSaveInFlight = true
            }
            self.lock.unlock()
            if let snapshot {
                defer {
                    self.lock.lock()
                    self.isSaveInFlight = false
                    self.lock.unlock()
                }
                self.performSaveOnQueue(snapshot)
            }
        }

        lock.lock()
        pendingWorkItem?.cancel()
        pendingNotebooks = notebooks
        pendingWorkItem = workItem
        lock.unlock()

        saveQueue.asyncAfter(deadline: .now() + .milliseconds(clampedMs), execute: workItem)
    }

    /// Immediately flushes any pending or in-flight debounced save synchronously to disk.
    /// O(1) no-op when no debounced save is pending or in flight.
    public func flushPendingSaves() {
        let snapshot: [ScalkNotebook]?
        let shouldSyncQueue: Bool
        lock.lock()
        pendingWorkItem?.cancel()
        pendingWorkItem = nil
        snapshot = pendingNotebooks
        pendingNotebooks = nil
        shouldSyncQueue = (snapshot != nil) || isSaveInFlight
        lock.unlock()

        guard shouldSyncQueue else { return }
        saveQueue.sync {
            if let snapshot {
                self.performSaveOnQueue(snapshot)
            }
        }
    }

    /// Persists notebooks synchronously on `saveQueue`, writing only dirty files and never deleting unknown external `.scalk` files.
    public func saveNotebooks(_ notebooks: [ScalkNotebook]) {
        lock.lock()
        pendingWorkItem?.cancel()
        pendingWorkItem = nil
        pendingNotebooks = nil
        lock.unlock()

        saveQueue.sync {
            self.performSaveOnQueue(notebooks)
        }
    }

    private func performSaveOnQueue(_ notebooks: [ScalkNotebook]) {
        ensureDirectoryExists()
        let fm = FileManager.default

        lock.lock()
        var previousManaged = managedFileNames
        let previousFileNamesByID = fileNamesByID
        let previousSnapshots = savedSnapshots
        let previousRecords = lastSavedRecords
        let indexAlreadyWritten = hasWrittenIndex
        lock.unlock()

        // Also seed `previousManaged` from existing index on disk if this instance hasn't loaded yet.
        if previousManaged.isEmpty,
           let existingIndexData = try? Data(contentsOf: indexFileURL) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let existingRecords = try? decoder.decode([NotebookIndexRecord].self, from: existingIndexData) {
                for rec in existingRecords {
                    previousManaged.insert(rec.fileName)
                }
            }
        }

        var records: [NotebookIndexRecord] = []
        records.reserveCapacity(notebooks.count)
        var activeFileNames = Set<String>()
        var nextFileNamesByID: [UUID: String] = [:]
        var nextSnapshots: [UUID: SavedNotebookSnapshot] = [:]

        for nb in notebooks {
            let fileName: String
            if let existingName = previousFileNamesByID[nb.id],
               let prevSnap = previousSnapshots[nb.id],
               prevSnap.title == nb.title,
               !activeFileNames.contains(existingName) {
                // Keep externally discovered or existing filename while title is unchanged.
                fileName = existingName
            } else {
                fileName = nb.sanitizedFileName
            }

            activeFileNames.insert(fileName)
            nextFileNamesByID[nb.id] = fileName

            let newSnapshot = SavedNotebookSnapshot(
                title: nb.title,
                bufferText: nb.bufferText,
                fileName: fileName
            )
            nextSnapshots[nb.id] = newSnapshot

            let isDirty = previousSnapshots[nb.id] != newSnapshot
            if isDirty {
                let fileURL = rootDirectoryURL.appendingPathComponent(fileName)
                try? nb.bufferText.write(to: fileURL, atomically: true, encoding: .utf8)
            }

            records.append(
                NotebookIndexRecord(
                    id: nb.id,
                    title: nb.title,
                    fileName: fileName,
                    updatedAt: nb.updatedAt,
                    isPinned: nb.isPinned,
                    snapshots: nb.snapshots
                )
            )
        }

        // Only remove `.scalk` files that were previously managed by scalk's own index (renamed/deleted).
        // Never touch externally added `.scalk` files dropped into the folder by the user or iCloud Drive.
        for obsoleteFileName in previousManaged where !activeFileNames.contains(obsoleteFileName) {
            let obsoleteURL = rootDirectoryURL.appendingPathComponent(obsoleteFileName)
            if fm.fileExists(atPath: obsoleteURL.path) {
                try? fm.removeItem(at: obsoleteURL)
            }
        }

        var didPersistIndex = indexAlreadyWritten
        if records != previousRecords || !indexAlreadyWritten {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let encodedIndex = try? encoder.encode(records) {
                try? encodedIndex.write(to: indexFileURL, options: [.atomic])
                didPersistIndex = true
            }
        }

        lock.lock()
        managedFileNames = activeFileNames
        fileNamesByID = nextFileNamesByID
        savedSnapshots = nextSnapshots
        lastSavedRecords = records
        hasWrittenIndex = didPersistIndex
        lock.unlock()
    }

    // MARK: - User-Chosen iCloud Drive / Files Folder Sync (Security-Scoped Bookmark)

    public func linkSyncFolder(url: URL) throws {
        let didAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }
        try persistBookmark(for: url)
    }

    private func persistBookmark(for url: URL) throws {
        let bookmarkData: Data
        #if os(macOS)
        bookmarkData = try url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        #else
        bookmarkData = try url.bookmarkData(
            options: [],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        #endif

        let folderName = url.lastPathComponent.isEmpty ? "Synced Folder" : url.lastPathComponent
        lock.lock()
        cachedBookmarkData = bookmarkData
        cachedSyncFolderName = folderName
        lock.unlock()

        defaults?.set(bookmarkData, forKey: SyncKeys.bookmark)
        defaults?.set(folderName, forKey: SyncKeys.folderName)
    }

    public func unlinkSyncFolder() {
        lock.lock()
        cachedBookmarkData = nil
        cachedSyncFolderName = nil
        lock.unlock()

        defaults?.removeObject(forKey: SyncKeys.bookmark)
        defaults?.removeObject(forKey: SyncKeys.folderName)
    }

    @discardableResult
    public func syncWithLinkedFolder() throws -> [ScalkNotebook] {
        let local = loadNotebooks()
        return try syncWithLinkedFolder(localNotebooks: local)
    }

    /// Performs a coordinated, non-destructive bidirectional sync of plain-text `.scalk` notebooks
    /// with the user's linked iCloud Drive / Files folder using `NSFileCoordinator`.
    @discardableResult
    public func syncWithLinkedFolder(localNotebooks: [ScalkNotebook]) throws -> [ScalkNotebook] {
        lock.lock()
        let bookmarkData = cachedBookmarkData
        lock.unlock()

        guard let bookmarkData else {
            throw ScalkDocumentIOError.noLinkedSyncFolder
        }

        var isStale = false
        let folderURL: URL
        do {
            #if os(macOS)
            folderURL = try URL(
                resolvingBookmarkData: bookmarkData,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
            #else
            folderURL = try URL(
                resolvingBookmarkData: bookmarkData,
                options: [],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
            #endif
        } catch {
            throw ScalkDocumentIOError.syncFolderUnavailable
        }

        let didAccess = folderURL.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                folderURL.stopAccessingSecurityScopedResource()
            }
        }

        if isStale {
            try? persistBookmark(for: folderURL)
        }

        let coordinator = NSFileCoordinator(filePresenter: nil)
        let fm = FileManager.default

        // 1. Read directory listing under file coordination, then coordinate-read each `.scalk` file.
        var candidateURLs: [URL] = []
        var coordinatorError: NSError?
        coordinator.coordinate(readingItemAt: folderURL, options: [], error: &coordinatorError) { coordinatedFolder in
            guard let urls = try? fm.contentsOfDirectory(
                at: coordinatedFolder,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else {
                return
            }
            candidateURLs = urls.filter { $0.pathExtension.lowercased() == "scalk" }
        }
        if let coordinatorError {
            throw ScalkDocumentIOError.syncFailed(coordinatorError.localizedDescription)
        }

        var remoteFiles: [(url: URL, stem: String, modDate: Date, content: String)] = []
        for fileURL in candidateURLs {
            var fileReadError: NSError?
            coordinator.coordinate(readingItemAt: fileURL, options: [], error: &fileReadError) { coordinatedFile in
                guard let text = try? String(contentsOf: coordinatedFile, encoding: .utf8) else { return }
                let modDate = (try? coordinatedFile.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? Date()
                let stem = coordinatedFile.deletingPathExtension().lastPathComponent
                remoteFiles.append((url: coordinatedFile, stem: stem, modDate: modDate, content: text))
            }
        }

        var remoteByKey: [String: (url: URL, stem: String, modDate: Date, content: String)] = [:]
        for item in remoteFiles {
            remoteByKey[item.stem.lowercased()] = item
        }

        var merged = localNotebooks
        var matchedRemoteKeys = Set<String>()
        var usedRemoteStems = Set<String>()

        // 2. Reconcile local notebooks against remote `.scalk` files.
        for idx in merged.indices {
            let baseStem = Self.cleanSyncStem(from: merged[idx].title)
            var candidateStem = baseStem
            var suffix = 2
            while usedRemoteStems.contains(candidateStem.lowercased()) {
                candidateStem = "\(baseStem)-\(suffix)"
                suffix += 1
            }
            let key = candidateStem.lowercased()
            usedRemoteStems.insert(key)

            if let remote = remoteByKey[key] {
                matchedRemoteKeys.insert(key)
                if remote.content != merged[idx].bufferText {
                    if remote.modDate.timeIntervalSince(merged[idx].updatedAt) > 1.0 {
                        merged[idx].bufferText = remote.content
                        merged[idx].updatedAt = remote.modDate
                    } else {
                        try Self.coordinatedWrite(
                            text: merged[idx].bufferText,
                            to: remote.url,
                            coordinator: coordinator
                        )
                    }
                }
            } else {
                let targetURL = folderURL.appendingPathComponent("\(candidateStem).scalk", isDirectory: false)
                try Self.coordinatedWrite(
                    text: merged[idx].bufferText,
                    to: targetURL,
                    coordinator: coordinator
                )
            }
        }

        // 3. Import any new remote `.scalk` files not yet present locally.
        for remote in remoteFiles where !matchedRemoteKeys.contains(remote.stem.lowercased()) {
            let nb = ScalkNotebook(
                id: UUID(),
                title: remote.stem.isEmpty ? "Synced Notebook" : remote.stem,
                bufferText: remote.content,
                updatedAt: remote.modDate
            )
            merged.append(nb)
        }

        let sorted = merged.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned {
                return lhs.isPinned
            }
            return lhs.updatedAt > rhs.updatedAt
        }
        saveNotebooks(sorted)
        return sorted
    }

    private static func coordinatedWrite(
        text: String,
        to url: URL,
        coordinator: NSFileCoordinator
    ) throws {
        var coordError: NSError?
        var writeError: Error?
        coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &coordError) { targetURL in
            do {
                try text.write(to: targetURL, atomically: true, encoding: .utf8)
            } catch {
                writeError = error
            }
        }
        if let coordError {
            throw ScalkDocumentIOError.syncFailed(coordError.localizedDescription)
        }
        if let writeError {
            throw ScalkDocumentIOError.syncFailed(writeError.localizedDescription)
        }
    }

    private static func cleanSyncStem(from title: String) -> String {
        let cleaned = title
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        return cleaned.isEmpty ? "Scratchpad" : cleaned
    }

    public func readImportedFile(at url: URL) throws -> (title: String, content: String) {
        let didAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }
        guard let data = try? Data(contentsOf: url) else {
            throw ScalkDocumentIOError.unreadableFile
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw ScalkDocumentIOError.invalidUTF8
        }
        let stem = url.deletingPathExtension().lastPathComponent
        return (title: stem.isEmpty ? "Imported Notebook" : stem, content: text)
    }
}
