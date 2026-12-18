// SPDX-License-Identifier: GPL-3.0-or-later
// 🄯 COPYLEFT 2027 william@theesfeld.net — scalk for iOS & iPadOS

import SwiftUI

/// Bottom Tactile iOS 26 Liquid Glass Prefix Keypad (`GlassEffectContainer` + `.glassEffect`).
/// Supports portrait 6-row flagship thumb-spacebar layout (`0` spanning 2 cols, `␣` spanning 3 cols,
/// `⌫` in the thumb zone), deterministic zero-lag long-press alternates (overridable via custom
/// key macros), scoped swipe-down collapse on the handle + utility strip, and expanded 6-row
/// Scientific prefix columns in landscape/iPadOS.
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
        isCompactVertical ? 5 : 8
    }

    private var keyCornerRadius: CGFloat {
        isCompactVertical ? 13 : 18
    }

    private var digitFontSize: CGFloat {
        isCompactVertical ? 19 : 24
    }

    private var operatorFontSize: CGFloat {
        isCompactVertical ? 19 : 25
    }

    private var utilityKeyFontSize: CGFloat {
        isCompactVertical ? 15 : 19
    }

    private var equalsFontSize: CGFloat {
        isCompactVertical ? 21 : 26
    }

    private var utilityStripHeight: CGFloat {
        isCompactVertical ? 32 : 36
    }

    private struct ScientificKeyItem: Identifiable, Sendable {
        let label: String
        let token: String
        let hint: String
        var id: String { label }
    }

    private let scientificRows: [[ScientificKeyItem]] = [
        [ScientificKeyItem(label: "sin", token: "sin ", hint: "Sine"), ScientificKeyItem(label: "cos", token: "cos ", hint: "Cosine")],
        [ScientificKeyItem(label: "tan", token: "tan ", hint: "Tangent"), ScientificKeyItem(label: "exp", token: "exp ", hint: "Exponential e^x")],
        [ScientificKeyItem(label: "sqrt", token: "sqrt ", hint: "Square Root"), ScientificKeyItem(label: "ln", token: "ln ", hint: "Natural Log")],
        [ScientificKeyItem(label: "pi", token: "pi ", hint: "Pi constant"), ScientificKeyItem(label: "i", token: "i", hint: "Imaginary unit")],
        [ScientificKeyItem(label: ",", token: ", ", hint: "Argument separator"), ScientificKeyItem(label: "f(x)=", token: "f(x) = ", hint: "Define function")],
        [ScientificKeyItem(label: "d/dx", token: "sym-deriv ", hint: "Symbolic derivative"), ScientificKeyItem(label: "∫", token: "integrate ", hint: "Definite integral")],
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
                        if value.translation.height > 0 && abs(value.translation.height) > abs(value.translation.width) * 1.5 {
                            dragOffset = value.translation.height
                        }
                    }
                    .onEnded { value in
                        let isVerticalDown = value.translation.height > 0 &&
                            abs(value.translation.height) > abs(value.translation.width) * 1.5
                        let shouldCollapse = isVerticalDown &&
                            (value.translation.height > 56 || value.predictedEndTranslation.height > 120)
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
                .contentShape(Capsule())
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
            .contentShape(Capsule())
        } primaryAction: {
            haptics.utilityTap()
            store.insertAns()
        }
        .scalkGlassPill(palette: palette, tint: palette.ok.opacity(0.14), isActive: false, interactive: true)
        .accessibilityLabel("Insert ans, hold for user variables and functions")
    }

    private func insertBinding(_ binding: ScalkUserBinding) {
        if let last = store.inputText.last, !last.isWhitespace, last != "(", last != "[", last != "^" {
            store.appendToken(" ")
        }
        if binding.isFunction {
            store.appendToken("\(binding.name)(")
        } else {
            store.appendToken(binding.name)
        }
    }

    // MARK: - 4-Column × 6-Row Flagship Thumb-Spacebar Prefix Grid

    private var mainPrefixGrid: some View {
        Grid(horizontalSpacing: gridSpacing, verticalSpacing: gridSpacing) {
            // Row 1: AC (hold clears tape w/ Undo) · ( ) [hold: [ ]] · ^ [hold: sqrt] · ÷ [hold: mod]
            GridRow {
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
            GridRow {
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
            GridRow {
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
            GridRow {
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

            // Row 5: [   0   ] (2 cols, hold: 10^) · . [hold: /] · ⌫ [hold: clear input]
            GridRow {
                zeroKey
                    .gridCellColumns(2)
                decimalOrFractionKey
                backspaceKey
            }

            // Row 6: [      ␣      ] (3-col thumb spacebar) · = (Eval)
            GridRow {
                spaceKey
                    .gridCellColumns(3)
                equalsKey
            }
        }
    }

    // MARK: - Scientific Prefix Bank (6-Row Aligned for iPhone Landscape & iPadOS)

    private var scientificPrefixPad: some View {
        Grid(horizontalSpacing: isCompactVertical ? 5 : 8, verticalSpacing: gridSpacing) {
            ForEach(0..<scientificRows.count, id: \.self) { rowIndex in
                GridRow {
                    ForEach(scientificRows[rowIndex]) { item in
                        Button {
                            haptics.utilityTap()
                            let needsLeadingSpace = item.token != ", " && item.token != "," && item.token != "i"
                            insertAlternateSnippet(item.token, leadingSpaceIfNeeded: needsLeadingSpace)
                        } label: {
                            Text(item.label)
                                .scalkMonoFont(
                                    preferences.fontChoice,
                                    size: isCompactVertical ? 12.5 : 14.5,
                                    weight: .semibold,
                                    relativeTo: .callout
                                )
                                .foregroundStyle(palette.tokBuiltin)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .contentShape(RoundedRectangle(cornerRadius: isCompactVertical ? 12 : 16, style: .continuous))
                        }
                        .buttonStyle(ScalkPressButtonStyle())
                        .scalkGlassKey(
                            palette: palette,
                            cornerRadius: isCompactVertical ? 12 : 16,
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
                .contentShape(RoundedRectangle(cornerRadius: keyCornerRadius, style: .continuous))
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
            longPressActionName: "Insert \(custom ?? "10^")",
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
                    longPressActionName: "Insert \(alternate.trimmingCharacters(in: .whitespaces))",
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
                        .contentShape(RoundedRectangle(cornerRadius: keyCornerRadius, style: .continuous))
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
            longPressActionName: "Clear Tape",
            onTap: {
                if store.inputText.isEmpty {
                    if !store.entries.isEmpty {
                        haptics.evalWarning()
                        store.showStatus("Hold AC to clear tape")
                    } else {
                        haptics.utilityTap()
                    }
                } else {
                    haptics.utilityTap()
                    store.clearInput()
                }
            },
            onLongPress: {
                guard !store.entries.isEmpty || !store.inputText.isEmpty || !store.bufferText.isEmpty else {
                    haptics.utilityTap()
                    return
                }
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
            longPressActionName: "Insert \(custom ?? "square brackets")",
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
            longPressActionName: "Insert \(custom ?? "fraction slash")",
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

    /// Dedicated Backspace key (`⌫`) in the right thumb zone; hold to clear current input.
    private var backspaceKey: some View {
        let hasInput = !store.inputText.isEmpty
        return ScalkDualActionKey(
            cornerRadius: keyCornerRadius,
            palette: palette,
            tint: palette.warn.opacity(0.12),
            minimumLongPressDuration: 0.38,
            longPressActionName: "Clear current input",
            onTap: {
                guard !store.inputText.isEmpty else {
                    haptics.utilityTap()
                    return
                }
                haptics.digitTap()
                store.backspace()
            },
            onLongPress: {
                guard !store.inputText.isEmpty else {
                    haptics.utilityTap()
                    return
                }
                haptics.utilityTap()
                store.clearInput()
            }
        ) {
            Image(systemName: "delete.left.fill")
                .font(.system(size: isCompactVertical ? 17 : 20, weight: .semibold))
                .foregroundStyle(hasInput ? palette.warn : palette.fgMuted)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityLabel("Backspace, hold to clear current input")
    }

    /// Wide 3-column thumb Spacebar (`␣`) — makes `* 5 ␣ 6 =` zero-hunt and effortless!
    private var spaceKey: some View {
        Button {
            haptics.spaceTap()
            store.insertSpace()
        } label: {
            Text("␣")
                .font(ScalkFonts.keypadFont(choice: preferences.fontChoice, size: isCompactVertical ? 19 : 24, weight: .semibold))
                .foregroundStyle(palette.fgPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(RoundedRectangle(cornerRadius: keyCornerRadius, style: .continuous))
        }
        .buttonStyle(ScalkPressButtonStyle())
        .scalkGlassKey(palette: palette, cornerRadius: keyCornerRadius, tint: palette.accent.opacity(0.12), interactive: true)
        .accessibilityLabel("Spacebar separator")
    }

    private var equalsKey: some View {
        Button {
            guard let result = store.evaluateCurrentInput() else { return }
            if result.ok {
                haptics.equalsTap()
            } else {
                haptics.evalError()
            }
        } label: {
            Text("=")
                .font(ScalkFonts.keypadFont(choice: preferences.fontChoice, size: equalsFontSize, weight: .bold))
                .foregroundStyle(palette.isDark ? palette.bgCanvas : Color.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(RoundedRectangle(cornerRadius: keyCornerRadius, style: .continuous))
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
           last != "[",
           last != "^" {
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

// MARK: - Zero-Lag Deterministic Dual-Action Key (Tap + Long-Press)

/// Tactile keypad key supporting zero-lag rapid taps and deterministic long-press alternates.
/// Uses a single-source-of-truth touch tracker + `@MainActor` timer so tap and long-press are
/// strictly mutually exclusive, rapid taps never drop, and dragging off the key cancels cleanly.
private struct ScalkDualActionKey<Label: View>: View {
    let cornerRadius: CGFloat
    let palette: ScalkPalette
    let tint: Color?
    let minimumLongPressDuration: Double
    let longPressActionName: String
    let onTap: @MainActor () -> Void
    let onLongPress: @MainActor () -> Void
    @ViewBuilder let label: () -> Label

    @State private var isPressed = false
    @State private var isTrackingTouch = false
    @State private var didFireLongPress = false
    @State private var longPressTask: Task<Void, Never>?
    @State private var keySize: CGSize = .zero

    private func isInsideHitBounds(_ location: CGPoint) -> Bool {
        guard keySize.width > 0, keySize.height > 0 else { return true }
        let slop: CGFloat = 24
        return CGRect(origin: .zero, size: keySize).insetBy(dx: -slop, dy: -slop).contains(location)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        label()
            .scaleEffect(isPressed ? 0.94 : 1.0)
            .animation(.easeOut(duration: 0.08), value: isPressed)
            .scalkGlassKey(palette: palette, cornerRadius: cornerRadius, tint: tint, interactive: true)
            .contentShape(shape)
            .onGeometryChange(for: CGSize.self) { proxy in
                proxy.size
            } action: { newSize in
                keySize = newSize
            }
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in
                        if !isTrackingTouch {
                            isTrackingTouch = true
                            isPressed = true
                            didFireLongPress = false
                            longPressTask?.cancel()
                            let duration = minimumLongPressDuration
                            longPressTask = Task { @MainActor in
                                try? await Task.sleep(for: .seconds(duration))
                                guard !Task.isCancelled, isTrackingTouch, isPressed, !didFireLongPress else {
                                    return
                                }
                                didFireLongPress = true
                                isPressed = false
                                onLongPress()
                            }
                            return
                        }

                        if !didFireLongPress, isPressed, !isInsideHitBounds(value.location) {
                            isPressed = false
                            longPressTask?.cancel()
                            longPressTask = nil
                        }
                    }
                    .onEnded { value in
                        longPressTask?.cancel()
                        longPressTask = nil
                        let shouldFireTap = isTrackingTouch && isPressed && !didFireLongPress && isInsideHitBounds(value.location)
                        isTrackingTouch = false
                        isPressed = false
                        didFireLongPress = false
                        if shouldFireTap {
                            onTap()
                        }
                    }
            )
            .onDisappear {
                longPressTask?.cancel()
                longPressTask = nil
                isTrackingTouch = false
                isPressed = false
                didFireLongPress = false
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                onTap()
            }
            .accessibilityAction(named: longPressActionName) {
                onLongPress()
            }
    }
}

/// Crisp micro-scale button press style complementing iOS 26 Liquid Glass `.interactive()`.
private struct ScalkPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}
