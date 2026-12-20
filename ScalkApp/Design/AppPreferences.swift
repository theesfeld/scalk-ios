// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

import Foundation
import Observation
import SwiftUI

// MARK: - App Group Shared Snapshot (Main App <-> Widgets & Dynamic Island)

/// Lightweight Codable snapshot persisted into the App Group container so Home Screen widgets,
/// Lock Screen widgets, and Dynamic Island Live Activities stay visually synchronized with `scalk`.
public struct AppGroupSharedState: Codable, Sendable, Equatable {
    public static let suiteName = "com.theesfeld.scalk.preferences"
    public static let storageKey = "scalk.shared.state.v1"

    public var lastExpression: String
    public var lastAnswer: String
    public var secondaryPreview: String
    public var isError: Bool
    public var exactMode: Bool
    public var angleDeg: Bool
    public var themeBgHex: String
    public var themeSurfaceHex: String
    public var themeFgHex: String
    public var themeMutedHex: String
    public var themeAccentHex: String
    public var outputHex: String
    public var isDark: Bool
    public var updatedAt: Date

    public enum CodingKeys: String, CodingKey {
        case lastExpression = "last_expression"
        case lastAnswer = "last_answer"
        case secondaryPreview = "secondary_preview"
        case isError = "is_error"
        case exactMode = "exact_mode"
        case angleDeg = "angle_deg"
        case themeBgHex = "theme_bg_hex"
        case themeSurfaceHex = "theme_surface_hex"
        case themeFgHex = "theme_fg_hex"
        case themeMutedHex = "theme_muted_hex"
        case themeAccentHex = "theme_accent_hex"
        case outputHex = "output_hex"
        case isDark = "is_dark"
        case updatedAt = "updated_at"
    }

    public init(
        lastExpression: String,
        lastAnswer: String,
        secondaryPreview: String = "",
        isError: Bool = false,
        exactMode: Bool = true,
        angleDeg: Bool = false,
        themeBgHex: String = "#1A1B26",
        themeSurfaceHex: String = "#24283B",
        themeFgHex: String = "#E2E8FA",
        themeMutedHex: String = "#8C96BD",
        themeAccentHex: String = "#7AA2F7",
        outputHex: String = "#A6E3A1",
        isDark: Bool = true,
        updatedAt: Date = Date()
    ) {
        self.lastExpression = lastExpression
        self.lastAnswer = lastAnswer
        self.secondaryPreview = secondaryPreview
        self.isError = isError
        self.exactMode = exactMode
        self.angleDeg = angleDeg
        self.themeBgHex = themeBgHex
        self.themeSurfaceHex = themeSurfaceHex
        self.themeFgHex = themeFgHex
        self.themeMutedHex = themeMutedHex
        self.themeAccentHex = themeAccentHex
        self.outputHex = outputHex
        self.isDark = isDark
        self.updatedAt = updatedAt
    }

    public static let placeholder = AppGroupSharedState(
        lastExpression: "* 5 6",
        lastAnswer: "30",
        secondaryPreview: "",
        isError: false,
        exactMode: true,
        angleDeg: false,
        themeBgHex: "#1A1B26",
        themeSurfaceHex: "#24283B",
        themeFgHex: "#E2E8FA",
        themeMutedHex: "#8C96BD",
        themeAccentHex: "#7AA2F7",
        outputHex: "#A6E3A1",
        isDark: true,
        updatedAt: Date(timeIntervalSince1970: 0)
    )

    public static func load(from defaults: UserDefaults? = nil) -> AppGroupSharedState {
        let store = defaults ?? .standard
        guard let data = store.data(forKey: storageKey) else {
            return .placeholder
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(AppGroupSharedState.self, from: data)) ?? .placeholder
    }

    public func save(to defaults: UserDefaults? = nil) {
        let store = defaults ?? .standard
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(self) {
            store.set(data, forKey: Self.storageKey)
        }
    }
}

// MARK: - User Custom Templates

/// User-saved custom formula or multi-line workflow template persisted in `AppPreferences`.
public struct ScalkCustomTemplate: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var body: String

    public init(id: UUID = UUID(), title: String, body: String) {
        self.id = id
        self.title = title
        self.body = body
    }
}

// MARK: - Sticky & Recent Unit Conversion Pairs

