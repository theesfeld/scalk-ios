// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

import Foundation
import os
#if canImport(UIKit)
import UIKit
#endif

/// Theme-matched iOS Home Screen icon presets bundled in `Assets.xcassets`.
public enum ScalkAppIconID: String, CaseIterable, Identifiable, Codable, Sendable {
    case defaultIcon
    case noctalia
    case daylight
    case catppuccin
    case gruvbox
    case nord
    case dracula
    case solarized
    case highContrast

    public var id: String { rawValue }

    /// Asset catalog alternate icon set name passed to `UIApplication.setAlternateIconName(_:)`.
    /// Returns `nil` for the primary `AppIcon`.
    public var alternateIconName: String? {
        switch self {
        case .defaultIcon: nil
        case .noctalia: "AppIconNoctalia"
        case .daylight: "AppIconDaylight"
        case .catppuccin: "AppIconCatppuccin"
        case .gruvbox: "AppIconGruvbox"
        case .nord: "AppIconNord"
        case .dracula: "AppIconDracula"
        case .solarized: "AppIconSolarized"
        case .highContrast: "AppIconHighContrast"
        }
    }

    public var displayName: String {
        switch self {
        case .defaultIcon: "Default"
        case .noctalia: "Noctalia"
        case .daylight: "Daylight"
        case .catppuccin: "Catppuccin"
        case .gruvbox: "Gruvbox"
        case .nord: "Nord"
        case .dracula: "Dracula"
        case .solarized: "Solarized"
        case .highContrast: "High Contrast"
        }
    }

    /// Primary background hex for Settings icon swatch previews.
    public var previewBgHex: String {
        switch self {
        case .defaultIcon, .noctalia: "#1A1B26"
        case .daylight: "#F7F8FC"
        case .catppuccin: "#1E1E2E"
        case .gruvbox: "#282828"
        case .nord: "#2E3440"
        case .dracula: "#282A36"
        case .solarized: "#002B36"
        case .highContrast: "#000000"
        }
    }

    /// Primary glyph accent hex for Settings icon swatch previews.
    public var previewAccentHex: String {
        switch self {
        case .defaultIcon, .noctalia: "#7AA2F7"
        case .daylight: "#2456C6"
        case .catppuccin: "#89B4FA"
        case .gruvbox: "#B8BB26"
        case .nord: "#88C0D0"
        case .dracula: "#BD93F9"
        case .solarized: "#4AA5E8"
        case .highContrast: "#6BFF8E"
        }
    }

    /// Secondary gradient highlight hex matching the icon's emblem accents.
    public var previewSecondaryHex: String {
        switch self {
        case .defaultIcon, .noctalia: "#A6E3A1"
        case .daylight: "#1B6B3A"
        case .catppuccin: "#CBA6F7"
        case .gruvbox: "#FABD2F"
        case .nord: "#A3BE8C"
        case .dracula: "#50FA7B"
        case .solarized: "#98AE1A"
        case .highContrast: "#8AB4FF"
        }
    }

    /// Resolves the closest bundled alternate app icon for a given `ScalkThemeID`.
    public static func matching(theme: ScalkThemeID) -> ScalkAppIconID {
        switch theme {
        case .auto: .defaultIcon
        case .noctalia: .noctalia
        case .daylight: .daylight
        case .catppuccin: .catppuccin
        case .gruvbox: .gruvbox
        case .nord: .nord
        case .dracula: .dracula
        case .solarizedDark, .solarizedLight: .solarized
        case .highContrast: .highContrast
        }
    }
}

/// Main-actor coordinator for switching bundled iOS alternate Home Screen icons safely and idempotently.
@MainActor
public enum AppIconManager {
    private static let logger = Logger(subsystem: "com.theesfeld.scalk", category: "AppIcon")
    private static var isApplying: Bool = false
    private static var inFlightIcon: ScalkAppIconID?
    private static var queuedIcon: ScalkAppIconID?

    /// Whether the current device and runtime support alternate app icons.
    public static var supportsAlternateIcons: Bool {
        #if canImport(UIKit)
        UIApplication.shared.supportsAlternateIcons
        #else
        false
        #endif
    }

    /// Currently active Home Screen icon reported by UIKit.
    public static var currentIcon: ScalkAppIconID {
        #if canImport(UIKit)
        let activeName = UIApplication.shared.alternateIconName
        return ScalkAppIconID.allCases.first { $0.alternateIconName == activeName } ?? .defaultIcon
        #else
        return .defaultIcon
        #endif
    }

    /// Applies `icon` via `UIApplication.shared.setAlternateIconName(_:)` only when supported
    /// and when the target icon actually differs from the currently active icon.
    /// Coalesces rapid or duplicate requests so async UIKit calls never race or trigger `EAGAIN`.
    public static func apply(_ icon: ScalkAppIconID) {
        #if canImport(UIKit)
        let application = UIApplication.shared
        guard application.supportsAlternateIcons else { return }

        if isApplying {
            if inFlightIcon == icon {
                queuedIcon = nil
            } else {
                queuedIcon = icon
            }
            return
        }

        let targetName = icon.alternateIconName
        guard application.alternateIconName != targetName else { return }

        isApplying = true
        inFlightIcon = icon

        Task { @MainActor in
            do {
                try await application.setAlternateIconName(targetName)
            } catch {
                logger.debug("Alternate icon switch to \(targetName ?? "Primary", privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            }

            isApplying = false
            inFlightIcon = nil

            if let next = queuedIcon {
                queuedIcon = nil
                apply(next)
            }
        }
        #endif
    }

    /// Synchronizes the Home Screen icon with `theme` when `matchIconToTheme` is enabled.
    public static func syncIfNeeded(theme: ScalkThemeID, matchIconToTheme: Bool) {
        guard matchIconToTheme else { return }
        apply(ScalkAppIconID.matching(theme: theme))
    }
}
