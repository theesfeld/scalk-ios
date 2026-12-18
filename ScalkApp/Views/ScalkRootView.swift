// SPDX-License-Identifier: GPL-3.0-or-later
// 🄯 COPYLEFT 2027 william@theesfeld.net — scalk for iOS & iPadOS

import SwiftUI
import UniformTypeIdentifiers

/// Universal 2027 iOS 26 / iPadOS 26 Root View adapting seamlessly across:
/// - iPhone Portrait: Top 42% Live Scratchpad Tape + Bottom 58% Liquid Glass Prefix Keypad
/// - iPhone Landscape: Side-by-side Scratchpad Tape + Scientific/Main Prefix Keypad
/// - iPadOS Regular Width (Full Screen / Stage Manager / 2/3 Split View): Collapsible Notebook
///   Sidebar + Scratchpad Tape + Tactile Prefix Keypad with Scientific Prefix Column
/// - iPadOS 1/3 Split View & Slide Over: Automatically collapses cleanly to Compact portrait layout
/// - Full Hardware Keyboard Emacs Parity (`Ctrl+J`, `Cmd+Return`, `Cmd+Shift+Return`, `Cmd+,`,
///   `Cmd+/`, `Option+;`, `Cmd+O`, `Cmd+S`, `Cmd+K`, `Cmd+?`).
public struct ScalkRootView: View {
    @Bindable var store: ScalkSessionStore
    @Bindable var preferences: AppPreferences
    let haptics: HapticsEngine

    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.colorSchemeContrast) private var systemColorSchemeContrast
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var showConverterSheet = false
    @State private var showFunctionsSheet = false
    @State private var showAppearanceSheet = false
    @State private var showNotebooksSheet = false
    @State private var showHelpSheet = false
    @State private var showIPadSidebar = false

    // File Import / Export state
    @State private var showFileImporter = false
    @State private var showFileExporter = false
    @State private var exportDocument: ScalkExportDocument?
    @State private var exportFormat: ScalkExportFormat = .scalk
    @State private var exportFilename: String = "Scratchpad.scalk"
    @State private var ioErrorMessage: String?
    @State private var exportToast: String?

    public init(
        store: ScalkSessionStore,
        preferences: AppPreferences,
        haptics: HapticsEngine
    ) {
        self._store = Bindable(wrappedValue: store)
        self._preferences = Bindable(wrappedValue: preferences)
        self.haptics = haptics
    }

    private var palette: ScalkPalette {
        preferences.resolvedPalette(
            colorScheme: systemColorScheme,
            contrast: systemColorSchemeContrast
        )
    }

    public var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            let isRegularWidth = horizontalSizeClass == .regular && geo.size.width >= 680

            ZStack {
                palette.bgCanvas
                    .ignoresSafeArea()

                if isRegularWidth {
                    iPadAdaptiveLayout(size: geo.size)
                } else if isLandscape {
                    iPhoneLandscapeLayout(size: geo.size)
                } else {
                    iPhonePortraitLayout(size: geo.size)
                }

                // Hardware Keyboard Emacs Parity shortcuts (invisible zero-layout command layer)
                hardwareKeyboardShortcuts

                if let toast = exportToast {
                    VStack {
                        Spacer()
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(palette.ok)
                            Text(toast)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.fgPrimary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .scalkGlassPill(palette: palette, tint: palette.ok.opacity(0.22), isActive: false, interactive: false)
                        .padding(.bottom, 22)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .allowsHitTesting(false)
                }
            }
        }
        .preferredColorScheme(preferences.theme.preferredColorScheme)
        .tint(palette.accent)
        .onAppear {
            haptics.prepare()
            store.applyPreferences(preferences)
            store.syncWidgetAndLiveActivity(preferences: preferences, palette: palette)
        }
        .onChange(of: preferences.theme) { _, _ in
            store.syncWidgetAndLiveActivity(preferences: preferences, palette: palette)
        }
        .onChange(of: preferences.outputAccent) { _, _ in
            store.syncWidgetAndLiveActivity(preferences: preferences, palette: palette)
        }
        .onChange(of: preferences.customOutputHex) { _, _ in
            store.syncWidgetAndLiveActivity(preferences: preferences, palette: palette)
        }
        .onChange(of: store.lastResult) { _, _ in
            store.syncWidgetAndLiveActivity(preferences: preferences, palette: palette)
        }
        // MARK: Sheets
        .sheet(isPresented: $showConverterSheet) {
            UnitConverterSheet(
                store: store,
                preferences: preferences,
                haptics: haptics,
                palette: palette
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showFunctionsSheet) {
            FunctionDrawerSheet(
                store: store,
                preferences: preferences,
                haptics: haptics,
                palette: palette
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showAppearanceSheet) {
            AppearanceSheet(
                store: store,
                preferences: preferences,
                haptics: haptics,
                palette: palette,
                onImportFile: { showFileImporter = true },
                onExportFormat: triggerExport(format:)
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showNotebooksSheet) {
            NotebookSidebarView(
                store: store,
                preferences: preferences,
                haptics: haptics,
                palette: palette,
                isSheetPresentation: true,
                onImportFile: { showFileImporter = true }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showHelpSheet) {
            HelpReferenceSheet(
                store: store,
                preferences: preferences,
                haptics: haptics,
                palette: palette
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        // MARK: File Import & Export (.scalk, .md, .json, .csv)
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.scalkNotebook, .scalkMarkdown, .plainText, .utf8PlainText, .text],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                do {
                    try store.importNotebook(from: url)
                    haptics.evalSuccess()
                } catch {
                    haptics.evalError()
                    ioErrorMessage = error.localizedDescription
                }
            case .failure(let error):
                haptics.evalError()
                ioErrorMessage = error.localizedDescription
            }
        }
        .fileExporter(
            isPresented: $showFileExporter,
            document: exportDocument,
            contentType: exportFormat.contentType,
            defaultFilename: exportFilename
        ) { result in
            switch result {
            case .success:
                haptics.evalSuccess()
                let name = exportFilename
                withAnimation(.easeOut(duration: 0.2)) {
                    exportToast = "Exported \(name)"
                }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(1800))
                    withAnimation(.easeIn(duration: 0.2)) {
                        if exportToast == "Exported \(name)" {
                            exportToast = nil
                        }
                    }
                }
            case .failure(let error):
                haptics.evalError()
                ioErrorMessage = error.localizedDescription
            }
        }
        .alert(
            "File Operation Error",
            isPresented: Binding(
                get: { ioErrorMessage != nil },
                set: { if !$0 { ioErrorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { ioErrorMessage = nil }
        } message: {
            Text(ioErrorMessage ?? "")
        }
    }

    // MARK: - iPhone Portrait (Top 42% Scratchpad Tape + Bottom 58% Liquid Glass Keypad)

    private func iPhonePortraitLayout(size: CGSize) -> some View {
        VStack(spacing: 0) {
            tapeView(showSidebarToggle: false)
                .frame(maxWidth: .infinity, maxHeight: store.isScratchpadMode ? .infinity : size.height * 0.43)

            if !store.isScratchpadMode {
                PrefixKeypadView(
                    store: store,
                    preferences: preferences,
                    haptics: haptics,
                    palette: palette,
                    showScientificColumn: false,
                    onOpenConverter: { showConverterSheet = true },
                    onOpenFunctions: { showFunctionsSheet = true },
                    onToggleScratchpad: {
                        withAnimation(.spring(duration: 0.28)) {
                            store.isScratchpadMode.toggle()
                        }
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    // MARK: - iPhone Landscape (Side-by-Side Tape + Scientific Prefix Keypad)

    private func iPhoneLandscapeLayout(size: CGSize) -> some View {
        HStack(spacing: 0) {
            tapeView(showSidebarToggle: false)
                .frame(
                    width: store.isScratchpadMode ? size.width : max(240, size.width * 0.44),
                    height: size.height
                )

            if !store.isScratchpadMode {
                Divider().overlay(palette.borderSubtle)

                PrefixKeypadView(
                    store: store,
                    preferences: preferences,
                    haptics: haptics,
                    palette: palette,
                    showScientificColumn: true,
                    onOpenConverter: { showConverterSheet = true },
                    onOpenFunctions: { showFunctionsSheet = true },
                    onToggleScratchpad: {
                        withAnimation(.spring(duration: 0.28)) {
                            store.isScratchpadMode.toggle()
                        }
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.top, 6)
            }
        }
    }

    // MARK: - iPadOS Regular Width (Collapsible Notebook Sidebar + Tape + Scientific Keypad)

    private func iPadAdaptiveLayout(size: CGSize) -> some View {
        HStack(spacing: 0) {
            if showIPadSidebar {
                NotebookSidebarView(
                    store: store,
                    preferences: preferences,
                    haptics: haptics,
                    palette: palette,
                    isSheetPresentation: false,
                    onImportFile: { showFileImporter = true }
                )
                .frame(width: min(260, size.width * 0.28))
                .transition(.move(edge: .leading).combined(with: .opacity))

                Divider().overlay(palette.borderSubtle)
            }

            tapeView(showSidebarToggle: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !store.isScratchpadMode {
                Divider().overlay(palette.borderSubtle)

                PrefixKeypadView(
                    store: store,
                    preferences: preferences,
                    haptics: haptics,
                    palette: palette,
                    showScientificColumn: size.width >= 900,
                    onOpenConverter: { showConverterSheet = true },
                    onOpenFunctions: { showFunctionsSheet = true },
                    onToggleScratchpad: {
                        withAnimation(.spring(duration: 0.28)) {
                            store.isScratchpadMode.toggle()
                        }
                    }
                )
                .frame(width: size.width >= 900 ? min(500, size.width * 0.46) : min(360, size.width * 0.44))
                .padding(.vertical, 12)
                .background(palette.bgChrome.opacity(0.45))
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
    }

    private func tapeView(showSidebarToggle: Bool) -> some View {
        ScratchpadTapeView(
            store: store,
            preferences: preferences,
            haptics: haptics,
            palette: palette,
            showSidebarToggle: showSidebarToggle,
            onToggleSidebar: {
                withAnimation(.spring(duration: 0.26)) {
                    showIPadSidebar.toggle()
                }
            },
            onOpenAppearance: { showAppearanceSheet = true },
            onOpenNotebooks: {
                if horizontalSizeClass == .regular {
                    withAnimation(.spring(duration: 0.26)) {
                        showIPadSidebar.toggle()
                    }
                } else {
                    showNotebooksSheet = true
                }
            },
            onOpenHelp: { showHelpSheet = true },
            onOpenConverter: { showConverterSheet = true },
            onImportFile: { showFileImporter = true },
            onExportFormat: triggerExport(format:)
        )
    }

    // MARK: - Hardware Keyboard Emacs Parity

    private var hardwareKeyboardShortcuts: some View {
        ZStack {
            // Ctrl+J: Emacs eval-print-last-sexp
            Button("Eval (Ctrl+J)") {
                runPrimaryEval()
            }
            .keyboardShortcut("j", modifiers: [.control])

            // Cmd+Return: Eval current line
            Button("Eval (Cmd+Return)") {
                runPrimaryEval()
            }
            .keyboardShortcut(.return, modifiers: [.command])

            // Cmd+Shift+Return: Eval All
            Button("Eval All") {
                haptics.equalsTap()
                store.evaluateBuffer()
            }
            .keyboardShortcut(.return, modifiers: [.command, .shift])

            // Cmd+,: Appearance & Settings
            Button("Appearance") {
                haptics.utilityTap()
                showAppearanceSheet = true
            }
            .keyboardShortcut(",", modifiers: [.command])

            // Cmd+/: Toggle Comment
            Button("Toggle Comment") {
                haptics.utilityTap()
                store.toggleCommentInBuffer()
            }
            .keyboardShortcut("/", modifiers: [.command])

            // Option+;: Emacs comment-dwim
            Button("Toggle Comment (Emacs)") {
                haptics.utilityTap()
                store.toggleCommentInBuffer()
            }
            .keyboardShortcut(";", modifiers: [.option])

            // Cmd+O: Import
            Button("Import") {
                haptics.utilityTap()
                showFileImporter = true
            }
            .keyboardShortcut("o", modifiers: [.command])

            // Cmd+S: Export (.scalk)
            Button("Export") {
                haptics.utilityTap()
                triggerExport(format: .scalk)
            }
            .keyboardShortcut("s", modifiers: [.command])

            // Cmd+K: Clear Tape
            Button("Clear") {
                haptics.destructiveTap()
                store.clearTape()
            }
            .keyboardShortcut("k", modifiers: [.command])

            // Cmd+?: Help Reference
            Button("Help") {
                haptics.utilityTap()
                showHelpSheet = true
            }
            .keyboardShortcut("?", modifiers: [.command])
        }
        .frame(width: 0, height: 0)
        .opacity(0.001)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func runPrimaryEval() {
        haptics.equalsTap()
        if store.isScratchpadMode {
            store.evaluateBuffer()
        } else {
            store.evaluateCurrentInput()
        }
        if store.lastError != nil {
            haptics.evalError()
        } else {
            haptics.evalSuccess()
        }
    }

    private func triggerExport(format: ScalkExportFormat) {
        exportFormat = format
        exportDocument = store.exportDocument(format: format)
        let title = store.activeNotebook.title
        exportFilename = format.suggestedFilename(notebookTitle: title)
        showFileExporter = true
    }
}
