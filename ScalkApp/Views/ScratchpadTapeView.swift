// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

#if canImport(UIKit)
extension Notification.Name {
    static let scalkDeviceDidShake = Notification.Name("com.theesfeld.scalk.deviceDidShake")
}

extension UIWindow {
    open override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        if motion == .motionShake {
            NotificationCenter.default.post(name: .scalkDeviceDidShake, object: nil)
        }
        super.motionEnded(motion, with: event)
    }
}
#endif

/// Top flagship live scrollable Scratchpad Tape + collapsible full Scratchpad Editor Mode.
public struct ScratchpadTapeView: View {
    @Bindable var store: ScalkSessionStore
    @Bindable var preferences: AppPreferences
    let haptics: HapticsEngine
    let palette: ScalkPalette
    let showSidebarToggle: Bool
    let onToggleSidebar: @MainActor () -> Void
    let onOpenAppearance: @MainActor () -> Void
    let onOpenNotebooks: @MainActor () -> Void
    let onOpenHelp: @MainActor () -> Void
    let onOpenAbout: @MainActor () -> Void
    let onOpenConverter: @MainActor () -> Void
    let onOpenConverterWith: @MainActor (String?, String?) -> Void
    let onImportFile: @MainActor () -> Void
    let onExportFormat: @MainActor (ScalkExportFormat) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Namespace private var tapeFocalNamespace
    @State private var isScratchpadFocused = false
    @State private var scrollToBottomTrigger: Int = 0
    @State private var receiptSharePayload: TapeReceiptPayload?
    @State private var typesetMathEntry: TapeEntry?
    @State private var showParameterSliders = false
    @State private var showSectionDividerPrompt = false
    @State private var sectionDividerTitleDraft = ""
    @State private var showSaveSnapshotPrompt = false
    @State private var snapshotNameDraft = ""
    @State private var showShakeUndoDialog = false

    public init(
        store: ScalkSessionStore,
        preferences: AppPreferences,
        haptics: HapticsEngine,
        palette: ScalkPalette,
        showSidebarToggle: Bool,
        onToggleSidebar: @escaping @MainActor () -> Void,
        onOpenAppearance: @escaping @MainActor () -> Void,
        onOpenNotebooks: @escaping @MainActor () -> Void,
        onOpenHelp: @escaping @MainActor () -> Void,
        onOpenAbout: @escaping @MainActor () -> Void = {},
        onOpenConverter: @escaping @MainActor () -> Void,
        onOpenConverterWith: @escaping @MainActor (String?, String?) -> Void = { _, _ in },
        onImportFile: @escaping @MainActor () -> Void,
        onExportFormat: @escaping @MainActor (ScalkExportFormat) -> Void
    ) {
        self._store = Bindable(wrappedValue: store)
        self._preferences = Bindable(wrappedValue: preferences)
        self.haptics = haptics
        self.palette = palette
        self.showSidebarToggle = showSidebarToggle
        self.onToggleSidebar = onToggleSidebar
        self.onOpenAppearance = onOpenAppearance
        self.onOpenNotebooks = onOpenNotebooks
        self.onOpenHelp = onOpenHelp
        self.onOpenAbout = onOpenAbout
        self.onOpenConverter = onOpenConverter
        self.onOpenConverterWith = onOpenConverterWith
        self.onImportFile = onImportFile
        self.onExportFormat = onExportFormat
    }

    private struct StarterHint: Identifiable, Sendable {
        let label: String
        let expr: String
        var id: String { expr }
    }

    private let starterHints: [StarterHint] = [
        StarterHint(label: "* 5 6", expr: "* 5 6"),
        StarterHint(label: "cv 100 fpm m/s", expr: "cv 100 fpm m/s"),
        StarterHint(label: "/ 355 226", expr: "/ 355 226"),
        StarterHint(label: "f(x) = x^2 + 1", expr: "f(x) = x^2 + 1"),
    ]