/// Persisted unit conversion pair used for sticky converter defaults and quick-access chips.
public struct ScalkUnitPair: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var fromUnit: String
    public var toUnit: String
    public var category: String

    public init(fromUnit: String, toUnit: String, category: String) {
        self.id = "\(fromUnit)->\(toUnit)"
        self.fromUnit = fromUnit
        self.toUnit = toUnit
        self.category = category
    }
}

// MARK: - Observable User Preferences

@Observable
@MainActor
public final class AppPreferences {
    public static let suiteName = AppGroupSharedState.suiteName
    public static let minFontSize: Double = 12.0
    public static let maxFontSize: Double = 24.0
    public static let defaultFontSize: Double = 16.0
    public static let minDisplayDigits: Int = 1
    public static let maxDisplayDigits: Int = 50
    public static let defaultDisplayDigits: Int = 15
    public static let customizableMacroKeyIDs: [String] = ["^", "*", "-", "/", "()", "0"]
    public static let defaultKeyMacros: [String: String] = [
        "^": "sqrt ",
        "*": "pi ",
        "-": "+- ",
        "/": "mod ",
        "()": "[ ]",
        "0": "10^"
    ]
    public static let maxRecentUnitPairs: Int = 8
    public static let defaultRecentUnitPairs: [ScalkUnitPair] = [
        ScalkUnitPair(fromUnit: "degF", toUnit: "degC", category: "Temp"),
        ScalkUnitPair(fromUnit: "in", toUnit: "mm", category: "Length"),
        ScalkUnitPair(fromUnit: "lb", toUnit: "kg", category: "Mass"),
        ScalkUnitPair(fromUnit: "fpm", toUnit: "m/s", category: "Velocity"),
    ]

    private enum Keys {
        static let theme = "scalk.pref.theme"
        static let outputAccent = "scalk.pref.outputAccent"
        static let customOutputHex = "scalk.pref.customOutputHex"
        static let fontChoice = "scalk.pref.fontChoice"
        static let fontSize = "scalk.pref.fontSize"
        static let exactMode = "scalk.pref.exactMode"
        static let angleDeg = "scalk.pref.angleDeg"
        static let displayDigits = "scalk.pref.displayDigits"
        static let formatMode = "scalk.pref.formatMode"
        static let hapticsEnabled = "scalk.pref.hapticsEnabled"
        static let pinDynamicIsland = "scalk.pref.pinDynamicIsland"
        static let dynamicIslandMode = "scalk.pref.dynamicIslandMode"
        static let islandAutoDefaultMigrated = "scalk.pref.islandAutoDefaultMigrated.v2"
        static let showDecimalPreview = "scalk.pref.showDecimalPreview"
        static let showHexPreview = "scalk.pref.showHexPreview"
        static let showOctalPreview = "scalk.pref.showOctalPreview"
        static let showBinaryPreview = "scalk.pref.showBinaryPreview"
        static let showGhostPreview = "scalk.pref.showGhostPreview"
        static let customKeyMacros = "scalk.pref.customKeyMacros"
        static let customTemplates = "scalk.pref.customTemplates"
        static let recentUnitPairs = "scalk.pref.recentUnitPairs"
        static let thousandsSeparator = "scalk.pref.thousandsSeparator"
        static let keySoundMode = "scalk.pref.keySoundMode"
        static let appIcon = "scalk.pref.appIcon"
        static let matchIconToTheme = "scalk.pref.matchIconToTheme"
        static let liveFXEnabled = "scalk.pref.liveFXEnabled"
        static let fxRatesJSON = "scalk.pref.fxRatesJSON"
        static let fxRatesUpdatedAt = "scalk.pref.fxRatesUpdatedAt"
        static let pureBlackOLED = "scalk.pref.pureBlackOLED"
        static let glassFinish = "scalk.pref.glassFinish"
        static let personalLibraryText = "scalk.pref.personalLibraryText"
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var isBootstrapping = true

    public var theme: ScalkThemeID {
        didSet { persist(theme.rawValue, forKey: Keys.theme) }
    }

    public var outputAccent: OutputAccentID {
        didSet { persist(outputAccent.rawValue, forKey: Keys.outputAccent) }
    }

