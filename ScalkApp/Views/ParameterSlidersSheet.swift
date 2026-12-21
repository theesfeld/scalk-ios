// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

import Foundation
import SwiftUI

// MARK: - Numeric Parameter Extractor

/// Represents a single numeric variable assignment extracted from the active notebook tape.
public struct ScalkNumericParameter: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let variableName: String
    public let originalExpression: String
    public let prefix: String
    public let numberString: String
    public let suffix: String
    public let initialValue: Double
    public let decimalPlaces: Int

    public var unitHint: String? {
        let trimmed = suffix
            .replacingOccurrences(of: ")", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix(";"),
              !trimmed.hasPrefix("#"),
              !trimmed.hasPrefix("//")
        else {
            return nil
        }
        return trimmed
    }

    public func defaultBounds() -> (min: Double, max: Double, step: Double) {
        let v = initialValue
        if abs(v) < 1e-12 {
            let step = decimalPlaces > 0 ? pow(10.0, -Double(min(decimalPlaces, 4))) : 0.5
            return (-10, 10, step)
        }

        let mag = abs(v)
        let lo: Double
        let hi: Double
        if v > 0 {
            lo = 0
            hi = Self.niceCeiling(max(mag * 2.5, mag + 1.0))
        } else {
            let span = Self.niceCeiling(max(mag * 2.5, mag + 1.0))
            lo = -span
            hi = span
        }

        let rawStep: Double
        if decimalPlaces > 0 {
            rawStep = pow(10.0, -Double(min(decimalPlaces, 4)))
        } else if mag >= 100_000 {
            rawStep = 1_000
        } else if mag >= 10_000 {
            rawStep = 100
        } else if mag >= 1_000 {
            rawStep = 10
        } else {
            rawStep = 1
        }
        let maxStepsStep = max(rawStep, (hi - lo) / 400.0)
        let chosenStep = decimalPlaces > 0 ? min(rawStep, (hi - lo) / 20.0) : max(1.0, rawStep)
        return (lo, hi, max(1e-6, min(maxStepsStep, chosenStep) > 0 ? chosenStep : rawStep))
    }

    public func formatValue(_ val: Double, step: Double) -> String {
        let cleaned = abs(val) < 1e-12 ? 0.0 : val
        let stepDecimals = Self.decimalsCount(of: step)
        let places = min(6, max(decimalPlaces, stepDecimals))
        if places == 0 {
            return String(Int64(cleaned.rounded()))
        }
        var formatted = String(format: "%.\(places)f", cleaned)
        // Trim superfluous trailing zeros beyond initial decimal places
        if formatted.contains(".") {
            while formatted.hasSuffix("0") {
                let afterDot = formatted.split(separator: ".").last?.count ?? 0
                if afterDot <= decimalPlaces { break }
                formatted.removeLast()
            }
            if formatted.hasSuffix(".") {
                formatted.removeLast()
            }
        }
        return formatted
    }

    private static func niceCeiling(_ raw: Double) -> Double {
        guard raw > 0, raw.isFinite else { return 10 }
        let exp = floor(log10(raw))
        let base = pow(10.0, exp)
        let norm = raw / base
        let niceNorm: Double
        if norm <= 1.0 { niceNorm = 1.0 }
        else if norm <= 2.0 { niceNorm = 2.0 }
        else if norm <= 2.5 { niceNorm = 2.5 }
        else if norm <= 5.0 { niceNorm = 5.0 }
        else { niceNorm = 10.0 }
        return niceNorm * base
    }

    private static func decimalsCount(of step: Double) -> Int {
        guard step > 0, step < 1 else { return 0 }
        let s = String(format: "%.6f", step)
        var trimmed = s
        while trimmed.hasSuffix("0") { trimmed.removeLast() }
        guard let dot = trimmed.firstIndex(of: ".") else { return 0 }
        return trimmed.distance(from: trimmed.index(after: dot), to: trimmed.endIndex)
    }
}

