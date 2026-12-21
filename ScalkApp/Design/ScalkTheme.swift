// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

import Foundation
import os
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Branding & License Metadata

public enum ScalkBranding: Sendable {
    public static let appName = "scalk"
    public static let glyph = "λ"
    public static let copyrightNotice = "Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net>"
    public static let licenseName = "MITNC-1.0 (MIT + No Claude)"
    public static let licenseSPDX = "LicenseRef-MITNC-1.0"
}

// MARK: - Theme Identifiers (10 WCAG 2.1 AA/AAA Themes matching desktop scalk)

public enum ScalkThemeID: String, CaseIterable, Identifiable, Codable, Sendable {
    case auto
    case noctalia
    case daylight
    case catppuccin
    case gruvbox
    case nord
    case dracula
    case solarizedDark
    case solarizedLight
    case highContrast

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: "Auto"
        case .noctalia: "Noctalia"
        case .daylight: "Daylight"
        case .catppuccin: "Catppuccin"
        case .gruvbox: "Gruvbox"
        case .nord: "Nord"
        case .dracula: "Dracula"
        case .solarizedDark: "Sol Dark"
        case .solarizedLight: "Sol Light"
        case .highContrast: "High Contrast"
        }
    }

    public var previewBgHex: String {
        switch self {
        case .auto, .noctalia: "#1A1B26"
        case .daylight: "#F7F8FC"
        case .catppuccin: "#1E1E2E"
        case .gruvbox: "#282828"
        case .nord: "#2E3440"
        case .dracula: "#282A36"
        case .solarizedDark: "#002B36"
        case .solarizedLight: "#FDF6E3"
        case .highContrast: "#000000"
        }
    }

    public var previewAccentHex: String {
        switch self {
        case .auto, .noctalia: "#7AA2F7"
        case .daylight: "#2456C6"
        case .catppuccin: "#89B4FA"
        case .gruvbox: "#B8BB26"
        case .nord: "#88C0D0"
        case .dracula: "#BD93F9"
        case .solarizedDark: "#4AA5E8"
        case .solarizedLight: "#16639C"
        case .highContrast: "#6BFF8E"
        }
    }

    /// Preferred system color scheme so status bar, sheets, and Liquid Glass polarity match the theme.
    public var preferredColorScheme: ColorScheme? {
        switch self {
        case .auto: nil
        case .daylight, .solarizedLight: .light
        case .noctalia, .catppuccin, .gruvbox, .nord, .dracula, .solarizedDark, .highContrast: .dark
        }
    }
}

// MARK: - Adaptive Output Color Accents (8 Dual-Mode Presets matching desktop scalk)

public enum OutputAccentID: String, CaseIterable, Identifiable, Codable, Sendable {
    case themeDefault
    case emerald
    case cyan
    case sky
    case amber
    case lavender
    case coral
    case rose

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .themeDefault: "Theme Default"
        case .emerald: "Emerald"
        case .cyan: "Cyan"
        case .sky: "Sky"
        case .amber: "Amber"
        case .lavender: "Lavender"
        case .coral: "Coral"
        case .rose: "Rose"
        }
    }

    /// Resolve adaptive `#RRGGBB` hex for the active theme's polarity and contrast mode.
    public func resolveHex(isDark: Bool, isHighContrast: Bool, defaultHex: String) -> String {
        switch self {
        case .themeDefault:
            return defaultHex
        case .emerald:
            return Self.pick(isDark: isDark, isHighContrast: isHighContrast,
                             dark: "#8CE6A8", light: "#126635", hcDark: "#6BFF8E", hcLight: "#005A1E")
        case .cyan:
            return Self.pick(isDark: isDark, isHighContrast: isHighContrast,
                             dark: "#73E0D8", light: "#0A666E", hcDark: "#5CF2E8", hcLight: "#005259")
        case .sky:
            return Self.pick(isDark: isDark, isHighContrast: isHighContrast,
                             dark: "#7CC4FA", light: "#155BB5", hcDark: "#82C8FF", hcLight: "#003E99")
        case .amber:
            return Self.pick(isDark: isDark, isHighContrast: isHighContrast,
                             dark: "#F5C76B", light: "#8A5300", hcDark: "#FFD866", hcLight: "#6B3D00")
        case .lavender:
            return Self.pick(isDark: isDark, isHighContrast: isHighContrast,
                             dark: "#C9A7FA", light: "#6432B3", hcDark: "#DAB8FF", hcLight: "#491A91")
        case .coral:
            return Self.pick(isDark: isDark, isHighContrast: isHighContrast,
                             dark: "#FF9E7D", light: "#A83B14", hcDark: "#FFB090", hcLight: "#872705")
        case .rose:
            return Self.pick(isDark: isDark, isHighContrast: isHighContrast,
                             dark: "#F58FB1", light: "#A81E56", hcDark: "#FF9EC0", hcLight: "#8A0D40")
        }
    }

    public func swatchColor(isDark: Bool, isHighContrast: Bool, defaultHex: String) -> Color {
        Color(scalkHex: resolveHex(isDark: isDark, isHighContrast: isHighContrast, defaultHex: defaultHex))
    }

    private static func pick(
        isDark: Bool,
        isHighContrast: Bool,
        dark: String,
        light: String,
        hcDark: String,
        hcLight: String
    ) -> String {
        switch (isHighContrast, isDark) {
        case (true, true): hcDark
        case (true, false): hcLight
        case (false, true): dark
        case (false, false): light
        }
    }
}

// MARK: - Resolved Palette (100% Desktop Parity + WCAG 2.1 Contrast Utilities)

public struct ScalkPalette: Sendable, Equatable {
    public let bgCanvas: Color
    public let bgChrome: Color
    public let bgSurface: Color
    public let bgActiveLine: Color
    public let bgSelection: Color
    public let fgPrimary: Color
    public let fgMuted: Color
    public let borderSubtle: Color
    public let borderControl: Color
    public let accent: Color
    public let ok: Color
    public let err: Color
    public let warn: Color
    public let tokKeyword: Color
    public let tokBuiltin: Color
    public let tokNumber: Color
    public let tokUnit: Color
    public let tokString: Color
    public let tokComment: Color
    public let parens: [Color]
    public let isDark: Bool
    public let isHighContrast: Bool

    // Raw #RRGGBB hex strings for WCAG badges, Widgets, and Dynamic Island Live Activities.
    public let okHex: String
    public let bgCanvasHex: String
    public let bgChromeHex: String
    public let bgSurfaceHex: String
    public let fgPrimaryHex: String
    public let fgMutedHex: String
    public let accentHex: String
    public let errHex: String
    public let warnHex: String
    public let tokUnitHex: String