    public var customOutputHex: String {
        didSet { persist(customOutputHex, forKey: Keys.customOutputHex) }
    }

    public var fontChoice: ScalkFontChoice {
        didSet { persist(fontChoice.storageValue, forKey: Keys.fontChoice) }
    }

    public var fontSize: Double {
        didSet {
            let clamped = min(max(fontSize, Self.minFontSize), Self.maxFontSize)
            if clamped != fontSize {
                fontSize = clamped
                return
            }
            persist(clamped, forKey: Keys.fontSize)
        }
    }

    public var exactMode: Bool {
        didSet { persist(exactMode, forKey: Keys.exactMode) }
    }

    public var angleDeg: Bool {
        didSet { persist(angleDeg, forKey: Keys.angleDeg) }
    }

    public var displayDigits: Int {
        didSet {
            let clamped = min(max(displayDigits, Self.minDisplayDigits), Self.maxDisplayDigits)
            if clamped != displayDigits {
                displayDigits = clamped
                return
            }
            persist(clamped, forKey: Keys.displayDigits)
        }
    }

    /// Display format mode matching `scalk_engine_configure`: `0 = Auto`, `1 = Fix`, `2 = Sci`, `3 = Eng`.
    public var formatMode: Int {
        didSet {
            let clamped = min(max(formatMode, 0), 3)
            if clamped != formatMode {
                formatMode = clamped
                return
            }
            persist(clamped, forKey: Keys.formatMode)
        }
    }

    public var hapticsEnabled: Bool {
        didSet { persist(hapticsEnabled, forKey: Keys.hapticsEnabled) }
    }

    public var pinDynamicIsland: Bool {
        didSet { persist(pinDynamicIsland, forKey: Keys.pinDynamicIsland) }
    }

    public var dynamicIslandMode: ScalkDynamicIslandMode {
        didSet { persist(dynamicIslandMode.rawValue, forKey: Keys.dynamicIslandMode) }
    }

    public var showDecimalPreview: Bool {
        didSet { persist(showDecimalPreview, forKey: Keys.showDecimalPreview) }
    }

    public var showHexPreview: Bool {
        didSet { persist(showHexPreview, forKey: Keys.showHexPreview) }
    }

    public var showOctalPreview: Bool {
        didSet { persist(showOctalPreview, forKey: Keys.showOctalPreview) }
    }

    public var showBinaryPreview: Bool {
        didSet { persist(showBinaryPreview, forKey: Keys.showBinaryPreview) }
    }

    public var showGhostPreview: Bool {
        didSet { persist(showGhostPreview, forKey: Keys.showGhostPreview) }
    }

    /// Optional per-key long-press macro overrides keyed by key ID (`"^"`, `"*"`, `"-"`, `"/"`, `"()"`, `"0"`).
    public var customKeyMacros: [String: String] {
        didSet { persistJSON(customKeyMacros, forKey: Keys.customKeyMacros) }
    }

    /// Persisted user-defined custom templates for the Function & Template drawer.
    public var customTemplates: [ScalkCustomTemplate] {
        didSet { persistJSON(customTemplates, forKey: Keys.customTemplates) }
    }

    /// Persisted most-recently-used unit conversion pairs (most recent first, capped at 8).
    public var recentUnitPairs: [ScalkUnitPair] {
        didSet { persistJSON(recentUnitPairs, forKey: Keys.recentUnitPairs) }
    }

    /// Display-only thousands grouping style (`.off`, `.comma`, `.thinSpace`).
    public var thousandsSeparator: ScalkThousandsSeparator {
        didSet { persist(thousandsSeparator.rawValue, forKey: Keys.thousandsSeparator) }
    }

    /// Procedural key-click acoustic profile (`.off`, `.glass`, `.mechanical`).
    public var keySoundMode: ScalkKeySoundMode {
        didSet { persist(keySoundMode.rawValue, forKey: Keys.keySoundMode) }
    }

    /// Selected Home Screen app icon preset.
    public var appIcon: ScalkAppIconID {
        didSet { persist(appIcon.rawValue, forKey: Keys.appIcon) }
    }

    /// Automatically sync the Home Screen icon whenever the active theme changes.
    public var matchIconToTheme: Bool {
        didSet { persist(matchIconToTheme, forKey: Keys.matchIconToTheme) }
    }

