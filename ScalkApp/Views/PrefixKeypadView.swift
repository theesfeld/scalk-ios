// SPDX-License-Identifier: GPL-3.0-or-later
// 🄯 COPYLEFT 2027 william@theesfeld.net — scalk for iOS & iPadOS

import SwiftUI

/// Bottom 55–60% Tactile iOS 26 Liquid Glass Prefix Keypad (`GlassEffectContainer` + `.glassEffect`).
/// Supports portrait 4×5 flagship layout, dedicated thumb Space (`␣`) key, auto-space prefix operators,
/// swipe-down collapse into Scratchpad Editor Mode, and expanded Scientific prefix columns in landscape/iPadOS.
public struct PrefixKeypadView: View {
    @Bindable var store: ScalkSessionStore
    let preferences: AppPreferences
    let haptics: HapticsEngine
    let palette: ScalkPalette
    let showScientificColumn: Bool
    let onOpenConverter: () -> Void
    let onOpenFunctions: () -> Void
    let onToggleScratchpad: () -> Void

    @State private var dragOffset: CGFloat = 0

    private struct ScientificKeyItem: Identifiable, Sendable {
        let label: String
        let token: String
        let hint: String
        var id: String { label }
    }

    private let scientificRows: [[ScientificKeyItem]] = [
        [ScientificKeyItem(label: "sin", token: "sin ", hint: "Sine"), ScientificKeyItem(label: "cos", token: "cos ", hint: "Cosine")],
        [ScientificKeyItem(label: "sqrt", token: "sqrt ", hint: "Square Root"), ScientificKeyItem(label: "ln", token: "ln ", hint: "Natural Log")],
        [ScientificKeyItem(label: "pi", token: "pi ", hint: "Pi constant"), ScientificKeyItem(label: "i", token: "i", hint: "Imaginary unit")],
        [ScientificKeyItem(label: ",", token: ", ", hint: "Argument separator"), ScientificKeyItem(label: "f(x)=", token: "f(x) = ", hint: "Define function")],
        [ScientificKeyItem(label: "d/dx", token: "sym-deriv ", hint: "Symbolic derivative"), ScientificKeyItem(label: "⌫", token: "__BACKSPACE__", hint: "Backspace")],
    ]

