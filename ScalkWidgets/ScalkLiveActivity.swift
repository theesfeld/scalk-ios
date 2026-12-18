// SPDX-License-Identifier: GPL-3.0-or-later
// 🄯 COPYLEFT 2027 william@theesfeld.net — scalk for iOS & iPadOS

import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// Dynamic Island & Lock Screen Live Activity displaying the live scalk evaluation
/// with interactive Copy Result and Unpin buttons.
struct ScalkLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ScalkActivityAttributes.self) { context in
            lockScreenView(context: context)
                .activityBackgroundTint(Color.scalkHex(context.state.bgHex, fallback: Color.black.opacity(0.85)))
                .activitySystemActionForegroundColor(accentColor(for: context.state))
                .widgetURL(ScalkAppConstants.openURL)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 4) {
                        Text("λ")
                            .font(.system(.headline, design: .monospaced).weight(.bold))
                            .foregroundStyle(accentColor(for: context.state))
                        Text(context.attributes.notebookName)
                            .font(.system(.caption, design: .monospaced).weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.leading, 4)
                }

                DynamicIslandExpandedRegion(.trailing) {
                    Link(destination: ScalkAppConstants.openURL) {
                        Label("Open", systemImage: "arrow.up.forward.app")
                            .font(.system(.caption2, design: .monospaced).weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(accentColor(for: context.state).opacity(0.2), in: Capsule())
                            .foregroundStyle(accentColor(for: context.state))
                    }
                    .padding(.trailing, 4)
                }

                DynamicIslandExpandedRegion(.bottom) {
                    let accent = accentColor(for: context.state)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text(context.state.expression)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if let secondary = context.state.secondaryPreview, !secondary.isEmpty {
                                Text(secondary)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }

                        HStack(alignment: .center, spacing: 6) {
                            Text("; =>")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.tertiary)
                            Text(context.state.primaryResult)
                                .font(.system(.title3, design: .monospaced).weight(.bold))
                                .foregroundStyle(accent)
                                .lineLimit(1)
                                .minimumScaleFactor(0.65)
                            Spacer(minLength: 4)

                            Button(intent: CopyLatestResultIntent()) {
                                Label("Copy", systemImage: "doc.on.doc")
                                    .font(.system(.caption2, design: .monospaced).weight(.semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(accent.opacity(0.18), in: Capsule())
                                    .foregroundStyle(accent)
                            }
                            .buttonStyle(.plain)

                            Button(intent: UnpinLiveActivityIntent()) {
                                Image(systemName: "pin.slash")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 28, height: 28)
                                    .background(Color.white.opacity(0.12), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Unpin Live Activity")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                Text("λ")
                    .font(.system(.subheadline, design: .monospaced).weight(.bold))
                    .foregroundStyle(accentColor(for: context.state))
                    .padding(.leading, 4)
            } compactTrailing: {
                Text(context.state.primaryResult)
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                    .foregroundStyle(accentColor(for: context.state))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: 76, alignment: .trailing)
                    .padding(.trailing, 4)
            } minimal: {
                Text("λ")
                    .font(.system(.caption, design: .monospaced).weight(.bold))
                    .foregroundStyle(accentColor(for: context.state))
            }
            .widgetURL(ScalkAppConstants.openURL)
            .keylineTint(accentColor(for: context.state))
        }
    }

    private func accentColor(for state: ScalkActivityAttributes.ContentState) -> Color {
        state.isError
            ? Color.scalkHex("#F7768E", fallback: .red)
            : Color.scalkHex(state.accentHex, fallback: .green)
    }

    @ViewBuilder
    private func lockScreenView(context: ActivityViewContext<ScalkActivityAttributes>) -> some View {
        let fg = Color.scalkHex(context.state.fgHex, fallback: .primary)
        let accent = accentColor(for: context.state)

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("λ")
                    .font(.system(.headline, design: .monospaced).weight(.bold))
                    .foregroundStyle(accent)
                Text("scalk")
                    .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                    .foregroundStyle(fg)
                Text("· \(context.attributes.notebookName)")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(fg.opacity(0.65))
                    .lineLimit(1)
                Spacer(minLength: 4)

                Button(intent: CopyLatestResultIntent()) {
                    Label("Copy", systemImage: "doc.on.doc")
                        .font(.system(.caption2, design: .monospaced).weight(.semibold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(accent.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)

                Button(intent: UnpinLiveActivityIntent()) {
                    Image(systemName: "pin.slash")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(fg.opacity(0.7))
                        .frame(width: 26, height: 26)
                        .background(fg.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Unpin Live Activity")

                Link(destination: ScalkAppConstants.openURL) {
                    Text("Open")
                        .font(.system(.caption2, design: .monospaced).weight(.semibold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(accent.opacity(0.16), in: Capsule())
                }
            }

            Text(context.state.expression)
                .font(.system(.callout, design: .monospaced))
                .foregroundStyle(fg.opacity(0.8))
                .lineLimit(1)

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("; =>")
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(fg.opacity(0.45))
                Text(context.state.primaryResult)
                    .font(.system(.title3, design: .monospaced).weight(.bold))
                    .foregroundStyle(accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                Spacer(minLength: 4)
                if let secondary = context.state.secondaryPreview, !secondary.isEmpty {
                    Text(secondary)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(fg.opacity(0.7))
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}
