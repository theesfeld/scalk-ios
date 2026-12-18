import AppIntents
import SwiftUI
import WidgetKit

/// iOS 18+/26+ Control Center, Lock Screen, and Action Button control for instant scalk launch.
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