    /// Strictly opt-in live ECB currency FX refresh (default `false` for zero unrequested network calls).
    public var liveFXEnabled: Bool {
        didSet { persist(liveFXEnabled, forKey: Keys.liveFXEnabled) }
    }

    /// Cached JSON dictionary of currency rates relative to `USD = 1.0`.
    public var fxRatesJSON: String {
        didSet { persist(fxRatesJSON, forKey: Keys.fxRatesJSON) }
    }

    /// Timestamp of the most recent successful live FX refresh, or `nil` when using bundled offline rates.
    public var fxRatesUpdatedAt: Date? {
        didSet { persistOptional(fxRatesUpdatedAt, forKey: Keys.fxRatesUpdatedAt) }
    }

    /// True-black OLED canvas override (`#000000`) for dark themes (preserving syntax colors & Liquid Glass).
    public var pureBlackOLED: Bool {
        didSet { persist(pureBlackOLED, forKey: Keys.pureBlackOLED) }
    }

    /// Optical Liquid Glass material finish (`.clear`, `.frosted`, `.matte`).
    public var glassFinish: ScalkGlassFinish {
        didSet { persist(glassFinish.rawValue, forKey: Keys.glassFinish) }
    }

    /// User's global personal library (persistent constants, custom units, helper functions),
    /// synced into `ScalkPersonalLibraryStore` for Widgets, Siri, and the Action Extension.
    public var personalLibraryText: String {
        didSet {
            persist(personalLibraryText, forKey: Keys.personalLibraryText)
            if !isBootstrapping {
                ScalkPersonalLibraryStore.save(personalLibraryText)
            }
        }
    }

    /// Most recently persisted Widget & Dynamic Island state (ignored by SwiftUI observation to prevent double re-renders).
    @ObservationIgnored public private(set) var sharedState: AppGroupSharedState

