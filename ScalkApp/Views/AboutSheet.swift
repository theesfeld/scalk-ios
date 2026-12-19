// SPDX-License-Identifier: GPL-3.0-or-later
// 🄯 COPYLEFT 2027 william@theesfeld.net — scalk for iOS & iPadOS

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Dedicated About, Copyleft / GNU GPLv3-or-later License, GitHub & Community, Privacy,
/// and Open-Source Typography credits sheet matching `AppearanceSheet` styling.
public struct AboutSheet: View {
    let preferences: AppPreferences
    let haptics: HapticsEngine
    let palette: ScalkPalette

    @Environment(\.dismiss) private var dismiss
    @State private var didCopyVersionInfo = false
    @State private var copyResetTask: Task<Void, Never>?

    private static let gplLicenseURL = URL(string: "https://www.gnu.org/licenses/gpl-3.0.en.html")!
    private static let copyleftInfoURL = URL(string: "https://en.wikipedia.org/wiki/Copyleft")!
    private static let githubRepoURL = URL(string: "https://github.com/theesfeld/scalk-ios")!
    private static let githubIssuesURL = URL(string: "https://github.com/theesfeld/scalk-ios/issues")!

    private struct FontCredit: Identifiable, Sendable {
        let id: String
        let name: String
        let license: String
        let author: String
    }

    private static let bundledFontCredits: [FontCredit] = [
        FontCredit(
            id: "intel-one-mono",
            name: "Intel One Mono",
            license: "SIL OFL 1.1",
            author: "Intel Corporation & Frere-Jones Type"
        ),
    ]

    private static let systemFontNames: [String] = [
        "SF Mono",
        "Menlo",
        "Courier New",
    ]

    public init(
        preferences: AppPreferences,
        haptics: HapticsEngine,
        palette: ScalkPalette
    ) {
        self.preferences = preferences
        self.haptics = haptics
        self.palette = palette
    }

