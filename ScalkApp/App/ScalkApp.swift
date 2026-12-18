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

private struct ScalkHandoffSnapshot: Equatable, Sendable {
    let notebookID: UUID
    let title: String
    let bufferText: String
    let inputText: String
}

/// Per-scene container providing true iPadOS multi-window isolation, `@SceneStorage` restoration,
/// lifecycle persistence flushing, Handoff (`NSUserActivity`), and `scalk://` + `file://` URL handling.
private struct ScalkSceneView: View {
    @Bindable var preferences: AppPreferences
    let haptics: HapticsEngine

    @State private var store: ScalkSessionStore
    @State private var didRestoreSceneState = false

    @Environment(\.scenePhase) private var scenePhase

    @SceneStorage("scalk.activeNotebookID") private var storedNotebookID: String = ""
    @SceneStorage("scalk.inputText") private var storedInputText: String = ""
    @SceneStorage("scalk.isScratchpadMode") private var storedIsScratchpadMode: Bool = false

    init(preferences: AppPreferences, haptics: HapticsEngine) {
        self._preferences = Bindable(wrappedValue: preferences)
        self.haptics = haptics
        self._store = State(initialValue: ScalkSessionStore(preferences: preferences))
    }

    private var handoffSnapshot: ScalkHandoffSnapshot {
        ScalkHandoffSnapshot(
            notebookID: store.activeNotebookID,
            title: store.activeNotebook.title,
            bufferText: store.bufferText,
            inputText: store.inputText
        )
    }

    var body: some View {
        ScalkRootView(
            store: store,
            preferences: preferences,
            haptics: haptics
        )
        .onAppear {
            restoreSceneStateIfNeeded()
        }
        .onChange(of: store.activeNotebookID) { _, newValue in
            storedNotebookID = newValue.uuidString
        }
        .onChange(of: store.inputText) { _, newValue in
            storedInputText = newValue
        }
        .onChange(of: store.isScratchpadMode) { _, newValue in
            storedIsScratchpadMode = newValue
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .active:
                store.handleSceneBecameActive(preferences: preferences)
            case .inactive:
                store.flushPersistence()
                store.flushLiveActivityIfActive()
            case .background:
                store.flushPersistence()
                store.handleSceneDidEnterBackground(preferences: preferences)
            @unknown default:
                break
            }
        }
        .userActivity(
            ScalkAppConstants.handoffActivityType,
            element: handoffSnapshot
        ) { _, activity in
            store.populateUserActivity(activity)
        }
        .onContinueUserActivity(ScalkAppConstants.handoffActivityType) { activity in
            store.restoreFromUserActivity(activity)
            storedNotebookID = store.activeNotebookID.uuidString
            storedInputText = store.inputText
        }
        .onOpenURL { url in
            store.handleDeepLink(url)
            storedNotebookID = store.activeNotebookID.uuidString
            storedInputText = store.inputText
        }
    }

    private func restoreSceneStateIfNeeded() {
        guard !didRestoreSceneState else { return }
        didRestoreSceneState = true

        if !storedNotebookID.isEmpty,
           let restoredID = UUID(uuidString: storedNotebookID),
           restoredID != store.activeNotebookID,
           store.notebooks.contains(where: { $0.id == restoredID }) {
            store.selectNotebook(restoredID)
        }
        if !storedInputText.isEmpty {
            store.inputText = storedInputText
        }
        store.isScratchpadMode = storedIsScratchpadMode
        storedNotebookID = store.activeNotebookID.uuidString
    }
}

@main
struct ScalkApp: App {
    @State private var preferences: AppPreferences
    private let haptics: HapticsEngine

    init() {
        let prefs = AppPreferences()
        let hapticsEngine = HapticsEngine(preferences: prefs)
        _preferences = State(initialValue: prefs)
        self.haptics = hapticsEngine
    }

    var body: some Scene {
        WindowGroup {
            ScalkSceneView(
                preferences: preferences,
                haptics: haptics
            )
        }
    }
}
