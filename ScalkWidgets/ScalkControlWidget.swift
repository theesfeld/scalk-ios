// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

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

/// iOS 26 Control Center & Lock Screen button copying the latest scalk answer straight to the clipboard.
struct ScalkCopyControlWidget: ControlWidget {
    static let kind: String = ScalkAppConstants.widgetKindControlCopy

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: CopyLatestResultIntent()) {
                Label("Copy Last Answer", systemImage: "doc.on.doc")
            }
        }
        .displayName("Copy Last Answer")
        .description("Copy your latest scalk calculation result to the clipboard without opening the app.")
    }
}

/// iOS 26 Control Center & Lock Screen button jumping directly into `scalk://open` for quick calculation.
struct ScalkQuickCalcControlWidget: ControlWidget {
    static let kind: String = ScalkAppConstants.widgetKindControlQuickCalc

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: QuickCalculateScalkIntent()) {
                Label("Quick Calculate", systemImage: "plus.forwardslash.minus")
            }
        }
        .displayName("Quick Calculate")
        .description("Jump straight into the scalk scratchpad for a quick calculation.")
    }
}