    /// Default output hex of the underlying theme before output-accent or custom overrides.
    public let themeDefaultOkHex: String

    private enum BasePresetID: UInt8, Hashable, Sendable {
        case noctaliaDark
        case daylightLight
        case catppuccinMocha
        case gruvboxDark
        case nordPolar
        case dracula
        case solarizedDark
        case solarizedLight
        case highContrastDark
        case highContrastLight
    }

    private struct ResolveKey: Hashable, Sendable {
        let baseID: BasePresetID
        let pureBlackOLED: Bool
        let resolvedOkHex: String
    }

    private let canonicalKey: ResolveKey

    public static func == (lhs: ScalkPalette, rhs: ScalkPalette) -> Bool {
        lhs.canonicalKey == rhs.canonicalKey
    }

    public var outputContrastRatio: Double {
        Self.wcagContrastRatio(fgHex: okHex, bgHex: bgCanvasHex)
    }

    public var meetsWCAGAA: Bool {
        outputContrastRatio >= 4.5
    }

    public var meetsWCAGAAA: Bool {
        outputContrastRatio >= 7.0
    }

    public var wcagBadgeText: String {
        let ratio = String(format: "%.1f:1", outputContrastRatio)
        if outputContrastRatio >= 7.0 {
            return "\(ratio) AAA"
        } else if outputContrastRatio >= 4.5 {
            return "\(ratio) AA"
        } else {
            return "\(ratio) Low"
        }
    }

    private struct RawHexPalette: Sendable {
        let bgCanvas: String
        let bgChrome: String
        let bgSurface: String
        let bgActiveLine: String
        let bgSelection: String
        let fgPrimary: String
        let fgMuted: String
        let borderSubtle: String
        let borderControl: String
        let accent: String
        let ok: String
        let err: String
        let warn: String
        let tokKeyword: String
        let tokBuiltin: String
        let tokNumber: String
        let tokUnit: String
        let tokString: String
        let tokComment: String
        let parens: [String]
        let isDark: Bool
        let isHighContrast: Bool

        func withPureBlackOLED() -> RawHexPalette {
            RawHexPalette(
                bgCanvas: "#000000",
                bgChrome: "#000000",
                bgSurface: "#0C0D12",
                bgActiveLine: "#14161E",
                bgSelection: bgSelection,
                fgPrimary: fgPrimary,
                fgMuted: fgMuted,
                borderSubtle: borderSubtle,
                borderControl: borderControl,
                accent: accent,
                ok: ok,
                err: err,
                warn: warn,
                tokKeyword: tokKeyword,
                tokBuiltin: tokBuiltin,
                tokNumber: tokNumber,
                tokUnit: tokUnit,
                tokString: tokString,
                tokComment: tokComment,
                parens: parens,
                isDark: isDark,
                isHighContrast: isHighContrast
            )
        }
    }

    private init(
        baseID: BasePresetID,
        raw: RawHexPalette,
        pureBlackOLED: Bool,
        resolvedOkHex: String
    ) {
        self.bgCanvas = Color(scalkHex: raw.bgCanvas)
        self.bgChrome = Color(scalkHex: raw.bgChrome)
        self.bgSurface = Color(scalkHex: raw.bgSurface)
        self.bgActiveLine = Color(scalkHex: raw.bgActiveLine)
        self.bgSelection = Color(scalkHex: raw.bgSelection)
        self.fgPrimary = Color(scalkHex: raw.fgPrimary)
        self.fgMuted = Color(scalkHex: raw.fgMuted)
        self.borderSubtle = Color(scalkHex: raw.borderSubtle)
        self.borderControl = Color(scalkHex: raw.borderControl)
        self.accent = Color(scalkHex: raw.accent)
        self.ok = Color(scalkHex: resolvedOkHex)
        self.err = Color(scalkHex: raw.err)
        self.warn = Color(scalkHex: raw.warn)
        self.tokKeyword = Color(scalkHex: raw.tokKeyword)
        self.tokBuiltin = Color(scalkHex: raw.tokBuiltin)
        self.tokNumber = Color(scalkHex: raw.tokNumber)
        self.tokUnit = Color(scalkHex: raw.tokUnit)
        self.tokString = Color(scalkHex: raw.tokString)
        self.tokComment = Color(scalkHex: raw.tokComment)
        self.parens = raw.parens.map { Color(scalkHex: $0) }
        self.isDark = raw.isDark
        self.isHighContrast = raw.isHighContrast
        self.okHex = resolvedOkHex
        self.bgCanvasHex = raw.bgCanvas
        self.bgChromeHex = raw.bgChrome
        self.bgSurfaceHex = raw.bgSurface
        self.fgPrimaryHex = raw.fgPrimary
        self.fgMutedHex = raw.fgMuted
        self.accentHex = raw.accent
        self.errHex = raw.err
        self.warnHex = raw.warn
        self.tokUnitHex = raw.tokUnit
        self.themeDefaultOkHex = raw.ok
        self.canonicalKey = ResolveKey(
            baseID: baseID,
            pureBlackOLED: pureBlackOLED,
            resolvedOkHex: resolvedOkHex
        )
    }

    // MARK: Built-In Base Palettes (Exact 1:1 Desktop Hex Match)

    private static let rawNoctaliaDark = RawHexPalette(
        bgCanvas: "#1A1B26",
        bgChrome: "#16161E",
        bgSurface: "#24283B",
        bgActiveLine: "#212433",
        bgSelection: "#33467C",
        fgPrimary: "#E2E8FA",
        fgMuted: "#8C96BD",
        borderSubtle: "#2F3549",
        borderControl: "#646E9B",
        accent: "#7AA2F7",
        ok: "#A6E3A1",
        err: "#F7768E",
        warn: "#E0AF68",
        tokKeyword: "#BB9AF7",
        tokBuiltin: "#7AA2F7",
        tokNumber: "#FF9E64",
        tokUnit: "#7DCFFF",
        tokString: "#9ECE6A",
        tokComment: "#8C96BD",
        parens: ["#7AA2F7", "#E0AF68", "#BB9AF7", "#73DACA"],
        isDark: true,
        isHighContrast: false
    )