/// Scans notebook tape entries for numeric variable assignments suitable for live What-If Sliders.
public enum ScalkParameterExtractor: Sendable {
    public static func extractParameters(from entries: [TapeEntry]) -> [ScalkNumericParameter] {
        var result: [ScalkNumericParameter] = []
        for entry in entries where !entry.isComment {
            if let param = parseAssignment(entry: entry) {
                result.append(param)
            }
        }
        return result
    }

    public static func hasParameters(in entries: [TapeEntry]) -> Bool {
        entries.contains { !$0.isComment && parseAssignment(entry: $0) != nil }
    }

    private static func parseAssignment(entry: TapeEntry) -> ScalkNumericParameter? {
        let expr = entry.expression
        let trimmed = expr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("\n") else { return nil }

        // 1. Infix assignment: `name = <number> [optional unit]` (excluding `f(x) = ...` and `==`)
        if !trimmed.hasPrefix("("), let eqIdx = expr.firstIndex(of: "=") {
            let afterEq = expr.index(after: eqIdx)
            if afterEq < expr.endIndex && expr[afterEq] == "=" { return nil }
            let lhs = expr[..<eqIdx].trimmingCharacters(in: .whitespaces)
            if isValidIdentifier(lhs) {
                if let match = findLeadingNumericLiteral(in: expr, startingAt: afterEq) {
                    return ScalkNumericParameter(
                        id: entry.id,
                        variableName: lhs,
                        originalExpression: expr,
                        prefix: match.prefix,
                        numberString: match.numberString,
                        suffix: match.suffix,
                        initialValue: match.value,
                        decimalPlaces: match.decimalPlaces
                    )
                }
            }
        }

        // 2. Lisp assignment: `(define name <number>)`, `(setq name <number>)`, `(set! name <number>)`
        if trimmed.hasPrefix("(define ") || trimmed.hasPrefix("(setq ") || trimmed.hasPrefix("(set! ") {
            guard let spaceAfterOp = expr.firstIndex(where: { $0.isWhitespace }) else { return nil }
            var nameStart = spaceAfterOp
            while nameStart < expr.endIndex && expr[nameStart].isWhitespace {
                nameStart = expr.index(after: nameStart)
            }
            guard nameStart < expr.endIndex, expr[nameStart] != "(" else { return nil }
            var nameEnd = nameStart
            while nameEnd < expr.endIndex && !expr[nameEnd].isWhitespace && expr[nameEnd] != ")" {
                nameEnd = expr.index(after: nameEnd)
            }
            let varName = String(expr[nameStart..<nameEnd])
            guard isValidIdentifier(varName), nameEnd < expr.endIndex else { return nil }
            if let match = findLeadingNumericLiteral(in: expr, startingAt: nameEnd) {
                return ScalkNumericParameter(
                    id: entry.id,
                    variableName: varName,
                    originalExpression: expr,
                    prefix: match.prefix,
                    numberString: match.numberString,
                    suffix: match.suffix,
                    initialValue: match.value,
                    decimalPlaces: match.decimalPlaces
                )
            }
        }

        return nil
    }

    private static func isValidIdentifier(_ name: String) -> Bool {
        guard !name.isEmpty, let first = name.first, first.isLetter || first == "_" else { return false }
        return name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
    }

    private struct LiteralMatch {
        let prefix: String
        let numberString: String
        let suffix: String
        let value: Double
        let decimalPlaces: Int
    }

