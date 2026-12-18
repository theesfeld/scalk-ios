// SPDX-License-Identifier: GPL-3.0-or-later
// 🄯 COPYLEFT 2027 william@theesfeld.net — scalk for iOS & iPadOS

import SwiftUI

/// Bottom Tactile iOS 26 Liquid Glass Prefix Keypad (`GlassEffectContainer` + `.glassEffect`).
/// Supports portrait 4×5 flagship layout, dedicated thumb Space (`␣`) key, invisible long-press
/// alternates (overridable via custom key macros), scoped swipe-down collapse on the handle +
/// utility strip, and expanded Scientific prefix columns in landscape/iPadOS.
public struct PrefixKeypadView: View {
    @Bindable var store: ScalkSessionStore
    let preferences: AppPreferences
    let haptics: HapticsEngine
    let palette: ScalkPalette
    let showScientificColumn: Bool
    let onOpenConverter: () -> Void
    let onOpenFunctions: () -> Void
    let onToggleScratchpad: () -> Void

    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var dragOffset: CGFloat = 0

    private var isCompactVertical: Bool {
        verticalSizeClass == .compact
    }

    private var gridSpacing: CGFloat {
        isCompactVertical ? 6 : 10
    }

    private var keyCornerRadius: CGFloat {
        isCompactVertical ? 15 : 20
    }

    private var digitFontSize: CGFloat {
        isCompactVertical ? 20 : 25
    }

    private var operatorFontSize: CGFloat {
        isCompactVertical ? 20 : 26
    }

    private var utilityKeyFontSize: CGFloat {
        isCompactVertical ? 16 : 20
    }

    private var equalsFontSize: CGFloat {
        isCompactVertical ? 22 : 28
    }