    private static let rawDaylightLight = RawHexPalette(
        bgCanvas: "#F7F8FC",
        bgChrome: "#ECEFF7",
        bgSurface: "#FFFFFF",
        bgActiveLine: "#EDF0F9",
        bgSelection: "#C7D8FA",
        fgPrimary: "#1A1E2E",
        fgMuted: "#515A75",
        borderSubtle: "#D0D6E5",
        borderControl: "#7E87A8",
        accent: "#2456C6",
        ok: "#1B6B3A",
        err: "#C21F43",
        warn: "#8C5A00",
        tokKeyword: "#6B35B8",
        tokBuiltin: "#2456C6",
        tokNumber: "#9E4700",
        tokUnit: "#0C6487",
        tokString: "#2B6A2E",
        tokComment: "#515A75",
        parens: ["#2456C6", "#9E4700", "#6B35B8", "#0A6A63"],
        isDark: false,
        isHighContrast: false
    )

    private static let rawCatppuccinMocha = RawHexPalette(
        bgCanvas: "#1E1E2E",
        bgChrome: "#181825",
        bgSurface: "#313244",
        bgActiveLine: "#26273A",
        bgSelection: "#45475A",
        fgPrimary: "#CDD6F4",
        fgMuted: "#A6ADC8",
        borderSubtle: "#45475A",
        borderControl: "#7F849C",
        accent: "#89B4FA",
        ok: "#A6E3A1",
        err: "#F38BA8",
        warn: "#F9E2AF",
        tokKeyword: "#CBA6F7",
        tokBuiltin: "#89B4FA",
        tokNumber: "#FAB387",
        tokUnit: "#89DCEB",
        tokString: "#A6E3A1",
        tokComment: "#9399B2",
        parens: ["#89B4FA", "#F9E2AF", "#CBA6F7", "#94E2D5"],
        isDark: true,
        isHighContrast: false
    )

    private static let rawGruvboxDark = RawHexPalette(
        bgCanvas: "#282828",
        bgChrome: "#1D2021",
        bgSurface: "#3C3836",
        bgActiveLine: "#32302F",
        bgSelection: "#504945",
        fgPrimary: "#EBDBB2",
        fgMuted: "#BDAE93",
        borderSubtle: "#504945",
        borderControl: "#7C6F64",
        accent: "#83A598",
        ok: "#B8BB26",
        err: "#FF6E5C",
        warn: "#FABD2F",
        tokKeyword: "#D3869B",
        tokBuiltin: "#83A598",
        tokNumber: "#FE8019",
        tokUnit: "#8EC07C",
        tokString: "#B8BB26",
        tokComment: "#A89984",
        parens: ["#83A598", "#FABD2F", "#D3869B", "#8EC07C"],
        isDark: true,
        isHighContrast: false
    )

    private static let rawNordPolar = RawHexPalette(
        bgCanvas: "#2E3440",
        bgChrome: "#242933",
        bgSurface: "#3B4252",
        bgActiveLine: "#353C4A",
        bgSelection: "#4C566A",
        fgPrimary: "#ECEFF4",
        fgMuted: "#B4BFD4",
        borderSubtle: "#434C5E",
        borderControl: "#6B7894",
        accent: "#88C0D0",
        ok: "#A3BE8C",
        err: "#EB8B95",
        warn: "#EBCB8B",
        tokKeyword: "#C8A2C8",
        tokBuiltin: "#88C0D0",
        tokNumber: "#E39E84",
        tokUnit: "#8FBCBB",
        tokString: "#A3BE8C",
        tokComment: "#9FAEC6",
        parens: ["#88C0D0", "#EBCB8B", "#C8A2C8", "#8FBCBB"],
        isDark: true,
        isHighContrast: false
    )

    private static let rawDracula = RawHexPalette(
        bgCanvas: "#282A36",
        bgChrome: "#21222C",
        bgSurface: "#343746",
        bgActiveLine: "#313444",
        bgSelection: "#44475A",
        fgPrimary: "#F8F8F2",
        fgMuted: "#A4B0D6",
        borderSubtle: "#44475A",
        borderControl: "#7682B5",
        accent: "#BD93F9",
        ok: "#50FA7B",
        err: "#FF7979",
        warn: "#F1FA8C",
        tokKeyword: "#FF79C6",
        tokBuiltin: "#8BE9FD",
        tokNumber: "#BD93F9",
        tokUnit: "#8BE9FD",
        tokString: "#F1FA8C",
        tokComment: "#9AA6CC",
        parens: ["#8BE9FD", "#FFB86C", "#FF79C6", "#50FA7B"],
        isDark: true,
        isHighContrast: false
    )

    private static let rawSolarizedDark = RawHexPalette(
        bgCanvas: "#002B36",
        bgChrome: "#00212B",
        bgSurface: "#073642",
        bgActiveLine: "#073642",
        bgSelection: "#174B59",
        fgPrimary: "#C5D2D3",
        fgMuted: "#8CA0A3",
        borderSubtle: "#1C4B57",
        borderControl: "#586E75",
        accent: "#4AA5E8",
        ok: "#98AE1A",
        err: "#F5706E",
        warn: "#D4A319",
        tokKeyword: "#969CF0",
        tokBuiltin: "#4AA5E8",
        tokNumber: "#F27B4B",
        tokUnit: "#38BDB2",
        tokString: "#98AE1A",
        tokComment: "#859A9E",
        parens: ["#4AA5E8", "#D4A319", "#E86FA8", "#38BDB2"],
        isDark: true,
        isHighContrast: false
    )

    private static let rawSolarizedLight = RawHexPalette(
        bgCanvas: "#FDF6E3",
        bgChrome: "#EEE8D5",
        bgSurface: "#FFFBF0",
        bgActiveLine: "#F3ECD8",
        bgSelection: "#D3DFD8",
        fgPrimary: "#263B42",
        fgMuted: "#4E636B",
        borderSubtle: "#D6CEB8",
        borderControl: "#93A1A1",
        accent: "#16639C",
        ok: "#4F6600",
        err: "#B8201E",
        warn: "#7A5B00",
        tokKeyword: "#5053A8",
        tokBuiltin: "#16639C",
        tokNumber: "#A3380E",
        tokUnit: "#146D66",
        tokString: "#4F6600",
        tokComment: "#566B73",
        parens: ["#16639C", "#855A00", "#A62364", "#146D66"],
        isDark: false,
        isHighContrast: false
    )

