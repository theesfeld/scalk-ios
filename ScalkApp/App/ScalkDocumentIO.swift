// SPDX-License-Identifier: GPL-3.0-or-later
// 🄯 COPYLEFT 2027 william@theesfeld.net — scalk for iOS & iPadOS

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

public struct ScalkNotebook: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    public var title: String
    public var bufferText: String
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        title: String = "Scratchpad",
        bufferText: String = "",
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.bufferText = bufferText
        self.updatedAt = updatedAt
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

public struct ScalkExportDocument: FileDocument, Sendable {
    public static let readableContentTypes: [UTType] = [
        .scalkNotebook,
        .plainText,
        .scalkMarkdown,
        .json,
        .commaSeparatedText
    ]

    public var content: String
    public var format: ScalkExportFormat

    public init(content: String, format: ScalkExportFormat = .scalk) {
        self.content = content
        self.format = format
    }

    public init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents,
              let text = String(data: data, encoding: .utf8)
        else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.content = text
        self.format = .scalk
    }

    public func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let data = Data(content.utf8)
        return FileWrapper(regularFileWithContents: data)
    }
}

// MARK: - iCloud Drive & Files Document Persistence

public enum ScalkDocumentIOError: LocalizedError, Sendable {
    case unreadableFile
    case invalidUTF8

    public var errorDescription: String? {
        switch self {
        case .unreadableFile: "Unable to read the selected document."
        case .invalidUTF8: "The selected file is not valid UTF-8 text."
        }
    }
}

private struct NotebookIndexRecord: Codable, Sendable {
    let id: UUID
    let title: String
    let fileName: String
    let updatedAt: Date
}

/// Manages local + iCloud Drive notebook persistence and Files app import/export.
public final class ScalkDocumentIO: Sendable {
    private let rootDirectoryURL: URL

    public init(baseDirectory: URL? = nil) {
        if let baseDirectory {
            self.rootDirectoryURL = baseDirectory
        } else if let ubiquity = FileManager.default.url(forUbiquityContainerIdentifier: nil) {
            self.rootDirectoryURL = ubiquity
                .appendingPathComponent("Documents", isDirectory: true)
                .appendingPathComponent("Notebooks", isDirectory: true)
        } else {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            self.rootDirectoryURL = docs.appendingPathComponent("Notebooks", isDirectory: true)
        }
    }

    public var notebooksDirectoryURL: URL {
        rootDirectoryURL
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
        ensureDirectoryExists()
        let fm = FileManager.default
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        var loaded: [ScalkNotebook] = []
        var knownFiles = Set<String>()

        if let indexData = try? Data(contentsOf: indexFileURL),
           let records = try? decoder.decode([NotebookIndexRecord].self, from: indexData) {
            for rec in records {
                let fileURL = rootDirectoryURL.appendingPathComponent(rec.fileName)
                let text = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
                loaded.append(
                    ScalkNotebook(
                        id: rec.id,
                        title: rec.title,
                        bufferText: text,
                        updatedAt: rec.updatedAt
                    )
                )
                knownFiles.insert(rec.fileName)
            }
        }

        // Also discover any `.scalk` files added externally via the Files app or iCloud Drive.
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
                    loaded.append(
                        ScalkNotebook(
                            id: UUID(),
                            title: title.isEmpty ? "Imported" : title,
                            bufferText: text,
                            updatedAt: modDate
                        )
                    )
                }
            }
        }

        return loaded.sorted { $0.updatedAt > $1.updatedAt }
    }

    public func saveNotebooks(_ notebooks: [ScalkNotebook]) {
        ensureDirectoryExists()
        let fm = FileManager.default
        var records: [NotebookIndexRecord] = []
        var activeFileNames = Set<String>()

        for nb in notebooks {
            let fileName = nb.sanitizedFileName
            activeFileNames.insert(fileName)
            let fileURL = rootDirectoryURL.appendingPathComponent(fileName)
            try? nb.bufferText.write(to: fileURL, atomically: true, encoding: .utf8)
            records.append(
                NotebookIndexRecord(
                    id: nb.id,
                    title: nb.title,
                    fileName: fileName,
                    updatedAt: nb.updatedAt
                )
            )
        }

        // Clean up orphaned renamed/deleted .scalk files managed by the index.
        if let existing = try? fm.contentsOfDirectory(
            at: rootDirectoryURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) {
            for url in existing where url.pathExtension.lowercased() == "scalk" {
                if !activeFileNames.contains(url.lastPathComponent) {
                    try? fm.removeItem(at: url)
                }
            }
        }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(records) {
            try? data.write(to: indexFileURL, options: [.atomic])
        }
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
