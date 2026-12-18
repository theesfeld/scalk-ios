// SPDX-License-Identifier: GPL-3.0-or-later
// 🄯 COPYLEFT 2027 william@theesfeld.net — scalk for iOS & iPadOS

import AppIntents
import SwiftUI
import WidgetKit

struct ScalkQuickEntry: TimelineEntry, Sendable {
    let date: Date
    let snapshot: ScalkWidgetSnapshot
}

struct ScalkQuickProvider: TimelineProvider {
    func placeholder(in context: Context) -> ScalkQuickEntry {
        ScalkQuickEntry(date: Date(), snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (ScalkQuickEntry) -> Void) {
        let snapshot = context.isPreview ? .placeholder : ScalkWidgetSnapshot.loadFromAppGroup()
        completion(ScalkQuickEntry(date: Date(), snapshot: snapshot))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ScalkQuickEntry>) -> Void) {
        let snapshot = ScalkWidgetSnapshot.loadFromAppGroup()
        let entry = ScalkQuickEntry(date: Date(), snapshot: snapshot)
        completion(Timeline(entries: [entry], policy: .never))
    }
}

struct ScalkQuickWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode
    let entry: ScalkQuickEntry

    private var isFullColor: Bool {
        renderingMode == .fullColor
    }

    private var bgColor: Color {
        Color.scalkHex(entry.snapshot.themeBgHex, fallback: Color(red: 0.086, green: 0.086, blue: 0.118))
    }

    private var fgColor: Color {
        Color.scalkHex(entry.snapshot.themeFgHex, fallback: .primary)
    }

    private var accentColor: Color {
        entry.snapshot.isError
            ? Color.scalkHex("#F7768E", fallback: .red)
            : Color.scalkHex(entry.snapshot.outputAccentHex, fallback: .green)
    }

    private var resolvedFgColor: Color {
        isFullColor ? fgColor : Color.primary
    }

    private var resolvedAccentColor: Color {
        isFullColor ? accentColor : Color.primary
    }

    /// Suppresses legacy `"= 0x..."` / `"≈ 0b..."` prefixed radix leaks from stale snapshots
    /// while preserving decimal previews and intentionally enabled base chips from the main app.
    private var visibleSecondaryPreview: String? {
        guard !entry.snapshot.isError,
              let raw = entry.snapshot.secondaryPreview?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty
        else {
            return nil
        }
        let lower = raw.lowercased()
        if lower.hasPrefix("=") || lower.hasPrefix("≈") {
            var body = String(lower.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            if body.hasPrefix("-") || body.hasPrefix("+") {
                body.removeFirst()
            }
            if body.hasPrefix("0x") || body.hasPrefix("0b") || body.hasPrefix("0o") {
                return nil
            }
        }
        return raw
    }

    var body: some View {
        switch family {
        case .systemSmall:
            smallView
        case .systemMedium:
            mediumView
        case .accessoryRectangular:
            accessoryRectangularView
        case .accessoryCircular:
            accessoryCircularView
        default:
            smallView
        }
    }

    private var smallView: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text("λ")
                    .font(.system(.subheadline, design: .monospaced).weight(.bold))
                    .foregroundStyle(resolvedAccentColor)
                    .widgetAccentable()
                Text("scalk")
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                    .foregroundStyle(resolvedFgColor.opacity(0.8))
                Spacer(minLength: 0)
                Text(entry.snapshot.exactMode ? "EXACT" : "FLOAT")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(resolvedFgColor.opacity(0.6))
            }

            Spacer(minLength: 2)

            Text(entry.snapshot.expression)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(resolvedFgColor.opacity(0.75))
                .lineLimit(2)

            Text(entry.snapshot.primaryResult)
                .font(.system(.title3, design: .monospaced).weight(.bold))
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(resolvedAccentColor)
                .widgetAccentable()
                .lineLimit(2)
                .minimumScaleFactor(0.65)

            if let secondary = visibleSecondaryPreview {
                Text(secondary)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(resolvedFgColor.opacity(0.65))
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .containerBackground(for: .widget) {
            if isFullColor {
                bgColor
            } else {
                Color.clear
            }
        }
        .widgetURL(ScalkAppConstants.openURL)
    }

    private var mediumView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("λ")
                    .font(.system(.headline, design: .monospaced).weight(.bold))
                    .foregroundStyle(resolvedAccentColor)
                    .widgetAccentable()
                Text("scalk")
                    .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                    .foregroundStyle(resolvedFgColor)
                Text("·")
                    .foregroundStyle(resolvedFgColor.opacity(0.4))
                Text(entry.snapshot.notebookName)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(resolvedFgColor.opacity(0.65))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(entry.snapshot.exactMode ? "Exact" : "Float")
                    .font(.system(.caption2, design: .monospaced).weight(.medium))
                    .foregroundStyle(resolvedAccentColor)
                    .widgetAccentable()
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background {
                        if isFullColor {
                            Capsule().fill(accentColor.opacity(0.14))
                        } else {
                            Capsule().strokeBorder(Color.primary.opacity(0.28), lineWidth: 0.75)
                        }
                    }
            }

            Spacer(minLength: 0)

            Text(entry.snapshot.expression)
                .font(.system(.callout, design: .monospaced))
                .foregroundStyle(resolvedFgColor.opacity(0.85))
                .lineLimit(1)

            HStack(alignment: .center, spacing: 8) {
                Text("; =>")
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(resolvedFgColor.opacity(0.45))
                Text(entry.snapshot.primaryResult)
                    .font(.system(.title2, design: .monospaced).weight(.bold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(resolvedAccentColor)
                    .widgetAccentable()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Spacer(minLength: 4)
                Button(intent: CopyLatestResultIntent()) {
                    Label("Copy", systemImage: "doc.on.doc")
                        .font(.system(.caption2, design: .monospaced).weight(.semibold))
                        .foregroundStyle(resolvedAccentColor)
                        .widgetAccentable()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background {
                            if isFullColor {
                                Capsule().fill(accentColor.opacity(0.14))
                            } else {
                                Capsule().strokeBorder(Color.primary.opacity(0.28), lineWidth: 0.75)
                            }
                        }
                }
                .buttonStyle(.plain)
                .invalidatableContent()
            }

            if let secondary = visibleSecondaryPreview {
                Text(secondary)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(resolvedFgColor.opacity(0.68))
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .containerBackground(for: .widget) {
            if isFullColor {
                bgColor
            } else {
                Color.clear
            }
        }
        .widgetURL(ScalkAppConstants.openURL)
    }

    private var accessoryRectangularView: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text("λ")
                    .font(.system(.caption, design: .monospaced).weight(.bold))
                    .widgetAccentable()
                Text(entry.snapshot.expression)
                    .font(.system(.caption2, design: .monospaced))
                    .lineLimit(1)
            }
            .foregroundStyle(.secondary)

            Text("=> \(entry.snapshot.primaryResult)")
                .font(.system(.headline, design: .monospaced).weight(.bold))
                .monospacedDigit()
                .contentTransition(.numericText())
                .widgetAccentable()
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            if let secondary = visibleSecondaryPreview {
                Text(secondary)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .containerBackground(for: .widget) {
            Color.clear
        }
        .widgetURL(ScalkAppConstants.openURL)
    }

    private var accessoryCircularView: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 1) {
                Text("λ")
                    .font(.system(.headline, design: .monospaced).weight(.bold))
                    .widgetAccentable()
                Text(entry.snapshot.primaryResult)
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .widgetAccentable()
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                    .padding(.horizontal, 4)
            }
        }
        .containerBackground(for: .widget) {
            Color.clear
        }
        .widgetURL(ScalkAppConstants.openURL)
    }
}

struct ScalkQuickWidget: Widget {
    let kind: String = ScalkAppConstants.widgetKindQuick

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ScalkQuickProvider()) { entry in
            ScalkQuickWidgetView(entry: entry)
        }
        .configurationDisplayName("scalk Scratchpad")
        .description("See your latest exact expression and result and jump straight into scalk.")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .accessoryRectangular,
            .accessoryCircular
        ])
    }
}
