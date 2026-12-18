import ActivityKit
import Foundation
import SwiftUI

/// Constants shared across `ScalkApp` and `ScalkWidgets`.
public enum ScalkAppConstants: Sendable {
    public static let bundleID = "com.theesfeld.scalk"
    public static let widgetBundleID = "com.theesfeld.scalk.widgets"
    public static let appGroupID = "group.com.theesfeld.scalk"
    public static let sharedSnapshotKey = "scalk.widget.snapshot.v1"
    public static let widgetKindQuick = "com.theesfeld.scalk.widget.quick"
    public static let widgetKindControl = "com.theesfeld.scalk.control.open"
    public static let openURL = URL(string: "scalk://open")!
    public static let copyleftNotice = "🄯 COPYLEFT 2027 william@theesfeld.net"
}

/// Lightweight snapshot persisted to the shared App Group container for WidgetKit & Live Activities.
public struct ScalkWidgetSnapshot: Codable, Hashable, Sendable {
    public var expression: String
    public var primaryResult: String
    public var secondaryPreview: String?
    public var notebookName: String
    public var themeBgHex: String
    public var themeFgHex: String
    public var outputAccentHex: String
    public var isDark: Bool
    public var exactMode: Bool
    public var isError: Bool
    public var updatedAt: Date

    public init(
        expression: String,
        primaryResult: String,
        secondaryPreview: String? = nil,
        notebookName: String = "Scratchpad",
        themeBgHex: String = "#16161E",
        themeFgHex: String = "#C0CAF5",
        outputAccentHex: String = "#A6E3A1",
        isDark: Bool = true,
        exactMode: Bool = true,
        isError: Bool = false,
        updatedAt: Date = Date()
    ) {
        self.expression = expression
        self.primaryResult = primaryResult
        self.secondaryPreview = secondaryPreview
        self.notebookName = notebookName
        self.themeBgHex = themeBgHex
        self.themeFgHex = themeFgHex
        self.outputAccentHex = outputAccentHex
        self.isDark = isDark
        self.exactMode = exactMode
        self.isError = isError
        self.updatedAt = updatedAt
    }

    public static let placeholder = ScalkWidgetSnapshot(
        expression: "/ 355 226",
        primaryResult: "355/226",
        secondaryPreview: "≈ 1.5707963268",
        notebookName: "Scratchpad",
        themeBgHex: "#16161E",
        themeFgHex: "#C0CAF5",
        outputAccentHex: "#A6E3A1",
        isDark: true,
        exactMode: true,
        isError: false,
        updatedAt: Date()
    )

    public static func loadFromAppGroup() -> ScalkWidgetSnapshot {
        let defaults = UserDefaults(suiteName: ScalkAppConstants.appGroupID) ?? .standard
        guard let data = defaults.data(forKey: ScalkAppConstants.sharedSnapshotKey),
              let decoded = try? JSONDecoder().decode(ScalkWidgetSnapshot.self, from: data)
        else {
            return .placeholder
        }
        return decoded
    }

    public func saveToAppGroup() {
        let defaults = UserDefaults(suiteName: ScalkAppConstants.appGroupID) ?? .standard
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: ScalkAppConstants.sharedSnapshotKey)
        }
    }
}

/// ActivityKit attributes for the scalk Dynamic Island & Lock Screen Live Activity.
public struct ScalkActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        public var expression: String
        public var primaryResult: String
        public var secondaryPreview: String?
        public var accentHex: String
        public var bgHex: String
        public var fgHex: String
        public var isError: Bool
        public var updatedAt: Date

        public init(
            expression: String,
            primaryResult: String,
            secondaryPreview: String? = nil,
            accentHex: String = "#A6E3A1",
            bgHex: String = "#16161E",
            fgHex: String = "#C0CAF5",
            isError: Bool = false,
            updatedAt: Date = Date()
        ) {
            self.expression = expression
            self.primaryResult = primaryResult
            self.secondaryPreview = secondaryPreview
            self.accentHex = accentHex
            self.bgHex = bgHex
            self.fgHex = fgHex
            self.isError = isError
            self.updatedAt = updatedAt
        }
    }

    public var notebookName: String

    public init(notebookName: String = "Scratchpad") {
        self.notebookName = notebookName
    }
}

public extension Color {
    /// Parses a `#RRGGBB` or `RRGGBB` hex string into a SwiftUI `Color`.
    static func scalkHex(_ hex: String, fallback: Color = .primary) -> Color {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        }
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else {
            return fallback
        }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }
}
