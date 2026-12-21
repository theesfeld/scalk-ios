// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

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
            ? Color.scalkHex(entry.snapshot.isDark ? "#F7768E" : "#C62828", fallback: .red)
            : Color.scalkHex(entry.snapshot.outputAccentHex, fallback: .green)
    }

    private var unitColor: Color {
        Color.scalkHex(entry.snapshot.unitTokHex, fallback: accentColor)
    }

    private var resolvedFgColor: Color {
        isFullColor ? fgColor : Color.primary
    }

    private var resolvedAccentColor: Color {
        isFullColor ? accentColor : Color.primary
    }

    private var resolvedUnitColor: Color {
        isFullColor ? unitColor : Color.primary
    }

    private var formattedPrimaryResult: String {
        ScalkNumberDisplayFormatter.format(
            entry.snapshot.primaryResult,
            style: entry.snapshot.thousandsSeparator
        )
    }

    private var primaryParts: (value: String, unit: String?) {
        if entry.snapshot.isError {
            return (entry.snapshot.primaryResult, nil)
        }
        let split = ScalkCompactResultFormatter.splitUnitSuffix(from: entry.snapshot.primaryResult)
        let formattedValue = ScalkNumberDisplayFormatter.format(
            split.value,
            style: entry.snapshot.thousandsSeparator
        )
        return (formattedValue, split.unit)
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
        return ScalkNumberDisplayFormatter.format(raw, style: entry.snapshot.thousandsSeparator)
    }

    var body: some View {
        switch family {
        case .systemSmall:
            smallView
        case .systemMedium:
            mediumView
        case .systemLarge:
            largeView
        case .accessoryRectangular:
            accessoryRectangularView
        case .accessoryCircular:
            accessoryCircularView
        default:
            smallView
        }
    }

    @ViewBuilder
    private func unitBadge(_ unit: String, fontSize: CGFloat) -> some View {
        Text(unit)
            .font(.scalkWidgetMono(size: fontSize, weight: .semibold))
            .foregroundStyle(resolvedUnitColor)
            .widgetAccentable()
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background {
                if isFullColor {
                    Capsule().fill(unitColor.opacity(entry.snapshot.isDark ? 0.16 : 0.14))
                } else {
                    Capsule().strokeBorder(Color.primary.opacity(0.32), lineWidth: 0.75)
                }
            }
            .overlay {
                if isFullColor {
                    Capsule().strokeBorder(unitColor.opacity(0.32), lineWidth: 0.5)
                }
            }
    }

    private func quickTransformPill(
        label: String,
        transform: String,
        accessibilityLabel: String,
        fontSize: CGFloat = 9.5,
        verticalPadding: CGFloat = 5
    ) -> some View {
        Button(intent: QuickTransformResultIntent(transform: transform)) {
            Text(label)
                .font(.scalkWidgetMono(size: fontSize, weight: .semibold))
                .foregroundStyle(resolvedFgColor.opacity(entry.snapshot.isError ? 0.42 : 0.90))
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 4)
                .padding(.vertical, verticalPadding)
                .background {
                    if isFullColor {
                        Capsule().fill(fgColor.opacity(entry.snapshot.isDark ? 0.10 : 0.07))
                    } else {
                        Capsule().strokeBorder(Color.primary.opacity(0.28), lineWidth: 0.75)
                    }
                }
                .overlay {
                    if isFullColor {
                        Capsule().strokeBorder(
                            fgColor.opacity(entry.snapshot.isDark ? 0.18 : 0.14),
                            lineWidth: 0.5
                        )
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(entry.snapshot.isError)
        .invalidatableContent()
        .accessibilityLabel(accessibilityLabel)
    }

    private var smallView: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text("λ")
                    .font(.scalkWidgetMono(size: 14, weight: .bold))
                    .foregroundStyle(resolvedAccentColor)
                    .widgetAccentable()
                Text("scalk")
                    .font(.scalkWidgetMono(size: 11, weight: .semibold))
                    .foregroundStyle(resolvedFgColor.opacity(0.8))
                Spacer(minLength: 2)
                Text(entry.snapshot.exactMode ? "EXACT" : "FLOAT")
                    .font(.scalkWidgetMono(size: 8.5, weight: .semibold))
                    .foregroundStyle(resolvedFgColor.opacity(0.6))
                Button(intent: CopyLatestResultIntent()) {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(resolvedAccentColor)
                        .widgetAccentable()
                        .frame(width: 22, height: 22)
                        .background {
                            if isFullColor {
                                Circle().fill(accentColor.opacity(0.16))
                            } else {
                                Circle().strokeBorder(Color.primary.opacity(0.28), lineWidth: 0.75)
                            }
                        }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .invalidatableContent()
                .accessibilityLabel("Copy latest result")
            }

            Spacer(minLength: 2)

            Text(entry.snapshot.expression)
                .font(.scalkWidgetMono(size: 11.5, weight: .regular))
                .foregroundStyle(resolvedFgColor.opacity(0.75))
                .lineLimit(2)

            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(primaryParts.value)
                    .font(.scalkWidgetMono(size: 19, weight: .bold))
                    .contentTransition(.numericText())
                    .foregroundStyle(resolvedAccentColor)
                    .widgetAccentable()
                    .lineLimit(2)
                    .minimumScaleFactor(0.65)
                if let unit = primaryParts.unit, !unit.isEmpty {
                    unitBadge(unit, fontSize: 10)
                }
            }

            if let secondary = visibleSecondaryPreview {
                Text(secondary)
                    .font(.scalkWidgetMono(size: 10.5, weight: .regular))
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
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("λ")
                    .font(.scalkWidgetMono(size: 15, weight: .bold))
                    .foregroundStyle(resolvedAccentColor)
                    .widgetAccentable()
                Text("scalk")
                    .font(.scalkWidgetMono(size: 12.5, weight: .semibold))
                    .foregroundStyle(resolvedFgColor)
                Text("·")
                    .foregroundStyle(resolvedFgColor.opacity(0.4))
                Text(entry.snapshot.notebookName)
                    .font(.scalkWidgetMono(size: 11, weight: .regular))
                    .foregroundStyle(resolvedFgColor.opacity(0.65))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(entry.snapshot.exactMode ? "Exact" : "Float")
                    .font(.scalkWidgetMono(size: 9.5, weight: .medium))
                    .foregroundStyle(resolvedAccentColor)
                    .widgetAccentable()
                    .padding(.horizontal, 6)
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

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(entry.snapshot.expression)
                    .font(.scalkWidgetMono(size: 12.5, weight: .regular))
                    .foregroundStyle(resolvedFgColor.opacity(0.82))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let secondary = visibleSecondaryPreview {
                    Text(secondary)
                        .font(.scalkWidgetMono(size: 10.5, weight: .regular))
                        .foregroundStyle(resolvedFgColor.opacity(0.64))
                        .lineLimit(1)
                }
            }

            HStack(alignment: .center, spacing: 6) {
                Text("; =>")
                    .font(.scalkWidgetMono(size: 12.5, weight: .regular))
                    .foregroundStyle(resolvedFgColor.opacity(0.45))
                    .accessibilityHidden(true)
                Text(primaryParts.value)
                    .font(.scalkWidgetMono(size: 20, weight: .bold))
                    .contentTransition(.numericText())
                    .foregroundStyle(resolvedAccentColor)
                    .widgetAccentable()
                    .lineLimit(1)
                    .minimumScaleFactor(0.58)
                if let unit = primaryParts.unit, !unit.isEmpty {
                    unitBadge(unit, fontSize: 10.5)
                }
                Spacer(minLength: 4)
                Button(intent: CopyLatestResultIntent()) {
                    Label("Copy", systemImage: "doc.on.doc")
                        .font(.scalkWidgetMono(size: 10, weight: .semibold))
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
                .accessibilityLabel("Copy latest result")
            }

            Spacer(minLength: 0)

            HStack(spacing: 5) {
                quickTransformPill(label: "+15%", transform: "+15%", accessibilityLabel: "Add 15 percent")
                quickTransformPill(label: "+18%", transform: "+18%", accessibilityLabel: "Add 18 percent")
                quickTransformPill(label: "÷2", transform: "/2", accessibilityLabel: "Divide by 2")
                quickTransformPill(
                    label: "°F→°C",
                    transform: "degF->degC",
                    accessibilityLabel: "Convert Fahrenheit to Celsius"
                )
                quickTransformPill(
                    label: "USD→EUR",
                    transform: "USD->EUR",
                    accessibilityLabel: "Convert US dollars to euros"
                )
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

    private var largeView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text("λ")
                    .font(.scalkWidgetMono(size: 17, weight: .bold))
                    .foregroundStyle(resolvedAccentColor)
                    .widgetAccentable()
                Text("scalk")
                    .font(.scalkWidgetMono(size: 14, weight: .semibold))
                    .foregroundStyle(resolvedFgColor)
                Text("·")
                    .foregroundStyle(resolvedFgColor.opacity(0.4))
                Text(entry.snapshot.notebookName)
                    .font(.scalkWidgetMono(size: 12, weight: .regular))
                    .foregroundStyle(resolvedFgColor.opacity(0.68))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(entry.snapshot.exactMode ? "Exact" : "Float")
                    .font(.scalkWidgetMono(size: 10.5, weight: .medium))
                    .foregroundStyle(resolvedAccentColor)
                    .widgetAccentable()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background {
                        if isFullColor {
                            Capsule().fill(accentColor.opacity(0.14))
                        } else {
                            Capsule().strokeBorder(Color.primary.opacity(0.28), lineWidth: 0.75)
                        }
                    }
            }

            Spacer(minLength: 4)

            VStack(alignment: .leading, spacing: 8) {
                Text(entry.snapshot.expression)
                    .font(.scalkWidgetMono(size: 15, weight: .regular))
                    .foregroundStyle(resolvedFgColor.opacity(0.84))
                    .lineLimit(3)

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("; =>")
                        .font(.scalkWidgetMono(size: 15, weight: .regular))
                        .foregroundStyle(resolvedFgColor.opacity(0.45))
                        .accessibilityHidden(true)
                    Text(primaryParts.value)
                        .font(.scalkWidgetMono(size: 28, weight: .bold))
                        .contentTransition(.numericText())
                        .foregroundStyle(resolvedAccentColor)
                        .widgetAccentable()
                        .lineLimit(2)
                        .minimumScaleFactor(0.55)
                    if let unit = primaryParts.unit, !unit.isEmpty {
                        unitBadge(unit, fontSize: 12.5)
                    }
                    Spacer(minLength: 0)
                }

                if let secondary = visibleSecondaryPreview {
                    Text(secondary)
                        .font(.scalkWidgetMono(size: 13, weight: .regular))
                        .foregroundStyle(resolvedFgColor.opacity(0.68))
                        .lineLimit(2)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if isFullColor {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(fgColor.opacity(entry.snapshot.isDark ? 0.06 : 0.04))
                } else {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.20), lineWidth: 0.75)
                }
            }

            HStack {
                Text("QUICK TRANSFORMS")
                    .font(.scalkWidgetMono(size: 10, weight: .semibold))
                    .foregroundStyle(resolvedFgColor.opacity(0.55))
                Spacer(minLength: 4)
                Button(intent: CopyLatestResultIntent()) {
                    Label("Copy Result", systemImage: "doc.on.doc")
                        .font(.scalkWidgetMono(size: 10.5, weight: .semibold))
                        .foregroundStyle(resolvedAccentColor)
                        .widgetAccentable()
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background {
                            if isFullColor {
                                Capsule().fill(accentColor.opacity(0.16))
                            } else {
                                Capsule().strokeBorder(Color.primary.opacity(0.28), lineWidth: 0.75)
                            }
                        }
                }
                .buttonStyle(.plain)
                .invalidatableContent()
                .accessibilityLabel("Copy latest result")
            }

            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    quickTransformPill(
                        label: "+15%",
                        transform: "+15%",
                        accessibilityLabel: "Add 15 percent",
                        fontSize: 11,
                        verticalPadding: 8
                    )
                    quickTransformPill(
                        label: "+18%",
                        transform: "+18%",
                        accessibilityLabel: "Add 18 percent",
                        fontSize: 11,
                        verticalPadding: 8
                    )
                    quickTransformPill(
                        label: "÷2",
                        transform: "/2",
                        accessibilityLabel: "Divide by 2",
                        fontSize: 11,
                        verticalPadding: 8
                    )
                }
                HStack(spacing: 6) {
                    quickTransformPill(
                        label: "°F→°C",
                        transform: "degF->degC",
                        accessibilityLabel: "Convert Fahrenheit to Celsius",
                        fontSize: 11,
                        verticalPadding: 8
                    )
                    quickTransformPill(
                        label: "USD→EUR",
                        transform: "USD->EUR",
                        accessibilityLabel: "Convert US dollars to euros",
                        fontSize: 11,
                        verticalPadding: 8
                    )
                    quickTransformPill(
                        label: "in→mm",
                        transform: "in->mm",
                        accessibilityLabel: "Convert inches to millimeters",
                        fontSize: 11,
                        verticalPadding: 8
                    )
                }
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
                    .font(.scalkWidgetMono(size: 11.5, weight: .bold))
                    .widgetAccentable()
                Text(entry.snapshot.expression)
                    .font(.scalkWidgetMono(size: 10.5, weight: .regular))
                    .lineLimit(1)
                    .privacySensitive()
            }
            .foregroundStyle(.secondary)

            Text("=> \(formattedPrimaryResult)")
                .font(.scalkWidgetMono(size: 15, weight: .bold))
                .contentTransition(.numericText())
                .widgetAccentable()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .privacySensitive()

            if let secondary = visibleSecondaryPreview {
                Text(secondary)
                    .font(.scalkWidgetMono(size: 10.5, weight: .regular))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .privacySensitive()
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
                    .font(.scalkWidgetMono(size: 15, weight: .bold))
                    .widgetAccentable()
                Text(formattedPrimaryResult)
                    .font(.scalkWidgetMono(size: 9, weight: .semibold))
                    .contentTransition(.numericText())
                    .widgetAccentable()
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                    .padding(.horizontal, 4)
                    .privacySensitive()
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
            .systemLarge,
            .accessoryRectangular,
            .accessoryCircular
        ])
    }
}