    private static let rawHighContrastDark = RawHexPalette(
        bgCanvas: "#000000",
        bgChrome: "#0A0B10",
        bgSurface: "#12141F",
        bgActiveLine: "#141826",
        bgSelection: "#1F4A99",
        fgPrimary: "#FFFFFF",
        fgMuted: "#C8D0E8",
        borderSubtle: "#C8D0E8",
        borderControl: "#C8D0E8",
        accent: "#8AB4FF",
        ok: "#6BFF8E",
        err: "#FF809B",
        warn: "#FFD452",
        tokKeyword: "#D6B4FF",
        tokBuiltin: "#8AB4FF",
        tokNumber: "#FFB37A",
        tokUnit: "#8AE0FF",
        tokString: "#A8E870",
        tokComment: "#C8D0E8",
        parens: ["#8AB4FF", "#FFD452", "#DF9EFF", "#5CEBD5"],
        isDark: true,
        isHighContrast: true
    )

    private static let rawHighContrastLight = RawHexPalette(
        bgCanvas: "#FFFFFF",
        bgChrome: "#F2F4F8",
        bgSurface: "#FFFFFF",
        bgActiveLine: "#E8EEF9",
        bgSelection: "#B3D1FF",
        fgPrimary: "#000000",
        fgMuted: "#2B3040",
        borderSubtle: "#1A1A1A",
        borderControl: "#1A1A1A",
        accent: "#0033A0",
        ok: "#005A1E",
        err: "#A80024",
        warn: "#7A3400",
        tokKeyword: "#4B1C8F",
        tokBuiltin: "#0033A0",
        tokNumber: "#7A3400",
        tokUnit: "#004B6B",
        tokString: "#1B5220",
        tokComment: "#2B3040",
        parens: ["#0033A0", "#7A3400", "#4B1C8F", "#005A52"],
        isDark: false,
        isHighContrast: true
    )

    public static let noctaliaDark = ScalkPalette(
        baseID: .noctaliaDark, raw: rawNoctaliaDark, pureBlackOLED: false, resolvedOkHex: rawNoctaliaDark.ok
    )
    public static let daylightLight = ScalkPalette(
        baseID: .daylightLight, raw: rawDaylightLight, pureBlackOLED: false, resolvedOkHex: rawDaylightLight.ok
    )
    public static let catppuccinMocha = ScalkPalette(
        baseID: .catppuccinMocha, raw: rawCatppuccinMocha, pureBlackOLED: false, resolvedOkHex: rawCatppuccinMocha.ok
    )
    public static let gruvboxDark = ScalkPalette(
        baseID: .gruvboxDark, raw: rawGruvboxDark, pureBlackOLED: false, resolvedOkHex: rawGruvboxDark.ok
    )
    public static let nordPolar = ScalkPalette(
        baseID: .nordPolar, raw: rawNordPolar, pureBlackOLED: false, resolvedOkHex: rawNordPolar.ok
    )
    public static let dracula = ScalkPalette(
        baseID: .dracula, raw: rawDracula, pureBlackOLED: false, resolvedOkHex: rawDracula.ok
    )
    public static let solarizedDark = ScalkPalette(
        baseID: .solarizedDark, raw: rawSolarizedDark, pureBlackOLED: false, resolvedOkHex: rawSolarizedDark.ok
    )
    public static let solarizedLight = ScalkPalette(
        baseID: .solarizedLight, raw: rawSolarizedLight, pureBlackOLED: false, resolvedOkHex: rawSolarizedLight.ok
    )
    public static let highContrastDark = ScalkPalette(
        baseID: .highContrastDark, raw: rawHighContrastDark, pureBlackOLED: false, resolvedOkHex: rawHighContrastDark.ok
    )
    public static let highContrastLight = ScalkPalette(
        baseID: .highContrastLight, raw: rawHighContrastLight, pureBlackOLED: false, resolvedOkHex: rawHighContrastLight.ok
    )

    private static let resolveCache = OSAllocatedUnfairLock<[ResolveKey: ScalkPalette]>(initialState: [:])
    private static let maxResolveCacheEntries = 64

    // MARK: Resolution

    public static func resolve(
        theme: ScalkThemeID,
        colorScheme: ColorScheme,
        contrast: ColorSchemeContrast,
        outputAccent: OutputAccentID,
        customOutputHex: String?,
        pureBlackOLED: Bool = false
    ) -> ScalkPalette {
        let baseID: BasePresetID
        let base: RawHexPalette
        let defaultPreset: ScalkPalette
        switch theme {
        case .auto:
            let increasedContrast = (contrast == .increased)
            switch (increasedContrast, colorScheme) {
            case (true, .light):
                baseID = .highContrastLight
                base = rawHighContrastLight
                defaultPreset = highContrastLight
            case (true, .dark):
                baseID = .highContrastDark
                base = rawHighContrastDark
                defaultPreset = highContrastDark
            case (false, .light):
                baseID = .daylightLight
                base = rawDaylightLight
                defaultPreset = daylightLight
            case (false, .dark):
                baseID = .noctaliaDark
                base = rawNoctaliaDark
                defaultPreset = noctaliaDark
            @unknown default:
                baseID = .noctaliaDark
                base = rawNoctaliaDark
                defaultPreset = noctaliaDark
            }
        case .noctalia:
            baseID = .noctaliaDark
            base = rawNoctaliaDark
            defaultPreset = noctaliaDark
        case .daylight:
            baseID = .daylightLight
            base = rawDaylightLight
            defaultPreset = daylightLight
        case .catppuccin:
            baseID = .catppuccinMocha
            base = rawCatppuccinMocha
            defaultPreset = catppuccinMocha
        case .gruvbox:
            baseID = .gruvboxDark
            base = rawGruvboxDark
            defaultPreset = gruvboxDark
        case .nord:
            baseID = .nordPolar
            base = rawNordPolar
            defaultPreset = nordPolar
        case .dracula:
            baseID = .dracula
            base = rawDracula
            defaultPreset = dracula
        case .solarizedDark:
            baseID = .solarizedDark
            base = rawSolarizedDark
            defaultPreset = solarizedDark
        case .solarizedLight:
            baseID = .solarizedLight
            base = rawSolarizedLight
            defaultPreset = solarizedLight
        case .highContrast:
            baseID = .highContrastDark
            base = rawHighContrastDark
            defaultPreset = highContrastDark
        }

        let effectiveOLED = pureBlackOLED && base.isDark && !base.isHighContrast

        let resolvedOkHex: String
        if let custom = customOutputHex?.trimmingCharacters(in: .whitespacesAndNewlines),
           isValidHex(custom) {
            resolvedOkHex = custom.uppercased()
        } else {
            resolvedOkHex = outputAccent.resolveHex(
                isDark: base.isDark,
                isHighContrast: base.isHighContrast,
                defaultHex: base.ok
            )
        }

        // Lock-free fast path for built-in default presets (0 hex parses, 0 allocations).
        if !effectiveOLED && resolvedOkHex == base.ok {
            return defaultPreset
        }

        let key = ResolveKey(
            baseID: baseID,
            pureBlackOLED: effectiveOLED,
            resolvedOkHex: resolvedOkHex
        )
        if let cached = resolveCache.withLock({ $0[key] }) {
            return cached
        }

        let resolvedBase = effectiveOLED ? base.withPureBlackOLED() : base
        let built = ScalkPalette(
            baseID: baseID,
            raw: resolvedBase,
            pureBlackOLED: effectiveOLED,
            resolvedOkHex: resolvedOkHex
        )
        resolveCache.withLock { cache in
            if cache.count >= maxResolveCacheEntries {
                cache.removeAll(keepingCapacity: true)
            }
            cache[key] = built
        }
        return built
    }

