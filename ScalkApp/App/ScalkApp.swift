// SPDX-License-Identifier: GPL-3.0-or-later
// 🄯 COPYLEFT 2027 william@theesfeld.net — scalk for iOS & iPadOS

import AppIntents
import SwiftUI

/// Registers scalk App Shortcuts for Siri, Spotlight, and the iPhone Action Button.
public struct ScalkAppShortcuts: AppShortcutsProvider {
    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenScalkIntent(),
            phrases: [
                "Open \(.applicationName)",
                "Calculate with \(.applicationName)",
                "Launch \(.applicationName) scratchpad"
            ],
            shortTitle: "Open scalk",
            systemImageName: "function"
        )
    }
}

@main
struct ScalkApp: App {
    @State private var preferences: AppPreferences
    @State private var haptics: HapticsEngine
    @State private var store: ScalkSessionStore

    init() {
        let prefs = AppPreferences()
        let hapticsEngine = HapticsEngine(preferences: prefs)
        let sessionStore = ScalkSessionStore()
        sessionStore.applyPreferences(prefs)
        _preferences = State(initialValue: prefs)
        _haptics = State(initialValue: hapticsEngine)
        _store = State(initialValue: sessionStore)
    }

    var body: some Scene {
        WindowGroup {
            ScalkRootView(
                store: store,
                preferences: preferences,
                haptics: haptics
            )
            .onOpenURL { url in
                store.handleDeepLink(url)
            }
        }
    }
}