    public init(defaults: UserDefaults? = nil) {
        let resolvedDefaults = defaults ?? .standard
        self.defaults = resolvedDefaults

        if let rawTheme = resolvedDefaults.string(forKey: Keys.theme),
           let parsed = ScalkThemeID(rawValue: rawTheme) {
            self.theme = parsed
        } else {
            self.theme = .auto
        }

        if let rawAccent = resolvedDefaults.string(forKey: Keys.outputAccent),
           let parsed = OutputAccentID(rawValue: rawAccent) {
            self.outputAccent = parsed
        } else {
            self.outputAccent = .themeDefault
        }

        self.customOutputHex = resolvedDefaults.string(forKey: Keys.customOutputHex) ?? ""

        if let rawFont = resolvedDefaults.string(forKey: Keys.fontChoice) {
            self.fontChoice = ScalkFontChoice(storageValue: rawFont)
        } else {
            self.fontChoice = .intelOneMono
        }

        if resolvedDefaults.object(forKey: Keys.fontSize) != nil {
            let stored = resolvedDefaults.double(forKey: Keys.fontSize)
            self.fontSize = min(max(stored, Self.minFontSize), Self.maxFontSize)
        } else {
            self.fontSize = Self.defaultFontSize
        }

        if resolvedDefaults.object(forKey: Keys.exactMode) != nil {
            self.exactMode = resolvedDefaults.bool(forKey: Keys.exactMode)
        } else {
            self.exactMode = true
        }

        if resolvedDefaults.object(forKey: Keys.angleDeg) != nil {
            self.angleDeg = resolvedDefaults.bool(forKey: Keys.angleDeg)
        } else {
            self.angleDeg = false
        }

        if resolvedDefaults.object(forKey: Keys.displayDigits) != nil {
            let stored = resolvedDefaults.integer(forKey: Keys.displayDigits)
            self.displayDigits = min(max(stored, Self.minDisplayDigits), Self.maxDisplayDigits)
        } else {
            self.displayDigits = Self.defaultDisplayDigits
        }

        if resolvedDefaults.object(forKey: Keys.formatMode) != nil {
            let stored = resolvedDefaults.integer(forKey: Keys.formatMode)
            self.formatMode = min(max(stored, 0), 3)
        } else {
            self.formatMode = 0
        }

        if resolvedDefaults.object(forKey: Keys.hapticsEnabled) != nil {
            self.hapticsEnabled = resolvedDefaults.bool(forKey: Keys.hapticsEnabled)
        } else {
            self.hapticsEnabled = true
        }

        if resolvedDefaults.object(forKey: Keys.pinDynamicIsland) != nil {
            self.pinDynamicIsland = resolvedDefaults.bool(forKey: Keys.pinDynamicIsland)
        } else {
            self.pinDynamicIsland = false
        }

        if !resolvedDefaults.bool(forKey: Keys.islandAutoDefaultMigrated) {
            resolvedDefaults.set(true, forKey: Keys.islandAutoDefaultMigrated)
            if resolvedDefaults.string(forKey: Keys.dynamicIslandMode) == ScalkDynamicIslandMode.manual.rawValue {
                resolvedDefaults.set(ScalkDynamicIslandMode.auto.rawValue, forKey: Keys.dynamicIslandMode)
            }
        }

        if let rawIslandMode = resolvedDefaults.string(forKey: Keys.dynamicIslandMode),
           let parsedIslandMode = ScalkDynamicIslandMode(rawValue: rawIslandMode) {
            self.dynamicIslandMode = parsedIslandMode
        } else {
            self.dynamicIslandMode = .auto
        }

        if resolvedDefaults.object(forKey: Keys.showDecimalPreview) != nil {
            self.showDecimalPreview = resolvedDefaults.bool(forKey: Keys.showDecimalPreview)
        } else {
            self.showDecimalPreview = true
        }

        if resolvedDefaults.object(forKey: Keys.showHexPreview) != nil {
            self.showHexPreview = resolvedDefaults.bool(forKey: Keys.showHexPreview)
        } else {
            self.showHexPreview = false
        }

        if resolvedDefaults.object(forKey: Keys.showOctalPreview) != nil {
            self.showOctalPreview = resolvedDefaults.bool(forKey: Keys.showOctalPreview)
        } else {
            self.showOctalPreview = false
        }

        if resolvedDefaults.object(forKey: Keys.showBinaryPreview) != nil {
            self.showBinaryPreview = resolvedDefaults.bool(forKey: Keys.showBinaryPreview)
        } else {
            self.showBinaryPreview = false
        }

        if resolvedDefaults.object(forKey: Keys.showGhostPreview) != nil {
            self.showGhostPreview = resolvedDefaults.bool(forKey: Keys.showGhostPreview)
        } else {
            self.showGhostPreview = true
        }

        if let macroData = resolvedDefaults.data(forKey: Keys.customKeyMacros),
           let decodedMacros = try? JSONDecoder().decode([String: String].self, from: macroData) {
            self.customKeyMacros = decodedMacros
        } else {
            self.customKeyMacros = [:]
        }

        if let templateData = resolvedDefaults.data(forKey: Keys.customTemplates),
           let decodedTemplates = try? JSONDecoder().decode([ScalkCustomTemplate].self, from: templateData) {
            self.customTemplates = decodedTemplates
        } else {
            self.customTemplates = []
        }

        if let pairData = resolvedDefaults.data(forKey: Keys.recentUnitPairs),
           let decodedPairs = try? JSONDecoder().decode([ScalkUnitPair].self, from: pairData),
           !decodedPairs.isEmpty {
            self.recentUnitPairs = Array(decodedPairs.prefix(Self.maxRecentUnitPairs))
        } else {
            self.recentUnitPairs = Self.defaultRecentUnitPairs
        }

        if let rawSep = resolvedDefaults.string(forKey: Keys.thousandsSeparator),
           let parsedSep = ScalkThousandsSeparator(rawValue: rawSep) {
            self.thousandsSeparator = parsedSep
        } else {
            self.thousandsSeparator = .off
        }

        if let rawSound = resolvedDefaults.string(forKey: Keys.keySoundMode),
           let parsedSound = ScalkKeySoundMode(rawValue: rawSound) {
            self.keySoundMode = parsedSound
        } else {
            self.keySoundMode = .off
        }

        if let rawIcon = resolvedDefaults.string(forKey: Keys.appIcon),
           let parsedIcon = ScalkAppIconID(rawValue: rawIcon) {
            self.appIcon = parsedIcon
        } else {
            self.appIcon = .defaultIcon
        }

        if resolvedDefaults.object(forKey: Keys.matchIconToTheme) != nil {
            self.matchIconToTheme = resolvedDefaults.bool(forKey: Keys.matchIconToTheme)
        } else {
            self.matchIconToTheme = false
        }

        if resolvedDefaults.object(forKey: Keys.liveFXEnabled) != nil {
            self.liveFXEnabled = resolvedDefaults.bool(forKey: Keys.liveFXEnabled)
        } else {
            self.liveFXEnabled = false
        }

        self.fxRatesJSON = resolvedDefaults.string(forKey: Keys.fxRatesJSON) ?? ""
        self.fxRatesUpdatedAt = resolvedDefaults.object(forKey: Keys.fxRatesUpdatedAt) as? Date

        if resolvedDefaults.object(forKey: Keys.pureBlackOLED) != nil {
            self.pureBlackOLED = resolvedDefaults.bool(forKey: Keys.pureBlackOLED)
        } else {
            self.pureBlackOLED = false
        }

        if let rawFinish = resolvedDefaults.string(forKey: Keys.glassFinish),
           let parsedFinish = ScalkGlassFinish(rawValue: rawFinish) {
            self.glassFinish = parsedFinish
        } else {
            self.glassFinish = .frosted
        }

        if let storedLibrary = resolvedDefaults.string(forKey: Keys.personalLibraryText) {
            self.personalLibraryText = storedLibrary
        } else if defaults == nil {
            self.personalLibraryText = ScalkPersonalLibraryStore.load()
        } else {
            self.personalLibraryText = ""
        }

        self.sharedState = AppGroupSharedState.load(from: resolvedDefaults)
        self.isBootstrapping = false
    }

