// SPDX-License-Identifier: GPL-3.0-or-later
// 🄯 COPYLEFT 2027 william@theesfeld.net — scalk for iOS & iPadOS

import ActivityKit
import Foundation
import Observation

/// Manages the ActivityKit Dynamic Island & Lock Screen Live Activity for `scalk`.
/// Observes `activityUpdates` and `activityStateUpdates` so Lock Screen swipe-dismissal and
/// expanded `×` dismissal update `isActive` immediately and notify `onExternalDismiss` (preventing
/// zombie resurrection), enforces explicit `staleDate` timeouts, and serializes updates cleanly.
@Observable
@MainActor
public final class LiveActivityManager {
    public static let shared = LiveActivityManager()

    public private(set) var isActive: Bool = false

    @ObservationIgnored public var onExternalDismiss: (@MainActor () -> Void)?
    @ObservationIgnored private var pendingOperationTask: Task<Void, Never>?
    @ObservationIgnored private var activityUpdatesTask: Task<Void, Never>?
    @ObservationIgnored private var stateObserverTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var isStoppingLocally = false

    public var isSupported: Bool {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    public init() {
        self.isActive = Self.hasRunningActivities()
        startObservingActivities()
    }

    public func startOrUpdate(
        notebookName: String,
        state: ScalkActivityAttributes.ContentState,
        staleDate: Date?
    ) {
        guard isSupported else {
            isActive = false
            return
        }

        isStoppingLocally = false

        if Self.hasRunningActivities() {
            isActive = true
            enqueue {
                await Self.updateAllActivities(state: state, staleDate: staleDate)
            }
            return
        }

        let attributes = ScalkActivityAttributes(notebookName: notebookName)
        let content = ActivityContent(state: state, staleDate: staleDate)
        do {
            let activity = try Activity<ScalkActivityAttributes>.request(
                attributes: attributes,
                content: content,
                pushType: nil
            )
            isActive = true
            observeState(of: activity)
        } catch {
            refreshActiveState()
        }
    }

    public func updateIfActive(
        state: ScalkActivityAttributes.ContentState,
        staleDate: Date?
    ) {
        guard Self.hasRunningActivities() else {
            isActive = false
            return
        }
        isActive = true
        enqueue {
            await Self.updateAllActivities(state: state, staleDate: staleDate)
        }
    }

    /// Flushes the latest state immediately without waiting behind debounced UI tasks (for `.inactive` flush).
    public func updateIfActiveImmediately(
        state: ScalkActivityAttributes.ContentState,
        staleDate: Date?
    ) {
        guard Self.hasRunningActivities() else {
            isActive = false
            return
        }
        isActive = true
        enqueue {
            await Self.updateAllActivities(state: state, staleDate: staleDate)
        }
    }

    /// Silently ends any activity that has already aged into `.stale` when the user returns to `scalk`.
    public func endIfStale() {
        let hasStale = Activity<ScalkActivityAttributes>.activities.contains {
            $0.activityState == .stale
        }
        guard hasStale else {
            refreshActiveState()
            return
        }
        isStoppingLocally = true
        enqueue {
            await Self.endStaleActivities()
        }
        refreshActiveState()
    }

    public func stopAll() {
        isStoppingLocally = true
        isActive = false
        enqueue {
            await Self.endAllActivities()
        }
    }

    // MARK: - Observation & Serialized Task Queue

    private func startObservingActivities() {
        for activity in Activity<ScalkActivityAttributes>.activities {
            observeState(of: activity)
        }

        activityUpdatesTask?.cancel()
        activityUpdatesTask = Task { @MainActor [weak self] in
            for await activity in Activity<ScalkActivityAttributes>.activityUpdates {
                guard let self, !Task.isCancelled else { break }
                self.observeState(of: activity)
                self.refreshActiveState()
            }
        }
    }

    private func observeState(of activity: Activity<ScalkActivityAttributes>) {
        let id = activity.id
        guard stateObserverTasks[id] == nil else { return }

        stateObserverTasks[id] = Task { @MainActor [weak self] in
            for await state in activity.activityStateUpdates {
                guard let self, !Task.isCancelled else { break }
                let wasActive = self.isActive
                self.refreshActiveState()
                if state == .ended || state == .dismissed {
                    self.stateObserverTasks.removeValue(forKey: id)
                    if !self.isActive && (wasActive || !self.isStoppingLocally) && !self.isStoppingLocally {
                        self.onExternalDismiss?()
                    }
                    if !self.isActive {
                        self.isStoppingLocally = false
                    }
                    break
                }
            }
            self?.stateObserverTasks.removeValue(forKey: id)
            self?.refreshActiveState()
        }
    }

    private func refreshActiveState() {
        isActive = Self.hasRunningActivities()
    }

    private func enqueue(_ operation: @escaping @Sendable () async -> Void) {
        let previous = pendingOperationTask
        pendingOperationTask = Task {
            await previous?.value
            await operation()
        }
    }

    private static func hasRunningActivities() -> Bool {
        Activity<ScalkActivityAttributes>.activities.contains { activity in
            activity.activityState == .active || activity.activityState == .stale
        }
    }

    nonisolated private static func updateAllActivities(
        state: ScalkActivityAttributes.ContentState,
        staleDate: Date?
    ) async {
        let content = ActivityContent(state: state, staleDate: staleDate)
        for activity in Activity<ScalkActivityAttributes>.activities
        where activity.activityState == .active || activity.activityState == .stale {
            await activity.update(content)
        }
    }

    nonisolated private static func endStaleActivities() async {
        for activity in Activity<ScalkActivityAttributes>.activities
        where activity.activityState == .stale {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    nonisolated private static func endAllActivities() async {
        for activity in Activity<ScalkActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}
