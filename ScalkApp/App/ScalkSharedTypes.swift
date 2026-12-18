import ActivityKit
import Foundation
import Security
import SwiftUI

/// Constants shared across `ScalkApp` and `ScalkWidgets`.
public enum ScalkAppConstants: Sendable {
    public static let bundleID = "com.theesfeld.scalk"
    public static let widgetBundleID = "com.theesfeld.scalk.widgets"
    public static let sharedKeychainSuffix = "com.theesfeld.scalk.shared"
    public static let sharedKeychainService = "com.theesfeld.scalk.widget.snapshot"
    public static let sharedKeychainAccount = "latest_snapshot_v1"
    public static let sharedSnapshotKey = "scalk.widget.snapshot.v1"
    public static let widgetKindQuick = "com.theesfeld.scalk.widget.quick"
    public static let widgetKindControl = "com.theesfeld.scalk.control.open"
    public static let openURL = URL(string: "scalk://open")!
    public static let handoffActivityType = "com.theesfeld.scalk.notebook"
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

    private static var sharedAccessGroup: String? {
        guard let prefix = Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String,
              !prefix.isEmpty,
              prefix != ".",
              !prefix.contains("$(")
        else {
            return nil
        }
        return "\(prefix)\(ScalkAppConstants.sharedKeychainSuffix)"
    }

    public static func loadFromAppGroup() -> ScalkWidgetSnapshot {
        if let group = sharedAccessGroup,
           let data = readKeychain(accessGroup: group),
           let decoded = try? JSONDecoder().decode(ScalkWidgetSnapshot.self, from: data) {
            return decoded
        }
        if let data = readKeychain(accessGroup: nil),
           let decoded = try? JSONDecoder().decode(ScalkWidgetSnapshot.self, from: data) {
            return decoded
        }
        if let data = UserDefaults.standard.data(forKey: ScalkAppConstants.sharedSnapshotKey),
           let decoded = try? JSONDecoder().decode(ScalkWidgetSnapshot.self, from: data) {
            return decoded
        }
        return .placeholder
    }

    public func saveToAppGroup() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        if let group = Self.sharedAccessGroup {
            let status = Self.upsertKeychain(data, accessGroup: group)
            if status == errSecSuccess {
                return
            }
            if status != errSecMissingEntitlement {
                UserDefaults.standard.set(data, forKey: ScalkAppConstants.sharedSnapshotKey)
                return
            }
        }
        let fallbackStatus = Self.upsertKeychain(data, accessGroup: nil)
        if fallbackStatus != errSecSuccess {
            UserDefaults.standard.set(data, forKey: ScalkAppConstants.sharedSnapshotKey)
        }
    }

    private static func upsertKeychain(_ data: Data, accessGroup: String?) -> OSStatus {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: ScalkAppConstants.sharedKeychainService,
            kSecAttrAccount as String: ScalkAppConstants.sharedKeychainAccount,
        ]
        if let accessGroup {
            query[kSecAttrAccessGroup as String] = accessGroup
        }
        var insert = query
        insert[kSecValueData as String] = data
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(insert as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let attrs: [String: Any] = [
                kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ]
            return SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
        }
        return status
    }

    private static func readKeychain(accessGroup: String?) -> Data? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: ScalkAppConstants.sharedKeychainService,
            kSecAttrAccount as String: ScalkAppConstants.sharedKeychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        if let accessGroup {
            query[kSecAttrAccessGroup as String] = accessGroup
        }
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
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
