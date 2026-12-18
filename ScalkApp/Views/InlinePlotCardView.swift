// SPDX-License-Identifier: GPL-3.0-or-later
// 🄯 COPYLEFT 2027 william@theesfeld.net — scalk for iOS & iPadOS

import Charts
import Foundation
import SwiftUI

// MARK: - 1-Arg Function Detector

/// Metadata for a plottable 1-argument function defined on a tape row.
public struct PlottableFunctionInfo: Sendable, Equatable {
    public let functionName: String
    public let sampleExpr: String
    public let varName: String

    /// Detects whether a tape entry defines a 1-argument function whose result is `#<fn ...>`.
    public static func detect(expression: String, result: ScalkEvalResult?) -> PlottableFunctionInfo? {
        guard let res = result, res.ok, res.primary.hasPrefix("#<fn ") else {
            return nil
        }

        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // 1. Infix style: `f(x) = ...`
        if let eqRange = trimmed.range(of: "="), !trimmed.hasPrefix("(") {
            let lhs = trimmed[..<eqRange.lowerBound].trimmingCharacters(in: .whitespaces)
            if let openParen = lhs.firstIndex(of: "("),
               lhs.last == ")" {
                let fnName = String(lhs[..<openParen]).trimmingCharacters(in: .whitespaces)
                let paramInner = String(lhs[lhs.index(after: openParen)..<lhs.index(before: lhs.endIndex)])
                    .trimmingCharacters(in: .whitespaces)
                if !fnName.isEmpty,
                   !paramInner.isEmpty,
                   !paramInner.contains(","),
                   !paramInner.contains(where: { $0.isWhitespace }) {
                    return PlottableFunctionInfo(functionName: fnName, sampleExpr: fnName, varName: paramInner)
                }
                // Multi-arg function like f(x, y) = ... is not a 1-arg 2D plot
                return nil
            }
        }

        // 2. Lisp style: `(defun f (x) ...)` / `(define (f x) ...)` / `(define f (lambda (x) ...))` / `(lambda (x) ...)`
        if trimmed.hasPrefix("(") {
            if let parsed = parseLispOneArgFunction(trimmed) {
                return parsed
            }
        }

        return nil
    }

