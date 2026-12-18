// SPDX-License-Identifier: GPL-3.0-or-later
// 🄯 COPYLEFT 2027 william@theesfeld.net — scalk for iOS & iPadOS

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

/// Main-actor tactile feedback coordinator strictly respecting `AppPreferences.hapticsEnabled`.
/// Lazily allocates UIKit feedback generators on demand and avoids post-tap `.prepare()` battery drain.
@MainActor
public final class HapticsEngine {
    private weak var preferences: AppPreferences?
    private let fallbackEnabled: @MainActor () -> Bool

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
    }

    public init(isEnabled: @escaping @MainActor () -> Bool = { true }) {
        self.preferences = nil
        self.fallbackEnabled = isEnabled
    }

    public var isEnabled: Bool {
        preferences?.hapticsEnabled ?? fallbackEnabled()
    }

    /// Lightweight pre-warm hook for imminent keypad input (avoids eagerly instantiating all generators).
    public func prepare() {
        guard isEnabled else { return }
        #if canImport(UIKit)
        lightImpact.prepare()
        #endif
    }

    /// Pre-warms light and medium impact generators on touch-down so Taptic Engine has zero cold-start latency.
    public func prepareForKeyPress() {
        guard isEnabled else { return }
        #if canImport(UIKit)
        lightImpact.prepare()
        mediumImpact.prepare()
        #endif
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
        guard isEnabled else { return }
        #if canImport(UIKit)
        lightImpact.impactOccurred()
        #endif
    }

    /// Light thumb click for the dedicated Space (`␣`) key.
    public func spaceTap() {
        guard isEnabled else { return }
        #if canImport(UIKit)
        lightImpact.impactOccurred(intensity: 0.85)
        #endif
    }

    /// Medium tactile click for prefix operators (`×`, `÷`, `+`, `−`, `^`).
    public func operatorTap() {
        guard isEnabled else { return }
        #if canImport(UIKit)
        mediumImpact.impactOccurred()
        #endif
    }

    /// Subtle click for utility pills and smart parens.
    public func utilityTap() {
        guard isEnabled else { return }
        #if canImport(UIKit)
        softImpact.impactOccurred(intensity: 0.9)
        #endif
    }

    /// Clean single firm rigid click for Evaluate (`=`).
    public func equalsTap() {
        guard isEnabled else { return }
        #if canImport(UIKit)
        rigidImpact.impactOccurred()
        #endif
    }

    /// Distinct heavier thud for destructive actions like clearing the full tape.
    public func destructiveTap() {
        guard isEnabled else { return }
        #if canImport(UIKit)
        heavyImpact.impactOccurred(intensity: 0.85)
        #endif
    }

    /// Subtle light selection tick for live drag-to-scrub number adjustments.
    public func scrubTick() {
        guard isEnabled else { return }
        #if canImport(UIKit)
        selection.selectionChanged()
        #endif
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
        guard isEnabled else { return }
        #if canImport(UIKit)
        notification.notificationOccurred(.error)
        #endif
    }

    /// Warning notification feedback (e.g. invalid custom hex or empty input).
    public func evalWarning() {
        guard isEnabled else { return }
        #if canImport(UIKit)
        notification.notificationOccurred(.warning)
        #endif
    }

    /// Subtle selection tick for theme swatches, mode pills, and pickers.
    public func selectionChanged() {
        guard isEnabled else { return }
        #if canImport(UIKit)
        selection.selectionChanged()
        #endif
    }
}