    // MARK: Hex & WCAG 2.1 Relative Luminance Utilities

    public static func isValidHex(_ hex: String) -> Bool {
        let utf8 = Array(hex.utf8)
        guard utf8.count == 7, utf8[0] == 0x23 else { return false } // '#'
        for i in 1..<7 {
            if hexNibble(utf8[i]) == nil { return false }
        }
        return true
    }

    public static func parseHexRGB(_ hex: String) -> (Double, Double, Double)? {
        let utf8 = Array(hex.utf8)
        guard utf8.count == 7, utf8[0] == 0x23 else { return nil }
        guard
            let rHi = hexNibble(utf8[1]), let rLo = hexNibble(utf8[2]),
            let gHi = hexNibble(utf8[3]), let gLo = hexNibble(utf8[4]),
            let bHi = hexNibble(utf8[5]), let bLo = hexNibble(utf8[6])
        else { return nil }

        let r = Double((rHi << 4) | rLo) / 255.0
        let g = Double((gHi << 4) | gLo) / 255.0
        let b = Double((bHi << 4) | bLo) / 255.0
        return (r, g, b)
    }

    /// Compute WCAG 2.1 contrast ratio (`1.0...21.0`) between two `#RRGGBB` hex colors.
    public static func wcagContrastRatio(fgHex: String, bgHex: String) -> Double {
        guard let (r1, g1, b1) = parseHexRGB(fgHex),
              let (r2, g2, b2) = parseHexRGB(bgHex) else {
            return 1.0
        }
        let l1 = 0.2126 * srgbToLinear(r1) + 0.7152 * srgbToLinear(g1) + 0.0722 * srgbToLinear(b1)
        let l2 = 0.2126 * srgbToLinear(r2) + 0.7152 * srgbToLinear(g2) + 0.0722 * srgbToLinear(b2)
        let hi = max(l1, l2)
        let lo = min(l1, l2)
        return (hi + 0.05) / (lo + 0.05)
    }

    private static func srgbToLinear(_ c: Double) -> Double {
        c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    private static func hexNibble(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 0x30...0x39: byte - 0x30 // '0'...'9'
        case 0x41...0x46: byte - 0x41 + 10 // 'A'...'F'
        case 0x61...0x66: byte - 0x61 + 10 // 'a'...'f'
        default: nil
        }
    }
}

// MARK: - Color Hex Initializer

extension Color {
    /// Initialize an sRGB SwiftUI `Color` from `#RRGGBB` (or `#RRGGBBAA`).
    public init(scalkHex hex: String) {
        let trimmed = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if let (r, g, b) = ScalkPalette.parseHexRGB(trimmed) {
            self.init(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
            return
        }
        let utf8 = Array(trimmed.utf8)
        if utf8.count == 9, utf8[0] == 0x23,
           let (r, g, b) = ScalkPalette.parseHexRGB(String(trimmed.prefix(7))),
           let aHi = Self.hexByte(utf8[7]), let aLo = Self.hexByte(utf8[8]) {
            let a = Double((aHi << 4) | aLo) / 255.0
            self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
            return
        }
        self.init(.sRGB, red: 0.88, green: 0.90, blue: 0.96, opacity: 1.0)
    }

    private static func hexByte(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 0x30...0x39: byte - 0x30
        case 0x41...0x46: byte - 0x41 + 10
        case 0x61...0x66: byte - 0x61 + 10
        default: nil
        }
    }
}

// MARK: - Font Choice & Typography Helpers (Intel One Mono + System Monospace + Dynamic Type)

public enum ScalkFontChoice: Hashable, Identifiable, Sendable {
    case intelOneMono
    case sfMono
    case menlo
    case custom(String)

    /// Built-in preset for system Courier New (encoded as `.custom("Courier New")`).
    public static let courierNew: ScalkFontChoice = .custom("Courier New")

    /// Selectable font presets shown in Appearance settings.
    public static let presets: [ScalkFontChoice] = [
        .intelOneMono,
        .sfMono,
        .menlo,
        .courierNew,
    ]

    public var id: String { storageValue }

    public var displayName: String {
        switch self {
        case .intelOneMono: "Intel One Mono"
        case .sfMono: "SF Mono"
        case .menlo: "Menlo"
        case .custom(let name): name.isEmpty ? "Intel One Mono" : name
        }
    }

    public var storageValue: String {
        switch self {
        case .intelOneMono: "intelOneMono"
        case .sfMono: "sfMono"
        case .menlo: "menlo"
        case .custom(let name): "custom:\(name)"
        }
    }

    public init(storageValue: String) {
        switch storageValue {
        case "intelOneMono":
            self = .intelOneMono
        case "sfMono":
            self = .sfMono
        case "menlo":
            self = .menlo
        default:
            if storageValue.hasPrefix("custom:") {
                let name = String(storageValue.dropFirst("custom:".count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                self = name.isEmpty ? .intelOneMono : .custom(name)
            } else {
                self = .intelOneMono
            }
        }
    }
}

extension ScalkFontChoice: Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self.init(storageValue: raw)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(storageValue)
    }
}

public enum ScalkFonts: Sendable {
    // Bundled PostScript names verified in Resources/Fonts/*.ttf
    public static let intelOneMonoRegular = "IntelOneMono-Regular"
    public static let intelOneMonoMedium = "IntelOneMono-Medium"
    public static let intelOneMonoBold = "IntelOneMono-Bold"
    public static let intelOneMonoItalic = "IntelOneMono-Italic"

