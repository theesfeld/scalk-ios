// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

import AppIntents
import SwiftUI

/// Registers scalk App Shortcuts for Siri, Spotlight, and the iPhone Action Button.
public struct ScalkAppShortcuts: AppShortcutsProvider {
    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenScalkIntent(),
            phrases: [
                "Open \(.applicationName)",
                "Launch \(.applicationName) scratchpad"
            ],
            shortTitle: "Open scalk",
            systemImageName: "function"
        )
        AppShortcut(
            intent: EvaluateScalkIntent(),
            phrases: [
                "Calculate with \(.applicationName)",
                "Evaluate in \(.applicationName)",
                "Compute with \(.applicationName)"
            ],
            shortTitle: "Calculate",
            systemImageName: "equal.circle"
        )
        AppShortcut(
            intent: ConvertUnitsIntent(),
            phrases: [
                "Convert units with \(.applicationName)",
                "Unit conversion in \(.applicationName)"
            ],
            shortTitle: "Convert Units",
            systemImageName: "arrow.left.arrow.right"
        )
    }
}

private struct ScalkHandoffSnapshot: Equatable, Sendable {
    let notebookID: UUID
    let title: String
    let bufferText: String
    let inputText: String
}

/// Isolated zero-layout observer that watches `store.inputText` and `store.bufferText` on behalf of
/// `ScalkSceneView` and debounces `@SceneStorage` + Handoff snapshots (450ms) so per-keystroke typing
/// never invalidates the root scene body or cascades re-renders across the tape and keypad.
private struct SceneInputPersistenceObserver: View {
    let store: ScalkSessionStore
    let onDebouncedFlush: @MainActor () -> Void

    @State private var debounceTask: Task<Void, Never>?

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: store.inputText) { _, _ in
                scheduleDebouncedFlush()
            }
            .onChange(of: store.bufferText) { _, _ in
                scheduleDebouncedFlush()
            }
            .onDisappear {
                debounceTask?.cancel()
                debounceTask = nil
            }
    }

    private func scheduleDebouncedFlush() {
        debounceTask?.cancel()
        debounceTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            onDebouncedFlush()
        }
    }
}

/// Per-scene container providing true iPadOS multi-window isolation, `@SceneStorage` restoration,
/// lifecycle persistence flushing, Handoff (`NSUserActivity`), and `scalk://` + `file://` URL handling.
private struct ScalkSceneView: View {
    @Bindable var preferences: AppPreferences
    let haptics: HapticsEngine

    @State private var store: ScalkSessionStore
    @State private var debouncedHandoffSnapshot: ScalkHandoffSnapshot
    @State private var didRestoreSceneState = false

    @Environment(\.scenePhase) private var scenePhase

    @SceneStorage("scalk.activeNotebookID") private var storedNotebookID: String = ""
    @SceneStorage("scalk.inputText") private var storedInputText: String = ""
    @SceneStorage("scalk.isScratchpadMode") private var storedIsScratchpadMode: Bool = false

    init(preferences: AppPreferences, haptics: HapticsEngine) {
        self._preferences = Bindable(wrappedValue: preferences)
        self.haptics = haptics
        let sessionStore = ScalkSessionStore(preferences: preferences)
        self._store = State(initialValue: sessionStore)
        self._debouncedHandoffSnapshot = State(
            initialValue: ScalkHandoffSnapshot(
                notebookID: sessionStore.activeNotebookID,
                title: sessionStore.activeNotebook.title,
                bufferText: sessionStore.bufferText,
                inputText: sessionStore.inputText
            )
        )
    }

    var body: some View {
        ScalkRootView(
            store: store,
            preferences: preferences,
            haptics: haptics
        )
        .background {
            SceneInputPersistenceObserver(store: store) {
                flushSceneStorageAndHandoff()
            }
        }
        .onAppear {
            restoreSceneStateIfNeeded()
        }
        .onChange(of: store.activeNotebookID) { _, newValue in
            storedNotebookID = newValue.uuidString
            refreshHandoffSnapshot()
        }
        .onChange(of: store.isScratchpadMode) { _, newValue in
            storedIsScratchpadMode = newValue
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .active:
                store.handleSceneBecameActive(preferences: preferences)
            case .inactive:
                flushSceneStorageAndHandoff()
                store.flushPersistence()
                store.flushLiveActivityIfActive()
            case .background:
                flushSceneStorageAndHandoff()
                store.flushPersistence()
                store.handleSceneDidEnterBackground(preferences: preferences)
            @unknown default:
                break
            }
        }
        .userActivity(
            ScalkAppConstants.handoffActivityType,
            element: debouncedHandoffSnapshot
        ) { _, activity in
            store.populateUserActivity(activity)
        }
        .onContinueUserActivity(ScalkAppConstants.handoffActivityType) { activity in
            store.restoreFromUserActivity(activity)
            flushSceneStorageAndHandoff()
        }
        .onOpenURL { url in
            store.handleDeepLink(url)
            flushSceneStorageAndHandoff()
        }
    }

    private func flushSceneStorageAndHandoff() {
        let nextNotebookID = store.activeNotebookID.uuidString
        if storedNotebookID != nextNotebookID {
            storedNotebookID = nextNotebookID
        }
        if storedInputText != store.inputText {
            storedInputText = store.inputText
        }
        refreshHandoffSnapshot()
    }

    private func refreshHandoffSnapshot() {
        let next = ScalkHandoffSnapshot(
            notebookID: store.activeNotebookID,
            title: store.activeNotebook.title,
            bufferText: store.bufferText,
            inputText: store.inputText
        )
        if debouncedHandoffSnapshot != next {
            debouncedHandoffSnapshot = next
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
        flushSceneStorageAndHandoff()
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