    private static func parseLispOneArgFunction(_ expr: String) -> PlottableFunctionInfo? {
        // Strip outer matching parentheses
        guard expr.hasPrefix("("), expr.hasSuffix(")") else { return nil }
        let inner = String(expr.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        let tokens = splitTopLevelSExprParts(inner)
        guard tokens.count >= 2 else { return nil }

        let head = tokens[0].lowercased()

        // (defun f (x) body...)
        if head == "defun", tokens.count >= 4 {
            let fnName = tokens[1]
            let params = unwrapParenAtoms(tokens[2])
            if params.count == 1, !fnName.isEmpty {
                return PlottableFunctionInfo(functionName: fnName, sampleExpr: fnName, varName: params[0])
            }
            return nil
        }

        // (define (f x) body...) OR (define f (lambda (x) ...))
        if head == "define", tokens.count >= 3 {
            if tokens[1].hasPrefix("(") {
                let sig = unwrapParenAtoms(tokens[1])
                if sig.count == 2 {
                    return PlottableFunctionInfo(functionName: sig[0], sampleExpr: sig[0], varName: sig[1])
                }
                return nil
            } else {
                let fnName = tokens[1]
                if let nested = parseLambdaParams(tokens[2]), nested.count == 1 {
                    return PlottableFunctionInfo(functionName: fnName, sampleExpr: fnName, varName: nested[0])
                }
                return nil
            }
        }

        // (lambda (x) body...) or (fn (x) body...)
        if head == "lambda" || head == "fn", tokens.count >= 3 {
            let params = unwrapParenAtoms(tokens[1])
            if params.count == 1 {
                let varName = params[0]
                return PlottableFunctionInfo(
                    functionName: "λ",
                    sampleExpr: "(\(expr) \(varName))",
                    varName: varName
                )
            }
            return nil
        }

        return nil
    }

    private static func parseLambdaParams(_ token: String) -> [String]? {
        guard token.hasPrefix("("), token.hasSuffix(")") else { return nil }
        let inner = String(token.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = splitTopLevelSExprParts(inner)
        guard parts.count >= 3 else { return nil }
        let head = parts[0].lowercased()
        guard head == "lambda" || head == "fn" else { return nil }
        return unwrapParenAtoms(parts[1])
    }

    private static func unwrapParenAtoms(_ token: String) -> [String] {
        guard token.hasPrefix("("), token.hasSuffix(")") else { return [] }
        let inner = String(token.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !inner.isEmpty else { return [] }
        return inner.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    private static func splitTopLevelSExprParts(_ input: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var depth = 0
        var inString = false
        var escaped = false

        for ch in input {
            if escaped {
                current.append(ch)
                escaped = false
                continue
            }
            if ch == "\\" && inString {
                current.append(ch)
                escaped = true
                continue
            }
            if ch == "\"" {
                inString.toggle()
                current.append(ch)
                continue
            }
            if !inString {
                if ch == "(" || ch == "[" {
                    if depth == 0 && !current.isEmpty {
                        parts.append(current)
                        current = ""
                    }
                    depth += 1
                    current.append(ch)
                    continue
                }
                if ch == ")" || ch == "]" {
                    depth = max(0, depth - 1)
                    current.append(ch)
                    if depth == 0 {
                        parts.append(current)
                        current = ""
                    }
                    continue
                }
                if ch.isWhitespace && depth == 0 {
                    if !current.isEmpty {
                        parts.append(current)
                        current = ""
                    }
                    continue
                }
            }
            current.append(ch)
        }
        if !current.isEmpty {
            parts.append(current)
        }
        return parts
    }
}

// MARK: - Zero-Chrome Inline 2D Graphing Card

/// Compact inline Swift Charts 2D function plot embedded directly inside a tape card.
/// Supports pinch-to-zoom, drag-to-scrub crosshair `(x, f(x))`, drag-to-pan mode,
/// asymptote break handling, and 1-tap Reset Zoom / Collapse.
public struct InlinePlotCardView: View {
    let store: ScalkSessionStore
    let preferences: AppPreferences
    let haptics: HapticsEngine
    let palette: ScalkPalette
    let info: PlottableFunctionInfo
    let revisionToken: String
    let onCollapse: @MainActor () -> Void

    private struct PlotPoint: Identifiable, Sendable {
        let id: Int
        let x: Double
        let y: Double
    }

    private static let defaultMinX: Double = -10.0
    private static let defaultMaxX: Double = 10.0
    private static let sampleCount: Int = 180

    @State private var xMin: Double = defaultMinX
    @State private var xMax: Double = defaultMaxX
    @State private var yMin: Double = -10.0
    @State private var yMax: Double = 10.0
    @State private var segments: [[PlotPoint]] = []
    @State private var allFinitePoints: [PlotPoint] = []
    @State private var selectedPoint: PlotPoint?
    @State private var lastCrosshairIndex: Int?
    @State private var isPanMode: Bool = false

    // Gesture baselines
    @State private var zoomStartDomain: (Double, Double)?
    @State private var panStartDomain: (Double, Double)?
    @State private var isMagnifying: Bool = false

    public init(
        store: ScalkSessionStore,
        preferences: AppPreferences,
        haptics: HapticsEngine,
        palette: ScalkPalette,
        info: PlottableFunctionInfo,
        revisionToken: String,
        onCollapse: @escaping @MainActor () -> Void
    ) {
        self.store = store
        self.preferences = preferences
        self.haptics = haptics
        self.palette = palette
        self.info = info
        self.revisionToken = revisionToken
        self.onCollapse = onCollapse
    }

    private var isZoomedOrPanned: Bool {
        abs(xMin - Self.defaultMinX) > 1e-6 || abs(xMax - Self.defaultMaxX) > 1e-6
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            plotHeader
            chartCanvas
            plotFooter
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(palette.bgSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(palette.borderSubtle, lineWidth: palette.isHighContrast ? 1.5 : 1)
        )
        .onAppear {
            resample()
        }
        .onChange(of: revisionToken) { _, _ in
            resample()
        }
        .onChange(of: preferences.angleDeg) { _, _ in
            resample()
        }
    }

    // MARK: - Header (Live Crosshair Readout + Compact Controls)

    private var plotHeader: some View {
        let controlFill = palette.bgChrome.opacity(palette.isDark ? 0.85 : 0.96)
        let controlBorder = palette.isHighContrast ? palette.borderControl : palette.borderSubtle

        return HStack(spacing: 6) {
            if let pt = selectedPoint {
                Button {
                    haptics.evalSuccess()
                    let val = formatCompact(pt.y)
                    store.copyText(val, label: "Copied \(info.functionName)(\(formatCompact(pt.x))) = \(val)")
                } label: {
                    Text("\(info.varName)=\(formatCompact(pt.x))  \(info.functionName)=\(formatCompact(pt.y))")
                        .scalkMonoFont(preferences.fontChoice, size: 11, weight: .semibold, relativeTo: .caption2)
                        .foregroundStyle(palette.ok)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Copy traced value \(formatCompact(pt.y))")
            } else {
                Text("\(info.functionName)(\(info.varName))")
                    .scalkMonoFont(preferences.fontChoice, size: 12, weight: .semibold, relativeTo: .caption)
                    .foregroundStyle(palette.accent)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            // Crosshair vs Pan drag mode toggle
            Button {
                haptics.selectionChanged()
                isPanMode.toggle()
                panStartDomain = nil
                if isPanMode {
                    selectedPoint = nil
                }
            } label: {
                Image(systemName: isPanMode ? "hand.draw.fill" : "scope")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isPanMode ? palette.accent : palette.fgPrimary.opacity(0.85))
                    .frame(width: 34, height: 30)
                    .background(
                        Capsule()
                            .fill(isPanMode ? palette.accent.opacity(palette.isDark ? 0.2 : 0.14) : controlFill)
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(isPanMode ? palette.accent.opacity(0.55) : controlBorder, lineWidth: 1)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPanMode ? "Switch to Crosshair Scrub Mode" : "Switch to Drag-to-Pan Mode")

            if isZoomedOrPanned || selectedPoint != nil {
                Button {
                    haptics.utilityTap()
                    xMin = Self.defaultMinX
                    xMax = Self.defaultMaxX
                    selectedPoint = nil
                    lastCrosshairIndex = nil
                    panStartDomain = nil
                    zoomStartDomain = nil
                    isMagnifying = false
                    resample()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.fgPrimary)
                        .frame(width: 34, height: 30)
                        .background(Capsule().fill(controlFill))
                        .overlay(Capsule().strokeBorder(controlBorder, lineWidth: 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Reset Plot Zoom")
            }

            Button {
                haptics.utilityTap()
                onCollapse()
            } label: {
                Image(systemName: "chevron.up")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.fgPrimary.opacity(0.85))
                    .frame(width: 34, height: 30)
                    .background(Capsule().fill(controlFill))
                    .overlay(Capsule().strokeBorder(controlBorder, lineWidth: 1))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Collapse Plot")
        }
    }

    // MARK: - Swift Charts Canvas

    private var chartCanvas: some View {
        let axisOpacity: Double = palette.isHighContrast ? 0.9 : (palette.isDark ? 0.55 : 0.68)
        let gridOpacity: Double = palette.isHighContrast ? 0.85 : (palette.isDark ? 0.55 : 0.78)
        let plotFill: Color = palette.isDark ? palette.bgCanvas.opacity(0.65) : palette.bgChrome.opacity(0.55)

        return ZStack {
            Chart {
                // Subtle origin axes when visible
                if xMin <= 0 && xMax >= 0 {
                    RuleMark(x: .value("x-axis", 0.0))
                        .foregroundStyle(palette.borderControl.opacity(axisOpacity))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                }
                if yMin <= 0 && yMax >= 0 {
                    RuleMark(y: .value("y-axis", 0.0))
                        .foregroundStyle(palette.borderControl.opacity(axisOpacity))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                }

                // Function curve broken cleanly at asymptotes / domain gaps
                ForEach(Array(segments.enumerated()), id: \.offset) { segIdx, segment in
                    ForEach(segment) { point in
                        LineMark(
                            x: .value("x", point.x),
                            y: .value("y", point.y),
                            series: .value("Segment", "s\(segIdx)")
                        )
                        .foregroundStyle(palette.accent)
                        .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.linear)
                    }
                }

                // Live crosshair & active sample highlight
                if let pt = selectedPoint {
                    RuleMark(x: .value("Selected X", pt.x))
                        .foregroundStyle(palette.fgMuted.opacity(palette.isDark ? 0.6 : 0.75))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))

                    RuleMark(y: .value("Selected Y", pt.y))
                        .foregroundStyle(palette.fgMuted.opacity(palette.isDark ? 0.4 : 0.55))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))

                    PointMark(
                        x: .value("Selected X", pt.x),
                        y: .value("Selected Y", pt.y)
                    )
                    .foregroundStyle(palette.bgSurface)
                    .symbolSize(92)

                    PointMark(
                        x: .value("Selected X", pt.x),
                        y: .value("Selected Y", pt.y)
                    )
                    .foregroundStyle(palette.ok)
                    .symbolSize(48)
                }
            }
            .chartXScale(domain: xMin...xMax)
            .chartYScale(domain: yMin...yMax)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        .foregroundStyle(palette.borderSubtle.opacity(gridOpacity))
                    AxisValueLabel {
                        if let d = value.as(Double.self) {
                            Text(formatAxisTick(d))
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(palette.fgMuted)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        .foregroundStyle(palette.borderSubtle.opacity(gridOpacity))
                    AxisValueLabel {
                        if let d = value.as(Double.self) {
                            Text(formatAxisTick(d))
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(palette.fgMuted)
                        }
                    }
                }
            }
            .chartPlotStyle { plotArea in
                plotArea
                    .background(plotFill)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                palette.borderSubtle.opacity(palette.isHighContrast ? 0.9 : 0.6),
                                lineWidth: 1
                            )
                    )
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle()
                        .fill(Color.clear)
                        .contentShape(Rectangle())
                        .highPriorityGesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    guard !isMagnifying, let plotFrame = proxy.plotFrame else { return }
                                    let frame = geo[plotFrame]
                                    let plotWidth = max(1, frame.width)

                                    if isPanMode {
                                        if panStartDomain == nil {
                                            panStartDomain = (xMin, xMax)
                                        }
                                        if let base = panStartDomain {
                                            let span = base.1 - base.0
                                            let dx = -Double(value.translation.width / plotWidth) * span
                                            xMin = base.0 + dx
                                            xMax = base.1 + dx
                                            resample()
                                        }
                                    } else {
                                        let localX = min(max(0, value.location.x - frame.origin.x), frame.width)
                                        guard let targetX: Double = proxy.value(atX: localX) else { return }
                                        updateCrosshair(near: targetX)
                                    }
                                }
                                .onEnded { _ in
                                    panStartDomain = nil
                                }
                        )
                        .simultaneousGesture(
                            MagnifyGesture()
                                .onChanged { value in
                                    if !isMagnifying {
                                        isMagnifying = true
                                        panStartDomain = nil
                                    }
                                    if zoomStartDomain == nil {
                                        zoomStartDomain = (xMin, xMax)
                                    }
                                    guard let base = zoomStartDomain else { return }
                                    let center = (base.0 + base.1) * 0.5
                                    let baseHalf = (base.1 - base.0) * 0.5
                                    let scale = max(0.05, min(20.0, Double(value.magnification)))
                                    let newHalf = max(1e-4, min(1e6, baseHalf / scale))
                                    xMin = center - newHalf
                                    xMax = center + newHalf
                                    selectedPoint = nil
                                    resample()
                                }
                                .onEnded { _ in
                                    zoomStartDomain = nil
                                    isMagnifying = false
                                }
                        )
                }
            }

