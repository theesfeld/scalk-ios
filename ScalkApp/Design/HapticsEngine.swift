// SPDX-License-Identifier: GPL-3.0-or-later
// 🄯 COPYLEFT 2027 william@theesfeld.net — scalk for iOS & iPadOS

import Foundation
import Observation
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
@Observable
@MainActor
public final class HapticsEngine {
    @ObservationIgnored private weak var preferences: AppPreferences?
    @ObservationIgnored private let fallbackEnabled: @MainActor () -> Bool

    #if canImport(UIKit)
    @ObservationIgnored private let lightImpact = UIImpactFeedbackGenerator(style: .light)
    @ObservationIgnored private let mediumImpact = UIImpactFeedbackGenerator(style: .medium)
    @ObservationIgnored private let rigidImpact = UIImpactFeedbackGenerator(style: .rigid)
    @ObservationIgnored private let softImpact = UIImpactFeedbackGenerator(style: .soft)
    @ObservationIgnored private let heavyImpact = UIImpactFeedbackGenerator(style: .heavy)
    @ObservationIgnored private let notification = UINotificationFeedbackGenerator()
    @ObservationIgnored private let selection = UISelectionFeedbackGenerator()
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

    /// Pre-warm Taptic Engine generators for zero-latency rapid keypad entry.
    public func prepare() {
        guard isEnabled else { return }
        #if canImport(UIKit)
        lightImpact.prepare()
        mediumImpact.prepare()
        rigidImpact.prepare()
        notification.prepare()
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
        lightImpact.prepare()
        #endif
    }

    /// Light thumb click for the dedicated Space (`␣`) key.
    public func spaceTap() {
        guard isEnabled else { return }
        #if canImport(UIKit)
        lightImpact.impactOccurred(intensity: 0.85)
        lightImpact.prepare()
        #endif
    }

    /// Medium tactile click for prefix operators (`×`, `÷`, `+`, `−`, `^`).
    public func operatorTap() {
        guard isEnabled else { return }
        #if canImport(UIKit)
        mediumImpact.impactOccurred()
        mediumImpact.prepare()
        #endif
    }

    /// Subtle click for utility pills and smart parens.
    public func utilityTap() {
        guard isEnabled else { return }
        #if canImport(UIKit)
        softImpact.impactOccurred(intensity: 0.9)
        softImpact.prepare()
        #endif
    }

    /// Firm rigid click for Evaluate (`=`).
    public func equalsTap() {
        guard isEnabled else { return }
        #if canImport(UIKit)
        rigidImpact.impactOccurred()
        rigidImpact.prepare()
        #endif
    }

    /// Distinct heavier thud for destructive actions like clearing the full tape.
    public func destructiveTap() {
        guard isEnabled else { return }
        #if canImport(UIKit)
        heavyImpact.impactOccurred(intensity: 0.85)
        heavyImpact.prepare()
        #endif
    }

    /// Success notification feedback for completed evaluations or copy actions.
    public func evalSuccess() {
        guard isEnabled else { return }
        #if canImport(UIKit)
        notification.notificationOccurred(.success)
        notification.prepare()
        #endif
    }

    /// Error notification feedback for syntax/domain/dimension evaluation errors.
    public func evalError() {
        guard isEnabled else { return }
        #if canImport(UIKit)
        notification.notificationOccurred(.error)
        notification.prepare()
        #endif
    }

    /// Warning notification feedback (e.g. invalid custom hex or empty input).
    public func evalWarning() {
        guard isEnabled else { return }
        #if canImport(UIKit)
        notification.notificationOccurred(.warning)
        notification.prepare()
        #endif
    }

    /// Subtle selection tick for theme swatches, mode pills, and pickers.
    public func selectionChanged() {
        guard isEnabled else { return }
        #if canImport(UIKit)
        selection.selectionChanged()
        selection.prepare()
        #endif
    }
}
