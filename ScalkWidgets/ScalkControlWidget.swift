// SPDX-License-Identifier: GPL-3.0-or-later
// 🄯 COPYLEFT 2027 william@theesfeld.net — scalk for iOS & iPadOS

import AppIntents
import SwiftUI
import WidgetKit

/// iOS 26 Control Center, Lock Screen, and Action Button control for instant scalk launch.
/// Uses `OpenScalkIntent` (`supportedModes = .foreground`, `authenticationPolicy = .requiresAuthentication`)
/// so tapping from the Lock Screen triggers Face ID cleanly and opens `scalk` in the foreground.
struct ScalkControlWidget: ControlWidget {
    static let kind: String = ScalkAppConstants.widgetKindControl

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: OpenScalkIntent()) {
                Label("scalk", systemImage: "function")
            }
        }
        .displayName("Open scalk")
        .description("Launch scalk from Control Center, Lock Screen, or the Action Button.")
    }
}