    public var body: some View {
        let isRegularWidthSheet = horizontalSizeClass == .regular
        return VStack(spacing: 0) {
            topUtilityBar
                .padding(.horizontal, 12)
                .padding(.top, 4)
                .padding(.bottom, 4)

            if store.isScratchpadMode {
                scratchpadEditorBody
            } else {
                liveTapeBody
            }
        }
        .background(palette.bgCanvas)
        .background {
            // Hardware keyboard Undo / Redo shortcuts (`⌘Z` / `⇧⌘Z`)
            Group {
                Button("Undo") {
                    guard store.canUndo else { return }
                    haptics.utilityTap()
                    store.undo()
                }
                .keyboardShortcut("z", modifiers: .command)

                Button("Redo") {
                    guard store.canRedo else { return }
                    haptics.utilityTap()
                    store.redo()
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
            }
            .frame(width: 0, height: 0)
            .opacity(0.001)
            .accessibilityHidden(true)
        }
        .onChange(of: store.isScratchpadMode) { _, newValue in
            isScratchpadFocused = newValue
        }
        #if canImport(UIKit)
        .onReceive(NotificationCenter.default.publisher(for: .scalkDeviceDidShake)) { _ in
            guard store.canUndo || store.canRedo else { return }
            haptics.selectionChanged()
            showShakeUndoDialog = true
        }
        #endif
        .confirmationDialog(
            store.canUndo ? "Undo \(store.undoActionName ?? "Last Change")?" : "Redo \(store.redoActionName ?? "Last Change")?",
            isPresented: $showShakeUndoDialog,
            titleVisibility: .visible
        ) {
            if store.canUndo {
                Button(undoMenuTitle) {
                    haptics.utilityTap()
                    store.undo()
                }
            }
            if store.canRedo {
                Button(redoMenuTitle) {
                    haptics.utilityTap()
                    store.redo()
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Insert Section Divider", isPresented: $showSectionDividerPrompt) {
            TextField("Section title", text: $sectionDividerTitleDraft)
            Button("Insert") {
                let title = sectionDividerTitleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                haptics.utilityTap()
                store.insertSectionDivider(title: title.isEmpty ? "Section" : title)
                sectionDividerTitleDraft = ""
            }
            Button("Cancel", role: .cancel) {
                sectionDividerTitleDraft = ""
            }
        } message: {
            Text("Inserts a ; --- section divider and starts a fresh subtotal block.")
        }
        .alert("Save Scenario Snapshot", isPresented: $showSaveSnapshotPrompt) {
            TextField("Snapshot name", text: $snapshotNameDraft)
            Button("Save") {
                let title = snapshotNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                let fallbackName = "Scenario \(store.activeNotebook.snapshots.count + 1)"
                _ = store.saveScenarioSnapshot(name: title.isEmpty ? fallbackName : title)
                haptics.evalSuccess()
                snapshotNameDraft = ""
            }
            Button("Cancel", role: .cancel) {
                snapshotNameDraft = ""
            }
        } message: {
            Text("Captures this notebook's current inputs and answers for side-by-side Option A vs Option B comparison.")
        }
        .sheet(item: $receiptSharePayload) { payload in
            TapeReceiptPreviewSheet(payload: payload, haptics: haptics)
        }
        .sheet(item: $typesetMathEntry) { entry in
            TypesetMathInspectorSheet(
                entry: entry,
                palette: palette,
                fontChoice: preferences.fontChoice,
                haptics: haptics,
                onCopyLaTeX: { latex in
                    store.copyText(latex, label: "Copied LaTeX")
                }
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
            .presentationBackground(palette.bgCanvas)
        }
        .sheet(isPresented: $showParameterSliders) {
            ParameterSlidersSheet(
                store: store,
                preferences: preferences,
                haptics: haptics,
                palette: palette
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
            .presentationBackground(palette.bgCanvas)
            .scalkTrailingSheet(enabled: isRegularWidthSheet)
        }
    }

    private var undoMenuTitle: String {
        if let name = store.undoActionName, !name.isEmpty {
            return "Undo \(name)"
        }
        return "Undo"
    }

    private var redoMenuTitle: String {
        if let name = store.redoActionName, !name.isEmpty {
            return "Redo \(name)"
        }
        return "Redo"
    }

    private func openFullTapeReceiptCard() {
        let entries = store.entries
        guard !entries.isEmpty else { return }
        let lastSection = extractSectionSlice(for: entries.last?.id, in: entries)
        receiptSharePayload = TapeReceiptPayload(
            title: store.activeNotebook.title,
            entries: entries,
            sectionTitle: lastSection?.title,
            sectionEntries: lastSection?.entries,
            defaultToSection: false,
            palette: palette,
            fontChoice: preferences.fontChoice,
            thousandsSeparator: preferences.thousandsSeparator
        )
    }

    private func openSectionOrTapeReceiptCard(for entryID: UUID) {
        let entries = store.entries
        guard !entries.isEmpty else { return }

        if let section = extractSectionSlice(for: entryID, in: entries) {
            receiptSharePayload = TapeReceiptPayload(
                title: store.activeNotebook.title,
                entries: entries,
                sectionTitle: section.title,
                sectionEntries: section.entries,
                defaultToSection: true,
                palette: palette,
                fontChoice: preferences.fontChoice,
                thousandsSeparator: preferences.thousandsSeparator
            )
        } else {
            openFullTapeReceiptCard()
        }
    }

    private func extractSectionSlice(
        for entryID: UUID?,
        in entries: [TapeEntry]
    ) -> (title: String, entries: [TapeEntry])? {
        guard let entryID,
              let idx = entries.firstIndex(where: { $0.id == entryID })
        else {
            return nil
        }

        let hasAnyDivider = entries.contains {
            $0.isComment && TapeReceiptRenderer.sectionDividerTitle(for: $0.expression) != nil
        }
        guard hasAnyDivider else { return nil }

        var startIdx = 0
        var sectionTitle = store.activeNotebook.title
        for i in stride(from: idx, through: 0, by: -1) {
            if entries[i].isComment,
               let title = TapeReceiptRenderer.sectionDividerTitle(for: entries[i].expression) {
                startIdx = i
                if !title.isEmpty {
                    sectionTitle = title
                }
                break
            }
        }

        var endIdx = entries.count
        if idx + 1 < entries.count {
            for i in (idx + 1)..<entries.count {
                if entries[i].isComment,
                   TapeReceiptRenderer.sectionDividerTitle(for: entries[i].expression) != nil {
                    endIdx = i
                    break
                }
            }
        }

        let slice = Array(entries[startIdx..<endIdx])
        guard !slice.isEmpty, slice.count != entries.count else { return nil }
        return (title: sectionTitle, entries: slice)
    }

    // MARK: - Whisper-Clean Top Bar (≥44pt Targets, Ultra-Clean λ Menu)

    private var topUtilityBar: some View {
        HStack(spacing: 6) {
            if showSidebarToggle {
                Button {
                    haptics.utilityTap()
                    onToggleSidebar()
                } label: {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(palette.fgMuted)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Toggle Notebooks Sidebar")
            }

            // Borderless λ scalk menu trigger (houses Appearance, Notebooks, Help, Dynamic Island, I/O, Clear)
            Menu {
                Button {
                    haptics.utilityTap()
                    onOpenAppearance()
                } label: {
                    Label("Appearance & Settings", systemImage: "paintbrush")
                }

                Button {
                    haptics.utilityTap()
                    onOpenNotebooks()
                } label: {
                    Label("Notebooks (\(store.notebooks.count))", systemImage: "books.vertical")
                }

                Button {
                    haptics.utilityTap()
                    onOpenHelp()
                } label: {
                    Label("Quick Guide & Help", systemImage: "questionmark.circle")
                }

                Button {
                    haptics.utilityTap()
                    onOpenAbout()
                } label: {
                    Label("About scalk", systemImage: "info.circle")
                }

                if store.isLiveActivitySupported && preferences.dynamicIslandMode != .off {
                    Button {
                        haptics.selectionChanged()
                        store.toggleLiveActivity(preferences: preferences, palette: palette)
                    } label: {
                        Label(
                            store.isLiveActivityPinned ? "Dismiss Dynamic Island" : "Pin to Dynamic Island",
                            systemImage: store.isLiveActivityPinned ? "pin.slash" : "pin"
                        )
                    }
                }

                Divider()

                Button {
                    haptics.utilityTap()
                    store.undo()
                } label: {
                    Label(undoMenuTitle, systemImage: "arrow.uturn.backward")
                }
                .disabled(!store.canUndo)

                Button {
                    haptics.utilityTap()
                    store.redo()
                } label: {
                    Label(redoMenuTitle, systemImage: "arrow.uturn.forward")
                }
                .disabled(!store.canRedo)

                Divider()

                Button {
                    haptics.equalsTap()
                    store.evaluateBuffer()
                } label: {
                    Label("Evaluate All", systemImage: "play.fill")
                }

                if ScalkParameterExtractor.hasParameters(in: store.entries) {
                    Button {
                        haptics.utilityTap()
                        showParameterSliders = true
                    } label: {
                        Label("What-If Sliders…", systemImage: "slider.horizontal.3")
                    }
                }

                Button {
                    haptics.utilityTap()
                    let nextNumber = store.activeNotebook.snapshots.count + 1
                    snapshotNameDraft = "Scenario \(nextNumber)"
                    showSaveSnapshotPrompt = true
                } label: {
                    Label("Save Scenario Snapshot…", systemImage: "camera.aperture")
                }
                .disabled(store.entries.isEmpty)

                Button {
                    haptics.utilityTap()
                    sectionDividerTitleDraft = ""
                    showSectionDividerPrompt = true
                } label: {
                    Label("Insert Section Divider", systemImage: "line.3.horizontal")
                }

                Button {
                    haptics.utilityTap()
                    store.toggleCommentInBuffer()
                } label: {
                    Label("Toggle Comment", systemImage: "text.bubble")
                }

                Divider()

                Button {
                    haptics.utilityTap()
                    openFullTapeReceiptCard()
                } label: {
                    Label("Share Tape Card…", systemImage: "square.and.arrow.up.on.square")
                }
                .disabled(store.entries.isEmpty)

                Button {
                    haptics.utilityTap()
                    onImportFile()
                } label: {
                    Label("Import File…", systemImage: "square.and.arrow.down")
                }

                Menu {
                    ForEach(ScalkExportFormat.allCases) { format in
                        Button {
                            haptics.utilityTap()
                            onExportFormat(format)
                        } label: {
                            Label("Export as \(format.displayName)", systemImage: "square.and.arrow.up")
                        }
                    }
                } label: {
                    Label("Export Notebook", systemImage: "square.and.arrow.up")
                }

                Divider()

                Button(role: .destructive) {
                    haptics.destructiveTap()
                    store.clearTapeWithUndo()
                } label: {
                    Label("Clear Tape", systemImage: "trash")
                }
            } label: {
                HStack(spacing: 5) {
                    Text(ScalkBranding.glyph)
                        .scalkMonoFont(preferences.fontChoice, size: 17, weight: .bold, relativeTo: .headline)
                        .foregroundStyle(palette.accent)
                    Text(ScalkBranding.appName)
                        .scalkMonoFont(preferences.fontChoice, size: 15, weight: .semibold, relativeTo: .headline)
                        .foregroundStyle(palette.fgPrimary)
                    let activeTitle = store.activeNotebook.title
                    if activeTitle != "Scratchpad", !activeTitle.isEmpty {
                        Text("· \(activeTitle)")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.fgMuted)
                            .lineLimit(1)
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.fgMuted)
                }
                .padding(.horizontal, 6)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("scalk Menu")

            Spacer(minLength: 4)

            // Clear, unmistakable Keypad return pill ONLY while in full Scratchpad Editor mode
            if store.isScratchpadMode {
                Button {
                    haptics.utilityTap()
                    isScratchpadFocused = false
                    withAnimation(.spring(duration: 0.28)) {
                        store.isScratchpadMode = false
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.up")
                            .font(.system(size: 11, weight: .bold))
                        Text("Keypad")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(palette.accent.opacity(0.16)))
                    .overlay(
                        Capsule().strokeBorder(palette.accent.opacity(0.45), lineWidth: 1)
                    )
                    .frame(minHeight: 44)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Return to Calculator Keypad")
                .transition(.scale(scale: 0.92).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.24), value: store.isScratchpadMode)
    }

    // MARK: - Live Scrollable Scratchpad Tape

    private var liveTapeBody: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if store.entries.isEmpty {
                            emptyTapeHints
                        } else {
                            let latestValidEntryID = store.entries.last(where: { !$0.isComment && $0.result?.ok == true })?.id
                            ForEach(store.entries) { entry in
                                TapeRowCardView(
                                    entry: entry,
                                    isLatestValid: entry.id == latestValidEntryID,
                                    focalNamespace: tapeFocalNamespace,
                                    store: store,
                                    preferences: preferences,
                                    haptics: haptics,
                                    palette: palette,
                                    onOpenConverterWith: onOpenConverterWith,
                                    onInsertSectionDivider: {
                                        sectionDividerTitleDraft = ""
                                        showSectionDividerPrompt = true
                                    },
                                    onShareTapeCard: { rowID in
                                        openSectionOrTapeReceiptCard(for: rowID)
                                    },
                                    onOpenTypesetMath: { selectedEntry in
                                        typesetMathEntry = selectedEntry
                                    }
                                )
                                .id(entry.id)
                                .transition(
                                    reduceMotion
                                        ? .opacity
                                        : .asymmetric(
                                            insertion: .move(edge: .bottom)
                                                .combined(with: .opacity)
                                                .combined(with: .scale(scale: 0.97, anchor: .bottom)),
                                            removal: .opacity
                                        )
                                )
                            }
                            .animation(
                                reduceMotion ? nil : .spring(duration: 0.30, bounce: 0.14),
                                value: latestValidEntryID
                            )
                        }

                        Color.clear
                            .frame(height: 2)
                            .id("tape-bottom-anchor")
                    }
                    .animation(
                        reduceMotion ? nil : .spring(duration: 0.28, bounce: 0.12),
                        value: store.entries.count
                    )
                    .padding(.horizontal, 14)
                    .padding(.top, 12)
                    .padding(.bottom, 10)
                }
                .scalkSwipeActionsContainer()
                .overlay(alignment: .top) {
                    LinearGradient(
                        colors: [palette.bgCanvas, palette.bgCanvas.opacity(0)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 16)
                    .allowsHitTesting(false)
                }
                .onChange(of: store.entries.count) { oldCount, newCount in
                    guard newCount > oldCount else { return }
                    withAnimation(.easeOut(duration: 0.18)) {
                        proxy.scrollTo("tape-bottom-anchor", anchor: .bottom)
                    }
                }
                .onChange(of: scrollToBottomTrigger) { _, _ in
                    proxy.scrollTo("tape-bottom-anchor", anchor: .bottom)
                }
            }

            // Ephemeral toast / auto-dismissing Undo Clear banner (isolated child view)
            TapeStatusAndUndoBannerView(
                store: store,
                haptics: haptics,
                palette: palette
            )

            // Isolated live input child view so per-digit edits never re-render the tape ForEach
            LiveInputBarView(
                store: store,
                preferences: preferences,
                haptics: haptics,
                palette: palette,
                onBeginTyping: {
                    scrollToBottomTrigger += 1
                }
            )
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
        }
    }

    private var emptyTapeHints: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("; try prefix, PEMDAS, units, or f(x) = ...")
                .scalkMonoFont(preferences.fontChoice, size: max(12, CGFloat(preferences.fontSize) - 2), italic: true, relativeTo: .caption)
                .foregroundStyle(palette.tokComment)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(starterHints) { hint in
                        Button {
                            haptics.utilityTap()
                            store.evaluateExpression(hint.expr)
                        } label: {
                            Text(hint.label)
                                .scalkMonoFont(preferences.fontChoice, size: 12, weight: .medium, relativeTo: .caption)
                                .foregroundStyle(palette.fgPrimary.opacity(0.85))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 7)
                                .background(Capsule().fill(palette.bgSurface))
                                .overlay(
                                    Capsule().strokeBorder(
                                        palette.isHighContrast ? palette.borderControl : palette.borderSubtle,
                                        lineWidth: palette.isHighContrast ? 1.5 : 1
                                    )
                                )
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.vertical, 12)
    }

    // MARK: - Full Scratchpad Editor Mode

    private var scratchpadEditorBody: some View {
        VStack(spacing: 0) {
            SyntaxScratchpadView(
                text: $store.bufferText,
                isFocused: $isScratchpadFocused,
                entries: store.entries,
                palette: palette,
                fontChoice: preferences.fontChoice,
                fontSize: CGFloat(preferences.fontSize),
                thousandsSeparator: preferences.thousandsSeparator,
                onAutoEvaluate: {
                    store.evaluateBuffer()
                },
                onCopyGutterResult: { value, label in
                    haptics.evalSuccess()
                    store.copyText(value, label: label)
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            TapeStatusAndUndoBannerView(
                store: store,
                haptics: haptics,
                palette: palette
            )
            .padding(.top, 4)

            scratchpadAccessoryBar
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
        }
    }

    private var scratchpadAccessoryBar: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    accessoryKey("(") {
                        store.bufferText.append("(")
                    }
                    accessoryKey(")") {
                        store.bufferText.append(")")
                    }
                    accessoryKey("␣") {
                        store.bufferText.append(" ")
                    }
                    accessoryKey("cv") {
                        onOpenConverter()
                    }
                    accessoryKey("f(x)=") {
                        store.bufferText.append("f(x) = ")
                    }
                    accessoryKey(";") {
                        store.toggleCommentInBuffer()
                    }
                    accessoryKey("ans") {
                        store.bufferText.append("ans")
                    }
                }
            }

            ScalkGlassContainer(spacing: 6, palette: palette) {
                HStack(spacing: 6) {
                    Button {
                        store.evaluateBuffer()
                        if store.lastError != nil {
                            haptics.evalError()
                        } else {
                            haptics.equalsTap()
                        }
                    } label: {
                        Text("Eval")
                            .scalkMonoFont(preferences.fontChoice, size: 13, weight: .bold, relativeTo: .caption)
                            .foregroundStyle(palette.isDark ? palette.bgCanvas : Color.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .scalkGlassPill(palette: palette, tint: palette.accent.opacity(0.85), isActive: true, interactive: true)
                    .accessibilityLabel("Evaluate Buffer")

                    Button {
                        haptics.utilityTap()
                        isScratchpadFocused = false
                        withAnimation(.spring(duration: 0.28)) {
                            store.isScratchpadMode = false
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.up")
                                .font(.system(size: 11, weight: .bold))
                            Text("Keypad")
                                .font(.caption.weight(.bold))
                        }
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(minHeight: 36)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .scalkGlassPill(palette: palette, tint: palette.accent.opacity(0.18), isActive: false, interactive: true)
                    .accessibilityLabel("Return to Calculator Keypad")
                }
            }
        }
    }

    private func accessoryKey(_ title: String, action: @escaping () -> Void) -> some View {
        Button {
            haptics.utilityTap()
            action()
        } label: {
            Text(title)
                .scalkMonoFont(preferences.fontChoice, size: 13, weight: .semibold, relativeTo: .caption)
                .foregroundStyle(palette.fgPrimary)
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(Capsule().fill(palette.bgSurface))
                .overlay(
                    Capsule().strokeBorder(
                        palette.isHighContrast ? palette.borderControl : palette.borderSubtle,
                        lineWidth: palette.isHighContrast ? 1.5 : 1
                    )
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Isolated Status & Undo Banner (Prevents Transient Toasts From Re-diffing Whole Tape)

private struct TapeStatusAndUndoBannerView: View {
    let store: ScalkSessionStore
    let haptics: HapticsEngine
    let palette: ScalkPalette

    var body: some View {
        ZStack {
            if store.canUndoClear {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.uturn.backward.circle.fill")
                        .font(.caption)
                        .foregroundStyle(palette.warn)
                    Text(store.lastUndoLabel ?? "Tape cleared")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.fgPrimary)
                        .lineLimit(1)
                    Button {
                        haptics.utilityTap()
                        withAnimation(.easeOut(duration: 0.2)) {
                            store.undoLastClear()
                        }
                    } label: {
                        Text("Undo")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(palette.accent.opacity(0.16)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Undo \(store.lastUndoLabel ?? "last change")")

                    Button {
                        haptics.utilityTap()
                        withAnimation(.easeOut(duration: 0.16)) {
                            store.dismissUndo()
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(palette.fgMuted)
                            .frame(width: 28, height: 28)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss undo banner")
                }
                .padding(.leading, 12)
                .padding(.trailing, 6)
                .padding(.vertical, 4)
                .scalkGlassPill(palette: palette, tint: palette.warn.opacity(0.14), isActive: false, interactive: false)
                .padding(.bottom, 6)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let status = store.statusMessage, !status.isEmpty {
                let isHint = status.lowercased().contains("hold")
                HStack(spacing: 6) {
                    Image(systemName: isHint ? "hand.tap.fill" : "checkmark.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(isHint ? palette.warn : palette.ok)
                    Text(status)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.fgPrimary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .scalkGlassPill(
                    palette: palette,
                    tint: (isHint ? palette.warn : palette.ok).opacity(0.18),
                    isActive: false,
                    interactive: false
                )
                .padding(.bottom, 6)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.26, bounce: 0.1), value: store.canUndoClear)
        .animation(.easeInOut(duration: 0.2), value: store.statusMessage)
    }
}

// MARK: - Isolated Live Input Bar (Prevents Per-Digit Tape ForEach Re-renders)

private struct LiveInputBarView: View {
    @Bindable var store: ScalkSessionStore
    let preferences: AppPreferences
    let haptics: HapticsEngine
    let palette: ScalkPalette
    let onBeginTyping: @MainActor () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var scrollViewportWidth: CGFloat = 0
    @State private var contentWidth: CGFloat = 0
    @State private var shakeOffset: CGFloat = 0
    @State private var isErrorBorderPulsing = false
    @State private var errorPulseTask: Task<Void, Never>?

    private var isInputOverflowing: Bool {
        scrollViewportWidth > 0 && contentWidth > scrollViewportWidth + 4
    }

    private var formattedGhostAnswer: String? {
        guard preferences.showGhostPreview,
              !store.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let preview = store.previewResult,
              preview.ok,
              !preview.primary.isEmpty,
              !preview.primary.hasPrefix("#<fn ")
        else {
            return nil
        }
        let raw = preview.primary
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let formatted = ScalkNumberDisplayFormatter.format(raw, style: preferences.thousandsSeparator)
        if formatted.hasPrefix("=") || formatted.hasPrefix("≈") {
            return formatted
        }
        return (preview.exact ? "= " : "≈ ") + formatted
    }

    var body: some View {
        let inputFontSize = CGFloat(preferences.fontSize)
        let borderColor: Color = isErrorBorderPulsing
            ? palette.err.opacity(0.92)
            : (store.isCursorScrubbing ? palette.accent.opacity(0.85) : Color.clear)
        let borderWidth: CGFloat = (isErrorBorderPulsing || store.isCursorScrubbing) ? 1.5 : 0

        HStack(spacing: 6) {
            Text("λ")
                .scalkMonoFont(preferences.fontChoice, size: inputFontSize, weight: .bold, relativeTo: .body)
                .foregroundStyle(isErrorBorderPulsing ? palette.err : palette.accent)
                .padding(.leading, 12)

            ScrollViewReader { scrollProxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: store.inputText.isEmpty ? 1 : 0) {
                        if store.inputText.isEmpty {
                            if store.entries.isEmpty {
                                Text("Tap keys or * 5 ␣ 6 =")
                                    .scalkMonoFont(preferences.fontChoice, size: inputFontSize, relativeTo: .body)
                                    .foregroundStyle(palette.fgMuted.opacity(0.6))
                                    .fixedSize(horizontal: true, vertical: false)
                            }

                            BlinkingCaretView(
                                color: palette.accent,
                                height: inputFontSize + 5,
                                isSolid: store.isCursorScrubbing
                            )
                            .id("live-input-caret")
                        } else {
                            let text = store.inputText
                            let clampedCursor = min(max(store.cursorOffset, 0), text.count)
                            let highlighted = ScalkSyntaxHighlighter.highlightSplitAtCursor(
                                text,
                                cursorOffset: clampedCursor,
                                palette: palette,
                                fontChoice: preferences.fontChoice,
                                fontSize: inputFontSize + 2
                            )
                            let ghostClosers = ScalkSyntaxHighlighter.unclosedClosingDelimiters(
                                for: text,
                                palette: palette,
                                fontChoice: preferences.fontChoice,
                                fontSize: inputFontSize + 2,
                                opacity: 0.28
                            )

                            if !highlighted.prefix.characters.isEmpty {
                                Text(highlighted.prefix)
                                    .fixedSize(horizontal: true, vertical: false)
                            }

                            BlinkingCaretView(
                                color: palette.accent,
                                height: inputFontSize + 5,
                                isSolid: store.isCursorScrubbing
                            )
                            .id("live-input-caret")

                            if !highlighted.suffix.characters.isEmpty {
                                Text(highlighted.suffix)
                                    .fixedSize(horizontal: true, vertical: false)
                            }

                            if let ghostClosers {
                                Text(ghostClosers)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                    .padding(.vertical, 10)
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.width
                    } action: { newWidth in
                        contentWidth = newWidth
                    }
                }
                .mask {
                    if isInputOverflowing {
                        HStack(spacing: 0) {
                            LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                                .frame(width: 14)
                            Color.black
                            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                                .frame(width: 10)
                        }
                    } else {
                        Color.black
                    }
                }
                .scrollDisabled(!isInputOverflowing)
                .defaultScrollAnchor(.trailing)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.width
                } action: { newWidth in
                    scrollViewportWidth = newWidth
                }
                .onChange(of: store.cursorOffset) { _, _ in
                    guard isInputOverflowing else { return }
                    scrollProxy.scrollTo("live-input-caret", anchor: .center)
                }
            }

            if let ghost = formattedGhostAnswer, let preview = store.previewResult {
                Button {
                    haptics.evalSuccess()
                    let copyVal = preview.copyAscii.isEmpty ? preview.primary : preview.copyAscii
                    store.copyText(copyVal, label: "Copied \(preview.primary)")
                } label: {
                    Text(ghost)
                        .scalkMonoFont(
                            preferences.fontChoice,
                            size: max(12, inputFontSize - 1),
                            weight: .semibold,
                            relativeTo: .callout
                        )
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .foregroundStyle(palette.ok.opacity(0.65))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 135, alignment: .trailing)
                        .padding(.horizontal, 6)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Live preview \(ghost), tap to copy")
                .transition(.opacity)
            }

            Spacer()
                .frame(width: 10)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: formattedGhostAnswer)
        .scalkGlassSurface(palette: palette, cornerRadius: 16, tint: palette.bgActiveLine.opacity(0.12))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(borderColor, lineWidth: borderWidth)
        )
        .offset(x: shakeOffset)
        .animation(.easeOut(duration: 0.14), value: store.isCursorScrubbing)
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contextMenu {
            PasteButton(payloadType: String.self) { items in
                guard let raw = items.first else { return }
                let pasted = store.pasteSanitized(raw)
                if !pasted.isEmpty {
                    haptics.utilityTap()
                }
            }
            if !store.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    haptics.evalSuccess()
                    store.copyText(store.inputText, label: "Copied expression")
                } label: {
                    Label("Copy Expression", systemImage: "doc.on.doc")
                }
                Button {
                    if store.bindNextVariable(fromInputOrLastAnswer: false) != nil {
                        haptics.evalSuccess()
                    } else {
                        haptics.evalError()
                    }
                } label: {
                    Label("Store as Variable", systemImage: "x.squareroot")
                }
                Divider()
                Button(role: .destructive) {
                    haptics.utilityTap()
                    store.clearInput()
                } label: {
                    Label("Clear Input", systemImage: "xmark.circle")
                }
            }
        }
        .onTapGesture {
            let endOffset = store.inputText.count
            if store.cursorOffset != endOffset {
                haptics.selectionChanged()
            }
            store.setCursorOffset(endOffset)
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 24)
                .onEnded { value in
                    guard !isInputOverflowing, !store.inputText.isEmpty else { return }
                    let dx = value.translation.width
                    let dy = value.translation.height
                    if dx < -28, abs(dx) > abs(dy) * 1.5 {
                        haptics.digitTap()
                        store.backspace()
                    }
                }
        )
        .onChange(of: store.invalidEvalShakeCount) { _, _ in
            triggerErrorMicroShake()
        }
        .onChange(of: store.inputText) { oldVal, newVal in
            if oldVal.isEmpty && !newVal.isEmpty {
                onBeginTyping()
            }
            if preferences.showGhostPreview {
                store.requestLivePreview(for: newVal)
            } else if store.previewResult != nil {
                store.requestLivePreview(for: "")
            }
        }
        .onChange(of: preferences.showGhostPreview) { _, enabled in
            if enabled {
                store.requestLivePreview(for: store.inputText)
            } else {
                store.requestLivePreview(for: "")
            }
        }
        .onChange(of: preferences.exactMode) { _, _ in
            if preferences.showGhostPreview && !store.inputText.isEmpty {
                store.requestLivePreview(for: store.inputText)
            }
        }
        .onChange(of: preferences.angleDeg) { _, _ in
            if preferences.showGhostPreview && !store.inputText.isEmpty {
                store.requestLivePreview(for: store.inputText)
            }
        }
        .onDisappear {
            errorPulseTask?.cancel()
            errorPulseTask = nil
        }
    }

    private func triggerErrorMicroShake() {
        errorPulseTask?.cancel()
        errorPulseTask = Task { @MainActor in
            withAnimation(.easeOut(duration: 0.08)) {
                isErrorBorderPulsing = true
            }
            if !reduceMotion {
                let offsets: [CGFloat] = [4, -4, 3, -2, 0]
                for offset in offsets {
                    guard !Task.isCancelled else { break }
                    withAnimation(.interpolatingSpring(stiffness: 680, damping: 24)) {
                        shakeOffset = offset
                    }
                    try? await Task.sleep(for: .milliseconds(46))
                }
                shakeOffset = 0
            }
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                isErrorBorderPulsing = false
            }
        }
    }
}

// MARK: - Reactive Tape Row Card (Inline Edit, Drag-to-Scrub, Swipe-to-Delete, Inline Plot, Drag & Drop)

private struct TapeRowCardView: View {
    let entry: TapeEntry
    let isLatestValid: Bool
    let focalNamespace: Namespace.ID
    let store: ScalkSessionStore
    let preferences: AppPreferences
    let haptics: HapticsEngine
    let palette: ScalkPalette
    let onOpenConverterWith: @MainActor (String?, String?) -> Void
    let onInsertSectionDivider: @MainActor () -> Void
    let onShareTapeCard: @MainActor (UUID) -> Void
    let onOpenTypesetMath: @MainActor (TapeEntry) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isEditing = false
    @State private var editDraft = ""
    @FocusState private var isEditFieldFocused: Bool

    @State private var isPlotExpanded = false
    @State private var isBitGridExpanded = false
    @State private var isScrubBarExpanded = false
    @State private var scrubScaleMultiplier: Double = 1.0
    @State private var isPolarSwapped = false

    // Reactive cascade ink bloom + swipe-right copy flash
    @State private var isInkBlooming = false
    @State private var inkBloomTask: Task<Void, Never>?
    @State private var isCopyFlashing = false
    @State private var copyFlashTask: Task<Void, Never>?

    // Direct long-press-and-drag horizontal scrubbing state
    @State private var isDirectScrubbing = false
    @State private var isInlineTrackScrubbing = false
    @State private var scrubBaselineTarget: ScrubTarget?
    @State private var lastScrubStepIndex: Int = 0
    @State private var activeScrubReadout: String?

    // Axis-locked symmetric swipe state (left = delete, right = copy)
    private enum SwipeAxis {
        case undecided
        case horizontal
        case vertical
    }

    @State private var swipeOffsetX: CGFloat = 0
    @State private var isDeleteRevealed = false
    @State private var isCopyRevealed = false
    @State private var swipeAxis: SwipeAxis = .undecided

    private struct PreviewChipItem: Identifiable {
        let id: String
        let label: String
        let copyValue: String
        let tint: Color
        let isPolarSwapChip: Bool
    }

    private struct RowDerivedMetadata: Sendable {
        let plottableFunction: PlottableFunctionInfo?
        let parsedFunctionTable: ScalkParsedFunctionTable?
        let canPlotData: Bool
        let isPlottable: Bool
        let integerMagnitude: (isNegative: Bool, magnitude: UInt64)?
        let scrubTarget: ScrubTarget?
        let expressionHasRadixLiteral: Bool
        let hasPolarSecondary: Bool

        @MainActor
        static func compute(for entry: TapeEntry) -> RowDerivedMetadata {
            guard !entry.isComment else {
                return RowDerivedMetadata(
                    plottableFunction: nil,
                    parsedFunctionTable: nil,
                    canPlotData: false,
                    isPlottable: false,
                    integerMagnitude: nil,
                    scrubTarget: nil,
                    expressionHasRadixLiteral: false,
                    hasPolarSecondary: false
                )
            }
            let resOK = entry.result?.ok == true
            let fn = PlottableFunctionInfo.detect(expression: entry.expression, result: entry.result)
            let table = ScalkParsedFunctionTable.parse(expression: entry.expression, result: entry.result)
            let canPlotData: Bool =
                resOK
                && fn == nil
                && table == nil
                && entry.cachedDataPlotEligible
                && InlineDataPlotCardView.canPlot(entry: entry)
            let isPlottable = (fn != nil && resOK) || canPlotData
            let intMag = resOK ? entry.result.flatMap(TapeRowCardView.parseIntegerMagnitude(from:)) : nil
            let scrub = (fn == nil) ? ScrubTarget.detect(in: entry.expression) : nil
            let lower = entry.expression.lowercased()
            let hasRadix = lower.contains("0x")
                || lower.contains("0b")
                || lower.contains("0o")
                || lower.contains("#x")
                || lower.contains("#b")
                || lower.contains("#o")
            let hasPolar = resOK && (entry.result?.secondary?.contains("∠") == true)
            return RowDerivedMetadata(
                plottableFunction: fn,
                parsedFunctionTable: table,
                canPlotData: canPlotData,
                isPlottable: isPlottable,
                integerMagnitude: intMag,
                scrubTarget: scrub,
                expressionHasRadixLiteral: hasRadix,
                hasPolarSecondary: hasPolar
            )
        }
    }

    @State private var metadata: RowDerivedMetadata

    init(
        entry: TapeEntry,
        isLatestValid: Bool,
        focalNamespace: Namespace.ID,
        store: ScalkSessionStore,
        preferences: AppPreferences,
        haptics: HapticsEngine,
        palette: ScalkPalette,
        onOpenConverterWith: @escaping @MainActor (String?, String?) -> Void,
        onInsertSectionDivider: @escaping @MainActor () -> Void,
        onShareTapeCard: @escaping @MainActor (UUID) -> Void,
        onOpenTypesetMath: @escaping @MainActor (TapeEntry) -> Void
    ) {
        self.entry = entry
        self.isLatestValid = isLatestValid
        self.focalNamespace = focalNamespace
        self.store = store
        self.preferences = preferences
        self.haptics = haptics
        self.palette = palette
        self.onOpenConverterWith = onOpenConverterWith
        self.onInsertSectionDivider = onInsertSectionDivider
        self.onShareTapeCard = onShareTapeCard
        self.onOpenTypesetMath = onOpenTypesetMath
        self._metadata = State(initialValue: RowDerivedMetadata.compute(for: entry))
    }

    private var plottableFunction: PlottableFunctionInfo? { metadata.plottableFunction }
    private var parsedFunctionTable: ScalkParsedFunctionTable? { metadata.parsedFunctionTable }
    private var integerMagnitude: (isNegative: Bool, magnitude: UInt64)? { metadata.integerMagnitude }

    private var hasProgrammerBaseActive: Bool {
        preferences.showHexPreview || preferences.showOctalPreview || preferences.showBinaryPreview
    }

    private var expressionHasRadixLiteral: Bool { metadata.expressionHasRadixLiteral }
    private var canPlotData: Bool { metadata.canPlotData }
    private var isPlottable: Bool { metadata.isPlottable }
    private var hasPolarSecondary: Bool { metadata.hasPolarSecondary }

    private var canSwipeCopy: Bool {
        !entry.isComment && entry.result?.ok == true
    }

    private var alternateCopyAction: (label: String, value: String)? {
        guard let res = entry.result, res.ok else { return nil }
        return ScalkCompactResultFormatter.alternateCopy(primary: res.primary, secondary: res.secondary)
    }

    private var copyRevealWidth: CGFloat {
        alternateCopyAction != nil ? 136 : 68
    }

    private var isAnySwipeRevealed: Bool {
        isDeleteRevealed || isCopyRevealed
    }

    private var scrubTarget: ScrubTarget? { metadata.scrubTarget }

    private func displayedPrimaryText(for res: ScalkEvalResult) -> String {
        if hasPolarSecondary, isPolarSwapped, let sec = res.secondary {
            return stripChipPrefix(sec)
        }
        return res.primary
    }

    private func formattedDisplayedPrimaryText(for res: ScalkEvalResult) -> String {
        if let table = parsedFunctionTable {
            return "\(table.rowCount)×\(table.columnCount) table"
        }
        return ScalkNumberDisplayFormatter.format(
            displayedPrimaryText(for: res),
            style: preferences.thousandsSeparator
        )
    }

    private func cleanPrimaryCopyPayload(for res: ScalkEvalResult) -> String {
        if hasPolarSecondary, isPolarSwapped, let sec = res.secondary {
            return stripChipPrefix(sec)
        }
        return res.copyAscii.isEmpty ? res.primary : res.copyAscii
    }

    private var usesLegacySwipeGesture: Bool {
        if #available(iOS 27, *) {
            return false
        }
        return true
    }

    var body: some View {
        Group {
            if #available(iOS 27, *) {
                rowCardContent
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if !isEditing {
                            Button(role: .destructive) {
                                performDelete()
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }

                            if canSwipeCopy, let res = entry.result {
                                Button {
                                    performSwipeCopy(
                                        payload: cleanPrimaryCopyPayload(for: res),
                                        label: "Copied \(displayedPrimaryText(for: res))"
                                    )
                                } label: {
                                    Label("Copy", systemImage: "doc.on.doc")
                                }
                                .tint(palette.ok)
                            }
                        }
                    }
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        if !isEditing, !entry.isComment {
                            if let res = entry.result, res.ok {
                                if isLatestValid {
                                    Button {
                                        haptics.utilityTap()
                                        store.insertAns()
                                    } label: {
                                        Label("Insert ans", systemImage: "arrow.turn.down.left")
                                    }
                                    .tint(palette.accent)
                                } else {
                                    Button {
                                        haptics.utilityTap()
                                        if hasPolarSecondary && isPolarSwapped {
                                            insertValueIntoInput(displayedPrimaryText(for: res))
                                        } else {
                                            insertValueIntoInput(res.copyScalar.isEmpty ? res.copyAscii : res.copyScalar)
                                        }
                                    } label: {
                                        Label("Insert Value", systemImage: "plus.circle")
                                    }
                                    .tint(palette.accent)
                                }
                            } else {
                                Button {
                                    loadIntoInputBar()
                                } label: {
                                    Label("Load Input", systemImage: "arrow.down.to.line")
                                }
                                .tint(palette.accent)
                            }
                        }
                    }
            } else {
                legacySwipeableRowCard
            }
        }
        .accessibilityAction(named: "Copy Result") {
            if let res = entry.result, res.ok {
                performSwipeCopy(
                    payload: cleanPrimaryCopyPayload(for: res),
                    label: "Copied \(displayedPrimaryText(for: res))"
                )
            }
        }
        .accessibilityAction(named: "Delete") {
            performDelete()
        }
        .onChange(of: entry.result?.primary) { oldVal, newVal in
            guard let oldVal, let newVal, oldVal != newVal, entry.result?.ok == true else { return }
            triggerInkBloom()
        }
        .onChange(of: entry) { _, newEntry in
            let nextMetadata = RowDerivedMetadata.compute(for: newEntry)
            metadata = nextMetadata
            if !nextMetadata.hasPolarSecondary && isPolarSwapped {
                isPolarSwapped = false
            }
        }
        .onDisappear {
            if isDirectScrubbing || isInlineTrackScrubbing {
                isDirectScrubbing = false
                isInlineTrackScrubbing = false
                store.endScrubSession()
            }
            inkBloomTask?.cancel()
            inkBloomTask = nil
            copyFlashTask?.cancel()
            copyFlashTask = nil
        }
    }

    private var legacySwipeableRowCard: some View {
        ZStack {
            // Leading swipe-right copy tray
            if canSwipeCopy && (swipeOffsetX > 4 || isCopyRevealed), let res = entry.result {
                HStack(spacing: 6) {
                    Button {
                        performSwipeCopy(payload: cleanPrimaryCopyPayload(for: res), label: "Copied \(displayedPrimaryText(for: res))")
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: "doc.on.doc.fill")
                                .font(.system(size: 13, weight: .semibold))
                            Text("Copy")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .foregroundStyle(palette.isDark ? palette.bgCanvas : Color.white)
                        .frame(width: 60)
                        .frame(maxHeight: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(palette.ok)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Copy primary result")

                    if let alt = alternateCopyAction {
                        Button {
                            performSwipeCopy(payload: alt.value, label: "Copied \(alt.value)")
                        } label: {
                            VStack(spacing: 2) {
                                Image(systemName: "number")
                                    .font(.system(size: 12, weight: .semibold))
                                Text(alt.label)
                                    .font(.system(size: 10, weight: .bold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(palette.isDark ? palette.bgCanvas : Color.white)
                            .frame(width: 62)
                            .frame(maxHeight: .infinity)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(palette.accent)
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(alt.label) \(alt.value)")
                    }

                    Spacer(minLength: 0)
                }
            }

            // Trailing swipe-left delete tray
            if swipeOffsetX < -4 || isDeleteRevealed {
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    Button(role: .destructive) {
                        performDelete()
                    } label: {
                        Image(systemName: "trash.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.white)
                            .frame(width: 58)
                            .frame(maxHeight: .infinity)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(palette.err)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Delete tape line")
                }
            }

            rowCardContent
                .offset(x: swipeOffsetX)
        }
    }

    @ViewBuilder
    private var rowCardContent: some View {
        let baseFontSize = CGFloat(preferences.fontSize)

        if entry.isComment {
            if isEditing {
                inlineEditorRow(baseFontSize: baseFontSize)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(palette.bgActiveLine.opacity(0.32))
                    )
            } else if let dividerTitle = TapeReceiptRenderer.sectionDividerTitle(for: entry.expression) {
                HStack(spacing: 8) {
                    Rectangle()
                        .fill(palette.borderSubtle.opacity(palette.isHighContrast ? 0.95 : 0.72))
                        .frame(height: 1)

                    if !dividerTitle.isEmpty {
                        Text(dividerTitle)
                            .scalkMonoFont(
                                preferences.fontChoice,
                                size: max(11, baseFontSize - 3),
                                weight: .semibold,
                                relativeTo: .caption
                            )
                            .foregroundStyle(palette.fgMuted)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)

                        Rectangle()
                            .fill(palette.borderSubtle.opacity(palette.isHighContrast ? 0.95 : 0.72))
                            .frame(height: 1)
                    }
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 4)
                .contentShape(Rectangle())
                .hoverEffect(.highlight)
                .onTapGesture {
                    if isAnySwipeRevealed {
                        closeSwipeReveal()
                    } else {
                        beginInlineEdit()
                    }
                }
                .simultaneousGesture(
                    rowHeaderSwipeGesture,
                    including: usesLegacySwipeGesture ? .all : .none
                )
                .contextMenu {
                    Button {
                        beginInlineEdit()
                    } label: {
                        Label("Edit Section Title", systemImage: "pencil")
                    }
                    Button {
                        haptics.utilityTap()
                        onShareTapeCard(entry.id)
                    } label: {
                        Label("Share Tape Card…", systemImage: "square.and.arrow.up.on.square")
                    }
                    Button {
                        haptics.utilityTap()
                        onInsertSectionDivider()
                    } label: {
                        Label("Insert Section Divider", systemImage: "line.3.horizontal")
                    }
                    Divider()
                    Button(role: .destructive) {
                        performDelete()
                    } label: {
                        Label("Delete Divider", systemImage: "trash")
                    }
                }
                .accessibilityLabel(dividerTitle.isEmpty ? "Section divider" : "Section divider: \(dividerTitle)")
            } else {
                Text(entry.expression)
                    .scalkMonoFont(preferences.fontChoice, size: baseFontSize - 1, italic: true, relativeTo: .body)
                    .foregroundStyle(palette.tokComment)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 3)
                    .padding(.horizontal, 6)
                    .contentShape(Rectangle())
                    .hoverEffect(.highlight)
                    .onTapGesture {
                        if isAnySwipeRevealed {
                            closeSwipeReveal()
                        } else {
                            beginInlineEdit()
                        }
                    }
                    .simultaneousGesture(
                        rowHeaderSwipeGesture,
                        including: usesLegacySwipeGesture ? .all : .none
                    )
                    .contextMenu {
                        Button {
                            beginInlineEdit()
                        } label: {
                            Label("Edit Comment", systemImage: "pencil")
                        }
                        Button {
                            haptics.utilityTap()
                            onInsertSectionDivider()
                        } label: {
                            Label("Insert Section Divider", systemImage: "line.3.horizontal")
                        }
                        Divider()
                        Button(role: .destructive) {
                            performDelete()
                        } label: {
                            Label("Delete Line", systemImage: "trash")
                        }
                    }
            }
        } else {
            let cardFill: Color = {
                if isCopyFlashing {
                    return palette.ok.opacity(palette.isDark ? 0.22 : 0.16)
                }
                if isDirectScrubbing {
                    return palette.accent.opacity(0.14)
                }
                if isInkBlooming {
                    return palette.ok.opacity(palette.isDark ? 0.15 : 0.11)
                }
                if isLatestValid {
                    return palette.bgSurface.opacity(palette.isDark ? 0.92 : 0.98)
                }
                return palette.bgActiveLine.opacity(0.32)
            }()

            let cardStroke: Color = {
                if isCopyFlashing {
                    return palette.ok.opacity(0.75)
                }
                if isDirectScrubbing {
                    return palette.accent.opacity(0.55)
                }
                if isInkBlooming {
                    return palette.ok.opacity(0.45)
                }
                if isLatestValid {
                    return palette.borderSubtle.opacity(palette.isHighContrast ? 0.85 : 0.45)
                }
                return Color.clear
            }()

            VStack(alignment: .leading, spacing: 5) {
                if isEditing {
                    inlineEditorRow(baseFontSize: baseFontSize)
                } else {
                    expressionAndPrimaryAnswerRow(baseFontSize: baseFontSize)
                        .simultaneousGesture(
                            rowHeaderSwipeGesture,
                            including: usesLegacySwipeGesture ? .all : .none
                        )
                    rightAlignedPreviewChipsRow
                    smartErrorFixRow
                }

                if isScrubBarExpanded, let target = scrubTarget, !isEditing {
                    inlineScrubBar(target: target)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if let table = parsedFunctionTable, !isEditing {
                    FunctionTableCardView(
                        table: table,
                        palette: palette,
                        fontChoice: preferences.fontChoice,
                        thousandsSeparator: preferences.thousandsSeparator,
                        haptics: haptics,
                        onCopyValue: { value, label in
                            store.copyText(value, label: label)
                        }
                    )
                    .padding(.top, 4)
                    .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                }

                if isBitGridExpanded, let intVal = integerMagnitude, !isEditing {
                    InteractiveBitGridCardView(
                        initialMagnitude: intVal.magnitude,
                        initialIsNegative: intVal.isNegative,
                        palette: palette,
                        fontChoice: preferences.fontChoice,
                        haptics: haptics,
                        onInsertValue: { value in
                            insertValueIntoInput(value)
                        },
                        onCopyValue: { value, label in
                            store.copyText(value, label: label)
                        },
                        onCollapse: {
                            withAnimation(reduceMotion ? nil : .spring(duration: 0.24)) {
                                isBitGridExpanded = false
                            }
                        }
                    )
                    .padding(.top, 4)
                    .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                }

                if isPlotExpanded, !isEditing {
                    if let fnInfo = plottableFunction {
                        InlinePlotCardView(
                            store: store,
                            preferences: preferences,
                            haptics: haptics,
                            palette: palette,
                            info: fnInfo,
                            revisionToken: store.bufferText,
                            onCollapse: {
                                withAnimation(.spring(duration: 0.24)) {
                                    isPlotExpanded = false
                                }
                            }
                        )
                        .padding(.top, 4)
                        .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                    } else if canPlotData {
                        InlineDataPlotCardView(
                            entry: entry,
                            palette: palette,
                            fontChoice: preferences.fontChoice,
                            haptics: haptics
                        )
                        .padding(.top, 4)
                        .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                    }
                }
            }
            .padding(.vertical, isLatestValid ? 8 : 7)
            .padding(.leading, isLatestValid ? 12 : 10)
            .padding(.trailing, 10)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(cardFill)
            )
            .overlay(alignment: .leading) {
                if isLatestValid {
                    Rectangle()
                        .fill(palette.accent.opacity(0.88))
                        .frame(width: 2)
                        .matchedGeometryEffect(id: "tape-focal-bar", in: focalNamespace)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(cardStroke, lineWidth: 1)
            )
            .hoverEffect(.highlight)
        }
    }

    /// Swipe-right (copy) / swipe-left (delete) gesture attached strictly to the top expression+answer
    /// container (and comment/divider rows) so expanded table/plot/bit-grid cards & scrolling chip
    /// strips never fight horizontal swiping.
    private var rowHeaderSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 20)
            .onChanged { value in
                guard !isEditing, !isDirectScrubbing, !isInlineTrackScrubbing else { return }
                let dx = value.translation.width
                let dy = value.translation.height

                if swipeAxis == .undecided {
                    if abs(dx) > abs(dy) * 1.5 && abs(dx) >= 16 {
                        swipeAxis = .horizontal
                    } else if abs(dy) >= 10 {
                        swipeAxis = .vertical
                        return
                    } else {
                        return
                    }
                }

                guard swipeAxis == .horizontal else { return }

                if isDeleteRevealed {
                    swipeOffsetX = min(0, max(-140, -68 + dx))
                } else if isCopyRevealed {
                    swipeOffsetX = max(0, min(copyRevealWidth + 60, copyRevealWidth + dx))
                } else if dx < 0 {
                    swipeOffsetX = max(-140, dx)
                } else if dx > 0 && canSwipeCopy {
                    swipeOffsetX = min(150, dx)
                }
            }
            .onEnded { value in
                let wasHorizontal = (swipeAxis == .horizontal)
                swipeAxis = .undecided
                guard wasHorizontal, !isEditing, !isDirectScrubbing, !isInlineTrackScrubbing else {
                    return
                }
                let dx = value.translation.width
                let dy = value.translation.height
                let predicted = value.predictedEndTranslation.width
                let clearlyHorizontal = abs(dx) > abs(dy) * 1.5

                if clearlyHorizontal && canSwipeCopy && !isDeleteRevealed && (
                    (!isCopyRevealed && (dx > 86 || predicted > 165)) ||
                    (isCopyRevealed && dx > 56)
                ), let res = entry.result {
                    performSwipeCopy(
                        payload: cleanPrimaryCopyPayload(for: res),
                        label: "Copied \(displayedPrimaryText(for: res))"
                    )
                } else if canSwipeCopy && !isDeleteRevealed && swipeOffsetX > 36 {
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.22)) {
                        swipeOffsetX = copyRevealWidth
                        isCopyRevealed = true
                        isDeleteRevealed = false
                    }
                } else if clearlyHorizontal && !isCopyRevealed && (
                    (!isDeleteRevealed && (dx < -115 || predicted < -180)) ||
                    (isDeleteRevealed && dx < -70)
                ) {
                    performDelete()
                } else if !isCopyRevealed && swipeOffsetX < -36 {
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.22)) {
                        swipeOffsetX = -68
                        isDeleteRevealed = true
                        isCopyRevealed = false
                    }
                } else {
                    closeSwipeReveal()
                }
            }
    }

    // MARK: - Line 1: Same-Line Expression (Left) + "; => Answer" (Right) with Graceful Stacked Fallback

    @ViewBuilder
    private func expressionAndPrimaryAnswerRow(baseFontSize: CGFloat) -> some View {
        let isMultiline = entry.expression.contains("\n") || (parsedFunctionTable == nil && entry.result?.primary.contains("\n") == true)

        if isMultiline {
            stackedExpressionAndAnswer(baseFontSize: baseFontSize)
        } else {
            ViewThatFits(in: .horizontal) {
                // Preferred: left-aligned expression AND right-aligned `; => answer` on ONE row
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    expressionTextView(baseFontSize: baseFontSize, singleLine: true)
                    Spacer(minLength: 4)
                    inlineActionAndAnswerCluster(baseFontSize: baseFontSize, singleLine: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Graceful fallback for long expressions/results without squishing or truncation
                stackedExpressionAndAnswer(baseFontSize: baseFontSize)
            }
        }
    }

    private func stackedExpressionAndAnswer(baseFontSize: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                expressionTextView(baseFontSize: baseFontSize, singleLine: false)
                    .frame(maxWidth: .infinity, alignment: .leading)
                scrubReadoutOrToggleButton
            }

            if entry.result != nil {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Spacer(minLength: 0)
                    bitGridToggleButton
                    plotToggleButton
                    primaryResultView(baseFontSize: baseFontSize, singleLine: false)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private func expressionTextView(baseFontSize: CGFloat, singleLine: Bool) -> some View {
        Text(
            ScalkSyntaxHighlighter.highlight(
                entry.expression,
                palette: palette,
                fontChoice: preferences.fontChoice,
                fontSize: baseFontSize
            )
        )
        .lineLimit(singleLine ? 1 : nil)
        .fixedSize(horizontal: singleLine, vertical: !singleLine)
        .contentShape(Rectangle())
        .onTapGesture {
            if isAnySwipeRevealed {
                closeSwipeReveal()
            } else {
                beginInlineEdit()
            }
        }
        .simultaneousGesture(
            directScrubGesture,
            including: (scrubTarget != nil && !isAnySwipeRevealed) ? .all : .none
        )
    }

    private func inlineActionAndAnswerCluster(baseFontSize: CGFloat, singleLine: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            scrubReadoutOrToggleButton
            bitGridToggleButton
            plotToggleButton
            primaryResultView(baseFontSize: baseFontSize, singleLine: singleLine)
        }
        .fixedSize(horizontal: singleLine, vertical: false)
    }

    @ViewBuilder
    private var bitGridToggleButton: some View {
        if integerMagnitude != nil && (hasProgrammerBaseActive || expressionHasRadixLiteral || isBitGridExpanded) {
            Button {
                haptics.utilityTap()
                withAnimation(reduceMotion ? nil : .spring(duration: 0.24)) {
                    isBitGridExpanded.toggle()
                }
            } label: {
                Image(systemName: "cpu")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isBitGridExpanded ? (palette.isDark ? palette.bgCanvas : Color.white) : palette.tokUnit)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(
                        Capsule()
                            .fill(isBitGridExpanded ? palette.tokUnit : palette.bgSurface)
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(palette.tokUnit.opacity(0.45), lineWidth: 1)
                    )
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isBitGridExpanded ? "Hide Bit Grid" : "Inspect Bits")
        }
    }

    @ViewBuilder
    private var scrubReadoutOrToggleButton: some View {
        if isDirectScrubbing, let readout = activeScrubReadout {
            Text(readout)
                .scalkMonoFont(preferences.fontChoice, size: 11, weight: .bold, relativeTo: .caption2)
                .foregroundStyle(palette.accent)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(palette.accent.opacity(0.18)))
        } else if let target = scrubTarget, target.isAssignment {
            Button {
                haptics.selectionChanged()
                withAnimation(.spring(duration: 0.22)) {
                    isScrubBarExpanded.toggle()
                }
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isScrubBarExpanded ? palette.accent : palette.fgMuted.opacity(0.8))
                    .frame(width: 26, height: 22)
                    .background(
                        Capsule()
                            .fill(isScrubBarExpanded ? palette.accent.opacity(0.16) : palette.bgSurface.opacity(0.8))
                    )
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Scrub value for \(entry.expression)")
        }
    }