    private static func findLeadingNumericLiteral(
        in text: String,
        startingAt startBound: String.Index
    ) -> LiteralMatch? {
        var idx = startBound
        let end = text.endIndex
        while idx < end && text[idx].isWhitespace {
            idx = text.index(after: idx)
        }
        guard idx < end else { return nil }

        let numStart = idx
        if text[idx] == "-" || text[idx] == "+" {
            let next = text.index(after: idx)
            guard next < end && (text[next].isNumber || text[next] == ".") else { return nil }
            idx = next
        } else if !text[idx].isNumber && text[idx] != "." {
            return nil
        }

        var sawDot = false
        var sawDigit = false
        while idx < end {
            let ch = text[idx]
            if ch.isNumber {
                sawDigit = true
                idx = text.index(after: idx)
            } else if ch == "." && !sawDot {
                let next = text.index(after: idx)
                if next < end && text[next].isNumber {
                    sawDot = true
                    idx = next
                } else {
                    break
                }
            } else if ch == "x" || ch == "X" || ch == "b" || ch == "B" || ch == "o" || ch == "O" || ch == "e" || ch == "E" {
                // Skip radix/scientific notation for continuous sliders
                return nil
            } else {
                break
            }
        }

        guard sawDigit else { return nil }
        let raw = String(text[numStart..<idx])
        guard let value = Double(raw), value.isFinite else { return nil }

        // Ensure RHS is a pure literal (optionally followed by unit/comment/closing paren), not `x = 2 + y`
        let tail = String(text[idx...]).trimmingCharacters(in: .whitespaces)
        if tail.hasPrefix("+") || tail.hasPrefix("-") || tail.hasPrefix("*") || tail.hasPrefix("/") || tail.hasPrefix("^") {
            return nil
        }

        let decimals: Int
        if let dot = raw.firstIndex(of: ".") {
            decimals = raw.distance(from: raw.index(after: dot), to: raw.endIndex)
        } else {
            decimals = 0
        }

        return LiteralMatch(
            prefix: String(text[..<numStart]),
            numberString: raw,
            suffix: String(text[idx...]),
            value: value,
            decimalPlaces: decimals
        )
    }
}

// MARK: - Live "What-If" Parameter Dashboard Sheet

public struct ParameterSlidersSheet: View {
    @Bindable var store: ScalkSessionStore
    let preferences: AppPreferences
    let haptics: HapticsEngine
    let palette: ScalkPalette

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private struct SliderState: Identifiable {
        let param: ScalkNumericParameter
        var currentValue: Double
        var minValue: Double
        var maxValue: Double
        var step: Double
        var isEditingRange: Bool = false
        var minDraft: String
        var maxDraft: String
        var stepDraft: String

        var id: UUID { param.id }
    }

    @State private var sliders: [SliderState] = []
    @State private var baselineOutputValues: [UUID: Double] = [:]
    @State private var showInlinePlot = true
    @State private var didFinalizeSession = false
    @State private var lastTickTimestamp: Date = .distantPast
    @State private var sliderEvalTask: Task<Void, Never>?
    @State private var lastEvalTimestamp: ContinuousClock.Instant?
    @State private var pendingSliderUpdates: [UUID: String] = [:]

    private static let evalThrottleInterval: Duration = .milliseconds(20)

    public init(
        store: ScalkSessionStore,
        preferences: AppPreferences,
        haptics: HapticsEngine,
        palette: ScalkPalette
    ) {
        self._store = Bindable(wrappedValue: store)
        self.preferences = preferences
        self.haptics = haptics
        self.palette = palette
    }

    private var isHighContrastActive: Bool {
        palette.isHighContrast || colorSchemeContrast == .increased
    }

    private var parameterEntryIDs: Set<UUID> {
        Set(sliders.map(\.id))
    }

    private var downstreamEntries: [TapeEntry] {
        store.entries.filter { entry in
            !entry.isComment && !parameterEntryIDs.contains(entry.id) && entry.result != nil
        }
    }

    private var primaryPlottableFunction: PlottableFunctionInfo? {
        for entry in store.entries {
            if let info = PlottableFunctionInfo.detect(expression: entry.expression, result: entry.result) {
                return info
            }
        }
        return nil
    }

