// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

import AppIntents
import Observation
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

// MARK: - iPadOS & macOS Menu Bar Command Routing

/// Per-scene `@MainActor` command context published via `.focusedSceneValue` so iPadOS
/// menu bar commands and hardware keyboard shortcuts target the active window cleanly.
@Observable
@MainActor
public final class ScalkSceneCommandContext {
    public let store: ScalkSessionStore
    public let haptics: HapticsEngine

    public private(set) var openConverterTrigger: Int = 0
    public private(set) var openFunctionsTrigger: Int = 0
    public private(set) var openAppearanceTrigger: Int = 0

    public init(store: ScalkSessionStore, haptics: HapticsEngine) {
        self.store = store
        self.haptics = haptics
    }

    public var canCopyLastAnswer: Bool {
        store.lastResult?.ok == true
    }

    public var canClearTape: Bool {
        !store.entries.isEmpty || !store.bufferText.isEmpty || !store.inputText.isEmpty
    }

    public var isScratchpadMode: Bool {
        store.isScratchpadMode
    }

    public func createNewNotebook() {
        haptics.utilityTap()
        store.createNotebook()
    }

    public func requestUnitConverter() {
        haptics.utilityTap()
        openConverterTrigger += 1
    }

    public func requestFunctions() {
        haptics.utilityTap()
        openFunctionsTrigger += 1
    }

    public func requestAppearance() {
        haptics.utilityTap()
        openAppearanceTrigger += 1
    }

    public func toggleScratchpadMode() {
        haptics.utilityTap()
        withAnimation(.spring(duration: 0.28)) {
            store.isScratchpadMode.toggle()
        }
    }

    public func copyLastAnswer() {
        guard let last = store.lastResult, last.ok else { return }
        haptics.evalSuccess()
        let payload = last.copyAscii.isEmpty ? last.primary : last.copyAscii
        store.copyText(payload, label: "Copied \(last.primary)")
    }

    public func clearTape() {
        haptics.destructiveTap()
        store.clearTapeWithUndo()
    }
}

private struct ScalkSceneCommandContextKey: FocusedValueKey {
    typealias Value = ScalkSceneCommandContext
}

extension FocusedValues {
    public var scalkCommandContext: ScalkSceneCommandContext? {
        get { self[ScalkSceneCommandContextKey.self] }
        set { self[ScalkSceneCommandContextKey.self] = newValue }
    }
}

private struct ScalkMenuCommands: Commands {
    @FocusedValue(\.scalkCommandContext) private var commandContext

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button {
                commandContext?.requestAppearance()
            } label: {
                Label("Appearance & Settings…", systemImage: "paintbrush")
            }
            .keyboardShortcut(",", modifiers: .command)
            .disabled(commandContext == nil)
        }

        CommandGroup(replacing: .newItem) {
            Button {
                commandContext?.createNewNotebook()
            } label: {
                Label("New Notebook", systemImage: "doc.badge.plus")
            }
            .keyboardShortcut("n", modifiers: .command)
            .disabled(commandContext == nil)
        }

        CommandGroup(after: .pasteboard) {
            Button {
                commandContext?.copyLastAnswer()
            } label: {
                Label("Copy Last Answer", systemImage: "doc.on.doc")
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .disabled(commandContext?.canCopyLastAnswer != true)
        }

        CommandMenu("Calculate") {
            Button {
                commandContext?.requestUnitConverter()
            } label: {
                Label("Unit Converter…", systemImage: "arrow.left.arrow.right")
            }
            .keyboardShortcut("u", modifiers: [.command, .shift])
            .disabled(commandContext == nil)

            Button {
                commandContext?.requestFunctions()
            } label: {
                Label("Functions & Templates…", systemImage: "function")
            }
            .keyboardShortcut("f", modifiers: [.command, .shift])
            .disabled(commandContext == nil)

            Divider()

            Button {
                commandContext?.toggleScratchpadMode()
            } label: {
                Label(
                    commandContext?.isScratchpadMode == true
                        ? "Show Calculator Keypad"
                        : "Toggle Scratchpad Mode",
                    systemImage: commandContext?.isScratchpadMode == true
                        ? "keyboard"
                        : "note.text"
                )
            }
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .disabled(commandContext == nil)

            Divider()

            Button(role: .destructive) {
                commandContext?.clearTape()
            } label: {
                Label("Clear Tape", systemImage: "trash")
            }
            .disabled(commandContext?.canClearTape != true)
        }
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
        .commands {
            ScalkMenuCommands()
        }
    }
}