    private var appVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0.0"
    }

    private var buildNumber: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "1"
    }

    private var osVersionString: String {
        #if canImport(UIKit)
        UIDevice.current.systemVersion
        #else
        ProcessInfo.processInfo.operatingSystemVersionString
        #endif
    }

    private var versionInfoClipboardText: String {
        "scalk \(appVersion) (\(buildNumber)) · iOS \(osVersionString) · https://github.com/theesfeld/scalk-ios"
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    heroHeaderCard
                    copyleftLicenseSection
                    githubCommunitySection
                    privacyAndTypographySection
                    copyVersionInfoButton
                }
                .padding(16)
            }
            .background(palette.bgCanvas.ignoresSafeArea())
            .navigationTitle("About scalk")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
        .onDisappear {
            copyResetTask?.cancel()
            copyResetTask = nil
        }
    }

    // MARK: - Hero Header

    private var heroHeaderCard: some View {
        VStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(palette.accent.opacity(palette.isDark ? 0.18 : 0.12))
                    .frame(width: 68, height: 68)
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(palette.accent.opacity(0.45), lineWidth: 1.5)
                    )

                Text(ScalkBranding.glyph)
                    .scalkMonoFont(preferences.fontChoice, size: 36, weight: .bold, relativeTo: .largeTitle)
                    .foregroundStyle(palette.accent)
            }

            VStack(spacing: 4) {
                Text("\(ScalkBranding.glyph) \(ScalkBranding.appName)")
                    .scalkMonoFont(preferences.fontChoice, size: 24, weight: .bold, relativeTo: .title2)
                    .foregroundStyle(palette.fgPrimary)

                Text("Prefix · PEMDAS · Exact CAS Calculator")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.fgMuted)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 8) {
                Text("Version \(appVersion) (\(buildNumber))")
                    .scalkMonoFont(preferences.fontChoice, size: 12, weight: .semibold, relativeTo: .caption)
                    .foregroundStyle(palette.fgPrimary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(palette.bgCanvas.opacity(0.85)))
                    .overlay(
                        Capsule().strokeBorder(
                            palette.isHighContrast ? palette.borderControl : palette.borderSubtle,
                            lineWidth: 1
                        )
                    )
            }

            HStack(spacing: 6) {
                Image(systemName: "cpu.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.ok)
                Text("100% Native Rust Engine · Exact Rational & Symbolic CAS")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.ok)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Capsule().fill(palette.ok.opacity(palette.isDark ? 0.14 : 0.12)))
            .overlay(
                Capsule().strokeBorder(palette.ok.opacity(0.35), lineWidth: 1)
            )
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.vertical, 20)
        .background(cardBackground)
        .overlay(cardBorder)
    }

    // MARK: - Copyleft & Open Source License

    private var copyleftLicenseSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("COPYLEFT & OPEN SOURCE LICENSE")

            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        ScalkCopyleftSymbol()
                        Text(ScalkBranding.copyleftNoticeText)
                    }
                    .scalkMonoFont(preferences.fontChoice, size: 14, weight: .bold, relativeTo: .subheadline)
                    .foregroundStyle(palette.fgPrimary)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Copyleft 2027 william@theesfeld.net")

                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.caption)
                            .foregroundStyle(palette.accent)
                        Text("GNU GPLv3-or-later")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(palette.accent)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(palette.accent.opacity(0.14)))
                }

                Text("scalk is free, copyleft software. You have the freedom to run, study, inspect, modify, and share this calculator and its source code—provided any distributed changes preserve the same freedoms for every user.")
                    .font(.caption)
                    .foregroundStyle(palette.fgMuted)
                    .fixedSize(horizontal: false, vertical: true)

                Divider().overlay(palette.borderSubtle.opacity(0.75))

                externalLinkRow(
                    title: "GNU General Public License v3.0",
                    subtitle: "gnu.org/licenses/gpl-3.0.en.html",
                    icon: "doc.text",
                    url: Self.gplLicenseURL
                )

                Divider().overlay(palette.borderSubtle.opacity(0.5))

                externalLinkRow(
                    title: "What is Copyleft?",
                    subtitle: "en.wikipedia.org/wiki/Copyleft",
                    icon: "arrow.triangle.2.circlepath",
                    url: Self.copyleftInfoURL
                )
            }
            .padding(14)
            .background(cardBackground)
            .overlay(cardBorder)
        }
    }

    // MARK: - GitHub & Community

    private var githubCommunitySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("GITHUB & COMMUNITY")

            VStack(alignment: .leading, spacing: 10) {
                externalLinkRow(
                    title: "GitHub Repository",
                    subtitle: "github.com/theesfeld/scalk-ios",
                    icon: "chevron.left.forwardslash.chevron.right",
                    url: Self.githubRepoURL
                )

                Divider().overlay(palette.borderSubtle.opacity(0.5))

                externalLinkRow(
                    title: "Report Issue / Feature Request",
                    subtitle: "File bugs, request features, or contribute",
                    icon: "ladybug",
                    url: Self.githubIssuesURL
                )
            }
            .padding(14)
            .background(cardBackground)
            .overlay(cardBorder)
        }
    }

    // MARK: - Privacy & Typography

    private var privacyAndTypographySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("PRIVACY & TYPOGRAPHY")

            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(palette.ok)
                        .frame(width: 24, alignment: .center)
                        .padding(.top, 1)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Zero tracking · Zero analytics · Zero accounts · Offline-first math engine")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.fgPrimary)
                            .fixedSize(horizontal: false, vertical: true)

                        Text("All arithmetic, symbolic CAS, unit conversions, and notebooks stay strictly on your device unless you explicitly link an iCloud Drive folder, export/share a file, or opt into anonymous, cookie-less live ECB currency FX rates (off by default, fetched from api.frankfurter.app with zero identifiers).")
                            .font(.caption2)
                            .foregroundStyle(palette.fgMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Divider().overlay(palette.borderSubtle.opacity(0.75))

                VStack(alignment: .leading, spacing: 8) {
                    Text("Bundled Open-Source Font")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.fgPrimary)

                    ForEach(Self.bundledFontCredits) { font in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(font.name)
                                    .scalkMonoFont(preferences.fontChoice, size: 12.5, weight: .semibold, relativeTo: .caption)
                                    .foregroundStyle(palette.fgPrimary)
                                Text(font.author)
                                    .font(.caption2)
                                    .foregroundStyle(palette.fgMuted)
                            }
                            Spacer(minLength: 8)
                            Text(font.license)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.fgMuted)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(palette.bgCanvas.opacity(0.8)))
                                .overlay(
                                    Capsule().strokeBorder(palette.borderSubtle, lineWidth: 1)
                                )
                        }
                    }

                    Text("Apple System Fonts: \(Self.systemFontNames.joined(separator: " · "))")
                        .font(.caption2)
                        .foregroundStyle(palette.fgMuted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
            }
            .padding(14)
            .background(cardBackground)
            .overlay(cardBorder)
        }
    }

    // MARK: - Copy Version Info Action

    private var copyVersionInfoButton: some View {
        Button {
            copyVersionInfo()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: didCopyVersionInfo ? "checkmark.circle.fill" : "doc.on.doc")
                    .font(.system(size: 14, weight: .semibold))
                Text(didCopyVersionInfo ? "Copied" : "Copy Version Info")
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(didCopyVersionInfo ? palette.ok : palette.accent)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill((didCopyVersionInfo ? palette.ok : palette.accent).opacity(0.14))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder((didCopyVersionInfo ? palette.ok : palette.accent).opacity(0.4), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(AboutTapButtonStyle())
        .animation(.easeOut(duration: 0.16), value: didCopyVersionInfo)
        .accessibilityLabel("Copy version info to clipboard")
        .padding(.bottom, 8)
    }

    // MARK: - Helpers

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(palette.bgSurface)
    }

    private var cardBorder: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(
                palette.isHighContrast ? palette.borderControl : palette.borderSubtle,
                lineWidth: palette.isHighContrast ? 1.5 : 1
            )
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .foregroundStyle(palette.fgMuted)
    }

    private func externalLinkRow(
        title: String,
        subtitle: String,
        icon: String,
        url: URL
    ) -> some View {
        Link(destination: url) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.accent)
                    .frame(width: 24, alignment: .center)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.fgPrimary)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(palette.fgMuted)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Image(systemName: "arrow.up.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.fgMuted)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(AboutTapButtonStyle())
    }

    private func copyVersionInfo() {
        #if canImport(UIKit)
        UIPasteboard.general.string = versionInfoClipboardText
        #endif
        haptics.evalSuccess()
        didCopyVersionInfo = true
        copyResetTask?.cancel()
        copyResetTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1800))
            guard !Task.isCancelled else { return }
            didCopyVersionInfo = false
        }
    }
}

/// Tactile press feedback for scrolling sheet controls without interfering with ScrollView gestures.
private struct AboutTapButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1.0)
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}