    /// Create a Dynamic Type-scaled monospace `Font` with tabular/monospaced digits.
    public static func font(
        choice: ScalkFontChoice,
        size: CGFloat,
        weight: Font.Weight = .regular,
        italic: Bool = false,
        relativeTo textStyle: Font.TextStyle = .body
    ) -> Font {
        switch choice {
        case .intelOneMono:
            let psName: String
            if italic {
                psName = intelOneMonoItalic
            } else {
                switch weight {
                case .bold, .heavy, .black:
                    psName = intelOneMonoBold
                case .medium, .semibold:
                    psName = intelOneMonoMedium
                default:
                    psName = intelOneMonoRegular
                }
            }
            return Font.custom(psName, size: size, relativeTo: textStyle).monospacedDigit()

        case .sfMono:
            #if canImport(UIKit)
            let scaledSize = fontMetrics(for: mapTextStyle(textStyle)).scaledValue(for: size)
            let base = Font.system(size: scaledSize, weight: weight, design: .monospaced).monospacedDigit()
            return italic ? base.italic() : base
            #else
            let base = Font.system(size: size, weight: weight, design: .monospaced).monospacedDigit()
            return italic ? base.italic() : base
            #endif

        case .menlo:
            let psName: String
            if italic && (weight == .bold || weight == .semibold || weight == .heavy || weight == .black) {
                psName = "Menlo-BoldItalic"
            } else if italic {
                psName = "Menlo-Italic"
            } else if weight == .bold || weight == .semibold || weight == .heavy || weight == .black {
                psName = "Menlo-Bold"
            } else {
                psName = "Menlo-Regular"
            }
            return Font.custom(psName, size: size, relativeTo: textStyle).monospacedDigit()

        case .custom(let rawName):
            let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            if name.caseInsensitiveCompare("Courier New") == .orderedSame {
                let psName: String
                if italic && (weight == .bold || weight == .semibold || weight == .heavy || weight == .black) {
                    psName = "CourierNewPS-BoldItalicMT"
                } else if italic {
                    psName = "CourierNewPS-ItalicMT"
                } else if weight == .bold || weight == .semibold || weight == .heavy || weight == .black {
                    psName = "CourierNewPS-BoldMT"
                } else {
                    psName = "CourierNewPSMT"
                }
                return Font.custom(psName, size: size, relativeTo: textStyle).monospacedDigit()
            }
            let resolved = name.isEmpty ? intelOneMonoRegular : name
            let base = Font.custom(resolved, size: size, relativeTo: textStyle).monospacedDigit()
            if italic {
                return base.italic()
            }
            return weight == .regular ? base : base.weight(weight)
        }
    }

    /// Convenience for keypad digits & operators (clean geometric rounded/mono feel with tabular digits).
    public static func keypadFont(
        choice: ScalkFontChoice,
        size: CGFloat,
        weight: Font.Weight = .medium
    ) -> Font {
        font(choice: choice, size: size, weight: weight, italic: false, relativeTo: .title2)
    }

    /// Convenience for UIKit-backed components if ever needed.
    #if canImport(UIKit)
    public static func uiFont(
        choice: ScalkFontChoice,
        size: CGFloat,
        weight: Font.Weight = .regular,
        italic: Bool = false,
        textStyle: UIFont.TextStyle = .body
    ) -> UIFont {
        let base: UIFont
        switch choice {
        case .intelOneMono:
            let psName: String
            if italic {
                psName = intelOneMonoItalic
            } else if weight == .bold || weight == .heavy || weight == .black {
                psName = intelOneMonoBold
            } else if weight == .medium || weight == .semibold {
                psName = intelOneMonoMedium
            } else {
                psName = intelOneMonoRegular
            }
            base = UIFont(name: psName, size: size)
                ?? UIFont.monospacedSystemFont(ofSize: size, weight: mapUIWeight(weight))
        case .sfMono:
            let raw = UIFont.monospacedSystemFont(ofSize: size, weight: mapUIWeight(weight))
            if italic, let desc = raw.fontDescriptor.withSymbolicTraits(
                raw.fontDescriptor.symbolicTraits.union(.traitItalic)
            ) {
                base = UIFont(descriptor: desc, size: size)
            } else {
                base = raw
            }
        case .menlo:
            let isBold = weight == .bold || weight == .semibold || weight == .heavy || weight == .black
            let psName: String
            if italic && isBold {
                psName = "Menlo-BoldItalic"
            } else if italic {
                psName = "Menlo-Italic"
            } else if isBold {
                psName = "Menlo-Bold"
            } else {
                psName = "Menlo-Regular"
            }
            base = UIFont(name: psName, size: size)
                ?? UIFont.monospacedSystemFont(ofSize: size, weight: mapUIWeight(weight))
        case .custom(let name):
            let isBold = weight == .bold || weight == .semibold || weight == .heavy || weight == .black
            let psName: String
            if name.caseInsensitiveCompare("Courier New") == .orderedSame {
                if italic && isBold {
                    psName = "CourierNewPS-BoldItalicMT"
                } else if italic {
                    psName = "CourierNewPS-ItalicMT"
                } else if isBold {
                    psName = "CourierNewPS-BoldMT"
                } else {
                    psName = "CourierNewPSMT"
                }
            } else {
                psName = name
            }
            base = UIFont(name: psName, size: size)
                ?? UIFont.monospacedSystemFont(ofSize: size, weight: mapUIWeight(weight))
        }
        return fontMetrics(for: textStyle).scaledFont(for: base)
    }

    private struct SendableFontMetrics: @unchecked Sendable {
        let value: UIFontMetrics
    }

    private static let metricsByStyleRawValue: [String: SendableFontMetrics] = [
        UIFont.TextStyle.largeTitle.rawValue: SendableFontMetrics(value: UIFontMetrics(forTextStyle: .largeTitle)),
        UIFont.TextStyle.title1.rawValue: SendableFontMetrics(value: UIFontMetrics(forTextStyle: .title1)),
        UIFont.TextStyle.title2.rawValue: SendableFontMetrics(value: UIFontMetrics(forTextStyle: .title2)),
        UIFont.TextStyle.title3.rawValue: SendableFontMetrics(value: UIFontMetrics(forTextStyle: .title3)),
        UIFont.TextStyle.headline.rawValue: SendableFontMetrics(value: UIFontMetrics(forTextStyle: .headline)),
        UIFont.TextStyle.subheadline.rawValue: SendableFontMetrics(value: UIFontMetrics(forTextStyle: .subheadline)),
        UIFont.TextStyle.body.rawValue: SendableFontMetrics(value: UIFontMetrics(forTextStyle: .body)),
        UIFont.TextStyle.callout.rawValue: SendableFontMetrics(value: UIFontMetrics(forTextStyle: .callout)),
        UIFont.TextStyle.footnote.rawValue: SendableFontMetrics(value: UIFontMetrics(forTextStyle: .footnote)),
        UIFont.TextStyle.caption1.rawValue: SendableFontMetrics(value: UIFontMetrics(forTextStyle: .caption1)),
        UIFont.TextStyle.caption2.rawValue: SendableFontMetrics(value: UIFontMetrics(forTextStyle: .caption2)),
    ]