    private var hasAnyChange: Bool {
        sliders.contains { abs($0.currentValue - $0.param.initialValue) > 1e-10 }
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if sliders.isEmpty {
                    emptyStateView
                } else {
                    pinnedOutputsHeader
                    Divider().overlay(isHighContrastActive ? palette.borderControl : palette.borderSubtle)
                    slidersScrollBody
                }
            }
            .background(palette.bgCanvas.ignoresSafeArea())
            .navigationTitle("What-If Sliders")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Revert") {
                        revertAndDismiss()
                    }
                    .foregroundStyle(hasAnyChange ? palette.warn : palette.fgMuted)
                    .disabled(!hasAnyChange && sliders.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Keep") {
                        keepAndDismiss()
                    }
                    .fontWeight(.bold)
                }
            }
        }
        .preferredColorScheme(palette.isDark ? .dark : .light)
        .onAppear {
            initializeSession()
        }
        .onDisappear {
            if !didFinalizeSession {
                flushPendingSliderUpdates()
                didFinalizeSession = true
                store.endScrubSession()
            } else {
                sliderEvalTask?.cancel()
                sliderEvalTask = nil
                pendingSliderUpdates.removeAll()
            }
        }
    }

    // MARK: - Pinned Downstream Outputs & Live Inline Plot

    private var pinnedOutputsHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let fnInfo = primaryPlottableFunction {
                HStack {
                    Label("Live Plot: \(fnInfo.functionName)(\(fnInfo.varName))", systemImage: "chart.xyaxis.line")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(palette.accent)
                    Spacer(minLength: 4)
                    Button {
                        haptics.utilityTap()
                        withAnimation(reduceMotion ? nil : .spring(duration: 0.22)) {
                            showInlinePlot.toggle()
                        }
                    } label: {
                        Text(showInlinePlot ? "Hide" : "Show")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(palette.bgSurface))
                    }
                    .buttonStyle(.plain)
                }

                if showInlinePlot {
                    InlinePlotCardView(
                        store: store,
                        preferences: preferences,
                        haptics: haptics,
                        palette: palette,
                        info: fnInfo,
                        revisionToken: store.bufferText,
                        onCollapse: {
                            withAnimation(reduceMotion ? nil : .spring(duration: 0.22)) {
                                showInlinePlot = false
                            }
                        }
                    )
                }
            }

            if !downstreamEntries.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("LIVE OUTPUTS")
                        .scalkMonoFont(preferences.fontChoice, size: 9.5, weight: .bold, relativeTo: .caption2)
                        .foregroundStyle(palette.fgMuted)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(downstreamEntries.suffix(6)) { entry in
                                downstreamOutputChip(entry: entry)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(palette.bgChrome.opacity(0.92))
    }

    @ViewBuilder
    private func downstreamOutputChip(entry: TapeEntry) -> some View {
        if let res = entry.result {
            let displayVal = res.ok
                ? (res.primary.contains("\n") ? "[\(res.primary.components(separatedBy: .newlines).count) rows]" : ScalkNumberDisplayFormatter.format(res.primary, style: preferences.thousandsSeparator))
                : (res.error ?? "Error")
            let deltaBadge = computeDeltaBadge(entry: entry)

            Button {
                guard res.ok else { return }
                haptics.evalSuccess()
                let copyVal = res.copyAscii.isEmpty ? res.primary : res.copyAscii
                store.copyText(copyVal, label: "Copied \(res.primary)")
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.expression)
                        .scalkMonoFont(preferences.fontChoice, size: 10, weight: .medium, relativeTo: .caption2)
                        .foregroundStyle(palette.fgMuted)
                        .lineLimit(1)

                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(displayVal)
                            .scalkMonoFont(preferences.fontChoice, size: 14, weight: .bold, relativeTo: .callout)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .foregroundStyle(res.ok ? palette.ok : palette.err)
                            .lineLimit(1)

                        if let deltaBadge {
                            Text(deltaBadge.text)
                                .scalkMonoFont(preferences.fontChoice, size: 9.5, weight: .bold, relativeTo: .caption2)
                                .foregroundStyle(deltaBadge.isPositive ? palette.ok : palette.warn)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    Capsule().fill(
                                        (deltaBadge.isPositive ? palette.ok : palette.warn).opacity(0.16)
                                    )
                                )
                        }
                    }
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .frame(minWidth: 112, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(palette.bgSurface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(
                            isHighContrastActive ? palette.borderControl : palette.borderSubtle.opacity(0.75),
                            lineWidth: isHighContrastActive ? 1.5 : 1
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(entry.expression) equals \(displayVal)")
        }
    }

    // MARK: - Simultaneous Parameter Slider Cards

    private var slidersScrollBody: some View {
        ScrollView(.vertical, showsIndicators: true) {
            LazyVStack(spacing: 10) {
                ForEach($sliders) { $item in
                    parameterSliderCard(state: $item)
                }
            }
            .padding(14)
        }
    }

    private func parameterSliderCard(state: Binding<SliderState>) -> some View {
        let current = state.wrappedValue
        let isModified = abs(current.currentValue - current.param.initialValue) > 1e-10
        let formattedCurrent = current.param.formatValue(current.currentValue, step: current.step)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(current.param.variableName)
                    .scalkMonoFont(preferences.fontChoice, size: 15, weight: .bold, relativeTo: .headline)
                    .foregroundStyle(palette.accent)

                Text("=")
                    .scalkMonoFont(preferences.fontChoice, size: 13, weight: .regular, relativeTo: .subheadline)
                    .foregroundStyle(palette.fgMuted)

                Text(formattedCurrent)
                    .scalkMonoFont(preferences.fontChoice, size: 16, weight: .bold, relativeTo: .headline)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(palette.fgPrimary)

                if let unit = current.param.unitHint {
                    Text(unit)
                        .scalkMonoFont(preferences.fontChoice, size: 12, weight: .semibold, relativeTo: .caption)
                        .foregroundStyle(palette.tokUnit)
                }

                Spacer(minLength: 4)

                if isModified {
                    Button {
                        haptics.utilityTap()
                        resetSlider(id: current.id)
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(palette.warn)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(palette.warn.opacity(0.16)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Reset \(current.param.variableName) to \(current.param.numberString)")
                }

                Button {
                    haptics.selectionChanged()
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                        state.isEditingRange.wrappedValue.toggle()
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.caption2.weight(.semibold))
                        Text("Range")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(current.isEditingRange ? (palette.isDark ? palette.bgCanvas : Color.white) : palette.fgMuted)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        Capsule().fill(current.isEditingRange ? palette.accent : palette.bgCanvas)
                    )
                    .overlay(
                        Capsule().strokeBorder(
                            isHighContrastActive ? palette.borderControl : palette.borderSubtle.opacity(0.75),
                            lineWidth: isHighContrastActive ? 1.4 : 0.9
                        )
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Edit min, max, and step for \(current.param.variableName)")
            }

            let lower = min(current.minValue, current.maxValue - 1e-6)
            let upper = max(current.maxValue, lower + 1e-6)
            let effectiveStep = (current.step > 0 && current.step < (upper - lower)) ? current.step : nil

            Group {
                if let effectiveStep {
                    Slider(
                        value: Binding(
                            get: { min(max(current.currentValue, lower), upper) },
                            set: { newValue in
                                applySliderValue(id: current.id, newValue: newValue)
                            }
                        ),
                        in: lower...upper,
                        step: effectiveStep,
                        onEditingChanged: { isEditing in
                            if !isEditing {
                                flushPendingSliderUpdates()
                            }
                        }
                    )
                } else {
                    Slider(
                        value: Binding(
                            get: { min(max(current.currentValue, lower), upper) },
                            set: { newValue in
                                applySliderValue(id: current.id, newValue: newValue)
                            }
                        ),
                        in: lower...upper,
                        onEditingChanged: { isEditing in
                            if !isEditing {
                                flushPendingSliderUpdates()
                            }
                        }
                    )
                }
            }
            .tint(palette.accent)
            .accessibilityLabel("\(current.param.variableName) slider")
            .accessibilityValue(formattedCurrent)

            HStack {
                Text(current.param.formatValue(lower, step: current.step))
                Spacer()
                Text("step \(current.param.formatValue(current.step, step: current.step))")
                Spacer()
                Text(current.param.formatValue(upper, step: current.step))
            }
            .scalkMonoFont(preferences.fontChoice, size: 10, weight: .medium, relativeTo: .caption2)
            .foregroundStyle(palette.fgMuted.opacity(0.85))
            .contentShape(Rectangle())
            .onTapGesture {
                haptics.selectionChanged()
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                    state.isEditingRange.wrappedValue.toggle()
                }
            }

            if current.isEditingRange {
                rangeEditorRow(state: state)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(palette.bgSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isModified
                        ? palette.accent.opacity(isHighContrastActive ? 0.95 : 0.6)
                        : (isHighContrastActive ? palette.borderControl : palette.borderSubtle.opacity(0.75)),
                    lineWidth: isHighContrastActive ? 1.6 : 1
                )
        )
    }

    private func rangeEditorRow(state: Binding<SliderState>) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                rangeField(title: "Min", text: state.minDraft)
                rangeField(title: "Max", text: state.maxDraft)
                rangeField(title: "Step", text: state.stepDraft)
            }

            HStack {
                Spacer()
                Button {
                    applyRangeEdits(id: state.wrappedValue.id)
                } label: {
                    Text("Apply Range")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(palette.isDark ? palette.bgCanvas : Color.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(palette.accent))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(palette.bgCanvas.opacity(0.85))
        )
    }

    private func rangeField(title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(palette.fgMuted)
            TextField(title, text: text)
                #if canImport(UIKit)
                .keyboardType(.numbersAndPunctuation)
                #endif
                .scalkMonoFont(preferences.fontChoice, size: 12, weight: .medium, relativeTo: .caption)
                .foregroundStyle(palette.fgPrimary)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(palette.bgSurface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(
                            isHighContrastActive ? palette.borderControl : palette.borderSubtle,
                            lineWidth: 1
                        )
                )
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 12) {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(palette.accent)
            Text("No Numeric Variables Found")
                .font(.headline)
                .foregroundStyle(palette.fgPrimary)
            Text("Assign variables like rate = 0.065 or principal = 350000 on your tape to explore live what-if scenarios.")
                .font(.subheadline)
                .foregroundStyle(palette.fgMuted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Actions & Live Scrub Synchronization

    private func initializeSession() {
        let extracted = ScalkParameterExtractor.extractParameters(from: store.entries)
        sliders = extracted.map { param in
            let bounds = param.defaultBounds()
            return SliderState(
                param: param,
                currentValue: param.initialValue,
                minValue: bounds.min,
                maxValue: bounds.max,
                step: bounds.step,
                isEditingRange: false,
                minDraft: param.formatValue(bounds.min, step: bounds.step),
                maxDraft: param.formatValue(bounds.max, step: bounds.step),
                stepDraft: param.formatValue(bounds.step, step: bounds.step)
            )
        }

        var baseline: [UUID: Double] = [:]
        for entry in store.entries where !entry.isComment {
            if let res = entry.result, res.ok,
               let num = ScalkParsedFunctionTable.parseNumeric(res.copyScalar.isEmpty ? res.primary : res.copyScalar) {
                baseline[entry.id] = num
            }
        }
        baselineOutputValues = baseline

        if !sliders.isEmpty {
            store.beginScrubSession()
        }
    }

    private func applySliderValue(id: UUID, newValue: Double, immediate: Bool = false) {
        guard let idx = sliders.firstIndex(where: { $0.id == id }) else { return }
        let previous = sliders[idx].currentValue
        guard abs(newValue - previous) > 1e-12 else { return }
        sliders[idx].currentValue = newValue

        let param = sliders[idx].param
        let formatted = param.formatValue(newValue, step: sliders[idx].step)
        let updatedExpr = param.prefix + formatted + param.suffix

        let nowDate = Date()
        if nowDate.timeIntervalSince(lastTickTimestamp) >= 0.045 {
            lastTickTimestamp = nowDate
            haptics.scrubTick()
        }

        if immediate {
            pendingSliderUpdates.removeValue(forKey: param.id)
            lastEvalTimestamp = ContinuousClock.Instant.now
            store.updateEntryExpression(at: param.id, newExpression: updatedExpr)
            return
        }

        // Coalesce high-frequency 60-120Hz slider ticks to ~20ms cadence;
        // guaranteed final value is flushed immediately on drag end.
        pendingSliderUpdates[param.id] = updatedExpr
        let nowInstant = ContinuousClock.Instant.now
        if let lastEval = lastEvalTimestamp, lastEval.duration(to: nowInstant) < Self.evalThrottleInterval {
            if sliderEvalTask == nil {
                sliderEvalTask = Task { @MainActor in
                    try? await Task.sleep(for: Self.evalThrottleInterval)
                    guard !Task.isCancelled else { return }
                    flushPendingSliderUpdates()
                }
            }
        } else {
            flushPendingSliderUpdates()
        }
    }

    private func flushPendingSliderUpdates() {
        sliderEvalTask?.cancel()
        sliderEvalTask = nil
        guard !pendingSliderUpdates.isEmpty else { return }
        let updates = pendingSliderUpdates
        pendingSliderUpdates.removeAll(keepingCapacity: true)
        lastEvalTimestamp = ContinuousClock.Instant.now
        for (entryID, expr) in updates {
            store.updateEntryExpression(at: entryID, newExpression: expr)
        }
    }

    private func resetSlider(id: UUID) {
        guard let idx = sliders.firstIndex(where: { $0.id == id }) else { return }
        let param = sliders[idx].param
        pendingSliderUpdates.removeValue(forKey: param.id)
        sliders[idx].currentValue = param.initialValue
        if param.initialValue < sliders[idx].minValue {
            sliders[idx].minValue = param.initialValue
            sliders[idx].minDraft = param.formatValue(param.initialValue, step: sliders[idx].step)
        }
        if param.initialValue > sliders[idx].maxValue {
            sliders[idx].maxValue = param.initialValue
            sliders[idx].maxDraft = param.formatValue(param.initialValue, step: sliders[idx].step)
        }
        store.updateEntryExpression(at: param.id, newExpression: param.originalExpression)
    }

    private func applyRangeEdits(id: UUID) {
        guard let idx = sliders.firstIndex(where: { $0.id == id }) else { return }
        let parsedMin = Double(sliders[idx].minDraft.trimmingCharacters(in: .whitespaces))
        let parsedMax = Double(sliders[idx].maxDraft.trimmingCharacters(in: .whitespaces))
        let parsedStep = Double(sliders[idx].stepDraft.trimmingCharacters(in: .whitespaces))

        if let lo = parsedMin, let hi = parsedMax, lo.isFinite, hi.isFinite, hi > lo {
            sliders[idx].minValue = lo
            sliders[idx].maxValue = hi
            let clamped = min(max(sliders[idx].currentValue, lo), hi)
            if abs(clamped - sliders[idx].currentValue) > 1e-12 {
                applySliderValue(id: id, newValue: clamped, immediate: true)
            }
        }
        if let st = parsedStep, st.isFinite, st > 0 {
            sliders[idx].step = st
        }

        haptics.selectionChanged()
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
            sliders[idx].isEditingRange = false
        }
    }

    private func keepAndDismiss() {
        flushPendingSliderUpdates()
        haptics.evalSuccess()
        didFinalizeSession = true
        store.endScrubSession()
        if hasAnyChange {
            store.showStatus("Applied parameter changes")
        }
        dismiss()
    }

    private func revertAndDismiss() {
        sliderEvalTask?.cancel()
        sliderEvalTask = nil
        pendingSliderUpdates.removeAll()
        haptics.utilityTap()
        for item in sliders {
            if abs(item.currentValue - item.param.initialValue) > 1e-10 {
                store.updateEntryExpression(at: item.param.id, newExpression: item.param.originalExpression)
            }
        }
        didFinalizeSession = true
        store.endScrubSession()
        dismiss()
    }

    private func computeDeltaBadge(entry: TapeEntry) -> (text: String, isPositive: Bool)? {
        guard let res = entry.result, res.ok,
              let base = baselineOutputValues[entry.id],
              let curr = ScalkParsedFunctionTable.parseNumeric(res.copyScalar.isEmpty ? res.primary : res.copyScalar)
        else {
            return nil
        }
        let diff = curr - base
        guard abs(diff) > max(1e-9, abs(base) * 1e-7) else { return nil }
        if abs(base) > 1e-9 {
            let pct = (diff / abs(base)) * 100.0
            let sign = pct >= 0 ? "+" : ""
            return ("\(sign)\(String(format: "%.1f", pct))%", diff >= 0)
        } else {
            let sign = diff >= 0 ? "+" : ""
            return ("\(sign)\(String(format: "%.3g", diff))", diff >= 0)
        }
    }
}
