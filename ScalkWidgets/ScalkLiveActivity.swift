// SPDX-License-Identifier: GPL-3.0-or-later
// 🄯 COPYLEFT 2027 william@theesfeld.net — scalk for iOS & iPadOS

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
                .activitySystemActionForegroundColor(accentColor(for: context.state))
                .widgetURL(ScalkAppConstants.openURL)
        } dynamicIsland: { context in
            let state = context.state
            let accent = accentColor(for: state)
            let isStale = context.isStale
            let inkOpacity: Double = isStale ? 0.52 : 1.0
            let copiedFeedback = state.activeCopiedFeedback()

            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 5) {
                        Text("λ")
                            .font(.system(.headline, design: .monospaced).weight(.bold))
                            .foregroundStyle(accent.opacity(inkOpacity))
                        Text(state.expression)
                            .font(.system(.caption, design: .monospaced).weight(.medium))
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
                                .font(.system(.caption2, design: .monospaced).weight(.semibold))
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
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.tertiary)
                            Text(state.primaryResult)
                                .font(.system(.title3, design: .monospaced).weight(.bold))
                                .monospacedDigit()
                                .contentTransition(.numericText())
                                .foregroundStyle(accent.opacity(inkOpacity))
                                .lineLimit(1)
                                .minimumScaleFactor(0.58)
                            Spacer(minLength: 4)
                        }

                        if let secondary = state.secondaryPreview, !secondary.isEmpty {
                            Text(secondary)
                                .font(.system(.caption, design: .monospaced))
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
                                .font(.system(.caption2, design: .monospaced).weight(.semibold))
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
                                    .font(.system(.caption2, design: .monospaced).weight(.semibold))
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
                if state.isSteppedBack {
                    Text("λ·\(state.selectedIndex + 1)")
                        .font(.system(.caption, design: .monospaced).weight(.bold))
                        .foregroundStyle(accent.opacity(inkOpacity))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.leading, 3)
                } else {
                    Text("λ")
                        .font(.system(.subheadline, design: .monospaced).weight(.bold))
                        .foregroundStyle(accent.opacity(inkOpacity))
                        .padding(.leading, 3)
                }
            } compactTrailing: {
                Text(state.compactText)
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(accent.opacity(inkOpacity))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.trailing, 3)
            } minimal: {
                Text("λ")
                    .font(.system(.caption, design: .monospaced).weight(.bold))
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
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
                .monospacedDigit()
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

    private func accentColor(for state: ScalkActivityAttributes.ContentState) -> Color {
        state.isError
            ? Color.scalkHex("#F7768E", fallback: .red)
            : Color.scalkHex(state.accentHex, fallback: .green)
    }
}

// MARK: - Lock Screen, StandBy, Watch Smart Stack & CarPlay Surface View

private struct ScalkLiveActivityBannerView: View {
    let context: ActivityViewContext<ScalkActivityAttributes>

    @Environment(\.activityFamily) private var activityFamily
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    private var accent: Color {
        context.state.isError
            ? Color.scalkHex("#F7768E", fallback: .red)
            : Color.scalkHex(context.state.accentHex, fallback: .green)
    }

    private var inkOpacity: Double {
        if context.isStale { return 0.55 }
        if isLuminanceReduced { return 0.78 }
        return 1.0
    }

    var body: some View {
        if activityFamily == .small {
            smallSurfaceBody
        } else {
            lockScreenBody
        }
    }

    /// Glanceable Watch Smart Stack & iOS 26 CarPlay layout (zero interactive buttons per HIG).
    private var smallSurfaceBody: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text("λ")
                    .font(.system(.caption, design: .monospaced).weight(.bold))
                    .foregroundStyle(accent.opacity(inkOpacity))
                Text(context.state.expression)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .opacity(inkOpacity)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Text(context.state.primaryResult)
                .font(.system(.headline, design: .monospaced).weight(.bold))
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(accent.opacity(inkOpacity))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    /// Native iOS 26 Liquid Glass Lock Screen & StandBy layout.
    private var lockScreenBody: some View {
        let state = context.state
        let copiedFeedback = state.activeCopiedFeedback()

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text("λ")
                    .font(.system(.headline, design: .monospaced).weight(.bold))
                    .foregroundStyle(accent.opacity(inkOpacity))

                Text(state.expression)
                    .font(.system(.callout, design: .monospaced).weight(.medium))
                    .foregroundStyle(.secondary)
                    .opacity(inkOpacity)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                if context.isStale {
                    Text("Stale")
                        .font(.system(.caption2, design: .monospaced).weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())
                }

                if state.hasHistoryNavigation && !isLuminanceReduced {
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

                        Text(state.historyPositionLabel)
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()

                        Button(intent: StepLiveActivityHistoryIntent(delta: 1)) {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(state.canStepForward ? accent : Color.secondary.opacity(0.35))
                                .frame(width: 22, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!state.canStepForward)
                    }
                    .padding(.horizontal, 4)
                    .background(Color.primary.opacity(0.08), in: Capsule())
                }

                if !isLuminanceReduced {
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
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("; =>")
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(.tertiary)
                Text(state.primaryResult)
                    .font(.system(.title3, design: .monospaced).weight(.bold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(accent.opacity(inkOpacity))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Spacer(minLength: 4)
                if let secondary = state.secondaryPreview, !secondary.isEmpty {
                    Text(secondary)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .opacity(inkOpacity)
                        .lineLimit(1)
                }
            }

            if !isLuminanceReduced {
                HStack(spacing: 8) {
                    Button(intent: CopyLatestResultIntent(mode: "primary")) {
                        Label(
                            copiedFeedback == "Copied" ? "Copied" : "Copy",
                            systemImage: copiedFeedback == "Copied" ? "checkmark" : "doc.on.doc"
                        )
                        .font(.system(.caption2, design: .monospaced).weight(.semibold))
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
                            .font(.system(.caption2, design: .monospaced).weight(.semibold))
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
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}