    private var utilityStripHeight: CGFloat {
        isCompactVertical ? 34 : 38
    }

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
        VStack(spacing: gridSpacing) {
            // Grabber handle + utility strip own the swipe-down collapse gesture exclusively
            VStack(spacing: isCompactVertical ? 4 : 8) {
                Button {
                    haptics.utilityTap()
                    onToggleScratchpad()
                } label: {
                    Capsule()
                        .fill(palette.fgMuted.opacity(0.38))
                        .frame(width: 40, height: 4)
                        .frame(maxWidth: .infinity)
                        .frame(height: isCompactVertical ? 14 : 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Collapse Keypad to Scratchpad Editor")

                ScalkGlassContainer(spacing: gridSpacing, palette: palette) {
                    utilityPillStrip
                }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 20)
                    .onChanged { value in
                        if value.translation.height > 0 && abs(value.translation.height) > abs(value.translation.width) * 1.2 {
                            dragOffset = value.translation.height
                        }
                    }
                    .onEnded { value in
                        let shouldCollapse = value.translation.height > 56 || value.predictedEndTranslation.height > 120
                        withAnimation(.spring(duration: 0.28)) {
                            dragOffset = 0
                        }
                        if shouldCollapse {
                            haptics.utilityTap()
                            onToggleScratchpad()
                        }
                    }
            )

            ScalkGlassContainer(spacing: gridSpacing, palette: palette) {
                HStack(spacing: gridSpacing) {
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
        .padding(.horizontal, isCompactVertical ? 10 : 14)
        .padding(.bottom, isCompactVertical ? 6 : 10)
        .offset(y: max(0, dragOffset * 0.35))
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    // MARK: - Slim 4-Pill Utility Strip (cv, fx, ans, ⌨)

    private var utilityPillStrip: some View {
        HStack(spacing: gridSpacing) {
            utilityPill(title: "cv", tint: palette.tokUnit, accessibilityLabel: "Unit Converter") {
                haptics.utilityTap()
                onOpenConverter()
            }

            utilityPill(title: "fx", tint: palette.tokBuiltin, accessibilityLabel: "Functions & Templates") {
                haptics.utilityTap()
                onOpenFunctions()
            }

            ansUtilityPill

            utilityPill(title: "⌨", tint: palette.accent, accessibilityLabel: "Scratchpad Editor Mode") {
                haptics.utilityTap()
                onToggleScratchpad()
            }
        }
        .frame(height: utilityStripHeight)
    }

    private func utilityPill(
        title: String,
        tint: Color,
        accessibilityLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .scalkMonoFont(preferences.fontChoice, size: isCompactVertical ? 13 : 15, weight: .bold, relativeTo: .callout)
                .foregroundStyle(palette.fgPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(ScalkPressButtonStyle())
        .scalkGlassPill(palette: palette, tint: tint.opacity(0.14), isActive: false, interactive: true)
        .accessibilityLabel(accessibilityLabel)
    }

    /// `ans` pill: tap inserts `ans`; hold opens a menu of `ans` + all `store.userBindings`.
    private var ansUtilityPill: some View {
        Menu {
            Button {
                haptics.utilityTap()
                store.insertAns()
            } label: {
                Label("ans (Previous Answer)", systemImage: "arrow.turn.down.left")
            }

            if !store.userBindings.isEmpty {
                Section("Your Variables & Functions") {
                    ForEach(store.userBindings) { binding in
                        Button {
                            haptics.utilityTap()
                            insertBinding(binding)
                        } label: {
                            if binding.isFunction {
                                Label(binding.signature, systemImage: "function")
                            } else {
                                Label("\(binding.name) = \(binding.preview)", systemImage: "x.squareroot")
                            }
                        }
                    }
                }
            }
        } label: {
            ZStack {
                Text("ans")
                    .scalkMonoFont(preferences.fontChoice, size: isCompactVertical ? 13 : 15, weight: .bold, relativeTo: .callout)
                    .foregroundStyle(palette.fgPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .overlay(alignment: .topTrailing) {
                if !store.userBindings.isEmpty {
                    Circle()
                        .fill(palette.ok.opacity(0.85))
                        .frame(width: 5, height: 5)
                        .padding(.top, 6)
                        .padding(.trailing, 9)
                }
            }
        } primaryAction: {
            haptics.utilityTap()
            store.insertAns()
        }
        .scalkGlassPill(palette: palette, tint: palette.ok.opacity(0.14), isActive: false, interactive: true)
        .accessibilityLabel("Insert ans, hold for user variables and functions")
    }

    private func insertBinding(_ binding: ScalkUserBinding) {
        if let last = store.inputText.last, !last.isWhitespace, last != "(", last != "[" {
            store.appendToken(" ")
        }
        if binding.isFunction {
            store.appendToken("\(binding.name)(")
        } else {
            store.appendToken(binding.name)
        }
    }

    // MARK: - 4-Column × 5-Row Main Prefix Grid

    private var mainPrefixGrid: some View {
        VStack(spacing: gridSpacing) {
            // Row 1: AC (hold clears tape w/ Undo) · ( ) [hold: [ ]] · ^ [hold: sqrt] · ÷ [hold: mod]
            HStack(spacing: gridSpacing) {
                acKey
                smartParenKey
                operatorKey(
                    symbol: "^",
                    op: "^",
                    macroKeyID: "^",
                    defaultAlternate: "sqrt ",
                    defaultCornerGlyph: "√",
                    spaceBeforeAlternate: true,
                    accessibility: "Power, hold for square root"
                )
                operatorKey(
                    symbol: "÷",
                    op: "/",
                    macroKeyID: "/",
                    defaultAlternate: "mod ",
                    defaultCornerGlyph: "mod",
                    spaceBeforeAlternate: true,
                    accessibility: "Divide, hold for modulo"
                )
            }

            // Row 2: 7 · 8 · 9 · × [hold: pi]
            HStack(spacing: gridSpacing) {
                digitKey("7")
                digitKey("8")
                digitKey("9")
                operatorKey(
                    symbol: "×",
                    op: "*",
                    macroKeyID: "*",
                    defaultAlternate: "pi ",
                    defaultCornerGlyph: "π",
                    spaceBeforeAlternate: true,
                    accessibility: "Multiply, hold for pi"
                )
            }

            // Row 3: 4 · 5 · 6 · − [hold: +-]
            HStack(spacing: gridSpacing) {
                digitKey("4")
                digitKey("5")
                digitKey("6")
                operatorKey(
                    symbol: "−",
                    op: "-",
                    macroKeyID: "-",
                    defaultAlternate: "+- ",
                    defaultCornerGlyph: "±",
                    spaceBeforeAlternate: true,
                    accessibility: "Subtract, hold for plus-minus uncertainty"
                )
            }

            // Row 4: 1 · 2 · 3 · +
            HStack(spacing: gridSpacing) {
                digitKey("1")
                digitKey("2")
                digitKey("3")
                operatorKey(
                    symbol: "+",
                    op: "+",
                    macroKeyID: nil,
                    defaultAlternate: nil,
                    defaultCornerGlyph: nil,
                    spaceBeforeAlternate: false,
                    accessibility: "Add"
                )
            }

            // Row 5: 0 [hold: 10^] · . [hold: /] · ␣ (Thumb Space) · = (Eval)
            HStack(spacing: gridSpacing) {
                zeroKey
                decimalOrFractionKey
                spaceKey
                equalsKey
            }
        }
    }

    // MARK: - Scientific Prefix Bank (iPhone Landscape & iPadOS Regular Width)

    private var scientificPrefixPad: some View {
        VStack(spacing: gridSpacing) {
            ForEach(0..<scientificRows.count, id: \.self) { rowIndex in
                HStack(spacing: isCompactVertical ? 6 : 8) {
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
                                .scalkMonoFont(
                                    preferences.fontChoice,
                                    size: isCompactVertical ? 13 : 15,
                                    weight: .semibold,
                                    relativeTo: .callout
                                )
                                .foregroundStyle(item.token == "__BACKSPACE__" ? palette.warn : palette.tokBuiltin)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .buttonStyle(ScalkPressButtonStyle())
                        .scalkGlassKey(
                            palette: palette,
                            cornerRadius: isCompactVertical ? 14 : 18,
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
                .font(ScalkFonts.keypadFont(choice: preferences.fontChoice, size: digitFontSize, weight: .medium))
                .foregroundStyle(palette.fgPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(ScalkPressButtonStyle())
        .scalkGlassKey(palette: palette, cornerRadius: keyCornerRadius, tint: nil, interactive: true)
        .accessibilityLabel(digit)
    }

    private var zeroKey: some View {
        let custom = preferences.macro(for: "0")
        let corner = cornerGlyphText(custom: custom, defaultGlyph: "10ˣ")
        return ScalkDualActionKey(
            cornerRadius: keyCornerRadius,
            palette: palette,
            tint: nil,
            minimumLongPressDuration: 0.35,
            onTap: {
                haptics.digitTap()
                store.appendToken("0")
            },
            onLongPress: {
                haptics.operatorTap()
                store.appendToken(custom ?? "10^")
            }
        ) {
            Text("0")
                .font(ScalkFonts.keypadFont(choice: preferences.fontChoice, size: digitFontSize, weight: .medium))
                .foregroundStyle(palette.fgPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .topTrailing) {
                    cornerBadge(corner)
                }
        }
        .accessibilityLabel("0, hold for \(custom ?? "10 to the power")")
    }

    private func operatorKey(
        symbol: String,
        op: String,
        macroKeyID: String?,
        defaultAlternate: String?,
        defaultCornerGlyph: String?,
        spaceBeforeAlternate: Bool,
        accessibility: String
    ) -> some View {
        let custom = macroKeyID.flatMap { preferences.macro(for: $0) }
        let resolvedAlternate = custom ?? defaultAlternate
        let corner = defaultCornerGlyph.map { cornerGlyphText(custom: custom, defaultGlyph: $0) }
            ?? custom.map { compactMacroLabel($0) }

        return Group {
            if let alternate = resolvedAlternate {
                ScalkDualActionKey(
                    cornerRadius: keyCornerRadius,
                    palette: palette,
                    tint: palette.accent.opacity(0.16),
                    minimumLongPressDuration: 0.35,
                    onTap: {
                        haptics.operatorTap()
                        store.appendOperator(op)
                    },
                    onLongPress: {
                        haptics.utilityTap()
                        insertAlternateSnippet(alternate, leadingSpaceIfNeeded: custom == nil && spaceBeforeAlternate)
                    }
                ) {
                    Text(symbol)
                        .font(ScalkFonts.keypadFont(choice: preferences.fontChoice, size: operatorFontSize, weight: .semibold))
                        .foregroundStyle(palette.accent)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay(alignment: .topTrailing) {
                            if let corner {
                                cornerBadge(corner)
                            }
                        }
                }
                .accessibilityLabel(accessibility)
            } else {
                Button {
                    haptics.operatorTap()
                    store.appendOperator(op)
                } label: {
                    Text(symbol)
                        .font(ScalkFonts.keypadFont(choice: preferences.fontChoice, size: operatorFontSize, weight: .semibold))
                        .foregroundStyle(palette.accent)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .buttonStyle(ScalkPressButtonStyle())
                .scalkGlassKey(palette: palette, cornerRadius: keyCornerRadius, tint: palette.accent.opacity(0.16), interactive: true)
                .accessibilityLabel(accessibility)
            }
        }
    }

    private var acKey: some View {
        let isInputEmpty = store.inputText.isEmpty
        let label = isInputEmpty ? "AC" : "C"
        return ScalkDualActionKey(
            cornerRadius: keyCornerRadius,
            palette: palette,
            tint: palette.warn.opacity(0.14),
            minimumLongPressDuration: 0.45,
            onTap: {
                if store.inputText.isEmpty {
                    haptics.evalWarning()
                    store.showStatus("Hold AC to clear tape")
                } else {
                    haptics.utilityTap()
                    store.clearInput()
                }
            },
            onLongPress: {
                haptics.destructiveTap()
                store.clearTapeWithUndo()
            }
        ) {
            Text(label)
                .font(ScalkFonts.keypadFont(choice: preferences.fontChoice, size: utilityKeyFontSize, weight: .bold))
                .foregroundStyle(palette.warn)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityLabel(isInputEmpty ? "All Clear, hold to clear tape" : "Clear input, hold to clear tape")
    }

    private var smartParenKey: some View {
        let custom = preferences.macro(for: "()")
        let corner = cornerGlyphText(custom: custom, defaultGlyph: "[ ]")
        return ScalkDualActionKey(
            cornerRadius: keyCornerRadius,
            palette: palette,
            tint: palette.tokKeyword.opacity(0.12),
            minimumLongPressDuration: 0.35,
            onTap: {
                haptics.utilityTap()
                store.insertSmartParens()
            },
            onLongPress: {
                haptics.utilityTap()
                if let custom {
                    store.appendToken(custom)
                } else {
                    insertSmartBrackets()
                }
            }
        ) {
            Text("( )")
                .font(ScalkFonts.keypadFont(choice: preferences.fontChoice, size: isCompactVertical ? 16 : 19, weight: .semibold))
                .foregroundStyle(palette.tokKeyword)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .topTrailing) {
                    cornerBadge(corner)
                }
        }
        .accessibilityLabel("Smart Parentheses, hold for \(custom ?? "square brackets")")
    }

    private var decimalOrFractionKey: some View {
        let custom = preferences.macro(for: ".")
        let corner = cornerGlyphText(custom: custom, defaultGlyph: "/")
        return ScalkDualActionKey(
            cornerRadius: keyCornerRadius,
            palette: palette,
            tint: nil,
            minimumLongPressDuration: 0.35,
            onTap: {
                haptics.digitTap()
                store.appendToken(".")
            },
            onLongPress: {
                haptics.operatorTap()
                store.appendToken(custom ?? "/")
            }
        ) {
            Text(".")
                .font(ScalkFonts.keypadFont(choice: preferences.fontChoice, size: operatorFontSize, weight: .bold))
                .foregroundStyle(palette.fgPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .topTrailing) {
                    cornerBadge(corner)
                }
        }
        .accessibilityLabel("Decimal point, hold for \(custom ?? "exact fraction slash")")
    }

    /// Dedicated thumb Space key (`␣`) — makes `* 5 ␣ 6 =` effortless!
    private var spaceKey: some View {
        Button {
            haptics.spaceTap()
            store.insertSpace()
        } label: {
            Text("␣")
                .font(ScalkFonts.keypadFont(choice: preferences.fontChoice, size: isCompactVertical ? 20 : 25, weight: .semibold))
                .foregroundStyle(palette.fgPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(ScalkPressButtonStyle())
        .scalkGlassKey(palette: palette, cornerRadius: keyCornerRadius, tint: palette.accent.opacity(0.10), interactive: true)
        .accessibilityLabel("Space separator")
    }

    private var equalsKey: some View {
        Button {
            let result = store.evaluateCurrentInput()
            if result?.ok == false || store.lastError != nil {
                haptics.evalError()
            } else if result != nil {
                haptics.equalsTap()
            }
        } label: {
            Text("=")
                .font(ScalkFonts.keypadFont(choice: preferences.fontChoice, size: equalsFontSize, weight: .bold))
                .foregroundStyle(palette.isDark ? palette.bgCanvas : Color.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(ScalkPressButtonStyle())
        .scalkGlassKey(palette: palette, cornerRadius: keyCornerRadius, tint: palette.accent.opacity(0.82), interactive: true)
        .accessibilityLabel("Evaluate")
    }

    // MARK: - Helpers

    private func cornerBadge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: isCompactVertical ? 8.5 : 10, weight: .semibold, design: .monospaced))
            .foregroundStyle(palette.fgMuted.opacity(0.68))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.top, isCompactVertical ? 3 : 5)
            .padding(.trailing, isCompactVertical ? 5 : 7)
            .allowsHitTesting(false)
    }

    private func cornerGlyphText(custom: String?, defaultGlyph: String) -> String {
        if let custom, !custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return compactMacroLabel(custom)
        }
        return defaultGlyph
    }

    private func compactMacroLabel(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= 4 { return trimmed }
        return String(trimmed.prefix(4))
    }

    private func insertAlternateSnippet(_ snippet: String, leadingSpaceIfNeeded: Bool) {
        if leadingSpaceIfNeeded,
           let last = store.inputText.last,
           !last.isWhitespace,
           last != "(",
           last != "[" {
            store.appendToken(" " + snippet)
        } else {
            store.appendToken(snippet)
        }
    }

    private func insertSmartBrackets() {
        let openCount = store.inputText.filter { $0 == "[" }.count
        let closeCount = store.inputText.filter { $0 == "]" }.count
        if openCount > closeCount, let last = store.inputText.last, last != "[", !last.isWhitespace {
            store.appendToken("]")
        } else {
            if let last = store.inputText.last, !last.isWhitespace, last != "[", last != "(" {
                store.appendToken(" [")
            } else {
                store.appendToken("[")
            }
        }
    }
}

// MARK: - Unified Press-State Dual-Action Key (Tap + Long-Press)

/// Tactile keypad key supporting both quick tap and long-press with unified press-down scale
/// feedback and iOS 26 Liquid Glass interactivity.
private struct ScalkDualActionKey<Label: View>: View {
    let cornerRadius: CGFloat
    let palette: ScalkPalette
    let tint: Color?
    let minimumLongPressDuration: Double
    let onTap: () -> Void
    let onLongPress: () -> Void
    @ViewBuilder let label: () -> Label

    @State private var didTriggerLongPress = false

    var body: some View {
        Button {
            if didTriggerLongPress {
                didTriggerLongPress = false
                return
            }
            onTap()
        } label: {
            label()
        }
        .buttonStyle(
            ScalkPressTrackingButtonStyle { pressed in
                if pressed {
                    didTriggerLongPress = false
                }
            }
        )
        .scalkGlassKey(palette: palette, cornerRadius: cornerRadius, tint: tint, interactive: true)
        .simultaneousGesture(
            LongPressGesture(minimumDuration: minimumLongPressDuration)
                .onEnded { _ in
                    didTriggerLongPress = true
                    onLongPress()
                }
        )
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

private struct ScalkPressTrackingButtonStyle: ButtonStyle {
    let onPressChange: (Bool) -> Void

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1.0)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, isPressed in
                onPressChange(isPressed)
            }
    }
}
