// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// Dynamic Island, Lock Screen, StandBy, Apple Watch Smart Stack, and CarPlay Live Activity
/// for `scalk`. Engineered for real-world cross-app calculation workflows:
/// - Strict <= 7-char compact formatting (zero mid-digit `...` truncation) + minimal `λ` pill.
/// - Expanded header displays the actual expression + last-5 tape stepper (`‹ 5/5 ›`) + 1-tap `×` Dismiss.
/// - Smart Copy (`Copy` with `✓ Copied` feedback + conditional `Copy ≈` / `Copy #` for Excel/banking).
/// - Stale dimming, native iOS 26 Liquid Glass Lock Screen translucency, StandBy luminance adaptation,
///   and `.supplementalActivityFamilies([.small])` glanceable Watch/CarPlay layout.
struct ScalkLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ScalkActivityAttributes.self) { context in
            ScalkLiveActivityBannerView(context: context)
                .activitySystemActionForegroundColor(
                    accentColor(
                        for: context.state,
                        isDark: Self.isDarkHex(context.state.bgHex)
                    )
                )
                .widgetURL(ScalkAppConstants.openURL)
        } dynamicIsland: { context in
            let state = context.state
            let accent = accentColor(for: state, isDark: true)
            let unitColor = Color.scalkHex(state.unitTokHex, fallback: accent)
            let isStale = context.isStale
            let inkOpacity: Double = isStale ? 0.52 : 1.0
            let copiedFeedback = state.activeCopiedFeedback()
            let primaryParts = Self.formattedPrimaryParts(for: state)
            let formattedSecondary = state.secondaryPreview.map {
                ScalkNumberDisplayFormatter.format($0, style: state.thousandsSeparator)
            }

            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 5) {
                        Text("λ")
                            .font(.scalkWidgetMono(size: 16, weight: .bold))
                            .foregroundStyle(accent.opacity(inkOpacity))
                        Text(state.expression)
                            .font(.scalkWidgetMono(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .opacity(inkOpacity)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .padding(.leading, 4)
                }

                DynamicIslandExpandedRegion(.trailing) {
                    HStack(spacing: 4) {
                        if isStale {
                            Text("Stale")
                                .font(.scalkWidgetMono(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Color.white.opacity(0.09), in: Capsule())
                        }

                        if state.hasHistoryNavigation {
                            islandHistoryStepper(state: state, accent: accent)
                        }

                        Button(intent: UnpinLiveActivityIntent()) {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.secondary)
                                .frame(width: 24, height: 24)
                                .background(Color.white.opacity(0.12), in: Circle())
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Dismiss Live Activity")
                    }
                    .padding(.trailing, 4)
                }

                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("; =>")
                                .font(.scalkWidgetMono(size: 11.5, weight: .regular))
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                            Text(primaryParts.value)
                                .font(.scalkWidgetMono(size: 19, weight: .bold))
                                .contentTransition(.numericText())
                                .foregroundStyle(accent.opacity(inkOpacity))
                                .lineLimit(1)
                                .minimumScaleFactor(0.58)
                            if let unit = primaryParts.unit, !unit.isEmpty {
                                Text(unit)
                                    .font(.scalkWidgetMono(size: 11, weight: .semibold))
                                    .foregroundStyle(unitColor.opacity(inkOpacity))
                                    .lineLimit(1)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(unitColor.opacity(0.16 * inkOpacity), in: Capsule())
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(unitColor.opacity(0.32 * inkOpacity), lineWidth: 0.5)
                                    )
                            }
                            Spacer(minLength: 4)
                        }

                        if let secondary = formattedSecondary, !secondary.isEmpty {
                            Text(secondary)
                                .font(.scalkWidgetMono(size: 11.5, weight: .regular))
                                .foregroundStyle(.secondary)
                                .opacity(inkOpacity)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }

                        HStack(spacing: 6) {
                            Button(intent: CopyLatestResultIntent(mode: "primary")) {
                                Label(
                                    copiedFeedback == "Copied" ? "Copied" : "Copy",
                                    systemImage: copiedFeedback == "Copied" ? "checkmark" : "doc.on.doc"
                                )
                                .font(.scalkWidgetMono(size: 10.5, weight: .semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    (copiedFeedback == "Copied" ? accent.opacity(0.32) : accent.opacity(0.18)),
                                    in: Capsule()
                                )
                                .foregroundStyle(accent)
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)

                            if let altLabel = state.alternateCopyLabel,
                               let altValue = state.alternateCopyValue,
                               !altValue.isEmpty {
                                let isAltCopied = (copiedFeedback == "Copied ≈" || copiedFeedback == "Copied #")
                                Button(intent: CopyLatestResultIntent(mode: "alternate")) {
                                    Label(
                                        isAltCopied ? (copiedFeedback ?? "Copied") : altLabel,
                                        systemImage: isAltCopied ? "checkmark" : "number"
                                    )
                                    .font(.scalkWidgetMono(size: 10.5, weight: .semibold))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(
                                        (isAltCopied ? accent.opacity(0.28) : Color.white.opacity(0.12)),
                                        in: Capsule()
                                    )
                                    .foregroundStyle(isAltCopied ? accent : Color.primary)
                                    .contentShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }

                            Spacer(minLength: 0)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                    .padding(.top, 2)
                }
            } compactLeading: {
                if #available(iOS 27, *) {
                    ScalkAdaptiveCompactLeadingView(
                        isSteppedBack: state.isSteppedBack,
                        stepIndex: state.selectedIndex + 1,
                        accent: accent,
                        inkOpacity: inkOpacity
                    )
                } else {
                    ScalkCompactLeadingContent(
                        showStepBadge: state.isSteppedBack,
                        stepIndex: state.selectedIndex + 1,
                        accent: accent,
                        inkOpacity: inkOpacity
                    )
                }
            } compactTrailing: {
                if #available(iOS 27, *) {
                    ScalkAdaptiveCompactTrailingView(
                        state: state,
                        accent: accent,
                        inkOpacity: inkOpacity
                    )
                } else {
                    ScalkCompactTrailingContent(
                        state: state,
                        isLimitedInWidth: false,
                        accent: accent,
                        inkOpacity: inkOpacity
                    )
                }
            } minimal: {
                Text("λ")
                    .font(.scalkWidgetMono(size: 11.5, weight: .bold))
                    .foregroundStyle(accent.opacity(inkOpacity))
            }
            .widgetURL(ScalkAppConstants.openURL)
            .keylineTint(accent.opacity(isStale ? 0.45 : 0.9))
        }
        .supplementalActivityFamilies([.small])
    }

    @ViewBuilder
    private func islandHistoryStepper(
        state: ScalkActivityAttributes.ContentState,
        accent: Color
    ) -> some View {
        HStack(spacing: 2) {
            Button(intent: StepLiveActivityHistoryIntent(delta: -1)) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(state.canStepBackward ? accent : Color.secondary.opacity(0.35))
                    .frame(width: 20, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!state.canStepBackward)
            .accessibilityLabel("Previous answer")

            Text(state.historyPositionLabel)
                .font(.scalkWidgetMono(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Button(intent: StepLiveActivityHistoryIntent(delta: 1)) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(state.canStepForward ? accent : Color.secondary.opacity(0.35))
                    .frame(width: 20, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!state.canStepForward)
            .accessibilityLabel("Next answer")
        }
        .padding(.horizontal, 4)
        .background(Color.white.opacity(0.09), in: Capsule())
    }

    private func accentColor(
        for state: ScalkActivityAttributes.ContentState,
        isDark: Bool
    ) -> Color {
        state.isError
            ? Color.scalkHex(isDark ? "#F7768E" : "#C62828", fallback: .red)
            : Color.scalkHex(state.accentHex, fallback: .green)
    }

    static func formattedPrimaryParts(
        for state: ScalkActivityAttributes.ContentState
    ) -> (value: String, unit: String?) {
        if state.isError {
            return (state.primaryResult, nil)
        }
        let split = ScalkCompactResultFormatter.splitUnitSuffix(from: state.primaryResult)
        let formattedValue = ScalkNumberDisplayFormatter.format(
            split.value,
            style: state.thousandsSeparator
        )
        return (formattedValue, split.unit)
    }

    private static func isDarkHex(_ hex: String) -> Bool {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        }
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else {
            return true
        }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return luminance < 0.5
    }
}