    @ViewBuilder
    private var plotToggleButton: some View {
        if isPlottable {
            Button {
                haptics.utilityTap()
                withAnimation(.spring(duration: 0.26)) {
                    isPlotExpanded.toggle()
                }
            } label: {
                Image(systemName: "chart.xyaxis.line")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isPlotExpanded ? (palette.isDark ? palette.bgCanvas : Color.white) : palette.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        Capsule()
                            .fill(isPlotExpanded ? palette.accent : palette.bgSurface)
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(palette.accent.opacity(0.45), lineWidth: 1)
                    )
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPlotExpanded ? "Hide Plot" : (plottableFunction != nil ? "Plot Function" : "Plot Data"))
        }
    }

    @ViewBuilder
    private func primaryResultView(baseFontSize: CGFloat, singleLine: Bool) -> some View {
        if let res = entry.result {
            if res.ok {
                let rawPrimary = displayedPrimaryText(for: res)
                let formattedPrimary = formattedDisplayedPrimaryText(for: res)
                let dragPayload = cleanPrimaryCopyPayload(for: res)
                let answerFontSize = isLatestValid ? (baseFontSize + 3) : (baseFontSize + 1)

                Button {
                    if isAnySwipeRevealed {
                        closeSwipeReveal()
                        return
                    }
                    haptics.utilityTap()
                    if hasPolarSecondary && isPolarSwapped {
                        insertValueIntoInput(rawPrimary)
                    } else {
                        insertValueIntoInput(res.copyScalar.isEmpty ? res.copyAscii : res.copyScalar)
                    }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text("; =>")
                            .scalkMonoFont(
                                preferences.fontChoice,
                                size: max(12, baseFontSize - 2),
                                weight: .regular,
                                relativeTo: .footnote
                            )
                            .foregroundStyle(palette.fgMuted.opacity(0.55))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Text(formattedPrimary)
                            .scalkMonoFont(
                                preferences.fontChoice,
                                size: answerFontSize,
                                weight: .bold,
                                relativeTo: .body
                            )
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .foregroundStyle(palette.ok)
                            .shadow(
                                color: isInkBlooming ? palette.ok.opacity(0.42) : Color.clear,
                                radius: isInkBlooming ? 4 : 0
                            )
                            .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: formattedPrimary)
                            .multilineTextAlignment(.trailing)
                            .lineLimit(singleLine ? 1 : nil)
                            .fixedSize(horizontal: singleLine, vertical: !singleLine)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .draggable(dragPayload)
                .contextMenu {
                    resultContextMenu(res: res)
                }
            } else {
                Text("; ! \(res.error ?? "Error")")
                    .scalkMonoFont(
                        preferences.fontChoice,
                        size: max(12, baseFontSize - 2),
                        weight: .medium,
                        relativeTo: .footnote
                    )
                    .foregroundStyle(palette.err)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(singleLine ? 1 : nil)
                    .fixedSize(horizontal: singleLine, vertical: !singleLine)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if isAnySwipeRevealed {
                            closeSwipeReveal()
                        } else {
                            beginInlineEdit()
                        }
                    }
                    .contextMenu {
                        Button {
                            beginInlineEdit()
                        } label: {
                            Label("Edit Line", systemImage: "pencil")
                        }
                        Button {
                            loadIntoInputBar()
                        } label: {
                            Label("Load into Input", systemImage: "arrow.down.to.line")
                        }
                        Divider()
                        Button(role: .destructive) {
                            performDelete()
                        } label: {
                            Label("Delete Line", systemImage: "trash")
                        }
                    }
            }
        }
    }

    // MARK: - Line 2: Secondary & Programmer Base Preview Chips (Strictly Flush-Right)

    @ViewBuilder
    private var rightAlignedPreviewChipsRow: some View {
        if let res = entry.result, res.ok {
            let chips = visiblePreviewChips(for: res)
            if !chips.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        Spacer(minLength: 0)
                        ForEach(chips) { chip in
                            previewChip(item: chip)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(chips) { chip in
                                previewChip(item: chip)
                            }
                        }
                    }
                    .defaultScrollAnchor(.trailing)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    @ViewBuilder
    private var smartErrorFixRow: some View {
        if let res = entry.result, !res.ok,
           let suggestion = store.cachedSmartFix(for: entry) {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                Button {
                    if isAnySwipeRevealed {
                        closeSwipeReveal()
                        return
                    }
                    haptics.equalsTap()
                    store.updateEntryExpression(at: entry.id, newExpression: suggestion.fixed)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "wand.and.stars")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(palette.accent)
                        Text(suggestion.label)
                            .scalkMonoFont(
                                preferences.fontChoice,
                                size: max(11, CGFloat(preferences.fontSize) - 4),
                                weight: .semibold,
                                relativeTo: .caption2
                            )
                            .foregroundStyle(palette.fgPrimary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        ZStack {
                            Capsule().fill(palette.bgSurface)
                            Capsule().fill(palette.accent.opacity(palette.isHighContrast ? 0.22 : 0.12))
                        }
                    )
                    .overlay(
                        Capsule().strokeBorder(
                            palette.isHighContrast ? palette.borderControl : palette.accent.opacity(0.4),
                            lineWidth: palette.isHighContrast ? 1.5 : 1
                        )
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Apply suggested fix \(suggestion.fixed)")
            }
            .padding(.top, 1)
        }
    }

    // MARK: - Inline Expression Editor

    private func inlineEditorRow(baseFontSize: CGFloat) -> some View {
        HStack(spacing: 6) {
            TextField("Expression", text: $editDraft)
                .focused($isEditFieldFocused)
                .scalkMonoFont(preferences.fontChoice, size: baseFontSize, relativeTo: .body)
                .foregroundStyle(palette.fgPrimary)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.done)
                .onSubmit {
                    commitInlineEdit()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(palette.bgSurface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(palette.accent.opacity(0.7), lineWidth: 1)
                )

            Button {
                loadIntoInputBar()
            } label: {
                Image(systemName: "arrow.down.to.line")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.fgMuted)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(palette.bgSurface))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Load Expression into Keypad Input")

            Button {
                commitInlineEdit()
            } label: {
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(palette.isDark ? palette.bgCanvas : Color.white)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(palette.accent))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Save Edited Expression")

            Button {
                haptics.utilityTap()
                isEditFieldFocused = false
                isEditing = false
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.fgMuted)
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cancel Edit")
        }
    }

    // MARK: - Drag-to-Scrub Controls (Direct Hold-Drag + Inline Slider Bar)

    private var directScrubGesture: some Gesture {
        LongPressGesture(minimumDuration: 0.32)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onChanged { phase in
                switch phase {
                case .second(true, let drag):
                    if scrubBaselineTarget == nil {
                        guard let detected = scrubTarget else { return }
                        scrubBaselineTarget = detected
                        lastScrubStepIndex = 0
                        isDirectScrubbing = true
                        activeScrubReadout = detected.numberString
                        store.beginScrubSession()
                        haptics.selectionChanged()
                    }
                    guard let baseline = scrubBaselineTarget, let drag else { return }
                    let pixelsPerStep: CGFloat = 14
                    let stepIndex = Int((drag.translation.width / pixelsPerStep).rounded())
                    if stepIndex != lastScrubStepIndex {
                        lastScrubStepIndex = stepIndex
                        applyScrubStep(baseline: baseline, stepDelta: stepIndex, scale: scrubScaleMultiplier)
                    }
                default:
                    break
                }
            }
            .onEnded { _ in
                if isDirectScrubbing {
                    isDirectScrubbing = false
                    scrubBaselineTarget = nil
                    activeScrubReadout = nil
                    lastScrubStepIndex = 0
                    store.endScrubSession()
                }
            }
    }

    private func inlineScrubBar(target: ScrubTarget) -> some View {
        HStack(spacing: 8) {
            Button {
                applyScrubStep(baseline: target, stepDelta: -1, scale: scrubScaleMultiplier)
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(palette.fgPrimary)
                    .frame(width: 30, height: 28)
                    .background(Capsule().fill(palette.bgSurface))
                    .overlay(Capsule().strokeBorder(palette.borderSubtle, lineWidth: 1))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Decrease value")

            InlineScrubTrack(
                palette: palette,
                label: target.numberString,
                onStart: {
                    isInlineTrackScrubbing = true
                    scrubBaselineTarget = target
                    lastScrubStepIndex = 0
                    store.beginScrubSession()
                },
                onStepDelta: { delta in
                    guard let baseline = scrubBaselineTarget else { return }
                    if delta != lastScrubStepIndex {
                        lastScrubStepIndex = delta
                        applyScrubStep(baseline: baseline, stepDelta: delta, scale: scrubScaleMultiplier)
                    }
                },
                onEnd: {
                    isInlineTrackScrubbing = false
                    scrubBaselineTarget = nil
                    lastScrubStepIndex = 0
                    store.endScrubSession()
                }
            )

            Button {
                applyScrubStep(baseline: target, stepDelta: 1, scale: scrubScaleMultiplier)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(palette.fgPrimary)
                    .frame(width: 30, height: 28)
                    .background(Capsule().fill(palette.bgSurface))
                    .overlay(Capsule().strokeBorder(palette.borderSubtle, lineWidth: 1))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Increase value")

            // Step precision cycle: 0.1× / 1× / 10×
            Button {
                haptics.selectionChanged()
                if scrubScaleMultiplier < 0.5 {
                    scrubScaleMultiplier = 1.0
                } else if scrubScaleMultiplier < 5.0 {
                    scrubScaleMultiplier = 10.0
                } else {
                    scrubScaleMultiplier = 0.1
                }
            } label: {
                Text(scrubScaleLabel)
                    .scalkMonoFont(preferences.fontChoice, size: 10, weight: .semibold, relativeTo: .caption2)
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(palette.accent.opacity(0.14)))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cycle scrub step precision")
        }
        .padding(.top, 3)
    }

    private var scrubScaleLabel: String {
        if scrubScaleMultiplier < 0.5 { return "0.1×" }
        if scrubScaleMultiplier > 5.0 { return "10×" }
        return "1×"
    }

    private func applyScrubStep(baseline: ScrubTarget, stepDelta: Int, scale: Double) {
        let step = baseline.baseStep * scale
        let nextValue = baseline.value + Double(stepDelta) * step
        let formatted = baseline.format(nextValue, scale: scale)
        activeScrubReadout = formatted
        let updatedExpr = baseline.prefix + formatted + baseline.suffix
        if updatedExpr != entry.expression {
            haptics.scrubTick()
            store.updateEntryExpression(at: entry.id, newExpression: updatedExpr)
        }
    }

    // MARK: - Actions & Context Menu

    private func triggerInkBloom() {
        inkBloomTask?.cancel()
        inkBloomTask = Task { @MainActor in
            withAnimation(.easeOut(duration: 0.06)) {
                isInkBlooming = true
            }
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                isInkBlooming = false
            }
        }
    }

    private func triggerCopyFlash() {
        copyFlashTask?.cancel()
        copyFlashTask = Task { @MainActor in
            withAnimation(.easeOut(duration: 0.08)) {
                isCopyFlashing = true
            }
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                isCopyFlashing = false
            }
        }
    }

    private func performSwipeCopy(payload: String, label: String) {
        haptics.evalSuccess()
        store.copyText(payload, label: label)
        triggerCopyFlash()
        closeSwipeReveal()
    }

    private func beginInlineEdit() {
        haptics.utilityTap()
        editDraft = entry.expression
        isEditing = true
        isEditFieldFocused = true
    }

    private func commitInlineEdit() {
        let cleaned = editDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        isEditFieldFocused = false
        isEditing = false
        guard !cleaned.isEmpty, cleaned != entry.expression else { return }
        haptics.equalsTap()
        store.updateEntryExpression(at: entry.id, newExpression: cleaned)
    }

    private func loadIntoInputBar() {
        haptics.utilityTap()
        isEditFieldFocused = false
        isEditing = false
        store.inputText = entry.expression
    }

    private func closeSwipeReveal() {
        withAnimation(.spring(duration: 0.22)) {
            swipeOffsetX = 0
            isDeleteRevealed = false
            isCopyRevealed = false
        }
    }

    private func insertValueIntoInput(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if store.inputText.last == "^" {
            store.appendToken(trimmed)
        } else {
            store.insertSnippet(trimmed)
        }
    }

    private func performDelete() {
        haptics.destructiveTap()
        withAnimation(.easeOut(duration: 0.2)) {
            swipeOffsetX = 0
            isDeleteRevealed = false
            isCopyRevealed = false
            store.deleteEntry(id: entry.id)
        }
    }

    private func isMatrixResult(_ res: ScalkEvalResult) -> Bool {
        res.typeName.lowercased().contains("mat")
            || res.primary.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("[[")
    }

    private func assignedVariableName(from expression: String) -> String? {
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.hasPrefix("("), let eqIdx = trimmed.firstIndex(of: "=") else { return nil }
        let next = trimmed.index(after: eqIdx)
        if next < trimmed.endIndex && trimmed[next] == "=" { return nil }
        let lhs = trimmed[..<eqIdx].trimmingCharacters(in: .whitespaces)
        guard !lhs.isEmpty, !lhs.contains("("), !lhs.contains(" "),
              let first = lhs.first, first.isLetter || first == "_"
        else { return nil }
        return lhs
    }

    private func matrixOperandExpression(for res: ScalkEvalResult) -> String {
        if let varName = assignedVariableName(from: entry.expression) {
            return varName
        }
        if isLatestValid {
            return "ans"
        }
        let ascii = res.copyAscii.trimmingCharacters(in: .whitespacesAndNewlines)
        return ascii.isEmpty ? res.primary : ascii
    }

    private func extractedQuantityParts(from res: ScalkEvalResult) -> (magnitude: String, unit: String)? {
        let isExplicitQuantity = res.typeName.lowercased().contains("quant")
        let source = !res.copyAscii.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? res.copyAscii.trimmingCharacters(in: .whitespacesAndNewlines)
            : res.primary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty,
              !source.hasPrefix("#<fn"),
              !source.hasPrefix("["),
              !source.contains("\n")
        else {
            return nil
        }
        guard let spaceIdx = source.firstIndex(where: { $0.isWhitespace }) else {
            return nil
        }
        let head = String(source[..<spaceIdx]).trimmingCharacters(in: .whitespaces)
        var tail = String(source[spaceIdx...]).trimmingCharacters(in: .whitespaces)
        guard !head.isEmpty, !tail.isEmpty else { return nil }

        // Reject complex (`3 + 4i`), uncertainty (`50 ± 1.41`), phasors (`5 ∠ 53°`), or algebraic forms
        let disallowedTailStarts: Set<Character> = ["+", "-", "−", "±", "∠", "=", "*", "("]
        if let firstTail = tail.first, disallowedTailStarts.contains(firstTail) {
            return nil
        }
        if tail.contains("=") || tail.contains("∠") || tail.contains("±") {
            return nil
        }
        if !isExplicitQuantity {
            // Verify head is numeric or rational and tail contains a unit letter/symbol
            let normalizedHead = head.replacingOccurrences(of: "−", with: "-")
            let headIsNumeric: Bool = {
                if Double(normalizedHead) != nil { return true }
                let parts = normalizedHead.split(separator: "/", maxSplits: 1)
                return parts.count == 2 && Double(parts[0]) != nil && Double(parts[1]) != nil
            }()
            guard headIsNumeric, tail.contains(where: { $0.isLetter || $0 == "°" || $0 == "Ω" }) else {
                return nil
            }
        }

        tail = tail
            .replacingOccurrences(of: "°F", with: "degF")
            .replacingOccurrences(of: "°C", with: "degC")
            .replacingOccurrences(of: "°R", with: "degR")
            .replacingOccurrences(of: "Ω", with: "Ohm")

        let scalar = res.copyScalar.trimmingCharacters(in: .whitespacesAndNewlines)
        let magnitude = scalar.isEmpty ? head : scalar
        return (magnitude: magnitude, unit: tail)
    }

    private func evaluateMatrixOperation(_ op: String, res: ScalkEvalResult) {
        haptics.equalsTap()
        let operand = matrixOperandExpression(for: res)
        store.evaluateExpression("\(op)(\(operand))")
    }

    private func evaluateReduceToSI(res: ScalkEvalResult, qty: (magnitude: String, unit: String)) {
        haptics.equalsTap()
        if let varName = assignedVariableName(from: entry.expression) {
            store.evaluateExpression("si(\(varName))")
        } else if isLatestValid {
            store.evaluateExpression("si(ans)")
        } else {
            store.evaluateExpression("(si (u \(qty.magnitude) \(qty.unit)))")
        }
    }

    @ViewBuilder
    private func resultContextMenu(res: ScalkEvalResult) -> some View {
        Button {
            haptics.evalSuccess()
            store.copyText(displayedPrimaryText(for: res), label: "Copied result")
        } label: {
            Label("Copy Result", systemImage: "doc.on.doc")
        }
        if !res.copyAscii.isEmpty && res.copyAscii != res.primary {
            Button {
                haptics.evalSuccess()
                store.copyText(res.copyAscii, label: "Copied ASCII")
            } label: {
                Label("Copy ASCII (\(res.copyAscii))", systemImage: "textformat")
            }
        }
        if !res.copyScalar.isEmpty {
            Button {
                haptics.evalSuccess()
                store.copyText(res.copyScalar, label: "Copied scalar")
            } label: {
                Label("Copy Scalar (\(res.copyScalar))", systemImage: "number")
            }
        }
        if !res.primary.hasPrefix("#<fn ") {
            Button {
                if store.bindEntryAsVariable(entryID: entry.id) != nil {
                    haptics.evalSuccess()
                } else {
                    haptics.evalError()
                }
            } label: {
                Label("Store as Variable", systemImage: "x.squareroot")
            }
        }
        if store.isLiveActivitySupported && preferences.dynamicIslandMode != .off {
            Button {
                haptics.selectionChanged()
                store.toggleLiveActivity(preferences: preferences, palette: palette)
            } label: {
                Label(
                    store.isLiveActivityPinned ? "Dismiss Dynamic Island" : "Pin to Dynamic Island",
                    systemImage: store.isLiveActivityPinned ? "pin.slash" : "pin"
                )
            }
        }

        // Type-aware Matrix Operations submenu
        if isMatrixResult(res) {
            Divider()
            Menu {
                Button {
                    evaluateMatrixOperation("det", res: res)
                } label: {
                    Label("Determinant (det)", systemImage: "number.square")
                }
                Button {
                    evaluateMatrixOperation("inv", res: res)
                } label: {
                    Label("Inverse (inv)", systemImage: "arrow.uturn.left.square")
                }
                Button {
                    evaluateMatrixOperation("rref", res: res)
                } label: {
                    Label("Row Reduced (rref)", systemImage: "line.3.horizontal.decrease")
                }
                Button {
                    evaluateMatrixOperation("eig", res: res)
                } label: {
                    Label("Eigenvalues (eig)", systemImage: "function")
                }
                Button {
                    evaluateMatrixOperation("svd", res: res)
                } label: {
                    Label("Singular Values (svd)", systemImage: "square.split.2x2")
                }
            } label: {
                Label("Matrix Operations", systemImage: "square.grid.3x3")
            }
        }

        // Type-aware Quantity actions
        if let qty = extractedQuantityParts(from: res) {
            Divider()
            Button {
                haptics.utilityTap()
                onOpenConverterWith(qty.magnitude, qty.unit)
            } label: {
                Label("Convert in cv…", systemImage: "arrow.left.arrow.right")
            }
            Button {
                evaluateReduceToSI(res: res, qty: qty)
            } label: {
                Label("Reduce to SI", systemImage: "ruler")
            }
        }

        Divider()

        Button {
            beginInlineEdit()
        } label: {
            Label("Edit Line", systemImage: "pencil")
        }
        Button {
            loadIntoInputBar()
        } label: {
            Label("Load into Input", systemImage: "arrow.down.to.line")
        }
        if scrubTarget != nil {
            Button {
                haptics.selectionChanged()
                withAnimation(.spring(duration: 0.22)) {
                    isScrubBarExpanded.toggle()
                }
            } label: {
                Label(isScrubBarExpanded ? "Hide Scrub Slider" : "Scrub Value", systemImage: "slider.horizontal.3")
            }
        }
        if integerMagnitude != nil {
            Button {
                haptics.utilityTap()
                withAnimation(reduceMotion ? nil : .spring(duration: 0.24)) {
                    isBitGridExpanded.toggle()
                }
            } label: {
                Label(
                    isBitGridExpanded ? "Hide Bit Grid" : "Inspect Bits",
                    systemImage: "cpu"
                )
            }
        }
        if isPlottable {
            Button {
                haptics.utilityTap()
                withAnimation(.spring(duration: 0.24)) {
                    isPlotExpanded.toggle()
                }
            } label: {
                Label(
                    isPlotExpanded ? "Hide Plot" : (plottableFunction != nil ? "Plot Function" : "Plot Data"),
                    systemImage: "chart.xyaxis.line"
                )
            }
        }

        Divider()

        Button {
            haptics.utilityTap()
            onOpenTypesetMath(entry)
        } label: {
            Label("Typeset Math & LaTeX…", systemImage: "sum")
        }
        Button {
            haptics.utilityTap()
            onShareTapeCard(entry.id)
        } label: {
            Label("Share Tape Card…", systemImage: "square.and.arrow.up.on.square")
        }
        Button {
            haptics.utilityTap()
            onInsertSectionDivider()
        } label: {
            Label("Insert Section Divider", systemImage: "line.3.horizontal")
        }

        Divider()

        Button {
            haptics.utilityTap()
            store.insertAns()
        } label: {
            Label("Insert ans", systemImage: "arrow.turn.down.left")
        }
        Button {
            haptics.utilityTap()
            insertValueIntoInput(res.copyScalar.isEmpty ? res.copyAscii : res.copyScalar)
        } label: {
            Label("Insert Value", systemImage: "plus.circle")
        }
        Button {
            haptics.equalsTap()
            store.evaluateExpression(entry.expression)
        } label: {
            Label("Re-evaluate", systemImage: "arrow.clockwise")
        }

        Divider()

        Button(role: .destructive) {
            performDelete()
        } label: {
            Label("Delete Line", systemImage: "trash")
        }
    }

    // MARK: - Preview Chip Formatting (Solid Surface Capsules, Zero Interactive Glass Inside ScrollView)

    private func visiblePreviewChips(for res: ScalkEvalResult) -> [PreviewChipItem] {
        var items: [PreviewChipItem] = []

        // 1. Decimal / Polar / Unit secondary preview chip (gated by `showDecimalPreview`)
        if preferences.showDecimalPreview, let secondary = res.secondary, !secondary.isEmpty {
            let cleaned = stripChipPrefix(secondary)
            if !isRadixLiteral(cleaned) {
                let isPolar = secondary.contains("∠")
                let rawLabel = (isPolar && isPolarSwapped)
                    ? res.primary
                    : formatSecondaryChip(secondary, isExact: res.secondaryIsExact)
                let chipLabel = ScalkNumberDisplayFormatter.format(
                    rawLabel,
                    style: preferences.thousandsSeparator
                )
                let chipCopy = (isPolar && isPolarSwapped) ? res.primary : cleaned
                items.append(
                    PreviewChipItem(
                        id: "sec-\(isPolar ? "polar" : cleaned)",
                        label: chipLabel,
                        copyValue: chipCopy,
                        tint: res.secondaryIsExact ? palette.tokUnit : palette.accent,
                        isPolarSwapChip: isPolar
                    )
                )
            }
        }

        // 2. Individual programmer base chips (`0x...`, `0o...`, `0b...`) computed cleanly from cached integer magnitude
        if preferences.showHexPreview || preferences.showOctalPreview || preferences.showBinaryPreview,
           let intVal = metadata.integerMagnitude {
            let signPrefix = (intVal.isNegative && intVal.magnitude > 0) ? "-" : ""

            if preferences.showHexPreview {
                let hex = "\(signPrefix)0x" + String(intVal.magnitude, radix: 16)
                items.append(
                    PreviewChipItem(
                        id: "hex-\(hex)",
                        label: hex,
                        copyValue: hex,
                        tint: palette.tokUnit,
                        isPolarSwapChip: false
                    )
                )
            }

            if preferences.showOctalPreview {
                let oct = "\(signPrefix)0o" + String(intVal.magnitude, radix: 8)
                items.append(
                    PreviewChipItem(
                        id: "oct-\(oct)",
                        label: oct,
                        copyValue: oct,
                        tint: palette.accent,
                        isPolarSwapChip: false
                    )
                )
            }

            if preferences.showBinaryPreview {
                let bin = "\(signPrefix)0b" + String(intVal.magnitude, radix: 2)
                items.append(
                    PreviewChipItem(
                        id: "bin-\(bin)",
                        label: bin,
                        copyValue: bin,
                        tint: palette.tokKeyword,
                        isPolarSwapChip: false
                    )
                )
            }
        }

        // 3. Any non-radix tertiary preview (future-proof, gated by `showDecimalPreview`)
        if preferences.showDecimalPreview, let tertiary = res.tertiary, !tertiary.isEmpty {
            let cleaned = stripChipPrefix(tertiary)
            if !isRadixLiteral(cleaned) {
                let formatted = ScalkNumberDisplayFormatter.format(
                    cleaned,
                    style: preferences.thousandsSeparator
                )
                items.append(
                    PreviewChipItem(
                        id: "ter-\(cleaned)",
                        label: formatted,
                        copyValue: cleaned,
                        tint: palette.fgMuted,
                        isPolarSwapChip: false
                    )
                )
            }
        }

        return items
    }

    private func previewChip(item: PreviewChipItem) -> some View {
        Button {
            if isAnySwipeRevealed {
                closeSwipeReveal()
                return
            }
            if item.isPolarSwapChip {
                haptics.selectionChanged()
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                    isPolarSwapped.toggle()
                }
            } else {
                haptics.evalSuccess()
                store.copyText(item.copyValue, label: "Copied \(item.copyValue)")
            }
        } label: {
            HStack(spacing: 4) {
                if item.isPolarSwapChip {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(item.tint)
                }
                Text(item.label)
                    .scalkMonoFont(
                        preferences.fontChoice,
                        size: max(11, CGFloat(preferences.fontSize) - 4),
                        weight: .medium,
                        relativeTo: .caption2
                    )
                    .foregroundStyle(palette.fgPrimary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(
                ZStack {
                    Capsule().fill(palette.bgSurface)
                    Capsule().fill(item.tint.opacity(palette.isHighContrast ? 0.22 : 0.12))
                }
            )
            .overlay(
                Capsule().strokeBorder(
                    palette.isHighContrast ? palette.borderControl : item.tint.opacity(0.35),
                    lineWidth: palette.isHighContrast ? 1.5 : 1
                )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.isPolarSwapChip ? "Swap polar and rectangular display, \(item.label)" : item.label)
        .draggable(item.copyValue)
        .contextMenu {
            if item.isPolarSwapChip {
                Button {
                    haptics.selectionChanged()
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                        isPolarSwapped.toggle()
                    }
                } label: {
                    Label(isPolarSwapped ? "Show Rectangular Primary" : "Show Polar Primary", systemImage: "arrow.left.arrow.right")
                }
            }
            Button {
                haptics.evalSuccess()
                store.copyText(item.copyValue, label: "Copied \(item.copyValue)")
            } label: {
                Label("Copy \(item.copyValue)", systemImage: "doc.on.doc")
            }
            Button {
                haptics.utilityTap()
                insertValueIntoInput(item.copyValue)
            } label: {
                Label("Insert into Input", systemImage: "plus.circle")
            }
        }
    }

    private func isRadixLiteral(_ value: String) -> Bool {
        let lower = value.lowercased()
        let unsigned = lower.hasPrefix("-") || lower.hasPrefix("+")
            ? String(lower.dropFirst())
            : lower
        return unsigned.hasPrefix("0x") || unsigned.hasPrefix("0b") || unsigned.hasPrefix("0o")
    }

    private static func parseIntegerMagnitude(from res: ScalkEvalResult) -> (isNegative: Bool, magnitude: UInt64)? {
        // Never emit raw programmer base chips for unit-bearing quantities (e.g. `100 fpm`)
        guard res.typeName != "quantity" else { return nil }

        // 1. Parse pure decimal integer directly from `res.primary`
        let primaryTrimmed = res.primary.trimmingCharacters(in: .whitespacesAndNewlines)
        if !primaryTrimmed.isEmpty {
            let isNeg = primaryTrimmed.hasPrefix("-")
            let digits = isNeg ? String(primaryTrimmed.dropFirst()) : primaryTrimmed
            if !digits.isEmpty, digits.allSatisfy(\.isASCII), let mag = UInt64(digits, radix: 10) {
                return (isNeg, mag)
            }
        }

        // 2. Fallback: parse pure hex literal from `res.secondary`
        if let secondary = res.secondary {
            let cleaned = stripChipPrefix(secondary).lowercased()
            let isNeg = cleaned.hasPrefix("-")
            let body = isNeg ? String(cleaned.dropFirst()) : cleaned
            if body.hasPrefix("0x"), let mag = UInt64(body.dropFirst(2), radix: 16) {
                return (isNeg, mag)
            }
        }

        return nil
    }

    private func formatSecondaryChip(_ raw: String, isExact: Bool) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("≈") || trimmed.hasPrefix("=") || trimmed.hasPrefix("~") {
            return trimmed
        }
        return (isExact ? "= " : "≈ ") + trimmed
    }

    private static func stripChipPrefix(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["≈ ", "= ", "~ "] {
            if s.hasPrefix(prefix) {
                s = String(s.dropFirst(prefix.count))
                break
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func stripChipPrefix(_ raw: String) -> String {
        Self.stripChipPrefix(raw)
    }
}

// MARK: - Inline Horizontal Scrub Track

private struct InlineScrubTrack: View {
    let palette: ScalkPalette
    let label: String
    let onStart: () -> Void
    let onStepDelta: (Int) -> Void
    let onEnd: () -> Void

    @State private var isDragging = false

    var body: some View {
        ZStack {
            Capsule()
                .fill(palette.bgSurface)
                .overlay(
                    Capsule().strokeBorder(
                        isDragging ? palette.accent : palette.borderSubtle,
                        lineWidth: isDragging ? 1.5 : 1
                    )
                )

            HStack(spacing: 6) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(palette.fgMuted.opacity(0.6))
                Text(label)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(isDragging ? palette.accent : palette.fgPrimary)
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(palette.fgMuted.opacity(0.6))
            }
            .padding(.horizontal, 10)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 28)
        .contentShape(Capsule())
        .gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { value in
                    if !isDragging {
                        isDragging = true
                        onStart()
                    }
                    let stepDelta = Int((value.translation.width / 12.0).rounded())
                    onStepDelta(stepDelta)
                }
                .onEnded { _ in
                    isDragging = false
                    onEnd()
                }
        )
        .accessibilityLabel("Drag left or right to scrub value \(label)")
    }
}

