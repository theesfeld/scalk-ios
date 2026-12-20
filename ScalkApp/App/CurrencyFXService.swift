// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

import Foundation

/// Strictly opt-in, zero-tracking ECB currency reference rate refresher backed by `api.frankfurter.app`.
/// Never performs any network request unless `preferences.liveFXEnabled == true`.
@MainActor
public final class CurrencyFXService: Sendable {
    public nonisolated static let endpointURL = URL(string: "https://api.frankfurter.app/latest?from=USD")!
    public nonisolated static let staleInterval: TimeInterval = 12 * 60 * 60

    private static var inFlightTask: Task<String?, Never>?

    private struct FrankfurterResponse: Decodable, Sendable {
        let base: String?
        let rates: [String: Double]
    }

    private init() {}

    /// Refreshes live ECB FX rates at most once every 12 hours when `preferences.liveFXEnabled == true`.
    /// Applies any cached rates immediately and never hits the network while opt-in is disabled.
    public static func refreshIfStale(
        preferences: AppPreferences,
        store: ScalkSessionStore
    ) async {
        guard preferences.liveFXEnabled else { return }

        let cachedJSON = preferences.fxRatesJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cachedJSON.isEmpty {
            store.applyCachedFXRates(preferences: preferences)
            if let lastUpdated = preferences.fxRatesUpdatedAt,
               Date().timeIntervalSince(lastUpdated) < staleInterval {
                return
            }
        }

        _ = await refreshNow(preferences: preferences, store: store)
    }

    /// Forces an immediate ECB FX rate fetch when `preferences.liveFXEnabled == true`.
    /// Returns `true` when fresh rates were fetched, persisted, and applied to the Rust engine.
    @discardableResult
    public static func refreshNow(
        preferences: AppPreferences,
        store: ScalkSessionStore
    ) async -> Bool {
        guard preferences.liveFXEnabled else { return false }

        let task: Task<String?, Never>
        if let existing = inFlightTask {
            task = existing
        } else {
            let newTask = Task.detached(priority: .utility) { () -> String? in
                await Self.fetchRatesJSON()
            }
            inFlightTask = newTask
            task = newTask
        }

        let fetchedJSON = await task.value
        if inFlightTask == task {
            inFlightTask = nil
        }

        guard preferences.liveFXEnabled,
              let cleanJSON = fetchedJSON,
              !cleanJSON.isEmpty
        else {
            return false
        }

        preferences.fxRatesJSON = cleanJSON
        preferences.fxRatesUpdatedAt = Date()
        return store.applyCachedFXRates(preferences: preferences)
    }

    /// Pure parser extracting a sanitized `{"EUR":...}` rates JSON object from a Frankfurter API payload.
    public nonisolated static func extractRatesJSON(from data: Data) -> String? {
        guard let decoded = try? JSONDecoder().decode(FrankfurterResponse.self, from: data) else {
            return nil
        }
        var sanitized: [String: Double] = [:]
        sanitized.reserveCapacity(decoded.rates.count + 1)
        for (code, rate) in decoded.rates {
            let key = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard key.count == 3,
                  key.allSatisfy({ $0.isASCII && $0.isLetter }),
                  rate.isFinite,
                  rate > 0
            else {
                continue
            }
            sanitized[key] = rate
        }
        guard !sanitized.isEmpty else { return nil }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let outData = try? encoder.encode(sanitized) else { return nil }
        return String(data: outData, encoding: .utf8)
    }

    private nonisolated static func fetchRatesJSON() async -> String? {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15

        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: endpointURL)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.cachePolicy = .reloadIgnoringLocalCacheData

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode)
            else {
                return nil
            }
            return extractRatesJSON(from: data)
        } catch {
            return nil
        }
    }
}