// MARK: - Landscape / Constrained Dynamic Island Compact Views (iOS 27 Width Adaptation)

@available(iOS 27, *)
private struct ScalkAdaptiveCompactLeadingView: View {
    let isSteppedBack: Bool
    let stepIndex: Int
    let accent: Color
    let inkOpacity: Double

    @Environment(\.isDynamicIslandLimitedInWidth) private var isLimitedInWidth

    var body: some View {
        ScalkCompactLeadingContent(
            showStepBadge: isSteppedBack && !isLimitedInWidth,
            stepIndex: stepIndex,
            accent: accent,
            inkOpacity: inkOpacity
        )
    }
}

private struct ScalkCompactLeadingContent: View {
    let showStepBadge: Bool
    let stepIndex: Int
    let accent: Color
    let inkOpacity: Double

    var body: some View {
        if showStepBadge {
            Text("λ·\(stepIndex)")
                .font(.scalkWidgetMono(size: 11.5, weight: .bold))
                .foregroundStyle(accent.opacity(inkOpacity))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.leading, 3)
        } else {
            Text("λ")
                .font(.scalkWidgetMono(size: 14, weight: .bold))
                .foregroundStyle(accent.opacity(inkOpacity))
                .padding(.leading, 3)
        }
    }
}

@available(iOS 27, *)
private struct ScalkAdaptiveCompactTrailingView: View {
    let state: ScalkActivityAttributes.ContentState
    let accent: Color
    let inkOpacity: Double

