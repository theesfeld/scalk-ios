// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Semantic tactile feedback categories for the scalk prefix keypad and controls.
public enum ScalkKeyHapticStyle: Sendable {
    /// Digits (`0`–`9`), decimal `.`, and fraction `/`.
    case digit
    /// Dedicated thumb Space key (`␣`) — crisp light tap.
    case space
    /// Prefix operators (`×`, `÷`, `+`, `−`, `^`).
    case `operator`
    /// Utility keys (`cv`, `fx`, `ans`, `⌨`, `( )`, `AC`).
    case utility
    /// Primary Evaluate (`=`) key — firm rigid click.
    case equals
    /// Destructive action (e.g. long-press Clear Tape).
    case destructive
}

/// Main-actor tactile & acoustic feedback coordinator respecting `AppPreferences.hapticsEnabled`
/// and `AppPreferences.keySoundMode` independently.
/// Lazily allocates UIKit feedback generators and procedural audio voices on demand.
@MainActor
public final class HapticsEngine {
    private weak var preferences: AppPreferences?
    private let fallbackEnabled: @MainActor () -> Bool
    public let soundEngine: SoundEngine

    #if canImport(UIKit)
    private lazy var lightImpact = UIImpactFeedbackGenerator(style: .light)
    private lazy var mediumImpact = UIImpactFeedbackGenerator(style: .medium)
    private lazy var rigidImpact = UIImpactFeedbackGenerator(style: .rigid)
    private lazy var softImpact = UIImpactFeedbackGenerator(style: .soft)
    private lazy var heavyImpact = UIImpactFeedbackGenerator(style: .heavy)
    private lazy var notification = UINotificationFeedbackGenerator()
    private lazy var selection = UISelectionFeedbackGenerator()
    #endif

    public init(preferences: AppPreferences) {
        self.preferences = preferences
        self.fallbackEnabled = { true }
        self.soundEngine = SoundEngine(mode: preferences.keySoundMode)
    }

    public init(isEnabled: @escaping @MainActor () -> Bool = { true }) {
        self.preferences = nil
        self.fallbackEnabled = isEnabled
        self.soundEngine = SoundEngine(mode: .off)
    }

    public var isEnabled: Bool {
        preferences?.hapticsEnabled ?? fallbackEnabled()
    }

    public var soundMode: ScalkKeySoundMode {
        preferences?.keySoundMode ?? soundEngine.mode
    }

    private func activeSoundEngine() -> SoundEngine? {
        let mode = soundMode
        soundEngine.setMode(mode)
        return mode == .off ? nil : soundEngine
    }

    /// Lightweight pre-warm hook for imminent keypad input (avoids eagerly instantiating all generators).
    public func prepare() {
        if isEnabled {
            #if canImport(UIKit)
            lightImpact.prepare()
            #endif
        }
        activeSoundEngine()?.prepare()
    }

    /// Pre-warms light and medium impact generators on touch-down so Taptic Engine has zero cold-start latency.
    public func prepareForKeyPress() {
        if isEnabled {
            #if canImport(UIKit)
            lightImpact.prepare()
            mediumImpact.prepare()
            #endif
        }
        activeSoundEngine()?.prepare()
    }

    /// Trigger a tactile key click by semantic category.
    public func keyClick(_ style: ScalkKeyHapticStyle) {
        switch style {
        case .digit:
            digitTap()
        case .space:
            spaceTap()
        case .operator:
            operatorTap()
        case .utility:
            utilityTap()
        case .equals:
            equalsTap()
        case .destructive:
            destructiveTap()
        }
    }

    /// Crisp light click for digits (`0`–`9`, `.`, `/`).
    public func digitTap() {
        if isEnabled {
            #if canImport(UIKit)
            lightImpact.impactOccurred()
            #endif
        }
        activeSoundEngine()?.playDigit()
    }

    /// Light thumb click for the dedicated Space (`␣`) key.
    public func spaceTap() {
        if isEnabled {
            #if canImport(UIKit)
            lightImpact.impactOccurred(intensity: 0.85)
            #endif
        }
        activeSoundEngine()?.playSpace()
    }

    /// Medium tactile click for prefix operators (`×`, `÷`, `+`, `−`, `^`).
    public func operatorTap() {
        if isEnabled {
            #if canImport(UIKit)
            mediumImpact.impactOccurred()
            #endif
        }
        activeSoundEngine()?.playOperator()
    }

    /// Subtle click for utility pills and smart parens.
    public func utilityTap() {
        if isEnabled {
            #if canImport(UIKit)
            softImpact.impactOccurred(intensity: 0.9)
            #endif
        }
        activeSoundEngine()?.playUtility()
    }

    /// Clean single firm rigid click for Evaluate (`=`).
    public func equalsTap() {
        if isEnabled {
            #if canImport(UIKit)
            rigidImpact.impactOccurred()
            #endif
        }
        activeSoundEngine()?.playEquals()
    }

    /// Distinct heavier thud for destructive actions like clearing the full tape.
    public func destructiveTap() {
        if isEnabled {
            #if canImport(UIKit)
            heavyImpact.impactOccurred(intensity: 0.85)
            #endif
        }
        activeSoundEngine()?.playOperator()
    }

    /// Subtle light selection tick for live drag-to-scrub number adjustments.
    public func scrubTick() {
        if isEnabled {
            #if canImport(UIKit)
            selection.selectionChanged()
            #endif
        }
        activeSoundEngine()?.playScrubTick()
    }

    /// Success notification feedback for completed evaluations or copy actions.
    public func evalSuccess() {
        guard isEnabled else { return }
        #if canImport(UIKit)
        notification.notificationOccurred(.success)
        #endif
    }

    /// Error notification feedback for syntax/domain/dimension evaluation errors.
    public func evalError() {
        if isEnabled {
            #if canImport(UIKit)
            notification.notificationOccurred(.error)
            #endif
        }
        activeSoundEngine()?.playError()
    }

    /// Warning notification feedback (e.g. invalid custom hex or empty input).
    public func evalWarning() {
        if isEnabled {
            #if canImport(UIKit)
            notification.notificationOccurred(.warning)
            #endif
        }
        activeSoundEngine()?.playError()
    }

    /// Subtle selection tick for theme swatches, mode pills, and pickers.
    public func selectionChanged() {
        if isEnabled {
            #if canImport(UIKit)
            selection.selectionChanged()
            #endif
        }
        activeSoundEngine()?.playScrubTick()
    }
}
