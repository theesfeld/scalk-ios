// SPDX-License-Identifier: GPL-3.0-or-later
// 🄯 COPYLEFT 2027 william@theesfeld.net — scalk for iOS & iPadOS

import SwiftUI
import UniformTypeIdentifiers

/// Complete Appearance, Theme, Output Accent (with live WCAG badge), Typography, Engine & Haptics,
/// Long-Press Key Macros, and iCloud Drive Folder Sync sheet.
public struct AppearanceSheet: View {
    @Bindable var store: ScalkSessionStore
    @Bindable var preferences: AppPreferences
    let haptics: HapticsEngine
    let palette: ScalkPalette
    let onImportFile: (@MainActor () -> Void)?
    let onExportFormat: (@MainActor (ScalkExportFormat) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedField: FocusField?
    @State private var customHexDraft: String = ""
    @State private var showSyncFolderPicker = false
    @State private var syncErrorMessage: String?
    @State private var syncFeedback: SyncFeedback = .idle
    @State private var syncFeedbackTask: Task<Void, Never>?
    @State private var fxRefreshState: FXRefreshState = .idle
    @State private var fxRefreshTask: Task<Void, Never>?

    private enum FocusField: Hashable {
        case customHex
        case macro(String)
    }

    private enum SyncFeedback: Equatable {
        case idle
        case synced
        case failed
    }

    private enum FXRefreshState: Equatable {
        case idle
        case refreshing
        case updated
        case failed
    }

    public init(
        store: ScalkSessionStore,
        preferences: AppPreferences,
        haptics: HapticsEngine,
        palette: ScalkPalette,
        onImportFile: (@MainActor () -> Void)? = nil,
        onExportFormat: (@MainActor (ScalkExportFormat) -> Void)? = nil
    ) {
        self._store = Bindable(wrappedValue: store)
        self._preferences = Bindable(wrappedValue: preferences)
        self.haptics = haptics
        self.palette = palette
        self.onImportFile = onImportFile
        self.onExportFormat = onExportFormat
    }

    private struct MacroKeySpec: Identifiable, Sendable {
        let id: String
        let keyLabel: String
        let defaultSnippet: String
        let description: String
    }

    private static let macroSpecs: [MacroKeySpec] = [
        MacroKeySpec(id: "^", keyLabel: "^", defaultSnippet: "sqrt ", description: "Power key hold"),
        MacroKeySpec(id: "*", keyLabel: "×", defaultSnippet: "pi ", description: "Multiply key hold"),
        MacroKeySpec(id: "-", keyLabel: "−", defaultSnippet: "+- ", description: "Subtract key hold"),
        MacroKeySpec(id: "/", keyLabel: "÷", defaultSnippet: "mod ", description: "Divide key hold"),
        MacroKeySpec(id: "()", keyLabel: "( )", defaultSnippet: "[ ]", description: "Parens key hold"),
        MacroKeySpec(id: "0", keyLabel: "0", defaultSnippet: "10^", description: "Zero key hold"),
    ]

    private let themeColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
    ]

