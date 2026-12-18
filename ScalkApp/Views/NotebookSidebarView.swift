// SPDX-License-Identifier: GPL-3.0-or-later
// 🄯 COPYLEFT 2027 william@theesfeld.net — scalk for iOS & iPadOS

import SwiftUI

/// Multi-notebook manager — works as a collapsible sidebar on iPadOS Regular width
/// and as a clean modal sheet on iPhone / compact Split View.
public struct NotebookSidebarView: View {
    @Bindable var store: ScalkSessionStore
    let preferences: AppPreferences
    let haptics: HapticsEngine
    let palette: ScalkPalette
    let isSheetPresentation: Bool
    let onImportFile: @MainActor () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var renamingNotebook: ScalkNotebook?
    @State private var renameDraft: String = ""

    public var body: some View {
        Group {
            if isSheetPresentation {
                NavigationStack {
                    notebookListContent
                        .navigationTitle("Notebooks")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Close") { dismiss() }
                            }
                            ToolbarItemGroup(placement: .primaryAction) {
                                Button {
                                    haptics.utilityTap()
                                    let triggerImport = onImportFile
                                    dismiss()
                                    Task { @MainActor in
                                        try? await Task.sleep(for: .milliseconds(250))
                                        triggerImport()
                                    }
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
                    HStack {
                        Text("Notebooks")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(palette.fgPrimary)
                        Spacer()
                        Button {
                            haptics.utilityTap()
                            onImportFile()
                        } label: {
                            Image(systemName: "square.and.arrow.down")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.fgMuted)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Import Notebook")

                        Button {
                            haptics.utilityTap()
                            store.createNotebook(title: nil)
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .font(.title3)
                                .foregroundStyle(palette.accent)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("New Notebook")
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)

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
                    if !trimmed.isEmpty {
                        haptics.selectionChanged()
                        store.renameNotebook(nb.id, to: trimmed)
                    }
                }
                renamingNotebook = nil
            }
        }
    }

    private var notebookListContent: some View {
        List {
            ForEach(store.notebooks) { notebook in
                let isActive = notebook.id == store.activeNotebookID
                Button {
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
                            Text(notebook.title)
                                .font(.subheadline.weight(isActive ? .bold : .medium))
                                .foregroundStyle(isActive ? palette.fgPrimary : palette.fgPrimary.opacity(0.85))
                                .lineLimit(1)

                            Text(previewLine(for: notebook))
                                .scalkMonoFont(preferences.fontChoice, size: 11, relativeTo: .caption2)
                                .foregroundStyle(palette.fgMuted)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 6)

                        Text(notebook.updatedAt, style: .relative)
                            .font(.caption2)
                            .foregroundStyle(palette.fgMuted.opacity(0.8))
                    }
                    .padding(.vertical, 4)
                }
                .listRowBackground(
                    isActive ? palette.bgActiveLine.opacity(0.65) : Color.clear
                )
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if store.notebooks.count > 1 {
                        Button(role: .destructive) {
                            haptics.destructiveTap()
                            store.deleteNotebook(notebook.id)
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
                        renameDraft = notebook.title
                        renamingNotebook = notebook
                    } label: {
                        Label("Rename", systemImage: "pencil")
                    }
                    if store.notebooks.count > 1 {
                        Button(role: .destructive) {
                            haptics.destructiveTap()
                            store.deleteNotebook(notebook.id)
                        } label: {
                            Label("Delete Notebook", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(isSheetPresentation ? palette.bgCanvas : palette.bgChrome)
    }

    private func previewLine(for notebook: ScalkNotebook) -> String {
        let firstNonEmpty = notebook.bufferText
            .split(separator: "\n", omittingEmptySubsequences: true)
            .first
            .map(String.init)
        return firstNonEmpty ?? "; empty scratchpad"
    }
}
