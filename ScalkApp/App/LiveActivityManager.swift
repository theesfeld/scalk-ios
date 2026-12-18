// SPDX-License-Identifier: GPL-3.0-or-later
// 🄯 COPYLEFT 2027 william@theesfeld.net — scalk for iOS & iPadOS

import ActivityKit
import Foundation
import Observation

/// Manages the ActivityKit Dynamic Island & Lock Screen Live Activity for `scalk`.
@Observable
@MainActor
public final class LiveActivityManager {
    public static let shared = LiveActivityManager()

    public private(set) var isActive: Bool = false

    public var isSupported: Bool {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    public init() {
        self.isActive = !Activity<ScalkActivityAttributes>.activities.isEmpty
    }

    public func startOrUpdate(
        notebookName: String,
        state: ScalkActivityAttributes.ContentState
    ) {
        guard isSupported else {
            isActive = false
            return
        }

        if !Activity<ScalkActivityAttributes>.activities.isEmpty {
            isActive = true
            Task {
                await Self.updateAllActivities(state: state)
            }
            return
        }

        let attributes = ScalkActivityAttributes(notebookName: notebookName)
        let content = ActivityContent(state: state, staleDate: nil)
        do {
            _ = try Activity<ScalkActivityAttributes>.request(
                attributes: attributes,
                content: content,
                pushType: nil
            )
            isActive = true
        } catch {
            isActive = !Activity<ScalkActivityAttributes>.activities.isEmpty
        }
    }

    public func updateIfActive(state: ScalkActivityAttributes.ContentState) {
        guard !Activity<ScalkActivityAttributes>.activities.isEmpty else {
            isActive = false
            return
        }
        isActive = true
        Task {
            await Self.updateAllActivities(state: state)
        }
    }

    public func stopAll() {
        isActive = false
        Task {
            await Self.endAllActivities()
        }
    }

    nonisolated private static func updateAllActivities(
        state: ScalkActivityAttributes.ContentState
    ) async {
        let content = ActivityContent(state: state, staleDate: nil)
        for activity in Activity<ScalkActivityAttributes>.activities {
            await activity.update(content)
        }
    }

    nonisolated private static func endAllActivities() async {
        for activity in Activity<ScalkActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}