    private var hasAnyCustomMacro: Bool {
        Self.macroSpecs.contains { spec in
            if let value = preferences.macro(for: spec.id), !value.isEmpty {
                return true
            }
            return false
        }
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    livePreviewCard
                    themesSection
                    surfaceAndGlassSection
                    appIconSection
                    outputColorSection
                    typographySection
                    resultPreviewsSection
                    engineAndHapticsSection
                    currencyFXSection
                    longPressMacrosSection
                    iCloudSyncSection
                    aboutCopyleftFooter
                }
                .padding(16)
            }
            .background(palette.bgCanvas.ignoresSafeArea())
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Appearance & Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        focusedField = nil
                        dismiss()
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        focusedField = nil
                    }
                    .fontWeight(.semibold)
                }
            }
            .fileImporter(
                isPresented: $showSyncFolderPicker,
                allowedContentTypes: [.folder],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    do {
                        try store.linkSyncFolder(url: url)
                        haptics.evalSuccess()
                    } catch {
                        haptics.evalError()
                        syncErrorMessage = error.localizedDescription
                    }
                case .failure(let error):
                    haptics.evalError()
                    syncErrorMessage = error.localizedDescription
                }
            }
            .alert(
                "Folder Sync Error",
                isPresented: Binding(
                    get: { syncErrorMessage != nil },
                    set: { if !$0 { syncErrorMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) { syncErrorMessage = nil }
            } message: {
                Text(syncErrorMessage ?? "")
            }
        }
        .onAppear {
            customHexDraft = preferences.customOutputHex
        }
        .onDisappear {
            syncFeedbackTask?.cancel()
            fxRefreshTask?.cancel()
        }
        .animation(.easeInOut(duration: 0.22), value: preferences.theme)
        .animation(.easeInOut(duration: 0.22), value: preferences.pureBlackOLED)
        .animation(.easeInOut(duration: 0.22), value: preferences.outputAccent)
        .animation(.easeInOut(duration: 0.22), value: preferences.customOutputHex)
    }

    // MARK: - Live Preview

    private var previewChipSignature: [Bool] {
        [
            preferences.exactMode,
            preferences.showDecimalPreview,
            preferences.showHexPreview,
            preferences.showOctalPreview,
            preferences.showBinaryPreview,
        ]
    }

    private var livePreviewCard: some View {
        let previewFontSize = CGFloat(preferences.fontSize)
        let chipFontSize = max(11, previewFontSize - 4)
        let hasBaseChips = preferences.showHexPreview || preferences.showOctalPreview || preferences.showBinaryPreview

        return VStack(alignment: .leading, spacing: 8) {
            Text("; live syntax & output preview")
                .scalkMonoFont(preferences.fontChoice, size: max(11, previewFontSize - 3), italic: true, relativeTo: .caption)
                .foregroundStyle(palette.tokComment)

            VStack(alignment: .trailing, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(
                        ScalkSyntaxHighlighter.highlight(
                            "/ 5 2",
                            palette: palette,
                            fontChoice: preferences.fontChoice,
                            fontSize: previewFontSize
                        )
                    )
                    Spacer(minLength: 8)
                    Text(preferences.exactMode ? "; => 5/2" : "; => 2.5")
                        .scalkMonoFont(preferences.fontChoice, size: previewFontSize, weight: .bold, relativeTo: .body)
                        .foregroundStyle(palette.ok)
                        .lineLimit(1)
                }

                if preferences.exactMode && preferences.showDecimalPreview {
                    previewChip("= 2.5", size: chipFontSize, accent: false)
                        .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .trailing)))
                }
            }

            Divider().overlay(palette.borderSubtle.opacity(0.65))

            VStack(alignment: .trailing, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(
                        ScalkSyntaxHighlighter.highlight(
                            "* 5 6",
                            palette: palette,
                            fontChoice: preferences.fontChoice,
                            fontSize: previewFontSize
                        )
                    )
                    Spacer(minLength: 8)
                    Text("; => 30")
                        .scalkMonoFont(preferences.fontChoice, size: previewFontSize, weight: .bold, relativeTo: .body)
                        .foregroundStyle(palette.ok)
                        .lineLimit(1)
                }

                if hasBaseChips {
                    HStack(spacing: 6) {
                        if preferences.showHexPreview {
                            previewChip("0x1e", size: chipFontSize, accent: true)
                        }
                        if preferences.showOctalPreview {
                            previewChip("0o36", size: chipFontSize, accent: true)
                        }
                        if preferences.showBinaryPreview {
                            previewChip("0b11110", size: chipFontSize, accent: true)
                        }
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .trailing)))
                }
            }

            Divider().overlay(palette.borderSubtle.opacity(0.65))

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(
                    ScalkSyntaxHighlighter.highlight(
                        "* 1250 1185.8802",
                        palette: palette,
                        fontChoice: preferences.fontChoice,
                        fontSize: previewFontSize
                    )
                )
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                Spacer(minLength: 8)
                Text("; => \(ScalkNumberDisplayFormatter.format("1482350.25", style: preferences.thousandsSeparator))")
                    .scalkMonoFont(preferences.fontChoice, size: previewFontSize, weight: .bold, relativeTo: .body)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(palette.ok)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(palette.bgSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(palette.borderSubtle, lineWidth: 1)
        )
        .animation(.easeInOut(duration: 0.16), value: previewChipSignature)
        .animation(.easeInOut(duration: 0.16), value: preferences.thousandsSeparator)
    }

    private func previewChip(_ text: String, size: CGFloat, accent: Bool) -> some View {
        Text(text)
            .scalkMonoFont(preferences.fontChoice, size: size, weight: .semibold, relativeTo: .caption2)
            .foregroundStyle(accent ? palette.accent : palette.fgMuted)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                Capsule()
                    .fill(accent ? palette.accent.opacity(0.14) : palette.bgActiveLine.opacity(0.8))
            )
            .overlay(
                Capsule()
                    .strokeBorder(accent ? palette.accent.opacity(0.32) : palette.borderSubtle, lineWidth: 1)
            )
    }

    // MARK: - 10 WCAG Themes

    private var themesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("THEMES (10 WCAG 2.1 AA/AAA)")

            LazyVGrid(columns: themeColumns, spacing: 10) {
                ForEach(ScalkThemeID.allCases) { theme in
                    let isSelected = preferences.theme == theme
                    Button {
                        haptics.selectionChanged()
                        withAnimation(.easeInOut(duration: 0.22)) {
                            preferences.theme = theme
                        }
                    } label: {
                        HStack(spacing: 10) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color(scalkHex: theme.previewBgHex))
                                    .frame(width: 34, height: 34)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(Color(scalkHex: theme.previewAccentHex).opacity(0.6), lineWidth: 1)
                                    )
                                Text("λ")
                                    .font(.system(size: 15, weight: .bold, design: .monospaced))
                                    .foregroundStyle(Color(scalkHex: theme.previewAccentHex))
                            }

                            VStack(alignment: .leading, spacing: 1) {
                                Text(theme.displayName)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.fgPrimary)
                                    .lineLimit(1)
                                Text(theme == .auto ? "System" : (theme.preferredColorScheme == .light ? "Light" : "Dark"))
                                    .font(.caption2)
                                    .foregroundStyle(palette.fgMuted)
                            }

                            Spacer(minLength: 0)

                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(palette.accent)
                            }
                        }
                        .padding(10)
                        .frame(minHeight: 54)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(palette.bgSurface.opacity(isSelected ? 0.98 : 0.72))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(isSelected ? palette.accent : palette.borderSubtle, lineWidth: isSelected ? 2 : 1)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(SettingsTapButtonStyle())
                }
            }
        }
    }

    // MARK: - Surface & Liquid Glass Finish (Pure-Black OLED + Clear / Frosted / Matte)

    private var surfaceAndGlassSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("SURFACE & LIQUID GLASS")

            VStack(spacing: 0) {
                Toggle(isOn: $preferences.pureBlackOLED) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Pure-Black OLED Mode")
                            .font(.subheadline)
                            .foregroundStyle(palette.fgPrimary)
                        Text(
                            palette.isDark
                                ? (palette.isHighContrast
                                    ? "High Contrast already uses a true #000000 canvas"
                                    : "True #000000 canvas keeping Liquid Glass & syntax colors")
                                : "Drops dark themes to true #000000 when Dark Mode is active"
                        )
                        .font(.caption2)
                        .foregroundStyle(palette.fgMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(palette.accent)
                .frame(minHeight: 44)
                .padding(.vertical, 8)
                .onChange(of: preferences.pureBlackOLED) { _, _ in
                    haptics.selectionChanged()
                    store.syncWidgetAndLiveActivity(preferences: preferences, palette: palette)
                }

                Divider().overlay(palette.borderSubtle)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Text("Glass Finish")
                            .font(.subheadline)
                            .foregroundStyle(palette.fgPrimary)
                        Spacer()
                        Picker("Liquid Glass Finish", selection: $preferences.glassFinish) {
                            ForEach(ScalkGlassFinish.allCases) { finish in
                                Text(finish.displayName).tag(finish)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 224)
                    }

                    Text(preferences.glassFinish.summaryText)
                        .font(.caption2)
                        .foregroundStyle(palette.fgMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 10)
                .onChange(of: preferences.glassFinish) { _, _ in
                    haptics.selectionChanged()
                }
            }
            .padding(.horizontal, 14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(palette.bgSurface.opacity(0.6))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(palette.borderSubtle, lineWidth: 1)
            )
        }
    }

    // MARK: - App Icon (9 Theme-Matched Icons + Auto-Match Toggle)

    private var appIconSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("APP ICON")

            VStack(spacing: 12) {
                if AppIconManager.supportsAlternateIcons {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(ScalkAppIconID.allCases) { icon in
                                let isSelected = preferences.appIcon == icon
                                Button {
                                    haptics.selectionChanged()
                                    preferences.matchIconToTheme = false
                                    preferences.appIcon = icon
                                    AppIconManager.apply(icon)
                                } label: {
                                    VStack(spacing: 5) {
                                        ZStack {
                                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                                .fill(Color(scalkHex: icon.previewBgHex))
                                                .frame(width: 48, height: 48)
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                                        .strokeBorder(
                                                            Color(scalkHex: icon.previewAccentHex).opacity(0.55),
                                                            lineWidth: 1
                                                        )
                                                )
                                            Text("λ")
                                                .font(.system(size: 22, weight: .bold, design: .monospaced))
                                                .foregroundStyle(Color(scalkHex: icon.previewAccentHex))
                                        }
                                        .padding(3)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                                .strokeBorder(
                                                    isSelected ? palette.accent : Color.clear,
                                                    lineWidth: 2.2
                                                )
                                        )

                                        Text(icon.displayName)
                                            .font(.caption2.weight(isSelected ? .semibold : .regular))
                                            .foregroundStyle(isSelected ? palette.fgPrimary : palette.fgMuted)
                                            .lineLimit(1)
                                    }
                                    .frame(minWidth: 58)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(SettingsTapButtonStyle())
                                .accessibilityLabel("\(icon.displayName) app icon")
                                .accessibilityAddTraits(isSelected ? .isSelected : [])
                            }
                        }
                        .padding(.vertical, 2)
                    }

                    Divider().overlay(palette.borderSubtle)

                    Toggle(isOn: $preferences.matchIconToTheme) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Match App Icon to Theme")
                                .font(.subheadline)
                                .foregroundStyle(palette.fgPrimary)
                            Text("Automatically switch the Home Screen icon when your theme changes")
                                .font(.caption2)
                                .foregroundStyle(palette.fgMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .tint(palette.accent)
                    .frame(minHeight: 44)
                    .onChange(of: preferences.matchIconToTheme) { _, enabled in
                        haptics.selectionChanged()
                        if enabled {
                            preferences.appIcon = ScalkAppIconID.matching(theme: preferences.theme)
                        }
                    }
                } else {
                    HStack(spacing: 10) {
                        Image(systemName: "app.dashed")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.fgMuted)
                        Text("Alternate app icons aren't supported on this device.")
                            .font(.caption)
                            .foregroundStyle(palette.fgMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(palette.bgSurface.opacity(0.6))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(palette.borderSubtle, lineWidth: 1)
            )
        }
    }

    // MARK: - 8 Output Color Swatches + Custom #RRGGBB + Live WCAG Contrast Badge

    private var outputColorSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                sectionHeader("OUTPUT COLOR")
                Spacer()
                HStack(spacing: 5) {
                    Circle()
                        .fill(palette.ok)
                        .frame(width: 8, height: 8)
                    Text("WCAG \(palette.wcagBadgeText)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(palette.meetsWCAGAA ? palette.ok : palette.warn)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule().fill((palette.meetsWCAGAA ? palette.ok : palette.warn).opacity(0.16))
                )
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(OutputAccentID.allCases) { accent in
                        let swatch = accent.swatchColor(
                            isDark: palette.isDark,
                            isHighContrast: palette.isHighContrast,
                            defaultHex: palette.themeDefaultOkHex
                        )
                        let isSelected = !preferences.hasValidCustomOutputHex && preferences.outputAccent == accent
                        Button {
                            haptics.selectionChanged()
                            withAnimation(.easeInOut(duration: 0.22)) {
                                preferences.selectOutputAccent(accent)
                                customHexDraft = ""
                            }
                        } label: {
                            VStack(spacing: 4) {
                                ZStack {
                                    Circle()
                                        .fill(swatch)
                                        .frame(width: 34, height: 34)
                                    if isSelected {
                                        Circle()
                                            .strokeBorder(palette.fgPrimary, lineWidth: 2.5)
                                            .frame(width: 40, height: 40)
                                    }
                                }
                                Text(accent == .themeDefault ? "Default" : accent.displayName)
                                    .font(.caption2)
                                    .foregroundStyle(isSelected ? palette.fgPrimary : palette.fgMuted)
                            }
                            .frame(minWidth: 48, minHeight: 56)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(SettingsTapButtonStyle())
                    }
                }
                .padding(.vertical, 4)
            }

            let trimmedHex = customHexDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            let isHexInvalid = !trimmedHex.isEmpty && normalizedCustomHex(trimmedHex) == nil

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    TextField("Custom #RRGGBB (e.g. #8CE6A8)", text: $customHexDraft)
                        .focused($focusedField, equals: .customHex)
                        .submitLabel(.done)
                        .onSubmit { focusedField = nil }
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.characters)
                        .scalkMonoFont(preferences.fontChoice, size: 14, relativeTo: .callout)
                        .foregroundStyle(palette.fgPrimary)
                        .padding(.leading, 12)
                        .padding(.trailing, customHexDraft.isEmpty ? 12 : 0)
                        .frame(minHeight: 44)
                        .onChange(of: customHexDraft) { _, newValue in
                            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                            if trimmed.isEmpty {
                                withAnimation(.easeInOut(duration: 0.22)) {
                                    preferences.customOutputHex = ""
                                }
                            } else if let normalized = normalizedCustomHex(trimmed) {
                                withAnimation(.easeInOut(duration: 0.22)) {
                                    preferences.customOutputHex = normalized
                                }
                            }
                        }

                    if !customHexDraft.isEmpty {
                        Button {
                            haptics.utilityTap()
                            withAnimation(.easeInOut(duration: 0.22)) {
                                customHexDraft = ""
                                preferences.customOutputHex = ""
                            }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(palette.fgMuted)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(SettingsTapButtonStyle())
                        .accessibilityLabel("Clear custom hex color")
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(palette.bgSurface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            isHexInvalid
                                ? palette.err
                                : (focusedField == .customHex ? palette.accent : palette.borderSubtle),
                            lineWidth: (isHexInvalid || focusedField == .customHex) ? 1.5 : 1
                        )
                )

                if isHexInvalid {
                    Text("Enter 6 hex digits (e.g. #8CE6A8)")
                        .font(.caption2)
                        .foregroundStyle(palette.err)
                        .padding(.horizontal, 4)
                }
            }
        }
    }

    // MARK: - Font Family & Size

    private var typographySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("TYPOGRAPHY")

            VStack(spacing: 12) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(ScalkFontChoice.presets) { choice in
                            let selected = preferences.fontChoice == choice
                            Button {
                                haptics.selectionChanged()
                                preferences.fontChoice = choice
                            } label: {
                                Text(choice.displayName)
                                    .scalkMonoFont(choice, size: 13, weight: .semibold, relativeTo: .caption)
                                    .foregroundStyle(selected ? palette.accent : palette.fgPrimary)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .frame(minHeight: 44)
                                    .background(
                                        Capsule()
                                            .fill(selected ? palette.accent.opacity(0.20) : palette.bgActiveLine.opacity(0.6))
                                    )
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(selected ? palette.accent : palette.borderSubtle, lineWidth: selected ? 1.5 : 1)
                                    )
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(SettingsTapButtonStyle())
                        }
                    }
                }

                HStack(spacing: 12) {
                    Text("Size")
                        .font(.subheadline)
                        .foregroundStyle(palette.fgPrimary)
                    Slider(
                        value: $preferences.fontSize,
                        in: AppPreferences.minFontSize...AppPreferences.maxFontSize,
                        step: 1
                    )
                    .tint(palette.accent)
                    Text("\(Int(preferences.fontSize)) pt")
                        .scalkMonoFont(preferences.fontChoice, size: 13, weight: .semibold, relativeTo: .caption)
                        .foregroundStyle(palette.fgMuted)
                        .frame(width: 44, alignment: .trailing)
                }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(palette.bgSurface.opacity(0.6))
            )
        }
    }

    // MARK: - Result Previews (4 Independent Toggles)

    private var resultPreviewsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("RESULT PREVIEWS")

            VStack(spacing: 0) {
                Toggle(isOn: $preferences.showDecimalPreview) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Decimal Preview (= 2.5 / ≈ 1.57)")
                        Text("Show decimal value under exact fractions")
                            .font(.caption2)
                            .foregroundStyle(palette.fgMuted)
                    }
                }
                .tint(palette.accent)
                .frame(minHeight: 44)
                .padding(.vertical, 8)

                Divider().overlay(palette.borderSubtle)

                Toggle(isOn: $preferences.showHexPreview) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Hexadecimal (0x)")
                        Text("Show base-16 chip under integer results")
                            .font(.caption2)
                            .foregroundStyle(palette.fgMuted)
                    }
                }
                .tint(palette.accent)
                .frame(minHeight: 44)
                .padding(.vertical, 8)

                Divider().overlay(palette.borderSubtle)

                Toggle(isOn: $preferences.showOctalPreview) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Octal (0o)")
                        Text("Show base-8 chip under integer results")
                            .font(.caption2)
                            .foregroundStyle(palette.fgMuted)
                    }
                }
                .tint(palette.accent)
                .frame(minHeight: 44)
                .padding(.vertical, 8)

                Divider().overlay(palette.borderSubtle)

                Toggle(isOn: $preferences.showBinaryPreview) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Binary (0b)")
                        Text("Show base-2 chip under integer results")
                            .font(.caption2)
                            .foregroundStyle(palette.fgMuted)
                    }
                }
                .tint(palette.accent)
                .frame(minHeight: 44)
                .padding(.vertical, 8)
            }
            .font(.subheadline)
            .foregroundStyle(palette.fgPrimary)
            .padding(.horizontal, 14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(palette.bgSurface.opacity(0.6))
            )
            .onChange(of: preferences.showDecimalPreview) { _, _ in
                store.syncWidgetAndLiveActivity(preferences: preferences, palette: palette)
            }
            .onChange(of: preferences.showHexPreview) { _, _ in
                store.syncWidgetAndLiveActivity(preferences: preferences, palette: palette)
            }
            .onChange(of: preferences.showOctalPreview) { _, _ in
                store.syncWidgetAndLiveActivity(preferences: preferences, palette: palette)
            }
            .onChange(of: preferences.showBinaryPreview) { _, _ in
                store.syncWidgetAndLiveActivity(preferences: preferences, palette: palette)
            }
        }
    }

    // MARK: - Engine & Haptics

    private var engineAndHapticsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("ENGINE & HAPTICS")

            VStack(spacing: 0) {
                Toggle("Exact Rational Arithmetic", isOn: $preferences.exactMode)
                    .tint(palette.accent)
                    .padding(.vertical, 10)

                Divider().overlay(palette.borderSubtle)

                Toggle("Degrees Mode (Deg instead of Rad)", isOn: $preferences.angleDeg)
                    .tint(palette.accent)
                    .padding(.vertical, 10)

                Divider().overlay(palette.borderSubtle)

                HStack {
                    Text("Number Format")
                    Spacer()
                    Picker("Number Format", selection: $preferences.formatMode) {
                        Text("Auto").tag(0)
                        Text("Fix").tag(1)
                        Text("Sci").tag(2)
                        Text("Eng").tag(3)
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 210)
                }
                .padding(.vertical, 10)

                Divider().overlay(palette.borderSubtle)

                HStack {
                    Text("Thousands Grouping")
                    Spacer()
                    Picker("Thousands Grouping", selection: $preferences.thousandsSeparator) {
                        Text("Off").tag(ScalkThousandsSeparator.off)
                        Text("1,000").tag(ScalkThousandsSeparator.comma)
                        Text("1 000").tag(ScalkThousandsSeparator.thinSpace)
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 210)
                }
                .padding(.vertical, 10)

                Divider().overlay(palette.borderSubtle)

                Stepper(
                    "Display Digits: \(preferences.displayDigits)",
                    value: $preferences.displayDigits,
                    in: AppPreferences.minDisplayDigits...AppPreferences.maxDisplayDigits
                )
                .padding(.vertical, 10)

                Divider().overlay(palette.borderSubtle)

                Toggle(isOn: $preferences.showGhostPreview) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Live As-You-Type Preview")
                        Text("Show faint answer inside the λ input bar while typing")
                            .font(.caption2)
                            .foregroundStyle(palette.fgMuted)
                    }
                }
                .tint(palette.accent)
                .padding(.vertical, 10)

                Divider().overlay(palette.borderSubtle)

                Toggle("Tactile Key Haptics", isOn: $preferences.hapticsEnabled)
                    .tint(palette.accent)
                    .padding(.vertical, 10)

                Divider().overlay(palette.borderSubtle)

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Key Click Sounds")
                        Spacer()
                        Picker("Key Click Sounds", selection: $preferences.keySoundMode) {
                            Text("Off").tag(ScalkKeySoundMode.off)
                            Text("Glass").tag(ScalkKeySoundMode.glass)
                            Text("Mechanical").tag(ScalkKeySoundMode.mechanical)
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 224)
                    }

                    Text(preferences.keySoundMode.summaryText)
                        .font(.caption2)
                        .foregroundStyle(palette.fgMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 10)

                Divider().overlay(palette.borderSubtle)

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Dynamic Island")
                        Spacer()
                        Picker("Dynamic Island", selection: $preferences.dynamicIslandMode) {
                            ForEach(ScalkDynamicIslandMode.allCases) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 210)
                    }

                    Text(preferences.dynamicIslandMode.summaryText)
                        .font(.caption2)
                        .foregroundStyle(palette.fgMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 10)
            }
            .font(.subheadline)
            .foregroundStyle(palette.fgPrimary)
            .padding(.horizontal, 14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(palette.bgSurface.opacity(0.6))
            )
            .onChange(of: preferences.exactMode) { _, _ in store.applyPreferences(preferences) }
            .onChange(of: preferences.angleDeg) { _, _ in store.applyPreferences(preferences) }
            .onChange(of: preferences.formatMode) { _, _ in store.applyPreferences(preferences) }
            .onChange(of: preferences.displayDigits) { _, _ in store.applyPreferences(preferences) }
            .onChange(of: preferences.thousandsSeparator) { _, _ in
                haptics.selectionChanged()
                store.syncWidgetAndLiveActivity(preferences: preferences, palette: palette)
            }
            .onChange(of: preferences.keySoundMode) { _, newMode in
                if newMode != .off {
                    haptics.digitTap()
                }
            }
            .onChange(of: preferences.dynamicIslandMode) { _, _ in
                haptics.selectionChanged()
                store.handleDynamicIslandModeChanged(preferences: preferences, palette: palette)
            }
        }
    }

    // MARK: - Live Currency FX Rates (Opt-In)

    private var currencyFXSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("CURRENCY EXCHANGE RATES")

            VStack(alignment: .leading, spacing: 12) {
                Toggle(isOn: $preferences.liveFXEnabled) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Live Currency FX Rates (Opt-In)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.fgPrimary)
                        Text("Off by default — when enabled, fetches anonymous ECB rates from frankfurter.app with zero tracking")
                            .font(.caption2)
                            .foregroundStyle(palette.fgMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(palette.accent)
                .frame(minHeight: 44)
                .onChange(of: preferences.liveFXEnabled) { _, enabled in
                    haptics.selectionChanged()
                    if enabled {
                        triggerFXRefresh(onlyIfStale: preferences.fxRatesUpdatedAt != nil)
                    } else {
                        fxRefreshTask?.cancel()
                        fxRefreshState = .idle
                        store.applyCachedFXRates(preferences: preferences)
                    }
                }

                Divider().overlay(palette.borderSubtle)

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        if preferences.liveFXEnabled, let updatedAt = preferences.fxRatesUpdatedAt {
                            HStack(spacing: 0) {
                                Text("ECB rates · Updated ")
                                Text(updatedAt, style: .relative)
                                Text(" ago")
                            }
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(palette.ok)
                        } else if preferences.liveFXEnabled {
                            Text("ECB rates enabled · Not fetched yet")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(palette.fgMuted)
                        } else {
                            Text("Using bundled offline reference rates")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(palette.fgMuted)
                        }
                    }

                    Spacer(minLength: 6)

                    Button {
                        triggerFXRefresh(onlyIfStale: false)
                    } label: {
                        let isFailed = fxRefreshState == .failed
                        let isUpdated = fxRefreshState == .updated
                        let tint = isFailed ? palette.err : (isUpdated ? palette.ok : palette.accent)
                        let labelText: String = switch fxRefreshState {
                        case .idle: "Refresh Rates"
                        case .refreshing: "Refreshing…"
                        case .updated: "Updated"
                        case .failed: "Failed"
                        }
                        HStack(spacing: 6) {
                            if fxRefreshState == .refreshing {
                                ProgressView()
                                    .controlSize(.mini)
                                    .tint(tint)
                            } else {
                                Image(
                                    systemName: isFailed
                                        ? "exclamationmark.triangle.fill"
                                        : (isUpdated ? "checkmark.circle.fill" : "arrow.clockwise")
                                )
                                .font(.caption.weight(.semibold))
                            }
                            Text(labelText)
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(preferences.liveFXEnabled ? tint : palette.fgMuted)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 36)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(preferences.liveFXEnabled ? tint.opacity(0.15) : palette.bgActiveLine.opacity(0.5))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(
                                    preferences.liveFXEnabled ? tint.opacity(0.38) : palette.borderSubtle,
                                    lineWidth: 1
                                )
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(SettingsTapButtonStyle())
                    .disabled(!preferences.liveFXEnabled || fxRefreshState == .refreshing)
                }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(palette.bgSurface.opacity(0.6))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(palette.borderSubtle, lineWidth: 1)
            )
        }
    }

    private func triggerFXRefresh(onlyIfStale: Bool) {
        guard preferences.liveFXEnabled else { return }
        fxRefreshTask?.cancel()
        fxRefreshState = .refreshing
        fxRefreshTask = Task { @MainActor in
            let ok: Bool
            if onlyIfStale {
                await CurrencyFXService.refreshIfStale(preferences: preferences, store: store)
                ok = preferences.fxRatesUpdatedAt != nil
            } else {
                ok = await CurrencyFXService.refreshNow(preferences: preferences, store: store)
            }
            guard !Task.isCancelled else { return }
            if ok {
                haptics.evalSuccess()
                fxRefreshState = .updated
            } else {
                haptics.evalError()
                fxRefreshState = .failed
            }
            try? await Task.sleep(for: .milliseconds(1800))
            guard !Task.isCancelled else { return }
            fxRefreshState = .idle
        }
    }

    // MARK: - Long-Press Key Macros

    private var longPressMacrosSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                sectionHeader("LONG-PRESS KEY MACROS")
                Spacer()
                if hasAnyCustomMacro {
                    Button {
                        haptics.utilityTap()
                        focusedField = nil
                        preferences.resetKeyMacros()
                    } label: {
                        Text("Reset All")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.warn)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(SettingsTapButtonStyle())
                }
            }

            VStack(spacing: 0) {
                ForEach(Array(Self.macroSpecs.enumerated()), id: \.element.id) { idx, spec in
                    let currentValue = preferences.macro(for: spec.id) ?? ""
                    let hasOverride = !currentValue.isEmpty
                    let isFieldFocused = focusedField == .macro(spec.id)

                    HStack(spacing: 10) {
                        Text(spec.keyLabel)
                            .scalkMonoFont(preferences.fontChoice, size: 14, weight: .bold, relativeTo: .callout)
                            .foregroundStyle(hasOverride ? palette.accent : palette.fgPrimary)
                            .frame(width: 38, height: 36)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(hasOverride ? palette.accent.opacity(0.18) : palette.bgActiveLine.opacity(0.7))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(hasOverride ? palette.accent.opacity(0.5) : palette.borderSubtle, lineWidth: 1)
                            )

                        HStack(spacing: 2) {
                            TextField(
                                "Default: \(spec.defaultSnippet)",
                                text: Binding(
                                    get: { preferences.macro(for: spec.id) ?? "" },
                                    set: { newValue in
                                        preferences.setMacro(newValue.isEmpty ? nil : newValue, for: spec.id)
                                    }
                                )
                            )
                            .focused($focusedField, equals: .macro(spec.id))
                            .submitLabel(.done)
                            .onSubmit { focusedField = nil }
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .scalkMonoFont(preferences.fontChoice, size: 13.5, relativeTo: .callout)
                            .foregroundStyle(palette.fgPrimary)
                            .padding(.leading, 10)
                            .padding(.trailing, hasOverride ? 0 : 10)
                            .frame(minHeight: 44)
                            .accessibilityLabel("\(spec.description) macro")

                            if hasOverride {
                                Button {
                                    haptics.utilityTap()
                                    preferences.setMacro(nil, for: spec.id)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(palette.fgMuted)
                                        .frame(width: 44, height: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(SettingsTapButtonStyle())
                                .accessibilityLabel("Clear \(spec.keyLabel) macro")
                            }
                        }
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(palette.bgCanvas.opacity(0.55))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(
                                    isFieldFocused ? palette.accent : palette.borderSubtle.opacity(0.8),
                                    lineWidth: isFieldFocused ? 1.5 : 1
                                )
                        )
                    }
                    .padding(.vertical, 8)

                    if idx < Self.macroSpecs.count - 1 {
                        Divider().overlay(palette.borderSubtle)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(palette.bgSurface.opacity(0.6))
            )

            Text("Leave blank to keep the built-in alternate. Example: bind 0 to \"cv fpm m/s\" or a custom function.")
                .font(.caption2)
                .foregroundStyle(palette.fgMuted)
                .padding(.horizontal, 2)
        }
    }

    // MARK: - iCloud Drive Folder Sync

    private var iCloudSyncSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("ICLOUD DRIVE FOLDER SYNC")

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: store.linkedSyncFolderName != nil ? "icloud.fill" : "folder.badge.plus")
                        .font(.title3)
                        .foregroundStyle(store.linkedSyncFolderName != nil ? palette.ok : palette.accent)
                        .frame(width: 28)

                    VStack(alignment: .leading, spacing: 2) {
                        if let folderName = store.linkedSyncFolderName {
                            Text(folderName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.fgPrimary)
                                .lineLimit(1)
                            if let syncedAt = store.lastSyncDate {
                                Text("Synced \(syncedAt, style: .relative) ago")
                                    .font(.caption2)
                                    .foregroundStyle(palette.ok)
                            } else {
                                Text("Syncing plain-text .scalk notebooks")
                                    .font(.caption2)
                                    .foregroundStyle(palette.ok)
                            }
                        } else {
                            Text("Not Linked")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.fgPrimary)
                            Text("Link an iCloud Drive or Files folder to sync .scalk notebooks across iPhone, iPad, and desktop.")
                                .font(.caption2)
                                .foregroundStyle(palette.fgMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                if store.linkedSyncFolderName != nil {
                    HStack(spacing: 10) {
                        Button {
                            triggerSyncNow()
                        } label: {
                            let isFailed = syncFeedback == .failed
                            let tint = isFailed ? palette.err : palette.ok
                            let labelText = switch syncFeedback {
                            case .idle: "Sync Now"
                            case .synced: "Synced"
                            case .failed: "Sync Failed"
                            }
                            let iconName = switch syncFeedback {
                            case .idle: "arrow.triangle.2.circlepath"
                            case .synced: "checkmark.circle.fill"
                            case .failed: "exclamationmark.triangle.fill"
                            }
                            Label(labelText, systemImage: iconName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(tint)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(tint.opacity(0.15))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(tint.opacity(0.38), lineWidth: 1)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(SettingsTapButtonStyle())

                        Button {
                            haptics.utilityTap()
                            showSyncFolderPicker = true
                        } label: {
                            Text("Change")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.fgPrimary)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 44)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(palette.bgActiveLine.opacity(0.7))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(palette.borderSubtle, lineWidth: 1)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(SettingsTapButtonStyle())

                        Button(role: .destructive) {
                            haptics.destructiveTap()
                            syncFeedback = .idle
                            store.unlinkSyncFolder()
                        } label: {
                            Text("Unlink")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.err)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 44)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(palette.err.opacity(0.14))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(palette.err.opacity(0.35), lineWidth: 1)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(SettingsTapButtonStyle())
                    }
                } else {
                    Button {
                        haptics.utilityTap()
                        showSyncFolderPicker = true
                    } label: {
                        HStack {
                            Image(systemName: "icloud.and.arrow.up")
                                .foregroundStyle(palette.accent)
                            Text("Link iCloud Drive Folder…")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.fgPrimary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(palette.fgMuted)
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(palette.accent.opacity(0.14))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(palette.accent.opacity(0.36), lineWidth: 1)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(SettingsTapButtonStyle())
                }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(palette.bgSurface.opacity(0.6))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(palette.borderSubtle, lineWidth: 1)
            )
        }
    }

    // MARK: - Copyleft & Reset Footer

    private var aboutCopyleftFooter: some View {
        VStack(spacing: 10) {
            Button(role: .destructive) {
                haptics.utilityTap()
                focusedField = nil
                withAnimation(.easeInOut(duration: 0.22)) {
                    preferences.resetAppearanceToDefaults()
                    customHexDraft = ""
                    if AppIconManager.supportsAlternateIcons {
                        AppIconManager.apply(preferences.appIcon)
                    }
                }
            } label: {
                Text("Reset Appearance Defaults")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(SettingsTapButtonStyle())

            VStack(spacing: 3) {
                Text("\(ScalkBranding.glyph) \(ScalkBranding.appName) for iOS & iPadOS")
                    .scalkMonoFont(preferences.fontChoice, size: 12, weight: .semibold, relativeTo: .caption)
                    .foregroundStyle(palette.fgMuted)
                HStack(spacing: 4) {
                    ScalkCopyleftSymbol()
                    Text(ScalkBranding.copyleftNoticeText)
                }
                .font(.caption2)
                .foregroundStyle(palette.fgMuted)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Copyleft 2027 william@theesfeld.net")
                Text(ScalkBranding.licenseName)
                    .font(.caption2)
                    .foregroundStyle(palette.fgMuted.opacity(0.8))
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
        }
        .padding(.bottom, 12)
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .foregroundStyle(palette.fgMuted)
    }

    private func normalizedCustomHex(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !trimmed.isEmpty else { return nil }
        let candidate = trimmed.hasPrefix("#") ? trimmed : "#\(trimmed)"
        return ScalkPalette.isValidHex(candidate) ? candidate : nil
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
}

/// Immediate tactile press feedback for controls inside scrolling sheets without competing with ScrollView gestures.
private struct SettingsTapButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1.0)
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}
