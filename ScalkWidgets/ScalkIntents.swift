import AppIntents
import Foundation

/// AppIntent launching scalk directly from Control Center, Lock Screen, Action Button, or Siri.
/// Compiled into both `ScalkApp` and `ScalkWidgets` so ControlWidget actions open the main app seamlessly.
public struct OpenScalkIntent: AppIntent {
    public static let title: LocalizedStringResource = "Open scalk"
    public static let description = IntentDescription(
        "Launch the scalk exact symbolic and scientific calculator immediately."
    )
    public static let openAppWhenRun: Bool = true

    public init() {}

    public func perform() async throws -> some IntentResult {
        .result()
    }
}
