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
    @State private var customHexDraft: String = ""
    @State private var showSyncFolderPicker = false
    @State private var syncErrorMessage: String?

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
                    outputColorSection
                    typographySection
                    engineAndHapticsSection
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
                    Button("Done") { dismiss() }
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
    }

    // MARK: - Live Preview

    private var livePreviewCard: some View {
        let previewFontSize = CGFloat(preferences.fontSize)
        return VStack(alignment: .leading, spacing: 6) {
            Text("; live syntax & output preview")
                .scalkMonoFont(preferences.fontChoice, size: max(11, previewFontSize - 3), italic: true, relativeTo: .caption)
                .foregroundStyle(palette.tokComment)

            HStack(alignment: .firstTextBaseline) {
                Text(
                    ScalkSyntaxHighlighter.highlight(
                        "cv 100 fpm m/s",
                        palette: palette,
                        fontChoice: preferences.fontChoice,
                        fontSize: previewFontSize
                    )
                )
                Spacer()
                Text("; => 0.508 m/s")
                    .scalkMonoFont(preferences.fontChoice, size: previewFontSize, weight: .bold, relativeTo: .body)
                    .foregroundStyle(palette.ok)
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
                        preferences.theme = theme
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
                            preferences.selectOutputAccent(accent)
                            customHexDraft = ""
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

            HStack(spacing: 10) {
                TextField("Custom #RRGGBB (e.g. #8CE6A8)", text: $customHexDraft)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.characters)
                    .scalkMonoFont(preferences.fontChoice, size: 14, relativeTo: .callout)
                    .foregroundStyle(palette.fgPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(palette.bgSurface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                customHexDraft.isEmpty || ScalkPalette.isValidHex(customHexDraft.trimmingCharacters(in: .whitespaces))
                                    ? palette.borderSubtle
                                    : palette.err,
                                lineWidth: 1
                            )
                    )
                    .onChange(of: customHexDraft) { _, newValue in
                        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                        if trimmed.isEmpty {
                            preferences.customOutputHex = ""
                        } else if ScalkPalette.isValidHex(trimmed) {
                            preferences.customOutputHex = trimmed.uppercased()
                        }
                    }

                if !customHexDraft.isEmpty {
                    Button("Clear") {
                        haptics.utilityTap()
                        customHexDraft = ""
                        preferences.customOutputHex = ""
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.warn)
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
                                    .frame(minHeight: 40)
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

                Toggle(isOn: $preferences.showBaseConversions) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Hex / Octal / Binary Previews")
                        Text("Show 0x, 0o, and 0b chips under integer results")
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
        }
    }

    // MARK: - Long-Press Key Macros

    private var longPressMacrosSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                sectionHeader("LONG-PRESS KEY MACROS")
                Spacer()
                if hasAnyCustomMacro {
                    Button("Reset All") {
                        haptics.utilityTap()
                        preferences.resetKeyMacros()
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.warn)
                }
            }

            VStack(spacing: 0) {
                ForEach(Array(Self.macroSpecs.enumerated()), id: \.element.id) { idx, spec in
                    let currentValue = preferences.macro(for: spec.id) ?? ""
                    let hasOverride = !currentValue.isEmpty

                    HStack(spacing: 10) {
                        Text(spec.keyLabel)
                            .scalkMonoFont(preferences.fontChoice, size: 14, weight: .bold, relativeTo: .callout)
                            .foregroundStyle(hasOverride ? palette.accent : palette.fgPrimary)
                            .frame(width: 36, height: 32)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(hasOverride ? palette.accent.opacity(0.18) : palette.bgActiveLine.opacity(0.7))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(hasOverride ? palette.accent.opacity(0.5) : palette.borderSubtle, lineWidth: 1)
                            )

                        TextField(
                            "Default: \(spec.defaultSnippet)",
                            text: Binding(
                                get: { preferences.macro(for: spec.id) ?? "" },
                                set: { newValue in
                                    preferences.setMacro(newValue.isEmpty ? nil : newValue, for: spec.id)
                                }
                            )
                        )
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .scalkMonoFont(preferences.fontChoice, size: 13.5, relativeTo: .callout)
                        .foregroundStyle(palette.fgPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(palette.bgCanvas.opacity(0.55))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(palette.borderSubtle.opacity(0.8), lineWidth: 1)
                        )
                        .accessibilityLabel("\(spec.description) macro")

                        if hasOverride {
                            Button {
                                haptics.utilityTap()
                                preferences.setMacro(nil, for: spec.id)
                            } label: {
                                Text("Reset")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(palette.warn)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .background(
                                        Capsule().fill(palette.warn.opacity(0.14))
                                    )
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(SettingsTapButtonStyle())
                            .accessibilityLabel("Reset \(spec.keyLabel) macro to default")
                        }
                    }
                    .padding(.vertical, 9)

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
                            haptics.utilityTap()
                            store.syncLinkedFolder()
                        } label: {
                            Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.ok)
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(palette.ok.opacity(0.15))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(palette.ok.opacity(0.38), lineWidth: 1)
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
                                .frame(minHeight: 40)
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
                            store.unlinkSyncFolder()
                        } label: {
                            Text("Unlink")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.err)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 40)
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
                preferences.resetAppearanceToDefaults()
                customHexDraft = ""
            } label: {
                Text("Reset Appearance Defaults")
                    .font(.caption.weight(.semibold))
            }

            VStack(spacing: 3) {
                Text("\(ScalkBranding.glyph) \(ScalkBranding.appName) for iOS & iPadOS")
                    .scalkMonoFont(preferences.fontChoice, size: 12, weight: .semibold, relativeTo: .caption)
                    .foregroundStyle(palette.fgMuted)
                Text(ScalkBranding.copyleftNotice)
                    .font(.caption2)
                    .foregroundStyle(palette.fgMuted)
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
