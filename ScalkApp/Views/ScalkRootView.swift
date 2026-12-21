// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

import SwiftUI
import UniformTypeIdentifiers

/// Universal 2027 iOS 26 / iPadOS 26 Root View adapting seamlessly across:
/// - iPhone Portrait: Top 42% Live Scratchpad Tape + Bottom 58% Liquid Glass Prefix Keypad
/// - iPhone Landscape: Side-by-side Scratchpad Tape + Scientific/Main Prefix Keypad
/// - iPadOS Regular Width (Full Screen / Stage Manager / 2/3 Split View): Collapsible Notebook
///   Sidebar + Scratchpad Tape + Tactile Prefix Keypad with Scientific Prefix Column
/// - iPadOS 1/3 Split View & Slide Over: Automatically collapses cleanly to Compact portrait layout.
public struct ScalkRootView: View {
    @Bindable var store: ScalkSessionStore
    @Bindable var preferences: AppPreferences
    let haptics: HapticsEngine

    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.colorSchemeContrast) private var systemColorSchemeContrast
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var showConverterSheet = false
    @State private var converterPrefillValue: String? = nil
    @State private var converterPrefillUnit: String? = nil
    @State private var showFunctionsSheet = false
    @State private var showAppearanceSheet = false
    @State private var showNotebooksSheet = false
    @State private var showHelpSheet = false
    @State private var showAboutSheet = false
    @State private var showIPadSidebar = false
    @State private var commandContext: ScalkSceneCommandContext

    // File Import / Export state
    @State private var showFileImporter = false
    @State private var showFileExporter = false
    @State private var exportDocument: ScalkExportDocument?
    @State private var exportFormat: ScalkExportFormat = .scalk
    @State private var exportFilename: String = "Scratchpad.scalk"
    @State private var ioErrorMessage: String?

    public init(
        store: ScalkSessionStore,
        preferences: AppPreferences,
        haptics: HapticsEngine
    ) {
        self._store = Bindable(wrappedValue: store)
        self._preferences = Bindable(wrappedValue: preferences)
        self.haptics = haptics
        self._commandContext = State(
            initialValue: ScalkSceneCommandContext(store: store, haptics: haptics)
        )
    }

    private var palette: ScalkPalette {
        preferences.resolvedPalette(
            colorScheme: systemColorScheme,
            contrast: systemColorSchemeContrast
        )
    }

    public var body: some View {
        withModalPresentations(
            withLifecycleObservers(rootCanvas)
        )
        .environment(\.scalkGlassFinish, preferences.glassFinish)
        .focusedSceneValue(\.scalkCommandContext, commandContext)
    }

    private var rootCanvas: some View {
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
            }
            .animation(.easeInOut(duration: 0.22), value: preferences.theme)
            .animation(.easeInOut(duration: 0.22), value: preferences.pureBlackOLED)
            .animation(.easeInOut(duration: 0.22), value: preferences.outputAccent)
            .animation(.easeInOut(duration: 0.22), value: preferences.customOutputHex)
        }
        .focusable(!store.isScratchpadMode && !hasActiveSheet)
        .focusEffectDisabled()
        .onKeyPress(phases: .down) { press in
            handleHardwareKeyPress(press)
        }
        .preferredColorScheme(preferences.theme.preferredColorScheme)
        .tint(palette.accent)
    }

    private var widgetSyncSignature: String {
        [
            preferences.theme.rawValue,
            preferences.pureBlackOLED ? "1" : "0",
            preferences.thousandsSeparator.rawValue,
            preferences.outputAccent.rawValue,
            preferences.customOutputHex,
            preferences.exactMode ? "1" : "0",
            preferences.angleDeg ? "1" : "0",
            preferences.showDecimalPreview ? "1" : "0",
            preferences.showHexPreview ? "1" : "0",
            preferences.showOctalPreview ? "1" : "0",
            preferences.showBinaryPreview ? "1" : "0",
        ].joined(separator: "|")
    }

    private func withLifecycleObservers<Content: View>(_ content: Content) -> some View {
        content
            .onAppear {
                haptics.prepare()
                store.applyPreferences(preferences)
                store.applyCachedFXRates(preferences: preferences)
                store.applyPersonalLibrary(preferences.personalLibraryText, preferences: preferences)
                AppIconManager.syncIfNeeded(theme: preferences.theme, matchIconToTheme: preferences.matchIconToTheme)
                store.syncWidgetAndLiveActivity(preferences: preferences, palette: palette)
                Task {
                    await CurrencyFXService.refreshIfStale(preferences: preferences, store: store)
                }
            }
            .onChange(of: preferences.theme) { _, newTheme in
                if preferences.matchIconToTheme {
                    preferences.appIcon = ScalkAppIconID.matching(theme: newTheme)
                }
                AppIconManager.syncIfNeeded(theme: newTheme, matchIconToTheme: preferences.matchIconToTheme)
            }
            .onChange(of: preferences.matchIconToTheme) { _, enabled in
                if enabled {
                    preferences.appIcon = ScalkAppIconID.matching(theme: preferences.theme)
                    AppIconManager.syncIfNeeded(theme: preferences.theme, matchIconToTheme: true)
                }
            }
            .onChange(of: widgetSyncSignature) { _, _ in
                store.syncWidgetAndLiveActivity(preferences: preferences, palette: palette)
            }
            .onChange(of: commandContext.openConverterTrigger) { _, _ in
                presentSheetFromMenu(.converter)
            }
            .onChange(of: commandContext.openFunctionsTrigger) { _, _ in
                presentSheetFromMenu(.functions)
            }
            .onChange(of: commandContext.openAppearanceTrigger) { _, _ in
                presentSheetFromMenu(.appearance)
            }
    }

    private func withModalPresentations<Content: View>(_ content: Content) -> some View {
        let isRegularWidthSheet = horizontalSizeClass == .regular
        return withFileOperations(
            content
                .sheet(isPresented: $showConverterSheet, onDismiss: {
                    converterPrefillValue = nil
                    converterPrefillUnit = nil
                }) {
                    UnitConverterSheet(
                        store: store,
                        preferences: preferences,
                        haptics: haptics,
                        palette: palette,
                        initialValue: converterPrefillValue,
                        initialUnit: converterPrefillUnit
                    )
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
                    .presentationCornerRadius(28)
                    .presentationBackground(palette.bgCanvas)
                    .scalkTrailingSheet(enabled: isRegularWidthSheet)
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
                    .presentationCornerRadius(28)
                    .presentationBackground(palette.bgCanvas)
                    .scalkTrailingSheet(enabled: isRegularWidthSheet)
                }
                .sheet(isPresented: $showAppearanceSheet) {
                    AppearanceSheet(
                        store: store,
                        preferences: preferences,
                        haptics: haptics,
                        palette: palette,
                        onImportFile: { triggerImportSafely() },
                        onExportFormat: { format in triggerExportSafely(format: format) }
                    )
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
                    .presentationCornerRadius(28)
                    .presentationBackground(palette.bgCanvas)
                    .scalkTrailingSheet(enabled: isRegularWidthSheet)
                }
                .sheet(isPresented: $showNotebooksSheet) {
                    NotebookSidebarView(
                        store: store,
                        preferences: preferences,
                        haptics: haptics,
                        palette: palette,
                        isSheetPresentation: true,
                        onImportFile: { showFileImporter = true },
                        onExportFormat: triggerExport(format:)
                    )
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                    .presentationCornerRadius(28)
                    .presentationBackground(palette.bgCanvas)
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
                    .presentationCornerRadius(28)
                    .presentationBackground(palette.bgCanvas)
                }
                .sheet(isPresented: $showAboutSheet) {
                    AboutSheet(
                        preferences: preferences,
                        haptics: haptics,
                        palette: palette
                    )
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
                    .presentationCornerRadius(28)
                    .presentationBackground(palette.bgCanvas)
                }
        )
    }

    private func withFileOperations<Content: View>(_ content: Content) -> some View {
        content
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
                item: exportDocument,
                contentTypes: [exportFormat.contentType],
                defaultFilename: exportFilename
            ) { result in
                exportDocument = nil
                switch result {
                case .success:
                    haptics.evalSuccess()
                    let name = exportFilename
                    store.showStatus("Exported \(name)")
                case .failure(let error):
                    haptics.evalError()
                    ioErrorMessage = error.localizedDescription
                }
            } onCancellation: {
                exportDocument = nil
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
                    onOpenConverter: { openConverter() },
                    onOpenFunctions: { showFunctionsSheet = true },
                    onToggleScratchpad: {
                        withAnimation(.spring(duration: 0.28)) {
                            store.isScratchpadMode.toggle()
                        }
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { keypadAmbientBackdrop }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    // MARK: - iPhone Landscape (Side-by-Side Tape + Floating Liquid Glass Scientific Deck)

    private func iPhoneLandscapeLayout(size: CGSize) -> some View {
        HStack(spacing: 0) {
            tapeView(showSidebarToggle: false)
                .frame(
                    width: store.isScratchpadMode ? size.width : max(240, size.width * 0.43),
                    height: size.height
                )

            if !store.isScratchpadMode {
                let deckShape = RoundedRectangle(cornerRadius: 24, style: .continuous)

                PrefixKeypadView(
                    store: store,
                    preferences: preferences,
                    haptics: haptics,
                    palette: palette,
                    showScientificColumn: true,
                    onOpenConverter: { openConverter() },
                    onOpenFunctions: { showFunctionsSheet = true },
                    onToggleScratchpad: {
                        withAnimation(.spring(duration: 0.28)) {
                            store.isScratchpadMode.toggle()
                        }
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.top, 6)
                .padding(.bottom, 4)
                .background {
                    deckShape
                        .fill(palette.bgSurface.opacity(palette.isDark ? 0.68 : 0.84))
                        .overlay { keypadAmbientBackdrop.clipShape(deckShape) }
                }
                .overlay {
                    deckShape
                        .strokeBorder(
                            palette.isHighContrast ? palette.borderControl : palette.borderSubtle,
                            lineWidth: palette.isHighContrast ? 1.25 : 0.75
                        )
                        .allowsHitTesting(false)
                }
                .shadow(
                    color: palette.isHighContrast ? Color.clear : Color.black.opacity(palette.isDark ? 0.26 : 0.08),
                    radius: 18,
                    x: 0,
                    y: 6
                )
                .padding(.vertical, 8)
                .padding(.trailing, 10)
                .padding(.leading, 6)
                .transition(.move(edge: .trailing).combined(with: .opacity))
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
                    onImportFile: { showFileImporter = true },
                    onExportFormat: triggerExport(format:)
                )
                .frame(width: min(260, size.width * 0.28))
                .transition(.move(edge: .leading).combined(with: .opacity))

                Divider().overlay(palette.borderSubtle)
            }

            ZStack {
                palette.bgCanvas
                tapeView(showSidebarToggle: true)
                    .frame(maxWidth: 720, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !store.isScratchpadMode {
                let deckShape = RoundedRectangle(cornerRadius: 28, style: .continuous)
                let deckWidth = size.width >= 900 ? min(500, size.width * 0.45) : min(360, size.width * 0.44)

                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    PrefixKeypadView(
                        store: store,
                        preferences: preferences,
                        haptics: haptics,
                        palette: palette,
                        showScientificColumn: size.width >= 900,
                        onOpenConverter: { openConverter() },
                        onOpenFunctions: { showFunctionsSheet = true },
                        onToggleScratchpad: {
                            withAnimation(.spring(duration: 0.28)) {
                                store.isScratchpadMode.toggle()
                            }
                        }
                    )
                    .frame(maxHeight: 520)
                    .padding(.top, 8)
                    .padding(.bottom, 6)
                    .background {
                        deckShape
                            .fill(palette.bgSurface.opacity(palette.isDark ? 0.68 : 0.84))
                            .overlay { keypadAmbientBackdrop.clipShape(deckShape) }
                    }
                    .overlay {
                        deckShape
                            .strokeBorder(
                                palette.isHighContrast ? palette.borderControl : palette.borderSubtle,
                                lineWidth: palette.isHighContrast ? 1.25 : 0.75
                            )
                            .allowsHitTesting(false)
                    }
                    .shadow(
                        color: palette.isHighContrast ? Color.clear : Color.black.opacity(palette.isDark ? 0.28 : 0.08),
                        radius: 22,
                        x: 0,
                        y: 8
                    )
                }
                .frame(width: deckWidth)
                .padding(.vertical, 16)
                .padding(.trailing, 16)
                .padding(.leading, 8)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
    }

    @ViewBuilder
    private var keypadAmbientBackdrop: some View {
        if !reduceTransparency && !palette.isHighContrast {
            RadialGradient(
                colors: [
                    palette.accent.opacity(palette.isDark ? 0.15 : 0.08),
                    palette.tokKeyword.opacity(palette.isDark ? 0.06 : 0.03),
                    Color.clear,
                ],
                center: .bottom,
                startRadius: 16,
                endRadius: 340
            )
            .ignoresSafeArea(edges: .bottom)
            .allowsHitTesting(false)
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
                if showSidebarToggle {
                    withAnimation(.spring(duration: 0.26)) {
                        showIPadSidebar.toggle()
                    }
                } else {
                    showNotebooksSheet = true
                }
            },
            onOpenHelp: { showHelpSheet = true },
            onOpenAbout: { showAboutSheet = true },
            onOpenConverter: { openConverter() },
            onOpenConverterWith: { value, unit in
                openConverter(value: value, unit: unit)
            },
            onImportFile: { showFileImporter = true },
            onExportFormat: triggerExport(format:)
        )
    }

    private var hasActiveSheet: Bool {
        showConverterSheet
            || showFunctionsSheet
            || showAppearanceSheet
            || showNotebooksSheet
            || showHelpSheet
            || showAboutSheet
            || showFileImporter
            || showFileExporter
    }

    private func handleHardwareKeyPress(_ press: KeyPress) -> KeyPress.Result {
        guard !store.isScratchpadMode, !hasActiveSheet else { return .ignored }
        guard press.modifiers.intersection([.command, .control, .option]).isEmpty else {
            return .ignored
        }

        if press.key == .return {
            store.triggerHardwareKeyEcho("=")
            if let res = store.evaluateCurrentInput() {
                if res.ok {
                    haptics.equalsTap()
                } else {
                    haptics.evalError()
                }
            } else {
                haptics.utilityTap()
            }
            return .handled
        }

        if press.key == .space {
            store.triggerHardwareKeyEcho(" ")
            haptics.digitTap()
            store.insertSpace()
            return .handled
        }

        if press.key == .delete {
            store.triggerHardwareKeyEcho("⌫")
            haptics.utilityTap()
            store.backspace()
            return .handled
        }

        if press.key == .escape {
            store.triggerHardwareKeyEcho("AC")
            haptics.utilityTap()
            store.clearInput()
            return .handled
        }

        if press.key == .leftArrow {
            _ = store.moveCursor(by: -1)
            return .handled
        }

        if press.key == .rightArrow {
            _ = store.moveCursor(by: 1)
            return .handled
        }

        let chars = press.characters
        guard chars.count == 1 else { return .ignored }

        switch chars {
        case "0", "1", "2", "3", "4", "5", "6", "7", "8", "9", ".":
            store.triggerHardwareKeyEcho(chars)
            haptics.digitTap()
            store.appendToken(chars)
            return .handled
        case "+", "-", "*", "/", "^":
            store.triggerHardwareKeyEcho(chars)
            haptics.operatorTap()
            store.appendOperator(chars)
            return .handled
        case "=":
            store.triggerHardwareKeyEcho("=")
            if let res = store.evaluateCurrentInput() {
                if res.ok {
                    haptics.equalsTap()
                } else {
                    haptics.evalError()
                }
            } else {
                haptics.utilityTap()
            }
            return .handled
        case "(", ")":
            store.triggerHardwareKeyEcho("()")
            haptics.utilityTap()
            store.appendToken(chars)
            return .handled
        default:
            return .ignored
        }
    }

    private enum MenuSheetTarget {
        case converter
        case functions
        case appearance
    }

    private func presentSheetFromMenu(_ target: MenuSheetTarget) {
        let alreadyPresented: Bool
        switch target {
        case .converter: alreadyPresented = showConverterSheet
        case .functions: alreadyPresented = showFunctionsSheet
        case .appearance: alreadyPresented = showAppearanceSheet
        }
        guard !alreadyPresented else { return }

        let anyOtherPresented = showConverterSheet
            || showFunctionsSheet
            || showAppearanceSheet
            || showNotebooksSheet
            || showHelpSheet
            || showAboutSheet

        if anyOtherPresented {
            showConverterSheet = false
            showFunctionsSheet = false
            showAppearanceSheet = false
            showNotebooksSheet = false
            showHelpSheet = false
            showAboutSheet = false
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                switch target {
                case .converter: openConverter()
                case .functions: showFunctionsSheet = true
                case .appearance: showAppearanceSheet = true
                }
            }
        } else {
            switch target {
            case .converter: openConverter()
            case .functions: showFunctionsSheet = true
            case .appearance: showAppearanceSheet = true
            }
        }
    }

    private func openConverter(value: String? = nil, unit: String? = nil) {
        converterPrefillValue = value
        converterPrefillUnit = unit
        showConverterSheet = true
    }

    private func triggerExport(format: ScalkExportFormat) {
        exportFormat = format
        exportDocument = store.exportDocument(format: format)
        let title = store.activeNotebook.title
        exportFilename = format.suggestedFilename(notebookTitle: title)
        showFileExporter = true
    }

    private func triggerImportSafely() {
        if showAppearanceSheet {
            showAppearanceSheet = false
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                showFileImporter = true
            }
        } else {
            showFileImporter = true
        }
    }

    private func triggerExportSafely(format: ScalkExportFormat) {
        if showAppearanceSheet {
            showAppearanceSheet = false
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                triggerExport(format: format)
            }
        } else {
            triggerExport(format: format)
        }
    }
}