    // MARK: Convenience Labels & Palette Resolution

    public var exactModeLabel: String {
        exactMode ? "Exact" : "Float"
    }

    public var angleModeLabel: String {
        angleDeg ? "Deg" : "Rad"
    }

    public var formatModeLabel: String {
        switch formatMode {
        case 1: "Fix"
        case 2: "Sci"
        case 3: "Eng"
        default: "Auto"
        }
    }

    public var hasValidCustomOutputHex: Bool {
        ScalkPalette.isValidHex(customOutputHex.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public func resolvedPalette(
        colorScheme: ColorScheme,
        contrast: ColorSchemeContrast
    ) -> ScalkPalette {
        ScalkPalette.resolve(
            theme: theme,
            colorScheme: colorScheme,
            contrast: contrast,
            outputAccent: outputAccent,
            customOutputHex: customOutputHex.isEmpty ? nil : customOutputHex,
            pureBlackOLED: pureBlackOLED
        )
    }

    /// Returns the user's custom long-press macro snippet for `keyID`, or `nil` when using the default.
    public func macro(for keyID: String) -> String? {
        guard let value = customKeyMacros[keyID],
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return nil
        }
        return value
    }

    /// Sets or clears (`nil` / blank string) a custom long-press macro snippet for `keyID`.
    public func setMacro(_ snippet: String?, for keyID: String) {
        if let snippet, !snippet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            customKeyMacros[keyID] = snippet
        } else {
            customKeyMacros.removeValue(forKey: keyID)
        }
    }

    public func resetKeyMacros() {
        customKeyMacros = [:]
    }

    /// Saves a new custom template (inserted at the top), ignoring blank titles or bodies.
    @discardableResult
    public func addCustomTemplate(title: String, body: String) -> ScalkCustomTemplate? {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBody = body
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, !cleanBody.isEmpty else { return nil }
        let template = ScalkCustomTemplate(title: cleanTitle, body: cleanBody)
        customTemplates.insert(template, at: 0)
        return template
    }

    /// Updates an existing custom template by `id`, ignoring blank titles or bodies.
    public func updateCustomTemplate(id: UUID, title: String, body: String) {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBody = body
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, !cleanBody.isEmpty,
              let idx = customTemplates.firstIndex(where: { $0.id == id })
        else { return }
        customTemplates[idx].title = cleanTitle
        customTemplates[idx].body = cleanBody
    }

    /// Removes the custom template matching `id`.
    public func removeCustomTemplate(id: UUID) {
        customTemplates.removeAll { $0.id == id }
    }