    public var body: some View {
        VStack(spacing: 10) {
            // Subtle swipe-down handle to collapse keypad into full Scratchpad Editor Mode
            Capsule()
                .fill(palette.fgMuted.opacity(0.35))
                .frame(width: 38, height: 4)
                .padding(.top, 2)
                .accessibilityHidden(true)

            ScalkGlassContainer(spacing: 10, palette: palette) {
                VStack(spacing: 10) {
                    utilityPillStrip

                    HStack(spacing: 10) {
                        if showScientificColumn {
                            scientificPrefixPad
                                .frame(maxWidth: .infinity)
                        }

                        mainPrefixGrid
                            .frame(maxWidth: .infinity)
                            .layoutPriority(1.6)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
        .offset(y: max(0, dragOffset * 0.35))
        .gesture(
            DragGesture(minimumDistance: 24)
                .onChanged { value in
                    if value.translation.height > 0 && abs(value.translation.height) > abs(value.translation.width) {
                        dragOffset = value.translation.height
                    }
                }
                .onEnded { value in
                    let shouldCollapse = value.translation.height > 70 || value.predictedEndTranslation.height > 140
                    withAnimation(.spring(duration: 0.28)) {
                        dragOffset = 0
                    }
                    if shouldCollapse {
                        haptics.utilityTap()
                        onToggleScratchpad()
                    }
                }
        )
    }

    // MARK: - Slim 4-Pill Utility Strip (cv, fx, ans, ⌨)

    private var utilityPillStrip: some View {
        HStack(spacing: 10) {
            utilityPill(title: "cv", subtitle: "Units", tint: palette.tokUnit) {
                haptics.utilityTap()
                onOpenConverter()
            }

            utilityPill(title: "fx", subtitle: "CAS", tint: palette.tokBuiltin) {
                haptics.utilityTap()
                onOpenFunctions()
            }

            utilityPill(title: "ans", subtitle: nil, tint: palette.ok) {
                haptics.utilityTap()
                store.insertAns()
            }

            utilityPill(title: "⌨", subtitle: nil, tint: palette.accent, isAccessibilityLabel: "Scratchpad Editor Mode") {
                haptics.utilityTap()
                onToggleScratchpad()
            }
        }
        .frame(height: 38)
    }

    private func utilityPill(
        title: String,
        subtitle: String?,
        tint: Color,
        isAccessibilityLabel: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                    .scalkMonoFont(preferences.fontChoice, size: 14, weight: .bold, relativeTo: .callout)
                    .foregroundStyle(palette.fgPrimary)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.fgMuted)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(ScalkPressButtonStyle())
        .scalkGlassPill(palette: palette, tint: tint.opacity(0.14), isActive: false, interactive: true)
        .accessibilityLabel(isAccessibilityLabel ?? title)
    }

    // MARK: - 4-Column × 5-Row Main Prefix Grid

    private var mainPrefixGrid: some View {
        VStack(spacing: 10) {
            // Row 1: AC (long-press clears tape) · ( ) · ^ · ÷
            HStack(spacing: 10) {
                acKey
                smartParenKey
                operatorKey(symbol: "^", op: "^", accessibility: "Power")
                operatorKey(symbol: "÷", op: "/", accessibility: "Divide")
            }

            // Row 2: 7 · 8 · 9 · ×
            HStack(spacing: 10) {
                digitKey("7")
                digitKey("8")
                digitKey("9")
                operatorKey(symbol: "×", op: "*", accessibility: "Multiply")
            }

            // Row 3: 4 · 5 · 6 · −
            HStack(spacing: 10) {
                digitKey("4")
                digitKey("5")
                digitKey("6")
                operatorKey(symbol: "−", op: "-", accessibility: "Subtract")
            }

            // Row 4: 1 · 2 · 3 · +
            HStack(spacing: 10) {
                digitKey("1")
                digitKey("2")
                digitKey("3")
                operatorKey(symbol: "+", op: "+", accessibility: "Add")
            }

            // Row 5: 0 · . / (long-press exact fraction /) · ␣ (Thumb Space) · = (Eval)
            HStack(spacing: 10) {
                digitKey("0")
                decimalOrFractionKey
                spaceKey
                equalsKey
            }
        }
    }

    // MARK: - Scientific Prefix Bank (iPhone Landscape & iPadOS Regular Width)

    private var scientificPrefixPad: some View {
        VStack(spacing: 10) {
            ForEach(0..<scientificRows.count, id: \.self) { rowIndex in
                HStack(spacing: 8) {
                    ForEach(scientificRows[rowIndex]) { item in
                        Button {
                            if item.token == "__BACKSPACE__" {
                                haptics.digitTap()
                                store.backspace()
                            } else {
                                haptics.utilityTap()
                                store.appendToken(item.token)
                            }
                        } label: {
                            Text(item.label)
                                .scalkMonoFont(preferences.fontChoice, size: 15, weight: .semibold, relativeTo: .callout)
                                .foregroundStyle(item.token == "__BACKSPACE__" ? palette.warn : palette.tokBuiltin)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .buttonStyle(ScalkPressButtonStyle())
                        .scalkGlassKey(
                            palette: palette,
                            cornerRadius: 18,
                            tint: palette.bgSurface.opacity(0.22),
                            interactive: true
                        )
                        .accessibilityLabel(item.hint)
                    }
                }
            }
        }
    }

    // MARK: - Individual Tactile Keys

    private func digitKey(_ digit: String) -> some View {
        Button {
            haptics.digitTap()
            store.appendToken(digit)
        } label: {
            Text(digit)
                .font(ScalkFonts.keypadFont(choice: preferences.fontChoice, size: 25, weight: .medium))
                .foregroundStyle(palette.fgPrimary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(ScalkPressButtonStyle())
        .scalkGlassKey(palette: palette, cornerRadius: 20, tint: nil, interactive: true)
        .accessibilityLabel(digit)
    }

    private func operatorKey(symbol: String, op: String, accessibility: String) -> some View {
        Button {
            haptics.operatorTap()
            store.appendOperator(op)
        } label: {
            Text(symbol)
                .font(ScalkFonts.keypadFont(choice: preferences.fontChoice, size: 26, weight: .semibold))
                .foregroundStyle(palette.accent)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(ScalkPressButtonStyle())
        .scalkGlassKey(palette: palette, cornerRadius: 20, tint: palette.accent.opacity(0.16), interactive: true)
        .accessibilityLabel(accessibility)
    }

    private var acKey: some View {
        let label = store.inputText.isEmpty ? "AC" : "C"
        return Text(label)
            .font(ScalkFonts.keypadFont(choice: preferences.fontChoice, size: 20, weight: .bold))
            .foregroundStyle(palette.warn)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .scalkGlassKey(palette: palette, cornerRadius: 20, tint: palette.warn.opacity(0.14), interactive: true)
            .onTapGesture {
                haptics.utilityTap()
                if store.inputText.isEmpty {
                    store.clearTape()
                } else {
                    store.clearInput()
                }
            }
            .onLongPressGesture(minimumDuration: 0.45) {
                haptics.destructiveTap()
                store.clearTape()
            }
            .accessibilityElement()
            .accessibilityLabel(store.inputText.isEmpty ? "Clear Tape" : "Clear Input, hold to clear tape")
            .accessibilityAddTraits(.isButton)
    }

    private var smartParenKey: some View {
        Button {
            haptics.utilityTap()
            store.insertSmartParens()
        } label: {
            Text("( )")
                .font(ScalkFonts.keypadFont(choice: preferences.fontChoice, size: 19, weight: .semibold))
                .foregroundStyle(palette.tokKeyword)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(ScalkPressButtonStyle())
        .scalkGlassKey(palette: palette, cornerRadius: 20, tint: palette.tokKeyword.opacity(0.12), interactive: true)
        .accessibilityLabel("Smart Parentheses")
    }

    private var decimalOrFractionKey: some View {
        VStack(spacing: 0) {
            Text(".")
                .font(ScalkFonts.keypadFont(choice: preferences.fontChoice, size: 26, weight: .bold))
                .foregroundStyle(palette.fgPrimary)
            Text("hold /")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(palette.fgMuted.opacity(0.75))
                .offset(y: -3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .scalkGlassKey(palette: palette, cornerRadius: 20, tint: nil, interactive: true)
        .onTapGesture {
            haptics.digitTap()
            store.appendToken(".")
        }
        .onLongPressGesture(minimumDuration: 0.35) {
            haptics.operatorTap()
            store.appendToken("/")
        }
        .accessibilityElement()
        .accessibilityLabel("Decimal point, hold for exact fraction slash")
        .accessibilityAddTraits(.isButton)
    }

    /// Dedicated thumb Space key (`␣`) — makes `* 5 ␣ 6 =` effortless!
    private var spaceKey: some View {
        Button {
            haptics.spaceTap()
            store.insertSpace()
        } label: {
            VStack(spacing: 1) {
                Text("␣")
                    .font(ScalkFonts.keypadFont(choice: preferences.fontChoice, size: 24, weight: .semibold))
                    .foregroundStyle(palette.fgPrimary)
                Text("space")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(palette.fgMuted.opacity(0.8))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(ScalkPressButtonStyle())
        .scalkGlassKey(palette: palette, cornerRadius: 20, tint: palette.accent.opacity(0.10), interactive: true)
        .accessibilityLabel("Space separator")
    }

    private var equalsKey: some View {
        Button {
            haptics.equalsTap()
            store.evaluateCurrentInput()
            if store.lastError != nil {
                haptics.evalError()
            } else {
                haptics.evalSuccess()
            }
        } label: {
            Text("=")
                .font(ScalkFonts.keypadFont(choice: preferences.fontChoice, size: 28, weight: .bold))
                .foregroundStyle(palette.isDark ? palette.bgCanvas : Color.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(ScalkPressButtonStyle())
        .scalkGlassKey(palette: palette, cornerRadius: 20, tint: palette.accent.opacity(0.82), interactive: true)
        .accessibilityLabel("Evaluate")
    }
}

/// Crisp micro-scale button press style complementing iOS 26 Liquid Glass `.interactive()`.
private struct ScalkPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1.0)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}