// MARK: - Scrubbable Number Parser

private struct ScrubTarget: Sendable, Equatable {
    let prefix: String
    let numberString: String
    let suffix: String
    let value: Double
    let decimalPlaces: Int
    let isAssignment: Bool

    var baseStep: Double {
        if decimalPlaces == 0 {
            let mag = abs(value)
            if mag >= 10_000 { return 100.0 }
            if mag >= 1_000 { return 10.0 }
            return 1.0
        }
        return pow(10.0, -Double(min(decimalPlaces, 6)))
    }

    func format(_ nextValue: Double, scale: Double) -> String {
        let extraPlaces = scale < 0.5 ? 1 : 0
        let places = min(6, decimalPlaces + extraPlaces)
        let cleaned = abs(nextValue) < 1e-12 ? 0.0 : nextValue
        if places == 0 {
            return String(Int64(cleaned.rounded()))
        }
        return String(format: "%.\(places)f", cleaned)
    }

    /// Detects a scrubbable numeric assignment (`rate = 0.0725`, `(define x 10)`)
    /// or primary numeric operand (`cv 100 fpm m/s`, `* 5 6`).
    static func detect(in expression: String) -> ScrubTarget? {
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // 1. Infix variable assignment: `name = <number>` (exclude function definitions `f(x) = ...`)
        if let eqIdx = expression.firstIndex(of: "="), !trimmed.hasPrefix("(") {
            let lhs = expression[..<eqIdx].trimmingCharacters(in: .whitespaces)
            if !lhs.isEmpty,
               !lhs.contains("("),
               !lhs.contains(" "),
               let first = lhs.first,
               first.isLetter || first == "_" {
                let rhsStart = expression.index(after: eqIdx)
                if let match = findFirstNumericLiteral(in: expression, startingAt: rhsStart) {
                    return ScrubTarget(
                        prefix: match.prefix,
                        numberString: match.numberString,
                        suffix: match.suffix,
                        value: match.value,
                        decimalPlaces: match.decimalPlaces,
                        isAssignment: true
                    )
                }
            }
        }

        // 2. Lisp variable assignment: `(define x 10)` or `(setq x 10)`
        if trimmed.hasPrefix("(define ") || trimmed.hasPrefix("(setq ") || trimmed.hasPrefix("(set! ") {
            if let match = findFirstNumericLiteral(in: expression, startingAt: expression.startIndex) {
                return ScrubTarget(
                    prefix: match.prefix,
                    numberString: match.numberString,
                    suffix: match.suffix,
                    value: match.value,
                    decimalPlaces: match.decimalPlaces,
                    isAssignment: true
                )
            }
        }

        // 3. General expression with a primary numeric operand (e.g. `cv 100 fpm m/s`, `* 5 6`)
        if let match = findFirstNumericLiteral(in: expression, startingAt: expression.startIndex) {
            return ScrubTarget(
                prefix: match.prefix,
                numberString: match.numberString,
                suffix: match.suffix,
                value: match.value,
                decimalPlaces: match.decimalPlaces,
                isAssignment: false
            )
        }

        return nil
    }