    private static func fontMetrics(for style: UIFont.TextStyle) -> UIFontMetrics {
        metricsByStyleRawValue[style.rawValue]?.value ?? UIFontMetrics(forTextStyle: style)
    }

    private static func mapUIWeight(_ weight: Font.Weight) -> UIFont.Weight {
        switch weight {
        case .ultraLight: .ultraLight
        case .thin: .thin
        case .light: .light
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        case .heavy: .heavy
        case .black: .black
        default: .regular
        }
    }

    private static func mapTextStyle(_ style: Font.TextStyle) -> UIFont.TextStyle {
        switch style {
        case .largeTitle: .largeTitle
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subheadline: .subheadline
        case .callout: .callout
        case .footnote: .footnote
        case .caption: .caption1
        case .caption2: .caption2
        default: .body
        }
    }
    #endif
}

private struct ScalkMonoFontModifier: ViewModifier {
    let choice: ScalkFontChoice
    let size: CGFloat
    let weight: Font.Weight
    let italic: Bool
    let relativeTo: Font.TextStyle

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        let _ = dynamicTypeSize // Subscribe to live Dynamic Type changes
        content.font(
            ScalkFonts.font(
                choice: choice,
                size: size,
                weight: weight,
                italic: italic,
                relativeTo: relativeTo
            )
        )
    }
}

extension View {
    /// Applies a Dynamic Type-reactive monospaced font with tabular digits.
    public func scalkMonoFont(
        _ choice: ScalkFontChoice,
        size: CGFloat,
        weight: Font.Weight = .regular,
        italic: Bool = false,
        relativeTo textStyle: Font.TextStyle = .body
    ) -> some View {
        modifier(
            ScalkMonoFontModifier(
                choice: choice,
                size: size,
                weight: weight,
                italic: italic,
                relativeTo: textStyle
            )
        )
    }
}

// MARK: - iOS 26 Liquid Glass Optical Finish & Helpers (Accessibility & High Contrast Safe)

/// User-selectable optical finish for Liquid Glass keypad keys, pills, and surfaces.
public enum ScalkGlassFinish: String, CaseIterable, Identifiable, Codable, Sendable {
    case clear
    case frosted
    case matte

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .clear: "Clear"
        case .frosted: "Frosted"
        case .matte: "Matte"
        }
    }

    public var summaryText: String {
        switch self {
        case .clear:
            "Ultra-translucent Liquid Glass that maximizes canvas refraction."
        case .frosted:
            "Balanced Liquid Glass optics with crisp legibility."
        case .matte:
            "Solid ceramic fills with clean borders and zero translucency."
        }
    }
}

private struct ScalkGlassFinishKey: EnvironmentKey {
    static let defaultValue: ScalkGlassFinish = .frosted
}

extension EnvironmentValues {
    public var scalkGlassFinish: ScalkGlassFinish {
        get { self[ScalkGlassFinishKey.self] }
        set { self[ScalkGlassFinishKey.self] = newValue }
    }
}

/// Adaptive container wrapping iOS 26 `GlassEffectContainer`, automatically falling back
/// to a plain layout wrapper when Reduce Transparency, High Contrast, or Matte finish is enabled.
public struct ScalkGlassContainer<Content: View>: View {
    private let spacing: CGFloat?
    private let palette: ScalkPalette
    private let content: Content

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.scalkGlassFinish) private var glassFinish

    public init(
        spacing: CGFloat? = nil,
        palette: ScalkPalette,
        @ViewBuilder content: () -> Content
    ) {
        self.spacing = spacing
        self.palette = palette
        self.content = content()
    }

    private var useSolidFallback: Bool {
        reduceTransparency
            || colorSchemeContrast == .increased
            || palette.isHighContrast
            || glassFinish == .matte
    }

    public var body: some View {
        if useSolidFallback {
            content
        } else {
            GlassEffectContainer(spacing: spacing) {
                content
            }
        }
    }
}

