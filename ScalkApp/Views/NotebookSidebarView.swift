// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif

/// Multi-notebook manager — works as a collapsible sidebar on iPadOS Regular width
/// and as a clean modal sheet on iPhone / compact Split View, with iCloud Drive sync status
/// and clean Import / Export actions.
public struct NotebookSidebarView: View {
    @Bindable var store: ScalkSessionStore
    let preferences: AppPreferences
    let haptics: HapticsEngine
    let palette: ScalkPalette
    let isSheetPresentation: Bool
    let onImportFile: @MainActor () -> Void
    let onExportFormat: (@MainActor (ScalkExportFormat) -> Void)?

    @Environment(\.dismiss) private var dismiss

    @State private var renamingNotebook: ScalkNotebook?
    @State private var renameDraft: String = ""
    @State private var deletingNotebook: ScalkNotebook?
    @State private var showScenarioDiffSheet = false
    @State private var qrShareNotebook: ScalkNotebook?

    // Sync feedback state
    @State private var syncFeedback: SyncFeedback = .idle
    @State private var syncFeedbackTask: Task<Void, Never>?
    @State private var syncErrorMessage: String?

    private enum SyncFeedback: Equatable {
        case idle
        case synced
        case failed
    }

    // Built-in exporter fallback when parent doesn't supply `onExportFormat`
    @State private var showLocalExporter = false
    @State private var localExportDocument: ScalkExportDocument?
    @State private var localExportFormat: ScalkExportFormat = .scalk
    @State private var localExportFilename: String = "Scratchpad.scalk"
    @State private var exportErrorMessage: String?

    public init(
        store: ScalkSessionStore,
        preferences: AppPreferences,
        haptics: HapticsEngine,
        palette: ScalkPalette,
        isSheetPresentation: Bool,
        onImportFile: @MainActor @escaping () -> Void,
        onExportFormat: (@MainActor (ScalkExportFormat) -> Void)? = nil
    ) {
        self._store = Bindable(wrappedValue: store)
        self.preferences = preferences
        self.haptics = haptics
        self.palette = palette
        self.isSheetPresentation = isSheetPresentation
        self.onImportFile = onImportFile
        self.onExportFormat = onExportFormat
    }