            if allFinitePoints.isEmpty {
                Text("No real values in range")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(palette.fgMuted)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(palette.bgChrome.opacity(0.9)))
                    .allowsHitTesting(false)
            }
        }
        .frame(height: 168)
        .clipped()
    }

    // MARK: - Footer

    private var plotFooter: some View {
        HStack {
            Text("[\(formatAxisTick(xMin)), \(formatAxisTick(xMax))]")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(palette.fgMuted)

            Spacer()

            Text(isPanMode ? "Drag to pan · Pinch to zoom" : "Drag to trace · Pinch to zoom")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(palette.fgMuted.opacity(palette.isHighContrast ? 1.0 : 0.85))
        }
    }

    // MARK: - Sampling & Range Fitting

    private func resample() {
        let rawSamples = store.sampleFunctionForPlot(
            expr: info.sampleExpr,
            varName: info.varName,
            xMin: xMin,
            xMax: xMax,
            count: Self.sampleCount
        )

        var finiteYs: [Double] = []
        finiteYs.reserveCapacity(rawSamples.count)
        for sample in rawSamples {
            if let y = sample.y, y.isFinite {
                finiteYs.append(y)
            }
        }

        // Compute robust Y bounds so vertical asymptotes don't flatten the curve
        let (fittedMin, fittedMax) = computeRobustYBounds(from: finiteYs)
        yMin = fittedMin
        yMax = fittedMax

        let ySpan = max(1e-9, fittedMax - fittedMin)
        let asymptoteJump = ySpan * 1.4
        let yClipLo = fittedMin - ySpan * 0.6
        let yClipHi = fittedMax + ySpan * 0.6

        var builtSegments: [[PlotPoint]] = []
        var currentSegment: [PlotPoint] = []
        var flatFinite: [PlotPoint] = []
        flatFinite.reserveCapacity(finiteYs.count)

        for (index, sample) in rawSamples.enumerated() {
            guard let y = sample.y, y.isFinite, y >= yClipLo, y <= yClipHi else {
                if currentSegment.count >= 2 {
                    builtSegments.append(currentSegment)
                }
                currentSegment.removeAll(keepingCapacity: true)
                continue
            }

            let pt = PlotPoint(id: index, x: sample.x, y: y)
            flatFinite.append(pt)

            if let prev = currentSegment.last, abs(y - prev.y) > asymptoteJump {
                if currentSegment.count >= 2 {
                    builtSegments.append(currentSegment)
                }
                currentSegment = [pt]
            } else {
                currentSegment.append(pt)
            }
        }

        if currentSegment.count >= 2 {
            builtSegments.append(currentSegment)
        }

        segments = builtSegments
        allFinitePoints = flatFinite

        if let sel = selectedPoint {
            updateCrosshair(near: sel.x, silent: true)
        }
    }

    private func computeRobustYBounds(from finiteYs: [Double]) -> (Double, Double) {
        guard !finiteYs.isEmpty else {
            return (-10.0, 10.0)
        }
        let sorted = finiteYs.sorted()
        let loIdx = max(0, Int(Double(sorted.count - 1) * 0.04))
        let hiIdx = min(sorted.count - 1, Int(Double(sorted.count - 1) * 0.96))
        var lo = sorted[loIdx]
        var hi = sorted[hiIdx]

        // Prefer full min/max when there are no extreme outliers
        let rawMin = sorted[0]
        let rawMax = sorted[sorted.count - 1]
        let robustSpan = max(1e-6, hi - lo)
        if rawMin >= lo - robustSpan * 2.5 {
            lo = rawMin
        }
        if rawMax <= hi + robustSpan * 2.5 {
            hi = rawMax
        }

        if abs(hi - lo) < 1e-6 {
            let pad = max(1.0, abs(lo) * 0.25)
            return (lo - pad, hi + pad)
        }

        let pad = (hi - lo) * 0.12
        return (lo - pad, hi + pad)
    }

    private func updateCrosshair(near targetX: Double, silent: Bool = false) {
        guard !allFinitePoints.isEmpty else {
            selectedPoint = nil
            return
        }
        // Binary-style / linear scan over <=180 points is sub-microsecond
        var best = allFinitePoints[0]
        var bestDist = abs(best.x - targetX)
        for pt in allFinitePoints {
            let d = abs(pt.x - targetX)
            if d < bestDist {
                best = pt
                bestDist = d
            }
        }
        if !silent, lastCrosshairIndex != best.id {
            lastCrosshairIndex = best.id
            haptics.scrubTick()
        }
        selectedPoint = best
    }

    private func formatCompact(_ value: Double) -> String {
        if abs(value) < 1e-12 { return "0" }
        if abs(value) >= 1e5 || abs(value) < 1e-3 {
            return String(format: "%.3g", value)
        }
        return String(format: "%.4g", value)
    }

    private func formatAxisTick(_ value: Double) -> String {
        if abs(value) < 1e-9 { return "0" }
        if abs(value.rounded() - value) < 1e-6 && abs(value) < 1e5 {
            return String(format: "%.0f", value)
        }
        return String(format: "%.3g", value)
    }
}