    @Environment(\.isDynamicIslandLimitedInWidth) private var isLimitedInWidth

    var body: some View {
        ScalkCompactTrailingContent(
            state: state,
            isLimitedInWidth: isLimitedInWidth,
            accent: accent,
            inkOpacity: inkOpacity
        )
    }
}

private struct ScalkCompactTrailingContent: View {
    let state: ScalkActivityAttributes.ContentState
    let isLimitedInWidth: Bool
    let accent: Color
    let inkOpacity: Double

    private var displayText: String {
        guard isLimitedInWidth else { return state.compactText }
        if state.compactText.count <= 5 {
            return state.compactText
        }
        return ScalkCompactResultFormatter.compactText(
            primary: state.primaryResult,
            secondary: state.secondaryPreview,
            maxCharacters: 5
        )
    }

    var body: some View {
        Text(displayText)
            .font(.scalkWidgetMono(size: isLimitedInWidth ? 10.5 : 11.5, weight: .semibold))
            .contentTransition(.numericText())
            .foregroundStyle(accent.opacity(inkOpacity))
            .lineLimit(1)
            .minimumScaleFactor(isLimitedInWidth ? 0.65 : 0.75)
            .frame(maxWidth: isLimitedInWidth ? 44 : nil, alignment: .trailing)
            .padding(.trailing, isLimitedInWidth ? 2 : 3)
    }
}

// MARK: - Lock Screen, StandBy, Watch Smart Stack & CarPlay Surface View

private struct ScalkLiveActivityBannerView: View {
    let context: ActivityViewContext<ScalkActivityAttributes>

    @Environment(\.activityFamily) private var activityFamily
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    private var accent: Color {
        context.state.isError
            ? Color.scalkHex(colorScheme == .dark ? "#F7768E" : "#C62828", fallback: .red)
            : Color.scalkHex(context.state.accentHex, fallback: .green)
    }

    private var unitColor: Color {
        Color.scalkHex(context.state.unitTokHex, fallback: accent)
    }

    private var inkOpacity: Double {
        if context.isStale { return 0.55 }
        if isLuminanceReduced { return 0.88 }
        return 1.0
    }

    var body: some View {
        if activityFamily == .small {
            smallSurfaceBody
        } else if isLuminanceReduced {
            standByEditorialBody
        } else {
            lockScreenBody
        }
    }