    public var body: some View {
        Group {
            if isSheetPresentation {
                NavigationStack {
                    VStack(spacing: 0) {
                        syncStatusBanner
                        compareSnapshotsStrip
                        notebookListContent
                    }
                    .background(palette.bgCanvas.ignoresSafeArea())
                    .navigationTitle("Notebooks")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close") { dismiss() }
                        }
                        ToolbarItemGroup(placement: .primaryAction) {
                            exportMenuButton

                            Button {
                                haptics.utilityTap()
                                triggerImportFromSheet()
                            } label: {
                                Image(systemName: "square.and.arrow.down")
                            }
                            .accessibilityLabel("Import Notebook")

                            Button {
                                haptics.utilityTap()
                                store.createNotebook(title: nil)
                            } label: {
                                Image(systemName: "plus")
                            }
                            .accessibilityLabel("New Notebook")
                        }
                    }
                }
            } else {
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Text("Notebooks")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(palette.fgPrimary)
                        Spacer()

                        exportMenuButton

                        Button {
                            haptics.utilityTap()
                            onImportFile()
                        } label: {
                            Image(systemName: "square.and.arrow.down")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.fgMuted)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(SidebarTapButtonStyle())
                        .accessibilityLabel("Import Notebook")

                        Button {
                            haptics.utilityTap()
                            store.createNotebook(title: nil)
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .font(.title3)
                                .foregroundStyle(palette.accent)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(SidebarTapButtonStyle())
                        .accessibilityLabel("New Notebook")
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    syncStatusBanner
                    compareSnapshotsStrip

                    Divider().overlay(palette.borderSubtle)

                    notebookListContent
                }
                .background(palette.bgChrome)
            }
        }
        .alert(
            "Rename Notebook",
            isPresented: Binding(
                get: { renamingNotebook != nil },
                set: { if !$0 { renamingNotebook = nil } }
            )
        ) {
            TextField("Notebook Name", text: $renameDraft)
            Button("Cancel", role: .cancel) {
                renamingNotebook = nil
            }
            Button("Save") {
                if let nb = renamingNotebook {
                    let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty, trimmed != nb.title {
                        haptics.selectionChanged()
                        store.renameNotebook(nb.id, to: trimmed)
                    }
                }
                renamingNotebook = nil
            }
            .disabled(renameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } message: {
            Text("Enter a non-empty name for this notebook.")
        }
        .alert(
            "Delete \"\(deletingNotebook?.title ?? "Notebook")\"?",
            isPresented: Binding(
                get: { deletingNotebook != nil },
                set: { if !$0 { deletingNotebook = nil } }
            )
        ) {
            Button("Cancel", role: .cancel) {
                deletingNotebook = nil
            }
            Button("Delete", role: .destructive) {
                if let nb = deletingNotebook {
                    haptics.destructiveTap()
                    store.deleteNotebook(nb.id)
                }
                deletingNotebook = nil
            }
        } message: {
            Text("This permanently removes all calculations in this notebook.")
        }
        .alert(
            "Sync Error",
            isPresented: Binding(
                get: { syncErrorMessage != nil },
                set: { if !$0 { syncErrorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { syncErrorMessage = nil }
        } message: {
            Text(syncErrorMessage ?? "")
        }
        .onDisappear {
            syncFeedbackTask?.cancel()
        }
        .fileExporter(
            isPresented: $showLocalExporter,
            item: localExportDocument,
            contentTypes: [localExportFormat.contentType],
            defaultFilename: localExportFilename
        ) { result in
            localExportDocument = nil
            switch result {
            case .success:
                haptics.evalSuccess()
            case .failure(let error):
                haptics.evalError()
                exportErrorMessage = error.localizedDescription
            }
        } onCancellation: {
            localExportDocument = nil
        }
        .alert(
            "Export Error",
            isPresented: Binding(
                get: { exportErrorMessage != nil },
                set: { if !$0 { exportErrorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { exportErrorMessage = nil }
        } message: {
            Text(exportErrorMessage ?? "")
        }
        .sheet(isPresented: $showScenarioDiffSheet) {
            ScenarioDiffSheet(
                store: store,
                preferences: preferences,
                haptics: haptics,
                palette: palette
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
            .presentationBackground(palette.bgCanvas)
        }
        .sheet(item: $qrShareNotebook) { notebook in
            NotebookQRShareSheet(
                notebook: notebook,
                shareURL: store.makeShareableTemplateURL(for: notebook),
                store: store,
                preferences: preferences,
                haptics: haptics,
                palette: palette
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
            .presentationBackground(palette.bgCanvas)
        }
        .animation(.easeInOut(duration: 0.22), value: preferences.theme)
        .animation(.easeInOut(duration: 0.22), value: preferences.pureBlackOLED)
        .animation(.easeInOut(duration: 0.22), value: preferences.outputAccent)
        .animation(.easeInOut(duration: 0.22), value: preferences.customOutputHex)
    }

    // MARK: - iCloud Drive Sync Status Banner

    @ViewBuilder
    private var syncStatusBanner: some View {
        if let folderName = store.linkedSyncFolderName {
            HStack(spacing: 8) {
                Image(systemName: "icloud.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.ok)

                VStack(alignment: .leading, spacing: 1) {
                    if let syncedAt = store.lastSyncDate {
                        Text("iCloud Drive · \(syncedAt, style: .relative)")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(palette.fgMuted)
                    } else {
                        Text("iCloud Drive Sync")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(palette.fgMuted)
                    }
                    Text(folderName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.fgPrimary)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                Button {
                    triggerSyncNow()
                } label: {
                    let isFailed = syncFeedback == .failed
                    let tint = isFailed ? palette.err : palette.ok
                    let iconName = switch syncFeedback {
                    case .idle: "arrow.triangle.2.circlepath"
                    case .synced: "checkmark.circle.fill"
                    case .failed: "exclamationmark.triangle.fill"
                    }
                    let labelText = switch syncFeedback {
                    case .idle: "Sync"
                    case .synced: "Synced"
                    case .failed: "Failed"
                    }
                    HStack(spacing: 4) {
                        Image(systemName: iconName)
                            .font(.caption2.weight(.bold))
                        Text(labelText)
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(tint)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 36)
                    .background(
                        Capsule().fill(tint.opacity(0.16))
                    )
                    .overlay(
                        Capsule().strokeBorder(tint.opacity(0.36), lineWidth: 1)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(SidebarTapButtonStyle())
                .accessibilityLabel("Sync linked iCloud Drive folder now")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(palette.bgSurface.opacity(0.85))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(palette.ok.opacity(0.32), lineWidth: 1)
            )
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
    }

    // MARK: - Compare Snapshots Quick Strip

    private var compareSnapshotsStrip: some View {
        let snapshotCount = store.activeNotebook.snapshots.count
        return Button {
            haptics.utilityTap()
            showScenarioDiffSheet = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "square.split.2x1")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(palette.accent)
                Text("Compare Snapshots…")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.fgPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if snapshotCount > 0 {
                    Text("\(snapshotCount)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(palette.accent.opacity(0.16)))
                }
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.fgMuted)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 40)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(palette.bgSurface.opacity(0.75))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(palette.borderSubtle, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(SidebarTapButtonStyle())
        .hoverEffect(.highlight)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .accessibilityLabel("Compare scenario snapshots for \(store.activeNotebook.title)")
    }

    // MARK: - Export Menu

    private var exportMenuButton: some View {
        Menu {
            Button {
                haptics.utilityTap()
                qrShareNotebook = store.activeNotebook
            } label: {
                Label("Share as QR / Link…", systemImage: "qrcode")
            }

            Divider()

            ForEach(ScalkExportFormat.allCases) { format in
                Button {
                    haptics.utilityTap()
                    triggerExport(format: format)
                } label: {
                    Label(format.displayName, systemImage: "square.and.arrow.up")
                }
            }
        } label: {
            Image(systemName: "square.and.arrow.up")
                .font(isSheetPresentation ? .body : .subheadline.weight(.semibold))
                .foregroundStyle(isSheetPresentation ? palette.accent : palette.fgMuted)
                .frame(width: isSheetPresentation ? nil : 44, height: isSheetPresentation ? nil : 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Export or Share Active Notebook")
    }

    // MARK: - Notebook List

    private var pinnedNotebooks: [ScalkNotebook] {
        store.notebooks.filter(\.isPinned)
    }

    private var unpinnedNotebooks: [ScalkNotebook] {
        store.notebooks.filter { !$0.isPinned }
    }

    @ViewBuilder
    private var notebookListContent: some View {
        if store.notebooks.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "books.vertical")
                    .font(.largeTitle)
                    .foregroundStyle(palette.fgMuted)
                Text("No Notebooks Yet")
                    .font(.headline)
                    .foregroundStyle(palette.fgPrimary)
                Text("Create a scratchpad notebook to keep separate calculations, functions, and unit conversions organized.")
                    .font(.caption)
                    .foregroundStyle(palette.fgMuted)
                    .multilineTextAlignment(.center)
                Button {
                    haptics.utilityTap()
                    store.createNotebook(title: nil)
                } label: {
                    Label("New Notebook", systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .background(Capsule().fill(palette.accent.opacity(0.16)))
                        .contentShape(Capsule())
                }
                .buttonStyle(SidebarTapButtonStyle())
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(isSheetPresentation ? palette.bgCanvas : palette.bgChrome)
        } else {
            List {
                if !pinnedNotebooks.isEmpty {
                    Section {
                        ForEach(pinnedNotebooks) { notebook in
                            notebookRow(notebook)
                        }
                    } header: {
                        HStack(spacing: 5) {
                            Image(systemName: "pin.fill")
                                .font(.caption2.weight(.bold))
                            Text("PINNED")
                                .font(.caption2.weight(.bold))
                        }
                        .foregroundStyle(palette.warn)
                    }
                }

                if !unpinnedNotebooks.isEmpty {
                    if !pinnedNotebooks.isEmpty {
                        Section {
                            ForEach(unpinnedNotebooks) { notebook in
                                notebookRow(notebook)
                            }
                        } header: {
                            Text("NOTEBOOKS")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(palette.fgMuted)
                        }
                    } else {
                        ForEach(unpinnedNotebooks) { notebook in
                            notebookRow(notebook)
                        }
                    }
                }

                Text(
                    store.notebooks.count > 1
                        ? "Swipe right to pin · Swipe left to rename or delete."
                        : "Tap + to create another notebook. Swipe right to pin or left to rename."
                )
                .font(.caption2)
                .foregroundStyle(palette.fgMuted.opacity(0.75))
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(isSheetPresentation ? palette.bgCanvas : palette.bgChrome)
        }
    }

    private func notebookRow(_ notebook: ScalkNotebook) -> some View {
        let isActive = notebook.id == store.activeNotebookID
        return Button {
            haptics.selectionChanged()
            store.selectNotebook(notebook.id)
            if isSheetPresentation {
                dismiss()
            }
        } label: {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(isActive ? palette.accent : Color.clear)
                    .frame(width: 4, height: 32)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        if notebook.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(palette.warn)
                        }
                        Text(notebook.title)
                            .font(.subheadline.weight(isActive ? .bold : .medium))
                            .foregroundStyle(isActive ? palette.fgPrimary : palette.fgPrimary.opacity(0.85))
                            .lineLimit(1)
                    }

                    Text(previewLine(for: notebook))
                        .scalkMonoFont(preferences.fontChoice, size: 11, relativeTo: .caption2)
                        .foregroundStyle(palette.fgMuted)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                VStack(alignment: .trailing, spacing: 2) {
                    Text(notebook.updatedAt, style: .relative)
                        .font(.caption2)
                        .foregroundStyle(palette.fgMuted.opacity(0.8))
                    if !notebook.snapshots.isEmpty {
                        Text("\(notebook.snapshots.count) snap\(notebook.snapshots.count == 1 ? "" : "s")")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.accent.opacity(0.9))
                    }
                }
            }
            .padding(.vertical, 4)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .listRowBackground(
            isActive ? palette.bgActiveLine.opacity(0.65) : Color.clear
        )
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                haptics.selectionChanged()
                withAnimation(.easeInOut(duration: 0.2)) {
                    store.togglePinNotebook(notebook.id)
                }
            } label: {
                Label(
                    notebook.isPinned ? "Unpin" : "Pin",
                    systemImage: notebook.isPinned ? "pin.slash" : "pin"
                )
            }
            .tint(palette.warn)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if store.notebooks.count > 1 {
                Button(role: .destructive) {
                    haptics.utilityTap()
                    deletingNotebook = notebook
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }

            Button {
                renameDraft = notebook.title
                renamingNotebook = notebook
            } label: {
                Label("Rename", systemImage: "pencil")
            }
            .tint(palette.accent)
        }
        .contextMenu {
            Button {
                haptics.selectionChanged()
                withAnimation(.easeInOut(duration: 0.2)) {
                    store.togglePinNotebook(notebook.id)
                }
            } label: {
                Label(
                    notebook.isPinned ? "Unpin Notebook" : "Pin Notebook",
                    systemImage: notebook.isPinned ? "pin.slash" : "pin"
                )
            }

            Button {
                haptics.utilityTap()
                if !isActive {
                    store.selectNotebook(notebook.id)
                }
                showScenarioDiffSheet = true
            } label: {
                Label("Compare Snapshots…", systemImage: "square.split.2x1")
            }

            Button {
                haptics.utilityTap()
                qrShareNotebook = notebook
            } label: {
                Label("Share as QR / Link…", systemImage: "qrcode")
            }

            Divider()

            Button {
                renameDraft = notebook.title
                renamingNotebook = notebook
            } label: {
                Label("Rename", systemImage: "pencil")
            }

            Menu {
                ForEach(ScalkExportFormat.allCases) { format in
                    Button {
                        haptics.utilityTap()
                        if !isActive {
                            store.selectNotebook(notebook.id)
                        }
                        triggerExport(format: format)
                    } label: {
                        Label(format.displayName, systemImage: "square.and.arrow.up")
                    }
                }
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }

            if store.notebooks.count > 1 {
                Button(role: .destructive) {
                    haptics.utilityTap()
                    deletingNotebook = notebook
                } label: {
                    Label("Delete Notebook", systemImage: "trash")
                }
            }
        }
    }

    // MARK: - Actions

    private func triggerImportFromSheet() {
        let triggerImport = onImportFile
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            triggerImport()
        }
    }

    private func triggerExport(format: ScalkExportFormat) {
        if let onExportFormat {
            if isSheetPresentation {
                dismiss()
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(250))
                    onExportFormat(format)
                }
            } else {
                onExportFormat(format)
            }
        } else {
            localExportFormat = format
            localExportDocument = store.exportDocument(format: format)
            localExportFilename = format.suggestedFilename(notebookTitle: store.activeNotebook.title)
            showLocalExporter = true
        }
    }

    private func triggerSyncNow() {
        let ok = store.syncLinkedFolder()
        if ok {
            haptics.evalSuccess()
            syncFeedback = .synced
        } else {
            haptics.evalError()
            syncFeedback = .failed
            if let err = store.lastError, !err.isEmpty {
                syncErrorMessage = err
            }
        }
        syncFeedbackTask?.cancel()
        syncFeedbackTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1800))
            guard !Task.isCancelled else { return }
            syncFeedback = .idle
        }
    }

    private func previewLine(for notebook: ScalkNotebook) -> String {
        let firstNonEmpty = notebook.bufferText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first(where: { !$0.isEmpty })
        return firstNonEmpty ?? "; empty scratchpad"
    }
}

private struct SidebarTapButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1.0)
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

// MARK: - Pure-CoreImage QR Code & Template Link Share Sheet

private struct NotebookQRShareSheet: View {
    let notebook: ScalkNotebook
    let shareURL: URL?
    let store: ScalkSessionStore
    let preferences: AppPreferences
    let haptics: HapticsEngine
    let palette: ScalkPalette

    @Environment(\.dismiss) private var dismiss
    @State private var didCopyLink = false
    @State private var copyFeedbackTask: Task<Void, Never>?
    #if canImport(UIKit)
    @State private var cachedQRImage: UIImage?
    @State private var cachedQRPayload: String?
    #endif

    @MainActor
    init(
        notebook: ScalkNotebook,
        shareURL: URL?,
        store: ScalkSessionStore,
        preferences: AppPreferences,
        haptics: HapticsEngine,
        palette: ScalkPalette
    ) {
        self.notebook = notebook
        self.shareURL = shareURL
        self.store = store
        self.preferences = preferences
        self.haptics = haptics
        self.palette = palette
        #if canImport(UIKit)
        let payload = shareURL?.absoluteString
        self._cachedQRPayload = State(initialValue: payload)
        self._cachedQRImage = State(initialValue: payload.flatMap { Self.generateQRCode(for: $0) })
        #endif
    }

    private var nonEmptyLineCount: Int {
        notebook.bufferText
            .components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .count
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    VStack(spacing: 4) {
                        Text(notebook.title)
                            .font(.headline.weight(.bold))
                            .foregroundStyle(palette.fgPrimary)
                            .multilineTextAlignment(.center)
                        Text("\(nonEmptyLineCount) line\(nonEmptyLineCount == 1 ? "" : "s") · Self-contained scalk:// template")
                            .font(.caption)
                            .foregroundStyle(palette.fgMuted)
                    }

                    if let url = shareURL {
                        #if canImport(UIKit)
                        if let qrImage = cachedQRImage {
                            VStack(spacing: 10) {
                                Image(uiImage: qrImage)
                                    .interpolation(.none)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 210, height: 210)
                                    .padding(16)
                                    .background(
                                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                                            .fill(Color.white)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                                            .strokeBorder(palette.borderSubtle, lineWidth: 1)
                                    )
                                    .accessibilityLabel("QR code to import \(notebook.title) into scalk")

                                Text("Scan with Camera on another iPhone or iPad to import instantly.")
                                    .font(.caption)
                                    .foregroundStyle(palette.fgMuted)
                                    .multilineTextAlignment(.center)
                            }
                        } else {
                            HStack(spacing: 10) {
                                Image(systemName: "qrcode")
                                    .font(.title3)
                                    .foregroundStyle(palette.fgMuted)
                                Text("This notebook is too long for a scannable QR code. Share the link below or export as .scalk.")
                                    .font(.caption)
                                    .foregroundStyle(palette.fgMuted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(palette.bgSurface)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(palette.borderSubtle, lineWidth: 1)
                            )
                        }
                        #endif

                        VStack(spacing: 10) {
                            ShareLink(
                                item: url,
                                subject: Text(notebook.title),
                                message: Text("Open \"\(notebook.title)\" in scalk")
                            ) {
                                Label("Share Link…", systemImage: "square.and.arrow.up")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.isDark ? palette.bgCanvas : Color.white)
                                    .frame(maxWidth: .infinity, minHeight: 46)
                                    .background(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .fill(palette.accent)
                                    )
                                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(SidebarTapButtonStyle())

                            Button {
                                haptics.evalSuccess()
                                store.copyText(url.absoluteString, label: "Copied template link")
                                didCopyLink = true
                                copyFeedbackTask?.cancel()
                                copyFeedbackTask = Task { @MainActor in
                                    try? await Task.sleep(for: .milliseconds(1600))
                                    guard !Task.isCancelled else { return }
                                    didCopyLink = false
                                }
                            } label: {
                                Label(
                                    didCopyLink ? "Copied Link" : "Copy Template Link",
                                    systemImage: didCopyLink ? "checkmark.circle.fill" : "doc.on.doc"
                                )
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(didCopyLink ? palette.ok : palette.fgPrimary)
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .background(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(palette.bgSurface)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(
                                            didCopyLink ? palette.ok.opacity(0.45) : palette.borderSubtle,
                                            lineWidth: 1
                                        )
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(SidebarTapButtonStyle())
                        }
                    } else {
                        VStack(spacing: 10) {
                            Image(systemName: "qrcode")
                                .font(.largeTitle)
                                .foregroundStyle(palette.fgMuted)
                            Text("Template Link Unavailable")
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(palette.fgPrimary)
                            Text(
                                nonEmptyLineCount == 0
                                    ? "Add at least one expression before sharing a QR code or link."
                                    : "This notebook is too large for a QR code link. Use Export (.scalk) instead."
                            )
                            .font(.caption)
                            .foregroundStyle(palette.fgMuted)
                            .multilineTextAlignment(.center)
                        }
                        .padding(20)
                        .frame(maxWidth: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(palette.bgSurface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(palette.borderSubtle, lineWidth: 1)
                        )
                    }
                }
                .padding(20)
            }
            .background(palette.bgCanvas.ignoresSafeArea())
            .navigationTitle("Share as QR / Link")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onDisappear {
            copyFeedbackTask?.cancel()
        }
        #if canImport(UIKit)
        .onChange(of: shareURL?.absoluteString) { _, newPayload in
            guard newPayload != cachedQRPayload else { return }
            cachedQRPayload = newPayload
            cachedQRImage = newPayload.flatMap { Self.generateQRCode(for: $0) }
        }
        #endif
    }

    #if canImport(UIKit)
    @MainActor
    private static let qrCIContext = CIContext(options: nil)

    @MainActor
    private static func generateQRCode(for payload: String) -> UIImage? {
        guard let data = payload.data(using: .utf8) else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = "M"
        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        guard let cgImage = qrCIContext.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
    #endif
}
