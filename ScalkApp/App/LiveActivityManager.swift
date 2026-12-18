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

        let content = ActivityContent(state: state, staleDate: nil)
        let existing = Activity<ScalkActivityAttributes>.activities

        if let active = existing.first {
            isActive = true
            Task {
                await active.update(content)
            }
            return
        }

        let attributes = ScalkActivityAttributes(notebookName: notebookName)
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
        let existing = Activity<ScalkActivityAttributes>.activities
        guard !existing.isEmpty else {
            isActive = false
            return
        }
        isActive = true
        let content = ActivityContent(state: state, staleDate: nil)
        for activity in existing {
            Task {
                await activity.update(content)
            }
        }
    }

    public func stopAll() {
        let existing = Activity<ScalkActivityAttributes>.activities
        isActive = false
        for activity in existing {
            Task {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }
}