    /// Dedicated StandBy & Always-On Giant Editorial Readout (zero chrome clutter).
    private var standByEditorialBody: some View {
        let state = context.state
        let primaryParts = ScalkLiveActivity.formattedPrimaryParts(for: state)
        let formattedSecondary = state.secondaryPreview.map {
            ScalkNumberDisplayFormatter.format($0, style: state.thousandsSeparator)
        }

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("λ")
                    .font(.scalkWidgetMono(size: 15, weight: .bold))
                    .foregroundStyle(accent.opacity(inkOpacity))
                    .accessibilityHidden(true)
                Text(state.expression)
                    .font(.scalkWidgetMono(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
                    .opacity(inkOpacity)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .privacySensitive()
            }

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(primaryParts.value)
                    .font(.scalkWidgetMono(size: 46, weight: .bold))
                    .contentTransition(.numericText())
                    .foregroundStyle(accent.opacity(inkOpacity))
                    .lineLimit(1)
                    .minimumScaleFactor(0.42)
                    .privacySensitive()

                if let unit = primaryParts.unit, !unit.isEmpty {
                    Text(unit)
                        .font(.scalkWidgetMono(size: 16, weight: .semibold))
                        .foregroundStyle(unitColor.opacity(inkOpacity))
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(unitColor.opacity(0.16 * inkOpacity), in: Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(unitColor.opacity(0.35 * inkOpacity), lineWidth: 0.75)
                        )
                        .privacySensitive()
                }
                Spacer(minLength: 0)
            }

            if let secondary = formattedSecondary, !secondary.isEmpty {
                Text(secondary)
                    .font(.scalkWidgetMono(size: 14, weight: .regular))
                    .foregroundStyle(.secondary)
                    .opacity(inkOpacity * 0.85)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .privacySensitive()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    /// Glanceable Watch Smart Stack & iOS 26 CarPlay layout (zero interactive buttons per HIG).
    private var smallSurfaceBody: some View {
        let formattedPrimary = ScalkNumberDisplayFormatter.format(
            context.state.primaryResult,
            style: context.state.thousandsSeparator
        )
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text("λ")
                    .font(.scalkWidgetMono(size: 11.5, weight: .bold))
                    .foregroundStyle(accent.opacity(inkOpacity))
                Text(context.state.expression)
                    .font(.scalkWidgetMono(size: 10.5, weight: .regular))
                    .foregroundStyle(.secondary)
                    .opacity(inkOpacity)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .privacySensitive()
            }

            Text(formattedPrimary)
                .font(.scalkWidgetMono(size: 16, weight: .bold))
                .contentTransition(.numericText())
                .foregroundStyle(accent.opacity(inkOpacity))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .privacySensitive()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    /// Native iOS 26 Liquid Glass Lock Screen layout.
    private var lockScreenBody: some View {
        let state = context.state
        let copiedFeedback = state.activeCopiedFeedback()
        let primaryParts = ScalkLiveActivity.formattedPrimaryParts(for: state)
        let formattedSecondary = state.secondaryPreview.map {
            ScalkNumberDisplayFormatter.format($0, style: state.thousandsSeparator)
        }

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text("λ")
                    .font(.scalkWidgetMono(size: 16, weight: .bold))
                    .foregroundStyle(accent.opacity(inkOpacity))
                    .accessibilityHidden(true)

                Text(state.expression)
                    .font(.scalkWidgetMono(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                    .opacity(inkOpacity)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .privacySensitive()

                Spacer(minLength: 4)

                if context.isStale {
                    Text("Stale")
                        .font(.scalkWidgetMono(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())
                }

                if state.hasHistoryNavigation {
                    HStack(spacing: 2) {
                        Button(intent: StepLiveActivityHistoryIntent(delta: -1)) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(state.canStepBackward ? accent : Color.secondary.opacity(0.35))
                                .frame(width: 22, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!state.canStepBackward)
                        .accessibilityLabel("Previous answer")

                        Text(state.historyPositionLabel)
                            .font(.scalkWidgetMono(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)

                        Button(intent: StepLiveActivityHistoryIntent(delta: 1)) {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(state.canStepForward ? accent : Color.secondary.opacity(0.35))
                                .frame(width: 22, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!state.canStepForward)
                        .accessibilityLabel("Next answer")
                    }
                    .padding(.horizontal, 4)
                    .background(Color.primary.opacity(0.08), in: Capsule())
                }

                Button(intent: UnpinLiveActivityIntent()) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .background(Color.primary.opacity(0.09), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss Live Activity")
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("; =>")
                    .font(.scalkWidgetMono(size: 14, weight: .regular))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
                Text(primaryParts.value)
                    .font(.scalkWidgetMono(size: 19, weight: .bold))
                    .contentTransition(.numericText())
                    .foregroundStyle(accent.opacity(inkOpacity))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .privacySensitive()
                if let unit = primaryParts.unit, !unit.isEmpty {
                    Text(unit)
                        .font(.scalkWidgetMono(size: 11, weight: .semibold))
                        .foregroundStyle(unitColor.opacity(inkOpacity))
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(unitColor.opacity(0.15 * inkOpacity), in: Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(unitColor.opacity(0.30 * inkOpacity), lineWidth: 0.5)
                        )
                        .privacySensitive()
                }
                Spacer(minLength: 4)
                if let secondary = formattedSecondary, !secondary.isEmpty {
                    Text(secondary)
                        .font(.scalkWidgetMono(size: 11.5, weight: .regular))
                        .foregroundStyle(.secondary)
                        .opacity(inkOpacity)
                        .lineLimit(1)
                        .privacySensitive()
                }
            }

            HStack(spacing: 8) {
                Button(intent: CopyLatestResultIntent(mode: "primary")) {
                    Label(
                        copiedFeedback == "Copied" ? "Copied" : "Copy",
                        systemImage: copiedFeedback == "Copied" ? "checkmark" : "doc.on.doc"
                    )
                    .font(.scalkWidgetMono(size: 10.5, weight: .semibold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        accent.opacity(copiedFeedback == "Copied" ? 0.28 : 0.16),
                        in: Capsule()
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)

                if let altLabel = state.alternateCopyLabel,
                   let altValue = state.alternateCopyValue,
                   !altValue.isEmpty {
                    let isAltCopied = (copiedFeedback == "Copied ≈" || copiedFeedback == "Copied #")
                    Button(intent: CopyLatestResultIntent(mode: "alternate")) {
                        Label(
                            isAltCopied ? (copiedFeedback ?? "Copied") : altLabel,
                            systemImage: isAltCopied ? "checkmark" : "number"
                        )
                        .font(.scalkWidgetMono(size: 10.5, weight: .semibold))
                        .foregroundStyle(isAltCopied ? accent : Color.primary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            isAltCopied ? accent.opacity(0.24) : Color.primary.opacity(0.09),
                            in: Capsule()
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}
