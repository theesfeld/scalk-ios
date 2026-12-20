// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

import ActivityKit
import Foundation
import Observation
#if canImport(UIKit)
import UIKit
#endif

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
    @ObservationIgnored private var autoDismissTask: Task<Void, Never>?
    #if canImport(UIKit)
    @ObservationIgnored private var autoDismissBackgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    #endif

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
        cancelScheduledAutoDismiss()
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
        cancelScheduledAutoDismiss()
        isStoppingLocally = true
        isActive = false
        enqueue {
            await Self.endAllActivities()
        }
    }

    /// Schedules an automatic fade-out dismissal of active Live Activities after `seconds`
    /// (default 15s) using an iOS background task so the activity ends cleanly after switching apps.
    public func scheduleAutoDismiss(after seconds: TimeInterval = 15) {
        cancelScheduledAutoDismiss()
        guard isActive || Self.hasRunningActivities() else { return }

        let delay = max(0, seconds)

        #if canImport(UIKit)
        autoDismissBackgroundTaskID = UIApplication.shared.beginBackgroundTask(
            withName: "scalk.island.autofade"
        ) { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.isStoppingLocally = true
                self.isActive = false
                self.autoDismissTask?.cancel()
                self.autoDismissTask = nil
                await Self.endAllActivities()
                self.endAutoDismissBackgroundTask()
            }
        }
        #endif

        autoDismissTask = Task { @MainActor [weak self] in
            if delay > 0 {
                try? await Task.sleep(for: .seconds(delay))
            }
            guard !Task.isCancelled, let self else {
                self?.endAutoDismissBackgroundTask()
                return
            }
            await self.pendingOperationTask?.value
            guard !Task.isCancelled else {
                self.endAutoDismissBackgroundTask()
                return
            }
            self.isStoppingLocally = true
            self.isActive = false
            await Self.endAllActivities()
            guard !Task.isCancelled else {
                self.endAutoDismissBackgroundTask()
                return
            }
            self.refreshActiveState()
            self.autoDismissTask = nil
            self.endAutoDismissBackgroundTask()
        }
    }

    /// Cancels any pending auto-fade timer and ends its associated iOS background task cleanly.
    public func cancelScheduledAutoDismiss() {
        autoDismissTask?.cancel()
        autoDismissTask = nil
        endAutoDismissBackgroundTask()
    }

    private func endAutoDismissBackgroundTask() {
        #if canImport(UIKit)
        if autoDismissBackgroundTaskID != .invalid {
            let taskID = autoDismissBackgroundTaskID
            autoDismissBackgroundTaskID = .invalid
            UIApplication.shared.endBackgroundTask(taskID)
        }
        #endif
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