    /// Records a unit conversion pair as the most recent entry, deduplicating and capping at 8 items.
    public func recordUnitPair(from: String, to: String, category: String) {
        let cleanFrom = from.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTo = to.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCategory = category.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanFrom.isEmpty, !cleanTo.isEmpty, cleanFrom != cleanTo else { return }

        let pair = ScalkUnitPair(fromUnit: cleanFrom, toUnit: cleanTo, category: cleanCategory)
        var updated = recentUnitPairs.filter { !($0.fromUnit == cleanFrom && $0.toUnit == cleanTo) }
        updated.insert(pair, at: 0)
        if updated.count > Self.maxRecentUnitPairs {
            updated = Array(updated.prefix(Self.maxRecentUnitPairs))
        }
        recentUnitPairs = updated
    }

    /// Select a built-in adaptive output accent preset and clear any custom hex override.
    public func selectOutputAccent(_ accent: OutputAccentID) {
        customOutputHex = ""
        outputAccent = accent
    }

    /// Update and persist the shared App Group state for Widgets & Dynamic Island.
    @discardableResult
    public func updateSharedState(
        expression: String,
        answer: String,
        secondaryPreview: String = "",
        isError: Bool = false,
        palette: ScalkPalette
    ) -> AppGroupSharedState {
        let next = AppGroupSharedState(
            lastExpression: expression,
            lastAnswer: answer,
            secondaryPreview: secondaryPreview,
            isError: isError,
            exactMode: exactMode,
            angleDeg: angleDeg,
            themeBgHex: palette.bgCanvasHex,
            themeSurfaceHex: palette.bgSurfaceHex,
            themeFgHex: palette.fgPrimaryHex,
            themeMutedHex: palette.fgMutedHex,
            themeAccentHex: palette.accentHex,
            outputHex: isError ? palette.errHex : palette.okHex,
            isDark: palette.isDark,
            updatedAt: Date()
        )
        sharedState = next
        next.save(to: defaults)
        return next
    }

    /// Refresh only theme & mode colors in the shared App Group snapshot while keeping the last calculation.
    @discardableResult
    public func syncSharedTheme(palette: ScalkPalette) -> AppGroupSharedState {
        var next = sharedState
        next.exactMode = exactMode
        next.angleDeg = angleDeg
        next.themeBgHex = palette.bgCanvasHex
        next.themeSurfaceHex = palette.bgSurfaceHex
        next.themeFgHex = palette.fgPrimaryHex
        next.themeMutedHex = palette.fgMutedHex
        next.themeAccentHex = palette.accentHex
        next.outputHex = next.isError ? palette.errHex : palette.okHex
        next.isDark = palette.isDark
        next.updatedAt = Date()
        sharedState = next
        next.save(to: defaults)
        return next
    }

    public func resetAppearanceToDefaults() {
        theme = .auto
        outputAccent = .themeDefault
        customOutputHex = ""
        fontChoice = .intelOneMono
        fontSize = Self.defaultFontSize
        appIcon = .defaultIcon
        matchIconToTheme = false
        pureBlackOLED = false
        glassFinish = .frosted
    }

    public func resetAllToDefaults() {
        resetAppearanceToDefaults()
        exactMode = true
        angleDeg = false
        displayDigits = Self.defaultDisplayDigits
        formatMode = 0
        thousandsSeparator = .off
        hapticsEnabled = true
        keySoundMode = .off
        pinDynamicIsland = false
        dynamicIslandMode = .auto
        showDecimalPreview = true
        showHexPreview = false
        showOctalPreview = false
        showBinaryPreview = false
        showGhostPreview = true
        liveFXEnabled = false
        fxRatesJSON = ""
        fxRatesUpdatedAt = nil
        customKeyMacros = [:]
        recentUnitPairs = Self.defaultRecentUnitPairs
    }

    private func persist(_ value: Any, forKey key: String) {
        guard !isBootstrapping else { return }
        defaults.set(value, forKey: key)
    }

    private func persistOptional(_ value: Any?, forKey key: String) {
        guard !isBootstrapping else { return }
        if let value {
            defaults.set(value, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    private func persistJSON<T: Encodable>(_ value: T, forKey key: String) {
        guard !isBootstrapping else { return }
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        }
    }
}