    private struct LiteralMatch {
        let prefix: String
        let numberString: String
        let suffix: String
        let value: Double
        let decimalPlaces: Int
    }

    private static func findFirstNumericLiteral(
        in text: String,
        startingAt startBound: String.Index
    ) -> LiteralMatch? {
        var idx = startBound
        let end = text.endIndex

        while idx < end {
            let ch = text[idx]
            // Stop at inline comments
            if ch == ";" || ch == "#" {
                return nil
            }
            if ch == "/" {
                let next = text.index(after: idx)
                if next < end && text[next] == "/" {
                    return nil
                }
            }

            let isSignBeforeDigit: Bool = {
                guard ch == "-" || ch == "+" else { return false }
                let next = text.index(after: idx)
                guard next < end, text[next].isNumber else { return false }
                if idx == text.startIndex { return true }
                let prev = text[text.index(before: idx)]
                return prev.isWhitespace || prev == "(" || prev == "[" || prev == "=" || prev == ","
            }()

            let isLeadingDigit: Bool = {
                guard ch.isNumber else { return false }
                if idx == text.startIndex { return true }
                let prev = text[text.index(before: idx)]
                return prev.isWhitespace || prev == "(" || prev == "[" || prev == "=" || prev == "," || prev == "*" || prev == "+" || prev == "-" || prev == "/" || prev == "^"
            }()

            if isSignBeforeDigit || isLeadingDigit {
                let numStart = idx
                var cur = text.index(after: idx)
                var sawDot = false
                var isRadixOrSci = false

                while cur < end {
                    let c = text[cur]
                    if c.isNumber {
                        cur = text.index(after: cur)
                    } else if c == "." && !sawDot {
                        let afterDot = text.index(after: cur)
                        if afterDot < end && text[afterDot].isNumber {
                            sawDot = true
                            cur = afterDot
                        } else {
                            break
                        }
                    } else if c == "x" || c == "X" || c == "b" || c == "B" || c == "o" || c == "O" || c == "e" || c == "E" {
                        isRadixOrSci = true
                        break
                    } else {
                        break
                    }
                }

                if !isRadixOrSci {
                    let raw = String(text[numStart..<cur])
                    if let parsed = Double(raw), parsed.isFinite {
                        let decimals: Int
                        if let dot = raw.firstIndex(of: ".") {
                            decimals = raw.distance(from: raw.index(after: dot), to: raw.endIndex)
                        } else {
                            decimals = 0
                        }
                        return LiteralMatch(
                            prefix: String(text[..<numStart]),
                            numberString: raw,
                            suffix: String(text[cur...]),
                            value: parsed,
                            decimalPlaces: decimals
                        )
                    }
                }
                idx = cur
                continue
            }

            idx = text.index(after: idx)
        }
        return nil
    }
}

/// Isolated GPU-composited blinking caret so cursor animation never triggers parent view re-renders
/// or global `withAnimation` transactions while sheets are presented.
private struct BlinkingCaretView: View {
    let color: Color
    let height: CGFloat
    var isSolid: Bool = false

    @State private var isDimmed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        RoundedRectangle(cornerRadius: 1.5)
            .fill(color)
            .frame(width: 2.5, height: height)
            .opacity((reduceMotion || isSolid) ? 1.0 : (isDimmed ? 0.2 : 1.0))
            .onAppear {
                guard !reduceMotion else { return }
                isDimmed = true
            }
            .animation(
                (reduceMotion || isSolid) ? nil : .easeInOut(duration: 0.55).repeatForever(autoreverses: true),
                value: isDimmed
            )
            .accessibilityHidden(true)
    }
}

private extension View {
    /// Coordinates native SwiftUI `.swipeActions` inside the tape `ScrollView` on iOS 27+
    /// (mutual exclusion + scroll/tap dismissal), falling back cleanly on iOS 26.
    @ViewBuilder
    func scalkSwipeActionsContainer() -> some View {
        if #available(iOS 27, *) {
            self.swipeActionsContainer()
        } else {
            self
        }
    }
}