private struct ScalkGlassSurfaceModifier<S: InsettableShape>: ViewModifier {
    let palette: ScalkPalette
    let shape: S
    let tint: Color?

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.scalkGlassFinish) private var glassFinish

    private var useSolidFallback: Bool {
        reduceTransparency
            || colorSchemeContrast == .increased
            || palette.isHighContrast
            || glassFinish == .matte
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if useSolidFallback {
            content
                .background {
                    ZStack {
                        shape.fill(palette.bgSurface)
                        if let tint {
                            shape.fill(tint)
                        }
                    }
                }
                .overlay {
                    shape.strokeBorder(
                        palette.isHighContrast ? palette.borderControl : palette.borderSubtle,
                        lineWidth: palette.isHighContrast ? 2 : 1
                    )
                }
        } else {
            let baseStyle: Glass = (glassFinish == .clear) ? .clear : .regular
            let glass: Glass = tint.map { baseStyle.tint($0) } ?? baseStyle
            content
                .glassEffect(glass, in: shape)
                .overlay {
                    if palette.isDark {
                        shape
                            .strokeBorder(
                                LinearGradient(
                                    stops: [
                                        .init(color: Color.white.opacity(0.14), location: 0.0),
                                        .init(color: Color.white.opacity(0.04), location: 0.40),
                                        .init(color: Color.clear, location: 1.0)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.75
                            )
                            .allowsHitTesting(false)
                    }
                }
        }
    }
}

private struct ScalkGlassKeyModifier<S: InsettableShape>: ViewModifier {
    let palette: ScalkPalette
    let shape: S
    let tint: Color?
    let interactive: Bool

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.scalkGlassFinish) private var glassFinish

    private var useSolidFallback: Bool {
        reduceTransparency
            || colorSchemeContrast == .increased
            || palette.isHighContrast
            || glassFinish == .matte
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if useSolidFallback {
            let borderColor: Color = palette.isHighContrast ? palette.borderControl : palette.borderSubtle
            content
                .background {
                    ZStack {
                        shape.fill(palette.bgSurface)
                        if let tint {
                            shape.fill(tint)
                        }
                    }
                }
                .overlay {
                    shape.strokeBorder(borderColor, lineWidth: palette.isHighContrast ? 2 : 1)
                }
        } else {
            let baseStyle: Glass = (glassFinish == .clear) ? .clear : .regular
            let base: Glass = tint.map { baseStyle.tint($0) } ?? baseStyle
            let resolved: Glass = interactive ? base.interactive() : base
            content
                .glassEffect(resolved, in: shape)
                .overlay {
                    if !palette.isDark {
                        shape
                            .strokeBorder(
                                LinearGradient(
                                    stops: [
                                        .init(color: Color.white.opacity(0.78), location: 0.0),
                                        .init(color: Color.white.opacity(0.18), location: 0.42),
                                        .init(color: palette.borderSubtle.opacity(0.55), location: 1.0)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.85
                            )
                            .allowsHitTesting(false)
                    } else {
                        shape
                            .strokeBorder(
                                LinearGradient(
                                    stops: [
                                        .init(color: Color.white.opacity(0.14), location: 0.0),
                                        .init(color: Color.white.opacity(0.04), location: 0.40),
                                        .init(color: Color.clear, location: 1.0)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.75
                            )
                            .allowsHitTesting(false)
                    }
                }
        }
    }
}

private struct ScalkGlassPillModifier: ViewModifier {
    let palette: ScalkPalette
    let tint: Color?
    let isActive: Bool
    let interactive: Bool

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.scalkGlassFinish) private var glassFinish

    private var useSolidFallback: Bool {
        reduceTransparency
            || colorSchemeContrast == .increased
            || palette.isHighContrast
            || glassFinish == .matte
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        let shape = Capsule()
        if useSolidFallback {
            let overlayTint: Color? = isActive
                ? (tint ?? palette.accent).opacity(palette.isHighContrast ? 0.32 : 0.22)
                : tint
            let border: Color = isActive
                ? (tint ?? palette.accent)
                : (palette.isHighContrast ? palette.borderControl : palette.borderSubtle)
            content
                .background {
                    ZStack {
                        shape.fill(palette.bgSurface)
                        if let overlayTint {
                            shape.fill(overlayTint)
                        }
                    }
                }
                .overlay {
                    shape.strokeBorder(border, lineWidth: palette.isHighContrast ? 2 : 1)
                }
        } else {
            let baseStyle: Glass = (glassFinish == .clear) ? .clear : .regular
            let effectiveTint: Color? = isActive ? (tint ?? palette.accent.opacity(0.28)) : tint
            let base: Glass = effectiveTint.map { baseStyle.tint($0) } ?? baseStyle
            let resolved: Glass = interactive ? base.interactive() : base
            content
                .glassEffect(resolved, in: shape)
                .overlay {
                    if !palette.isDark {
                        shape
                            .strokeBorder(
                                LinearGradient(
                                    stops: [
                                        .init(color: Color.white.opacity(0.75), location: 0.0),
                                        .init(color: Color.white.opacity(0.16), location: 0.42),
                                        .init(color: palette.borderSubtle.opacity(0.50), location: 1.0)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.8
                            )
                            .allowsHitTesting(false)
                    } else {
                        shape
                            .strokeBorder(
                                LinearGradient(
                                    stops: [
                                        .init(color: Color.white.opacity(0.14), location: 0.0),
                                        .init(color: Color.white.opacity(0.04), location: 0.40),
                                        .init(color: Color.clear, location: 1.0)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.75
                            )
                            .allowsHitTesting(false)
                    }
                }
        }
    }
}

extension View {
    /// iOS 26 Liquid Glass container surface with automatic Reduce Transparency & High Contrast fallback.
    public func scalkGlassSurface(
        palette: ScalkPalette,
        cornerRadius: CGFloat = 20,
        tint: Color? = nil
    ) -> some View {
        modifier(
            ScalkGlassSurfaceModifier(
                palette: palette,
                shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
                tint: tint
            )
        )
    }

    /// iOS 26 Liquid Glass container surface for any `InsettableShape`.
    public func scalkGlassSurface<S: InsettableShape>(
        palette: ScalkPalette,
        in shape: S,
        tint: Color? = nil
    ) -> some View {
        modifier(ScalkGlassSurfaceModifier(palette: palette, shape: shape, tint: tint))
    }

    /// Interactive iOS 26 Liquid Glass keypad button surface with Reduce Transparency & High Contrast fallback.
    public func scalkGlassKey(
        palette: ScalkPalette,
        cornerRadius: CGFloat = 18,
        tint: Color? = nil,
        interactive: Bool = true
    ) -> some View {
        modifier(
            ScalkGlassKeyModifier(
                palette: palette,
                shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
                tint: tint,
                interactive: interactive
            )
        )
    }

    /// Interactive iOS 26 Liquid Glass keypad button surface for any `InsettableShape` (e.g. `Capsule()`, `Circle()`).
    public func scalkGlassKey<S: InsettableShape>(
        palette: ScalkPalette,
        in shape: S,
        tint: Color? = nil,
        interactive: Bool = true
    ) -> some View {
        modifier(
            ScalkGlassKeyModifier(
                palette: palette,
                shape: shape,
                tint: tint,
                interactive: interactive
            )
        )
    }

    /// Interactive iOS 26 Liquid Glass capsule pill for mode chips, utility controls, and result chips.
    public func scalkGlassPill(
        palette: ScalkPalette,
        tint: Color? = nil,
        isActive: Bool = false,
        interactive: Bool = true
    ) -> some View {
        modifier(
            ScalkGlassPillModifier(
                palette: palette,
                tint: tint,
                isActive: isActive,
                interactive: interactive
            )
        )
    }

    /// Docks modal sheets to the trailing edge on regular-width iPadOS 27+ scenes while keeping
    /// the live tape interactive, falling back cleanly to standard sheet presentation on compact
    /// widths (iPhone / iPad compact Split View) and iOS 26.
    @ViewBuilder
    public func scalkTrailingSheet(enabled: Bool = true) -> some View {
        #if os(iOS)
        if #available(iOS 27, *), enabled {
            self
                .presentationPlacement(.trailing)
                .presentationBackgroundInteraction(.enabled)
        } else {
            self
        }
        #else
        self
        #endif
    }
}
