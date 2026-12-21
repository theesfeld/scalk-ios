// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

import SwiftUI

/// Bottom Tactile iOS 26 Liquid Glass Prefix Keypad (`GlassEffectContainer` + `.glassEffect`).
/// Supports portrait 6-row flagship thumb-spacebar layout (`0` spanning 2 cols, `␣` spanning 3 cols
/// with hold-and-slide cursor trackpad, `⌫` in the thumb zone, `=` hold-to-evaluate-and-copy),
/// exact 1-column right-aligned `ans` utility pill, deterministic zero-lag long-press alternates
/// (overridable via custom key macros), swipe-down collapse on the handle + deliberate slow
/// swipe-down anywhere on the keypad, and expanded 6-row Scientific prefix columns in landscape/iPadOS.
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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

    private struct QuickTemplateItem: Identifiable, Sendable {
        let id: String
        let title: String
        let icon: String
        let block: String
    }

    private let quickTemplates: [QuickTemplateItem] = [
        QuickTemplateItem(
            id: "qt-system",
            title: "Simultaneous System",
            icon: "equal.square",
            block: "solve([x + y = 10, 2*x - y = 5], [x, y])"
        ),
        QuickTemplateItem(
            id: "qt-percent",
            title: "Percentage (+15%)",
            icon: "percent",
            block: "200 + 15%"
        ),
        QuickTemplateItem(
            id: "qt-parallel",
            title: "Parallel Resistors (10k || 10k)",
            icon: "bolt.horizontal",
            block: "10k || 10k"
        ),
        QuickTemplateItem(
            id: "qt-table",
            title: "Parametric Table",
            icon: "tablecells",
            block: "table(x^2, 0, 5, 1)"
        ),
        QuickTemplateItem(
            id: "qt-deriv",
            title: "Derivatives (f & f′)",
            icon: "chart.xyaxis.line",
            block: """
            f(x) = x^3 - 3*x + 2
            (deriv f 2)
            """
        ),
    ]

    public var body: some View {
        VStack(spacing: gridSpacing) {
            // Grabber handle owns the swipe-down collapse gesture exclusively (28pt hit area; never wrapping cv/fx/ans Menus)
            VStack(spacing: isCompactVertical ? 2 : 4) {
                Button {
                    haptics.utilityTap()
                    onToggleScratchpad()
                } label: {
                    Capsule()
                        .fill(palette.fgMuted.opacity(0.38))
                        .frame(width: 36, height: 3.5)
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .accessibilityLabel("Collapse Keypad to Scratchpad Editor")
                .simultaneousGesture(
                    DragGesture(minimumDistance: 20)
                        .onChanged { value in
                            guard !store.isCursorScrubbing else {
                                if dragOffset != 0 { dragOffset = 0 }
                                return
                            }
                            if value.translation.height > 0 && abs(value.translation.height) > abs(value.translation.width) * 1.5 {
                                dragOffset = value.translation.height
                            }
                        }
                        .onEnded { value in
                            guard !store.isCursorScrubbing else {
                                withAnimation(reduceMotion ? nil : .spring(duration: 0.24)) {
                                    dragOffset = 0
                                }
                                return
                            }
                            let isVerticalDown = value.translation.height > 0 &&
                                abs(value.translation.height) > abs(value.translation.width) * 1.5
                            let shouldCollapse = isVerticalDown &&
                                (value.translation.height > 56 || value.predictedEndTranslation.height > 120)
                            withAnimation(reduceMotion ? nil : .spring(duration: 0.28)) {
                                dragOffset = 0
                            }
                            if shouldCollapse {
                                haptics.utilityTap()
                                onToggleScratchpad()
                            }
                        }
                )

                ScalkGlassContainer(spacing: gridSpacing, palette: palette) {
                    utilityPillStrip
                }
            }

            GeometryReader { geo in
                let totalWidth = geo.size.width
                let sciWidth: CGFloat = showScientificColumn
                    ? floor(scientificPadWidth(for: totalWidth) ?? 0)
                    : 0
                let mainWidth: CGFloat = showScientificColumn
                    ? max(0, totalWidth - sciWidth - gridSpacing)
                    : totalWidth

                ScalkGlassContainer(spacing: gridSpacing, palette: palette) {
                    HStack(spacing: gridSpacing) {
                        if showScientificColumn, sciWidth > 0 {
                            scientificPrefixPad
                                .frame(width: sciWidth, height: geo.size.height)
                        }

                        mainPrefixGrid
                            .frame(width: mainWidth, height: geo.size.height)
                    }
                }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 28)
                    .onChanged { value in
                        guard !store.isCursorScrubbing else {
                            if dragOffset != 0 { dragOffset = 0 }
                            return
                        }
                        let dx = value.translation.width
                        let dy = value.translation.height
                        if dy > 32 && dy > abs(dx) * 2.5 {
                            dragOffset = dy
                        }
                    }
                    .onEnded { value in
                        guard !store.isCursorScrubbing else {
                            withAnimation(reduceMotion ? nil : .spring(duration: 0.24)) {
                                dragOffset = 0
                            }
                            return
                        }
                        let dx = value.translation.width
                        let dy = value.translation.height
                        let isStrictlyVerticalDown = dy > 78 && dy > abs(dx) * 2.5
                        let isDeliberatePace = abs(value.predictedEndTranslation.height - dy) < 180 || dy > 110
                        let shouldCollapse = isStrictlyVerticalDown && isDeliberatePace
                        withAnimation(reduceMotion ? nil : .spring(duration: 0.28)) {
                            dragOffset = 0
                        }
                        if shouldCollapse {
                            haptics.utilityTap()
                            onToggleScratchpad()
                        }
                    }
            )
        }
        .padding(.horizontal, isCompactVertical ? 10 : 14)
        .padding(.bottom, isCompactVertical ? 6 : 10)
        .offset(y: max(0, dragOffset * 0.35))
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    // MARK: - Slim 3-Pill Utility Strip (Aligned Over 4-Col Main Grid; Tap + Hold Quick Menus)

    private func scientificPadWidth(for totalWidth: CGFloat) -> CGFloat? {
        guard totalWidth > 0 else { return nil }
        let colWidth = max(0, (totalWidth - 5 * gridSpacing) / 6)
        return colWidth * 2 + gridSpacing
    }

    private var utilityPillStrip: some View {
        GeometryReader { geo in
            let totalWidth = geo.size.width
            let sciWidth: CGFloat = showScientificColumn
                ? (scientificPadWidth(for: totalWidth) ?? 0)
                : 0
            let mainWidth: CGFloat = showScientificColumn
                ? max(0, totalWidth - sciWidth - gridSpacing)
                : totalWidth
            let ansWidth = max(0, (mainWidth - 3 * gridSpacing) / 4)
            let sharedWidth = max(0, (mainWidth - ansWidth - 2 * gridSpacing) / 2)

            HStack(spacing: gridSpacing) {
                if showScientificColumn, sciWidth > 0 {
                    Color.clear
                        .frame(width: sciWidth, height: utilityStripHeight)
                        .allowsHitTesting(false)
                }

                cvUtilityPill
                    .frame(width: sharedWidth, height: utilityStripHeight)

                fxUtilityPill
                    .frame(width: sharedWidth, height: utilityStripHeight)

                ansUtilityPill
                    .frame(width: ansWidth, height: utilityStripHeight)
            }
        }
        .frame(height: utilityStripHeight)
    }

    /// `cv` pill: tap opens the Unit Converter sheet; hold pops recent conversion pairs for 1-gesture conversion.
    private var cvUtilityPill: some View {
        Menu {
            Button {
                haptics.utilityTap()
                onOpenConverter()
            } label: {
                Label("Open Unit Converter…", systemImage: "arrow.left.arrow.right")
            }

            if !preferences.recentUnitPairs.isEmpty {
                Section("Recent Conversions") {
                    ForEach(preferences.recentUnitPairs) { pair in
                        Button {
                            runQuickUnitConversion(pair)
                        } label: {
                            Label(
                                "\(pair.fromUnit) → \(pair.toUnit)",
                                systemImage: "arrow.right.circle"
                            )
                        }
                    }
                }
            }
        } label: {
            Text("cv")
                .scalkMonoFont(preferences.fontChoice, size: isCompactVertical ? 13 : 15, weight: .bold, relativeTo: .callout)
                .foregroundStyle(palette.fgPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Capsule())
        } primaryAction: {
            haptics.utilityTap()
            onOpenConverter()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .scalkGlassPill(palette: palette, tint: palette.tokUnit.opacity(0.14), isActive: false, interactive: true)
        .contentShape(Capsule())
        .hoverEffect(.lift)
        .accessibilityLabel("Unit Converter, hold for recent unit conversions")
    }

    /// `fx` pill: tap opens Functions & Templates sheet; hold pops custom + quick templates for 1-gesture run.
    private var fxUtilityPill: some View {
        Menu {
            Button {
                haptics.utilityTap()
                onOpenFunctions()
            } label: {
                Label("Open Functions & Templates…", systemImage: "function")
            }

            if !preferences.customTemplates.isEmpty {
                Section("Custom Templates") {
                    ForEach(preferences.customTemplates.prefix(6)) { template in
                        Button {
                            runQuickTemplateBlock(title: template.title, block: template.body)
                        } label: {
                            Label(template.title, systemImage: "star.square.on.square")
                        }
                    }
                }
            }

            Section("Quick Templates") {
                ForEach(quickTemplates) { item in
                    Button {
                        runQuickTemplateBlock(title: item.title, block: item.block)
                    } label: {
                        Label(item.title, systemImage: item.icon)
                    }
                }
            }
        } label: {
            ZStack {
                Text("fx")
                    .scalkMonoFont(preferences.fontChoice, size: isCompactVertical ? 13 : 15, weight: .bold, relativeTo: .callout)
                    .foregroundStyle(palette.fgPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .overlay(alignment: .topTrailing) {
                if !preferences.customTemplates.isEmpty {
                    Circle()
                        .fill(palette.tokBuiltin.opacity(0.85))
                        .frame(width: 5, height: 5)
                        .padding(.top, 6)
                        .padding(.trailing, 9)
                }
            }
            .contentShape(Capsule())
        } primaryAction: {
            haptics.utilityTap()
            onOpenFunctions()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .scalkGlassPill(palette: palette, tint: palette.tokBuiltin.opacity(0.14), isActive: false, interactive: true)
        .contentShape(Capsule())
        .hoverEffect(.lift)
        .accessibilityLabel("Functions & Templates, hold for quick templates")
    }

    private func runQuickUnitConversion(_ pair: ScalkUnitPair) {
        let trimmedInput = store.inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetValue: String
        let usedInput: Bool
        if !trimmedInput.isEmpty {
            targetValue = trimmedInput
            usedInput = true
        } else if store.hasValidTapeAnswer {
            targetValue = "ans"
            usedInput = false
        } else {
            targetValue = "1"
            usedInput = false
        }

        let expr = "cv \(targetValue) \(pair.fromUnit) \(pair.toUnit)"
        let result = store.evaluateExpression(expr)
        preferences.recordUnitPair(from: pair.fromUnit, to: pair.toUnit, category: pair.category)
        if result.ok {
            if usedInput {
                store.clearInput()
            }
            haptics.equalsTap()
        } else {
            haptics.evalError()
        }
    }

    private func runQuickTemplateBlock(title: String, block: String) {
        let trimmed = block.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !trimmed.contains("\n") {
            let res = store.evaluateExpression(trimmed)
            if res.ok {
                haptics.equalsTap()
                store.showStatus("Ran \(title)")
            } else {
                haptics.evalError()
            }
        } else {
            let existing = store.bufferText.trimmingCharacters(in: .whitespacesAndNewlines)
            if existing.isEmpty {
                store.bufferText = trimmed
            } else {
                let separator = store.bufferText.hasSuffix("\n") ? "\n" : "\n\n"
                store.bufferText = store.bufferText + separator + trimmed
            }
            store.evaluateBuffer()
            haptics.evalSuccess()
            store.showStatus("Ran \(title)")
        }
    }

    /// `ans` pill: tap inserts `ans`; hold opens a menu of `ans`, quick variable binding, + all `store.userBindings`.
    private var ansUtilityPill: some View {
        Menu {
            Button {
                haptics.utilityTap()
                store.insertAns()
            } label: {
                Label("ans (Previous Answer)", systemImage: "arrow.turn.down.left")
            }

            Button {
                if store.bindNextVariable(fromInputOrLastAnswer: true) != nil {
                    haptics.evalSuccess()
                } else {
                    haptics.evalWarning()
                }
            } label: {
                Label("Store as Variable", systemImage: "x.squareroot")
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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .scalkGlassPill(palette: palette, tint: palette.ok.opacity(0.14), isActive: false, interactive: true)
        .contentShape(Capsule())
        .hoverEffect(.lift)
        .accessibilityLabel("Insert ans, hold for user variables and functions")
    }

    private func insertBinding(_ binding: ScalkUserBinding) {
        if let last = characterBeforeCursor, !last.isWhitespace, last != "(", last != "[", last != "^" {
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

            // Row 4: 1 · 2 · 3 · + [hold: Σ block subtotal]
            GridRow {
                digitKey("1")
                digitKey("2")
                digitKey("3")
                plusSubtotalKey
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
                        .buttonStyle(
                            ScalkPressButtonStyle(
                                glass: .key(
                                    palette: palette,
                                    cornerRadius: isCompactVertical ? 12 : 16,
                                    tint: palette.bgSurface.opacity(0.22)
                                ),
                                haptics: haptics
                            )
                        )
                        .modifier(
                            HardwareKeyEchoModifier(
                                store: store,
                                keys: [item.label, item.token.trimmingCharacters(in: .whitespaces)],
                                palette: palette,
                                cornerRadius: isCompactVertical ? 12 : 16
                            )
                        )
                        .contentShape(RoundedRectangle(cornerRadius: isCompactVertical ? 12 : 16, style: .continuous))
                        .hoverEffect(.lift)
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
        .buttonStyle(
            ScalkPressButtonStyle(
                glass: .key(palette: palette, cornerRadius: keyCornerRadius, tint: nil),
                haptics: haptics
            )
        )
        .modifier(
            HardwareKeyEchoModifier(
                store: store,
                keys: [digit],
                palette: palette,
                cornerRadius: keyCornerRadius
            )
        )
        .contentShape(RoundedRectangle(cornerRadius: keyCornerRadius, style: .continuous))
        .hoverEffect(.lift)
        .accessibilityLabel(digit)
    }

    private var zeroKey: some View {
        let custom = preferences.macro(for: "0")
        let corner = cornerGlyphText(custom: custom, defaultGlyph: "10ˣ")
        return ScalkDualActionKey(
            cornerRadius: keyCornerRadius,
            palette: palette,
            haptics: haptics,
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
        ) { isBlooming in
            Text("0")
                .font(ScalkFonts.keypadFont(choice: preferences.fontChoice, size: digitFontSize, weight: .medium))
                .foregroundStyle(palette.fgPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .topTrailing) {
                    cornerBadge(corner, isBlooming: isBlooming)
                }
        }
        .modifier(
            HardwareKeyEchoModifier(
                store: store,
                keys: ["0"],
                palette: palette,
                cornerRadius: keyCornerRadius
            )
        )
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
                    haptics: haptics,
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
                ) { isBlooming in
                    Text(symbol)
                        .font(ScalkFonts.keypadFont(choice: preferences.fontChoice, size: operatorFontSize, weight: .semibold))
                        .foregroundStyle(palette.accent)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay(alignment: .topTrailing) {
                            if let corner {
                                cornerBadge(corner, isBlooming: isBlooming)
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
                .buttonStyle(
                    ScalkPressButtonStyle(
                        glass: .key(palette: palette, cornerRadius: keyCornerRadius, tint: palette.accent.opacity(0.16)),
                        haptics: haptics
                    )
                )
                .contentShape(RoundedRectangle(cornerRadius: keyCornerRadius, style: .continuous))
                .hoverEffect(.lift)
                .accessibilityLabel(accessibility)
            }
        }
        .modifier(
            HardwareKeyEchoModifier(
                store: store,
                keys: [op, symbol],
                palette: palette,
                cornerRadius: keyCornerRadius
            )
        )
    }

    private var plusSubtotalKey: some View {
        ScalkDualActionKey(
            cornerRadius: keyCornerRadius,
            palette: palette,
            haptics: haptics,
            tint: palette.accent.opacity(0.16),
            minimumLongPressDuration: 0.35,
            longPressActionName: "Evaluate Block Subtotal",
            onTap: {
                haptics.operatorTap()
                store.appendOperator("+")
            },
            onLongPress: {
                let res = store.evaluateBlockSubtotal()
                if res.ok {
                    haptics.equalsTap()
                } else {
                    haptics.evalError()
                }
            }
        ) { isBlooming in
            Text("+")
                .font(ScalkFonts.keypadFont(choice: preferences.fontChoice, size: operatorFontSize, weight: .semibold))
                .foregroundStyle(palette.accent)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .topTrailing) {
                    cornerBadge("Σ", isBlooming: isBlooming)
                }
        }
        .modifier(
            HardwareKeyEchoModifier(
                store: store,
                keys: ["+"],
                palette: palette,
                cornerRadius: keyCornerRadius
            )
        )
        .accessibilityLabel("Add, hold for block subtotal")
    }

    private var acKey: some View {
        let isInputEmpty = !store.hasInput
        let label = isInputEmpty ? "AC" : "C"
        return ScalkDualActionKey(
            cornerRadius: keyCornerRadius,
            palette: palette,
            haptics: haptics,
            tint: palette.warn.opacity(0.14),
            minimumLongPressDuration: 0.45,
            longPressActionName: "Clear Tape",
            onTap: {
                if !store.hasInput {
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
                guard !store.entries.isEmpty || store.hasInput || !store.bufferText.isEmpty else {
                    haptics.utilityTap()
                    return
                }
                haptics.destructiveTap()
                store.clearTapeWithUndo()
            }
        ) { _ in
            Text(label)
                .font(ScalkFonts.keypadFont(choice: preferences.fontChoice, size: utilityKeyFontSize, weight: .bold))
                .foregroundStyle(palette.warn)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .modifier(
            HardwareKeyEchoModifier(
                store: store,
                keys: ["AC", "C", "escape"],
                palette: palette,
                cornerRadius: keyCornerRadius
            )
        )
        .accessibilityLabel(isInputEmpty ? "All Clear, hold to clear tape" : "Clear input, hold to clear tape")
    }

    private var smartParenKey: some View {
        let custom = preferences.macro(for: "()")
        let corner = cornerGlyphText(custom: custom, defaultGlyph: "[ ]")
        return ScalkDualActionKey(
            cornerRadius: keyCornerRadius,
            palette: palette,
            haptics: haptics,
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
        ) { isBlooming in
            Text("( )")
                .font(ScalkFonts.keypadFont(choice: preferences.fontChoice, size: isCompactVertical ? 16 : 19, weight: .semibold))
                .foregroundStyle(palette.tokKeyword)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .topTrailing) {
                    cornerBadge(corner, isBlooming: isBlooming)
                }
        }
        .modifier(
            HardwareKeyEchoModifier(
                store: store,
                keys: ["()", "(", ")"],
                palette: palette,
                cornerRadius: keyCornerRadius
            )
        )
        .accessibilityLabel("Smart Parentheses, hold for \(custom ?? "square brackets")")
    }

    private var decimalOrFractionKey: some View {
        let custom = preferences.macro(for: ".")
        let corner = cornerGlyphText(custom: custom, defaultGlyph: "/")
        return ScalkDualActionKey(
            cornerRadius: keyCornerRadius,
            palette: palette,
            haptics: haptics,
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
        ) { isBlooming in
            Text(".")
                .font(ScalkFonts.keypadFont(choice: preferences.fontChoice, size: operatorFontSize, weight: .bold))
                .foregroundStyle(palette.fgPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .topTrailing) {
                    cornerBadge(corner, isBlooming: isBlooming)
                }
        }
        .modifier(
            HardwareKeyEchoModifier(
                store: store,
                keys: ["."],
                palette: palette,
                cornerRadius: keyCornerRadius
            )
        )
        .accessibilityLabel("Decimal point, hold for \(custom ?? "exact fraction slash")")
    }

    /// Dedicated Backspace key (`⌫`) in the right thumb zone; hold to clear current input.
    private var backspaceKey: some View {
        let hasInput = store.hasInput
        return ScalkDualActionKey(
            cornerRadius: keyCornerRadius,
            palette: palette,
            haptics: haptics,
            tint: palette.warn.opacity(0.12),
            minimumLongPressDuration: 0.38,
            longPressActionName: "Clear current input",
            onTap: {
                guard store.hasInput else {
                    haptics.utilityTap()
                    return
                }
                haptics.digitTap()
                store.backspace()
            },
            onLongPress: {
                guard store.hasInput else {
                    haptics.utilityTap()
                    return
                }
                haptics.utilityTap()
                store.clearInput()
            }
        ) { _ in
            Image(systemName: "delete.left.fill")
                .font(.system(size: isCompactVertical ? 17 : 20, weight: .semibold))
                .foregroundStyle(hasInput ? palette.warn : palette.fgMuted)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .modifier(
            HardwareKeyEchoModifier(
                store: store,
                keys: ["⌫", "backspace", "delete"],
                palette: palette,
                cornerRadius: keyCornerRadius
            )
        )
        .accessibilityLabel("Backspace, hold to clear current input")
    }

    /// Wide 3-column thumb Spacebar (`␣`): tap inserts space at cursor; hold (>= 0.26s) and slide
    /// left/right activates tactile cursor trackpad scrubbing.
    private var spaceKey: some View {
        ScalkSpacebarKey(
            cornerRadius: keyCornerRadius,
            palette: palette,
            haptics: haptics,
            fontChoice: preferences.fontChoice,
            fontSize: isCompactVertical ? 19 : 24,
            onTap: {
                haptics.spaceTap()
                store.insertSpace()
            },
            onBeginScrubbing: {
                store.isCursorScrubbing = true
                haptics.selectionChanged()
            },
            onMoveCursor: { delta in
                if store.moveCursor(by: delta) {
                    haptics.selectionChanged()
                }
            },
            onEndScrubbing: {
                store.isCursorScrubbing = false
            }
        )
        .modifier(
            HardwareKeyEchoModifier(
                store: store,
                keys: [" ", "space", "␣"],
                palette: palette,
                cornerRadius: keyCornerRadius
            )
        )
    }

    private var equalsKey: some View {
        let fgColor = palette.isDark ? palette.bgCanvas : Color.white
        return ScalkDualActionKey(
            cornerRadius: keyCornerRadius,
            palette: palette,
            haptics: haptics,
            tint: palette.accent.opacity(0.82),
            minimumLongPressDuration: 0.35,
            longPressActionName: "Evaluate and Copy Answer",
            onTap: {
                guard let result = store.evaluateCurrentInput() else { return }
                if result.ok {
                    haptics.equalsTap()
                } else {
                    haptics.evalError()
                }
            },
            onLongPress: {
                guard let result = store.evaluateAndCopyCurrentInput() else {
                    haptics.evalWarning()
                    store.showStatus("Nothing to copy")
                    return
                }
                if result.ok {
                    haptics.evalSuccess()
                } else {
                    haptics.evalError()
                }
            }
        ) { isBlooming in
            Text("=")
                .font(ScalkFonts.keypadFont(choice: preferences.fontChoice, size: equalsFontSize, weight: .bold))
                .foregroundStyle(fgColor)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .topTrailing) {
                    cornerIconBadge(
                        "doc.on.doc",
                        color: fgColor.opacity(0.8),
                        bloomBackdrop: fgColor,
                        isBlooming: isBlooming
                    )
                }
        }
        .modifier(
            HardwareKeyEchoModifier(
                store: store,
                keys: ["=", "return", "enter"],
                palette: palette,
                cornerRadius: keyCornerRadius
            )
        )
        .accessibilityLabel("Evaluate, hold to evaluate and copy answer")
    }

    // MARK: - Helpers

    private var characterBeforeCursor: Character? {
        let clamped = min(max(store.cursorOffset, 0), store.inputText.count)
        guard clamped > 0 else { return nil }
        let idx = store.inputText.index(store.inputText.startIndex, offsetBy: clamped - 1)
        return store.inputText[idx]
    }

    private func cornerBadge(
        _ text: String,
        color: Color? = nil,
        bloomBackdrop: Color? = nil,
        isBlooming: Bool = false
    ) -> some View {
        Text(text)
            .font(.system(size: isCompactVertical ? 8.5 : 10, weight: isBlooming ? .bold : .semibold, design: .monospaced))
            .foregroundStyle(isBlooming ? palette.accent : (color ?? palette.fgMuted.opacity(0.68)))
            .padding(.horizontal, isBlooming && bloomBackdrop != nil ? 4 : 0)
            .padding(.vertical, isBlooming && bloomBackdrop != nil ? 1 : 0)
            .background {
                if isBlooming, let bloomBackdrop {
                    Capsule()
                        .fill(bloomBackdrop)
                }
            }
            .shadow(color: isBlooming ? palette.accent.opacity(0.55) : .clear, radius: isBlooming ? 4 : 0)
            .scaleEffect(isBlooming && !reduceMotion ? 1.28 : 1.0, anchor: .topTrailing)
            .animation(reduceMotion ? nil : .spring(duration: 0.16, bounce: 0.25), value: isBlooming)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.top, isCompactVertical ? 3 : 5)
            .padding(.trailing, isCompactVertical ? 5 : 7)
            .allowsHitTesting(false)
    }

    private func cornerIconBadge(
        _ systemName: String,
        color: Color? = nil,
        bloomBackdrop: Color? = nil,
        isBlooming: Bool = false
    ) -> some View {
        Image(systemName: systemName)
            .font(.system(size: isCompactVertical ? 8.5 : 10, weight: isBlooming ? .bold : .semibold))
            .foregroundStyle(isBlooming ? palette.accent : (color ?? palette.fgMuted.opacity(0.72)))
            .padding(.horizontal, isBlooming && bloomBackdrop != nil ? 4 : 0)
            .padding(.vertical, isBlooming && bloomBackdrop != nil ? 2 : 0)
            .background {
                if isBlooming, let bloomBackdrop {
                    Capsule()
                        .fill(bloomBackdrop)
                }
            }
            .shadow(color: isBlooming ? palette.accent.opacity(0.55) : .clear, radius: isBlooming ? 4 : 0)
            .scaleEffect(isBlooming && !reduceMotion ? 1.28 : 1.0, anchor: .topTrailing)
            .animation(reduceMotion ? nil : .spring(duration: 0.16, bounce: 0.25), value: isBlooming)
            .padding(.top, isCompactVertical ? 4 : 6)
            .padding(.trailing, isCompactVertical ? 6 : 8)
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
           let last = characterBeforeCursor,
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
        if openCount > closeCount, let last = characterBeforeCursor, last != "[", !last.isWhitespace {
            store.appendToken("]")
        } else {
            if let last = characterBeforeCursor, !last.isWhitespace, last != "[", last != "(" {
                store.appendToken(" [")
            } else {
                store.appendToken("[")
            }
        }
    }
}

// MARK: - Isolated Leaf Hardware Key Echo Modifier

/// Observes `store.echoedHardwareKey` strictly at the leaf key level so hardware keyboard
/// typing never invalidates `PrefixKeypadView.body` or re-diffs the 24–36 Liquid Glass keys.
@MainActor
private struct HardwareKeyEchoModifier: ViewModifier {
    let store: ScalkSessionStore
    let keys: [String]
    let palette: ScalkPalette
    let cornerRadius: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isEchoed: Bool {
        guard let echoed = store.echoedHardwareKey else { return false }
        let lowerEcho = echoed.lowercased()
        return keys.contains { $0.lowercased() == lowerEcho }
    }

    func body(content: Content) -> some View {
        let echoed = isEchoed
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .overlay {
                if echoed {
                    shape
                        .strokeBorder(palette.accent.opacity(0.85), lineWidth: 1.6)
                        .allowsHitTesting(false)
                }
            }
            .scaleEffect(echoed && !reduceMotion ? 0.95 : 1.0)
            .animation(reduceMotion ? nil : .spring(duration: 0.14, bounce: 0.18), value: echoed)
    }
}

// MARK: - Zero-Lag Deterministic Dual-Action Key (Tap + Long-Press)

/// Tactile keypad key supporting zero-lag rapid taps and deterministic long-press alternates.
/// Uses a single-source-of-truth touch tracker + `@MainActor` timer so tap and long-press are
/// strictly mutually exclusive, rapid taps never drop, and dragging off the key cancels cleanly.
private struct ScalkDualActionKey<Label: View>: View {
    let cornerRadius: CGFloat
    let palette: ScalkPalette
    let haptics: HapticsEngine
    let tint: Color?
    let minimumLongPressDuration: Double
    let longPressActionName: String
    let onTap: @MainActor () -> Void
    let onLongPress: @MainActor () -> Void
    @ViewBuilder let label: (_ isAlternateBlooming: Bool) -> Label

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isPressed = false
    @State private var isTrackingTouch = false
    @State private var didFireLongPress = false
    @State private var isAlternateBlooming = false
    @State private var longPressTask: Task<Void, Never>?
    @State private var bloomTask: Task<Void, Never>?
    @State private var keySize: CGSize = .zero

    private func isInsideHitBounds(_ location: CGPoint) -> Bool {
        guard keySize.width > 0, keySize.height > 0 else { return true }
        let slop: CGFloat = 24
        return CGRect(origin: .zero, size: keySize).insetBy(dx: -slop, dy: -slop).contains(location)
    }

    private func triggerAlternateBloom() {
        bloomTask?.cancel()
        isAlternateBlooming = true
        bloomTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(240))
            guard !Task.isCancelled else { return }
            isAlternateBlooming = false
            bloomTask = nil
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        label(isAlternateBlooming)
            .scalkGlassKey(palette: palette, cornerRadius: cornerRadius, tint: tint, interactive: true)
            .scaleEffect(isPressed && !reduceMotion ? 0.95 : 1.0)
            .animation(reduceMotion ? nil : .spring(duration: 0.14, bounce: 0.18), value: isPressed)
            .contentShape(shape)
            .hoverEffect(.lift)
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
                            haptics.prepareForKeyPress()
                            longPressTask?.cancel()
                            let duration = minimumLongPressDuration
                            longPressTask = Task { @MainActor in
                                try? await Task.sleep(for: .seconds(duration))
                                guard !Task.isCancelled, isTrackingTouch, isPressed, !didFireLongPress else {
                                    return
                                }
                                didFireLongPress = true
                                isPressed = false
                                triggerAlternateBloom()
                                onLongPress()
                            }
                            return
                        }

                        let movedTooFar = abs(value.translation.width) > 28 || abs(value.translation.height) > 28
                        if !didFireLongPress, isPressed, (!isInsideHitBounds(value.location) || movedTooFar) {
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
                bloomTask?.cancel()
                bloomTask = nil
                isTrackingTouch = false
                isPressed = false
                didFireLongPress = false
                isAlternateBlooming = false
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                onTap()
            }
            .accessibilityAction(named: longPressActionName) {
                triggerAlternateBloom()
                onLongPress()
            }
    }
}

// MARK: - Spacebar Hold + Slide Cursor Trackpad Key

/// Wide 3-column thumb Spacebar supporting zero-lag full-bounds taps to insert `" "` and
/// hold (>= 0.26s) + horizontal slide to scrub the input cursor left/right in ~12 pt steps.
private struct ScalkSpacebarKey: View {
    let cornerRadius: CGFloat
    let palette: ScalkPalette
    let haptics: HapticsEngine
    let fontChoice: ScalkFontChoice
    let fontSize: CGFloat
    let onTap: @MainActor () -> Void
    let onBeginScrubbing: @MainActor () -> Void
    let onMoveCursor: @MainActor (Int) -> Void
    let onEndScrubbing: @MainActor () -> Void

    private static let holdDuration: Double = 0.26
    private static let stepWidth: CGFloat = 12

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isPressed = false
    @State private var isTrackingTouch = false
    @State private var isScrubbing = false
    @State private var holdTask: Task<Void, Never>?
    @State private var keySize: CGSize = .zero
    @State private var lastTouchX: CGFloat = 0
    @State private var scrubAnchorX: CGFloat = 0

    private func isInsideHitBounds(_ location: CGPoint) -> Bool {
        guard keySize.width > 0, keySize.height > 0 else { return true }
        let slop: CGFloat = 24
        return CGRect(origin: .zero, size: keySize).insetBy(dx: -slop, dy: -slop).contains(location)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let isVisuallyDepressed = isPressed && !isScrubbing
        HStack(spacing: isScrubbing ? 10 : 0) {
            if isScrubbing {
                Text("‹")
                    .font(ScalkFonts.keypadFont(choice: fontChoice, size: max(14, fontSize - 5), weight: .bold))
                    .foregroundStyle(palette.accent)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.8)))
            }

            Text("␣")
                .font(ScalkFonts.keypadFont(choice: fontChoice, size: fontSize, weight: .semibold))
                .foregroundStyle(isScrubbing ? palette.accent : palette.fgPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            if isScrubbing {
                Text("›")
                    .font(ScalkFonts.keypadFont(choice: fontChoice, size: max(14, fontSize - 5), weight: .bold))
                    .foregroundStyle(palette.accent)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isScrubbing)
        .scalkGlassKey(
            palette: palette,
            cornerRadius: cornerRadius,
            tint: palette.accent.opacity(isScrubbing ? 0.30 : 0.12),
            interactive: true
        )
        .overlay {
            if isScrubbing {
                shape
                    .strokeBorder(palette.accent.opacity(0.75), lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
        .scaleEffect(isVisuallyDepressed && !reduceMotion ? 0.95 : 1.0)
        .animation(reduceMotion ? nil : .spring(duration: 0.14, bounce: 0.18), value: isVisuallyDepressed)
        .contentShape(shape)
        .hoverEffect(.lift)
        .onGeometryChange(for: CGSize.self) { proxy in
            proxy.size
        } action: { newSize in
            keySize = newSize
        }
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { value in
                    lastTouchX = value.location.x

                    if !isTrackingTouch {
                        isTrackingTouch = true
                        isPressed = true
                        isScrubbing = false
                        scrubAnchorX = value.location.x
                        haptics.prepareForKeyPress()
                        holdTask?.cancel()
                        let duration = Self.holdDuration
                        holdTask = Task { @MainActor in
                            try? await Task.sleep(for: .seconds(duration))
                            guard !Task.isCancelled, isTrackingTouch, isPressed, !isScrubbing else {
                                return
                            }
                            isScrubbing = true
                            isPressed = false
                            scrubAnchorX = lastTouchX
                            onBeginScrubbing()
                        }
                        return
                    }

                    if isScrubbing {
                        let dx = value.location.x - scrubAnchorX
                        let steps = Int((dx / Self.stepWidth).rounded(.towardZero))
                        if steps != 0 {
                            scrubAnchorX += CGFloat(steps) * Self.stepWidth
                            onMoveCursor(steps)
                        }
                        return
                    }

                    let movedVertically = abs(value.translation.height) > 22
                    if isPressed && (!isInsideHitBounds(value.location) || movedVertically) {
                        isPressed = false
                        holdTask?.cancel()
                        holdTask = nil
                    }
                }
                .onEnded { value in
                    holdTask?.cancel()
                    holdTask = nil

                    if isScrubbing {
                        isScrubbing = false
                        isTrackingTouch = false
                        isPressed = false
                        onEndScrubbing()
                        return
                    }

                    let shouldFireTap = isTrackingTouch && isPressed && isInsideHitBounds(value.location)
                    isTrackingTouch = false
                    isPressed = false
                    if shouldFireTap {
                        onTap()
                    }
                }
        )
        .onDisappear {
            holdTask?.cancel()
            holdTask = nil
            if isScrubbing {
                onEndScrubbing()
            }
            isScrubbing = false
            isTrackingTouch = false
            isPressed = false
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Spacebar separator, hold and slide to move cursor")
        .accessibilityAction {
            onTap()
        }
        .accessibilityAction(named: "Move Cursor Left") {
            onMoveCursor(-1)
        }
        .accessibilityAction(named: "Move Cursor Right") {
            onMoveCursor(1)
        }
    }
}

private enum ScalkPressGlassStyle: Sendable {
    case key(palette: ScalkPalette, cornerRadius: CGFloat, tint: Color?)
    case pill(palette: ScalkPalette, tint: Color?, isActive: Bool)
}

/// Whole-key Liquid Glass spring compression button style complementing iOS 26 `.interactive()`.
private struct ScalkPressButtonStyle: ButtonStyle {
    let glass: ScalkPressGlassStyle
    let haptics: HapticsEngine?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        glass: ScalkPressGlassStyle,
        haptics: HapticsEngine? = nil
    ) {
        self.glass = glass
        self.haptics = haptics
    }

    @MainActor
    func makeBody(configuration: Configuration) -> some View {
        let isVisuallyDepressed = configuration.isPressed
        Group {
            switch glass {
            case .key(let palette, let cornerRadius, let tint):
                let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                configuration.label
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .scalkGlassKey(palette: palette, cornerRadius: cornerRadius, tint: tint, interactive: true)
                    .scaleEffect(isVisuallyDepressed && !reduceMotion ? 0.95 : 1.0)
                    .animation(reduceMotion ? nil : .spring(duration: 0.14, bounce: 0.18), value: isVisuallyDepressed)
                    .contentShape(shape)

            case .pill(let palette, let tint, let isActive):
                configuration.label
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .scalkGlassPill(palette: palette, tint: tint, isActive: isActive, interactive: true)
                    .scaleEffect(isVisuallyDepressed && !reduceMotion ? 0.95 : 1.0)
                    .animation(reduceMotion ? nil : .spring(duration: 0.14, bounce: 0.18), value: isVisuallyDepressed)
                    .contentShape(Capsule())
            }
        }
        .onChange(of: configuration.isPressed) { _, isPressed in
            if isPressed {
                haptics?.prepareForKeyPress()
            }
        }
    }
}
