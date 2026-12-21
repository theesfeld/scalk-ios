// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

import Charts
import Foundation
import Observation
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

    /// Extracts a 1-argument function info from a `ScalkUserBinding` if it represents a 1-arg function.
    public static func fromUserBinding(_ binding: ScalkUserBinding) -> PlottableFunctionInfo? {
        guard binding.isFunction, !binding.name.isEmpty else { return nil }
        let sig = binding.signature.trimmingCharacters(in: .whitespacesAndNewlines)

        // Check `g(x)` or `g(x) = ...`
        if let open = sig.firstIndex(of: "("),
           let close = sig[sig.index(after: open)...].firstIndex(of: ")"),
           !sig.hasPrefix("(") {
            let inner = String(sig[sig.index(after: open)..<close]).trimmingCharacters(in: .whitespaces)
            if !inner.isEmpty, !inner.contains(","), !inner.contains(where: { $0.isWhitespace }) {
                return PlottableFunctionInfo(functionName: binding.name, sampleExpr: binding.name, varName: inner)
            }
            return nil
        }

        // Check `(g x)` or `(defun g (x) ...)`
        if sig.hasPrefix("("), sig.hasSuffix(")") {
            let inner = String(sig.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            let parts = splitTopLevelSExprParts(inner)
            if parts.count == 2, !parts[1].hasPrefix("("), !parts[1].contains("&") {
                return PlottableFunctionInfo(functionName: binding.name, sampleExpr: binding.name, varName: parts[1])
            }
            if parts.count >= 3, (parts[0].lowercased() == "defun" || parts[0].lowercased() == "define") {
                let params = unwrapParenAtoms(parts[2])
                if params.count == 1 {
                    return PlottableFunctionInfo(functionName: binding.name, sampleExpr: binding.name, varName: params[0])
                }
                return nil
            }
            return nil
        }

        // Fallback: if signature has no parens (bare name), assume 1-arg `x`
        if !sig.contains("(") && !sig.contains(",") {
            return PlottableFunctionInfo(functionName: binding.name, sampleExpr: binding.name, varName: "x")
        }
        return nil
    }

    private static func parseLispOneArgFunction(_ expr: String) -> PlottableFunctionInfo? {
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

// MARK: - Editorial Smart Inline 2D Graphing Card

private struct InlinePlotPoint: Identifiable, Sendable {
    let id: Int
    let x: Double
    let y: Double
}

private enum InlinePlotFeatureKind: String, Sendable {
    case root = "Root"
    case localMax = "Max"
    case localMin = "Min"
    case yIntercept = "y-int"
    case intersection = "f=g"
}

private struct InlinePlotSnappableFeature: Identifiable, Equatable, Sendable {
    let id: String
    let x: Double
    let y: Double
    let kind: InlinePlotFeatureKind
}

/// Isolated `@Observable` crosshair state so 120Hz trace drags only invalidate the lightweight
/// header readout and `.chartOverlay` crosshair view — never the ~660 `.catmullRom` Chart marks.
@Observable
@MainActor
private final class InlinePlotCrosshairState {
    var selectedPoint: InlinePlotPoint?
    var snappedFeature: InlinePlotSnappableFeature?
    @ObservationIgnored var lastCrosshairIndex: Int?
    @ObservationIgnored var lastSnappedFeatureID: String?

    func clear() {
        selectedPoint = nil
        snappedFeature = nil
        lastCrosshairIndex = nil
        lastSnappedFeatureID = nil
    }
}

private func inlinePlotFeatureColor(for kind: InlinePlotFeatureKind, palette: ScalkPalette) -> Color {
    switch kind {
    case .root: palette.accent
    case .localMax, .localMin: palette.warn
    case .yIntercept: palette.tokUnit
    case .intersection: palette.ok
    }
}

/// Compact inline Swift Charts 2D function plot embedded directly inside a tape card.
/// Supports soft editorial area fills, catmull-Rom curves, root/extremum/y-intercept markers
/// with 3% magnetic crosshair snap, `f'(x)` derivative overlay, shaded `∫` definite integral,
/// `+ g(x)` multi-curve comparison with auto-detected intersections, pan/zoom, and auto-hiding hints.
public struct InlinePlotCardView: View {
    let store: ScalkSessionStore
    let preferences: AppPreferences
    let haptics: HapticsEngine
    let palette: ScalkPalette
    let info: PlottableFunctionInfo
    let revisionToken: String
    let onCollapse: @MainActor () -> Void

    private typealias PlotPoint = InlinePlotPoint
    private typealias FeatureKind = InlinePlotFeatureKind
    private typealias SnappableFeature = InlinePlotSnappableFeature

    private static let defaultMinX: Double = -10.0
    private static let defaultMaxX: Double = 10.0
    private static let sampleCount: Int = 180
    private static let analysisSampleCount: Int = 120

    @State private var xMin: Double = defaultMinX
    @State private var xMax: Double = defaultMaxX
    @State private var yMin: Double = -10.0
    @State private var yMax: Double = 10.0
    @State private var segments: [[PlotPoint]] = []
    @State private var allFinitePoints: [PlotPoint] = []
    @State private var crosshair = InlinePlotCrosshairState()
    @State private var isPanMode: Bool = false
    @State private var hasInteracted: Bool = false

    // Smart analysis & overlays
    @State private var analysis: ScalkFnAnalysis?
    @State private var features: [SnappableFeature] = []
    @State private var derivSegments: [[PlotPoint]] = []
    @State private var showDerivative: Bool = false
    @State private var showIntegral: Bool = false
    @State private var overlayFunction: PlottableFunctionInfo?
    @State private var overlaySegments: [[PlotPoint]] = []

    // Gesture baselines
    @State private var zoomStartDomain: (Double, Double)?
    @State private var panStartDomain: (Double, Double)?
    @State private var isMagnifying: Bool = false

    // Off-main sampling/analysis tasks & ~35ms pan/zoom/slider throttle + trailing ~150ms analysis
    @State private var resampleTask: Task<Void, Never>?
    @State private var throttleCooldownTask: Task<Void, Never>?
    @State private var trailingAnalysisTask: Task<Void, Never>?
    @State private var isThrottleWindowActive: Bool = false
    @State private var hasPendingThrottledResample: Bool = false
    @State private var analyzedWithDerivative: Bool = false
    @State private var analyzedWithIntegral: Bool = false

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

    private var otherOneArgFunctions: [PlottableFunctionInfo] {
        store.userBindings.compactMap { binding in
            guard binding.name != info.functionName else { return nil }
            return PlottableFunctionInfo.fromUserBinding(binding)
        }
    }

    private var visibleFeatures: [SnappableFeature] {
        features.filter { feat in
            feat.x >= xMin && feat.x <= xMax && feat.y >= yMin && feat.y <= yMax
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            plotHeader
            chartCanvas
            smartToolsBar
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
            requestResample(includeAnalysis: true, immediate: true)
        }
        .onDisappear {
            resampleTask?.cancel()
            resampleTask = nil
            throttleCooldownTask?.cancel()
            throttleCooldownTask = nil
            trailingAnalysisTask?.cancel()
            trailingAnalysisTask = nil
            isThrottleWindowActive = false
            hasPendingThrottledResample = false
        }
        .onChange(of: revisionToken) { _, _ in
            if let currentOverlay = overlayFunction,
               !otherOneArgFunctions.contains(where: { $0.functionName == currentOverlay.functionName }) {
                overlayFunction = nil
            }
            requestResample(includeAnalysis: false, immediate: false)
            scheduleTrailingAnalysis()
        }
        .onChange(of: preferences.angleDeg) { _, _ in
            requestResample(includeAnalysis: true, immediate: true)
        }
        .onChange(of: showDerivative) { _, isEnabled in
            if isEnabled && (!analyzedWithDerivative || analysis == nil) {
                requestResample(includeAnalysis: true, immediate: true)
            }
        }
        .onChange(of: showIntegral) { _, isEnabled in
            if isEnabled && (!analyzedWithIntegral || analysis == nil) {
                requestResample(includeAnalysis: true, immediate: true)
            }
        }
    }

    // MARK: - Header (Live Crosshair Readout + Compact Controls)

    private var plotHeader: some View {
        InlinePlotHeaderView(
            store: store,
            fontChoice: preferences.fontChoice,
            haptics: haptics,
            palette: palette,
            info: info,
            overlayFunctionName: overlayFunction?.functionName,
            crosshair: crosshair,
            isPanMode: isPanMode,
            isZoomedOrPanned: isZoomedOrPanned,
            onTogglePanMode: {
                haptics.selectionChanged()
                isPanMode.toggle()
                panStartDomain = nil
                if isPanMode {
                    crosshair.clear()
                }
            },
            onReset: {
                haptics.utilityTap()
                xMin = Self.defaultMinX
                xMax = Self.defaultMaxX
                crosshair.clear()
                panStartDomain = nil
                zoomStartDomain = nil
                isMagnifying = false
                requestResample(includeAnalysis: true, immediate: true)
            },
            onCollapse: {
                haptics.utilityTap()
                onCollapse()
            }
        )
    }

    // MARK: - Swift Charts Canvas

    private var chartCanvas: some View {
        let axisOpacity: Double = palette.isHighContrast ? 0.9 : (palette.isDark ? 0.55 : 0.68)
        let gridOpacity: Double = palette.isHighContrast ? 0.85 : (palette.isDark ? 0.55 : 0.78)
        let plotFill: Color = palette.isDark ? palette.bgCanvas.opacity(0.65) : palette.bgChrome.opacity(0.55)
        let areaBaselineY: Double = min(max(0.0, yMin), yMax)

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

                // Editorial soft vertical gradient fill OR definite integral shading toward y = 0
                if showIntegral {
                    ForEach(Array(segments.enumerated()), id: \.offset) { segIdx, segment in
                        ForEach(segment) { point in
                            AreaMark(
                                x: .value("x", point.x),
                                yStart: .value("Baseline", areaBaselineY),
                                yEnd: .value("y", point.y),
                                series: .value("IntegralSegment", "i\(segIdx)")
                            )
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [
                                        palette.ok.opacity(palette.isHighContrast ? 0.30 : 0.24),
                                        palette.ok.opacity(palette.isHighContrast ? 0.12 : 0.05),
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .interpolationMethod(.catmullRom)
                        }
                    }
                } else if !palette.isHighContrast {
                    ForEach(Array(segments.enumerated()), id: \.offset) { segIdx, segment in
                        ForEach(segment) { point in
                            AreaMark(
                                x: .value("x", point.x),
                                yStart: .value("Baseline", areaBaselineY),
                                yEnd: .value("y", point.y),
                                series: .value("FillSegment", "a\(segIdx)")
                            )
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [
                                        palette.accent.opacity(0.14),
                                        Color.clear,
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .interpolationMethod(.catmullRom)
                        }
                    }
                }

                // Derivative overlay f'(x) (dashed)
                if showDerivative {
                    ForEach(Array(derivSegments.enumerated()), id: \.offset) { segIdx, segment in
                        ForEach(segment) { point in
                            LineMark(
                                x: .value("x", point.x),
                                y: .value("y", point.y),
                                series: .value("DerivSegment", "d\(segIdx)")
                            )
                            .foregroundStyle(palette.tokKeyword.opacity(palette.isHighContrast ? 1.0 : 0.85))
                            .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round, dash: [5, 4]))
                            .interpolationMethod(.catmullRom)
                        }
                    }
                }

                // Second overlaid function g(x)
                if overlayFunction != nil {
                    ForEach(Array(overlaySegments.enumerated()), id: \.offset) { segIdx, segment in
                        ForEach(segment) { point in
                            LineMark(
                                x: .value("x", point.x),
                                y: .value("y", point.y),
                                series: .value("OverlaySegment", "g\(segIdx)")
                            )
                            .foregroundStyle(palette.ok)
                            .lineStyle(StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round))
                            .interpolationMethod(.catmullRom)
                        }
                    }
                }

                // Primary function curve f(x) broken cleanly at asymptotes / domain gaps
                ForEach(Array(segments.enumerated()), id: \.offset) { segIdx, segment in
                    ForEach(segment) { point in
                        LineMark(
                            x: .value("x", point.x),
                            y: .value("y", point.y),
                            series: .value("Segment", "s\(segIdx)")
                        )
                        .foregroundStyle(palette.accent)
                        .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.catmullRom)
                    }
                }

                // Quiet markers for roots, local extrema, y-intercept & f=g intersections
                ForEach(visibleFeatures) { feat in
                    PointMark(
                        x: .value("Feature X", feat.x),
                        y: .value("Feature Y", feat.y)
                    )
                    .foregroundStyle(palette.bgSurface)
                    .symbolSize(48)

                    PointMark(
                        x: .value("Feature X", feat.x),
                        y: .value("Feature Y", feat.y)
                    )
                    .foregroundStyle(inlinePlotFeatureColor(for: feat.kind, palette: palette))
                    .symbolSize(24)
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
                            Text(Self.formatAxisTick(d))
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
                            Text(Self.formatAxisTick(d))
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
                    ZStack {
                        Rectangle()
                            .fill(Color.clear)
                            .contentShape(Rectangle())
                            .highPriorityGesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { value in
                                        markInteracted()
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
                                                requestResample(includeAnalysis: false, immediate: false)
                                            }
                                        } else {
                                            let localX = min(max(0, value.location.x - frame.origin.x), frame.width)
                                            guard let targetX: Double = proxy.value(atX: localX) else { return }
                                            updateCrosshair(near: targetX)
                                        }
                                    }
                                    .onEnded { _ in
                                        let wasPanning = panStartDomain != nil
                                        panStartDomain = nil
                                        if wasPanning {
                                            requestResample(includeAnalysis: true, immediate: true)
                                        }
                                    }
                            )
                            .simultaneousGesture(
                                MagnifyGesture()
                                    .onChanged { value in
                                        markInteracted()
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
                                        crosshair.clear()
                                        requestResample(includeAnalysis: false, immediate: false)
                                    }
                                    .onEnded { _ in
                                        zoomStartDomain = nil
                                        isMagnifying = false
                                        requestResample(includeAnalysis: true, immediate: true)
                                    }
                            )

                        if let plotFrame = proxy.plotFrame {
                            InlinePlotCrosshairOverlayView(
                                proxy: proxy,
                                plotRect: geo[plotFrame],
                                crosshair: crosshair,
                                palette: palette
                            )
                        }
                    }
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
        .frame(height: 172)
        .clipped()
    }

    // MARK: - Compact Smart Tool Pills (f'(x), ∫, + g(x))

    private var smartToolsBar: some View {
        let controlFill = palette.bgChrome.opacity(palette.isDark ? 0.78 : 0.94)
        let controlBorder = palette.isHighContrast ? palette.borderControl : palette.borderSubtle
        let candidates = otherOneArgFunctions

        return HStack(spacing: 6) {
            // f'(x) derivative toggle pill
            Button {
                haptics.selectionChanged()
                withAnimation(.easeInOut(duration: 0.18)) {
                    showDerivative.toggle()
                }
            } label: {
                Text("f′(\(info.varName))")
                    .scalkMonoFont(preferences.fontChoice, size: 11, weight: .semibold, relativeTo: .caption2)
                    .foregroundStyle(showDerivative ? palette.tokKeyword : palette.fgPrimary.opacity(0.85))
                    .padding(.horizontal, 9)
                    .frame(minHeight: 28)
                    .background(
                        Capsule()
                            .fill(showDerivative ? palette.tokKeyword.opacity(palette.isDark ? 0.22 : 0.14) : controlFill)
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(showDerivative ? palette.tokKeyword.opacity(0.6) : controlBorder, lineWidth: 1)
                    )
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showDerivative ? "Hide derivative curve" : "Show derivative curve")

            // ∫ definite integral toggle pill (+ exact area readout)
            Button {
                haptics.selectionChanged()
                withAnimation(.easeInOut(duration: 0.18)) {
                    showIntegral.toggle()
                }
            } label: {
                HStack(spacing: 4) {
                    Text("∫")
                        .scalkMonoFont(preferences.fontChoice, size: 12, weight: .bold, relativeTo: .caption2)
                    if showIntegral, let area = analysis?.integral, area.isFinite {
                        Text("= \(Self.formatCompact(area))")
                            .scalkMonoFont(preferences.fontChoice, size: 10.5, weight: .semibold, relativeTo: .caption2)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                    }
                }
                .foregroundStyle(showIntegral ? palette.ok : palette.fgPrimary.opacity(0.85))
                .padding(.horizontal, 9)
                .frame(minHeight: 28)
                .background(
                    Capsule()
                        .fill(showIntegral ? palette.ok.opacity(palette.isDark ? 0.22 : 0.14) : controlFill)
                )
                .overlay(
                    Capsule()
                        .strokeBorder(showIntegral ? palette.ok.opacity(0.6) : controlBorder, lineWidth: 1)
                )
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .contextMenu {
                if let area = analysis?.integral, area.isFinite {
                    Button {
                        haptics.evalSuccess()
                        let formatted = Self.formatCompact(area)
                        store.copyText(formatted, label: "Copied ∫ = \(formatted)")
                    } label: {
                        Label("Copy Area (\(Self.formatCompact(area)))", systemImage: "doc.on.doc")
                    }
                }
            }
            .accessibilityLabel(showIntegral ? "Hide definite integral shading" : "Shade definite integral")

            // + g(x) multi-curve comparison pill
            if !candidates.isEmpty {
                Menu {
                    if overlayFunction != nil {
                        Button(role: .destructive) {
                            haptics.selectionChanged()
                            overlayFunction = nil
                            overlaySegments = []
                            requestResample(includeAnalysis: true, immediate: true)
                        } label: {
                            Label("Hide Overlay", systemImage: "eye.slash")
                        }
                        Divider()
                    }
                    ForEach(candidates, id: \.functionName) { candidate in
                        Button {
                            haptics.selectionChanged()
                            overlayFunction = candidate
                            requestResample(includeAnalysis: true, immediate: true)
                        } label: {
                            let isCurrent = overlayFunction?.functionName == candidate.functionName
                            Label(
                                "\(candidate.functionName)(\(candidate.varName))",
                                systemImage: isCurrent ? "checkmark.circle.fill" : "waveform.path.ecg"
                            )
                        }
                    }
                } label: {
                    let isActive = overlayFunction != nil
                    Text(overlayFunction.map { "+\($0.functionName)(\($0.varName))" } ?? "+ g(x)")
                        .scalkMonoFont(preferences.fontChoice, size: 11, weight: .semibold, relativeTo: .caption2)
                        .foregroundStyle(isActive ? palette.ok : palette.fgPrimary.opacity(0.85))
                        .padding(.horizontal, 9)
                        .frame(minHeight: 28)
                        .background(
                            Capsule()
                                .fill(isActive ? palette.ok.opacity(palette.isDark ? 0.22 : 0.14) : controlFill)
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(isActive ? palette.ok.opacity(0.6) : controlBorder, lineWidth: 1)
                        )
                        .contentShape(Capsule())
                }
                .accessibilityLabel("Overlay another 1-argument function")
            } else {
                Button {
                    haptics.utilityTap()
                    store.showStatus("Define another 1-arg function (e.g. g(x) = x) to overlay")
                } label: {
                    Text("+ g(x)")
                        .scalkMonoFont(preferences.fontChoice, size: 11, weight: .medium, relativeTo: .caption2)
                        .foregroundStyle(palette.fgMuted.opacity(0.85))
                        .padding(.horizontal, 9)
                        .frame(minHeight: 28)
                        .background(Capsule().fill(controlFill.opacity(0.65)))
                        .overlay(Capsule().strokeBorder(controlBorder.opacity(0.7), lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Overlay a second function")
            }

            Spacer(minLength: 0)
        }
    }

    // MARK: - Footer

    private var plotFooter: some View {
        HStack(spacing: 8) {
            Text("[\(Self.formatAxisTick(xMin)), \(Self.formatAxisTick(xMax))]")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(palette.fgMuted)

            Spacer(minLength: 4)

            if !hasInteracted {
                Text(isPanMode ? "Drag to pan · Pinch to zoom" : "Drag to trace · Pinch to zoom")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(palette.fgMuted.opacity(palette.isHighContrast ? 1.0 : 0.85))
                    .transition(.opacity)
            } else if showIntegral, let area = analysis?.integral, area.isFinite {
                Button {
                    haptics.evalSuccess()
                    let val = Self.formatCompact(area)
                    store.copyText(val, label: "Copied ∫ = \(val)")
                } label: {
                    Text("Area \(Self.formatCompact(area))")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(palette.ok)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Sampling, Analysis & Range Fitting

    private func markInteracted() {
        guard !hasInteracted else { return }
        withAnimation(.easeOut(duration: 0.22)) {
            hasInteracted = true
        }
    }

    private func scheduleTrailingAnalysis() {
        trailingAnalysisTask?.cancel()
        trailingAnalysisTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            trailingAnalysisTask = nil
            requestResample(includeAnalysis: true, immediate: true)
        }
    }

    private func requestResample(includeAnalysis: Bool, immediate: Bool) {
        if immediate {
            if includeAnalysis {
                trailingAnalysisTask?.cancel()
                trailingAnalysisTask = nil
            }
            throttleCooldownTask?.cancel()
            throttleCooldownTask = nil
            isThrottleWindowActive = false
            hasPendingThrottledResample = false
            startResampleTask(includeAnalysis: includeAnalysis)
            return
        }

        // ~35ms leading + trailing coalesce during active drag/pinch gestures
        if !isThrottleWindowActive {
            isThrottleWindowActive = true
            hasPendingThrottledResample = false
            startResampleTask(includeAnalysis: includeAnalysis)

            throttleCooldownTask?.cancel()
            throttleCooldownTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(35))
                guard !Task.isCancelled else { return }
                isThrottleWindowActive = false
                if hasPendingThrottledResample {
                    hasPendingThrottledResample = false
                    requestResample(includeAnalysis: false, immediate: false)
                }
            }
        } else {
            hasPendingThrottledResample = true
        }
    }

    private func startResampleTask(includeAnalysis: Bool) {
        resampleTask?.cancel()

        let domainMin = xMin
        let domainMax = xMax
        let primaryInfo = info
        let activeOverlay = overlayFunction
        let wantIntegral = showIntegral
        let wantDeriv = showDerivative

        resampleTask = Task { @MainActor in
            let rawSamples = await store.sampleFunctionForPlotAsync(
                expr: primaryInfo.sampleExpr,
                varName: primaryInfo.varName,
                xMin: domainMin,
                xMax: domainMax,
                count: Self.sampleCount
            )
            guard !Task.isCancelled else { return }

            var overlayRaw: [(x: Double, y: Double?)] = []
            if let overlay = activeOverlay {
                overlayRaw = await store.sampleFunctionForPlotAsync(
                    expr: overlay.sampleExpr,
                    varName: overlay.varName,
                    xMin: domainMin,
                    xMax: domainMax,
                    count: Self.sampleCount
                )
                guard !Task.isCancelled else { return }
            }

            var finiteYs: [Double] = []
            finiteYs.reserveCapacity(rawSamples.count + overlayRaw.count)
            for sample in rawSamples {
                if let y = sample.y, y.isFinite {
                    finiteYs.append(y)
                }
            }
            for sample in overlayRaw {
                if let y = sample.y, y.isFinite {
                    finiteYs.append(y)
                }
            }

            let (fittedMin, fittedMax) = Self.computeRobustYBounds(from: finiteYs)
            yMin = fittedMin
            yMax = fittedMax

            let (builtSegments, flatFinite) = Self.buildSegments(
                from: rawSamples,
                fittedMin: fittedMin,
                fittedMax: fittedMax
            )
            segments = builtSegments
            allFinitePoints = flatFinite

            if !overlayRaw.isEmpty {
                let (builtOverlay, _) = Self.buildSegments(
                    from: overlayRaw,
                    fittedMin: fittedMin,
                    fittedMax: fittedMax
                )
                overlaySegments = builtOverlay
            } else {
                overlaySegments = []
            }

            if let sel = crosshair.selectedPoint {
                updateCrosshair(near: sel.x, silent: true)
            }

            guard includeAnalysis else { return }

            let fnAnalysis = await store.analyzeFunctionAsync(
                expr: primaryInfo.sampleExpr,
                variable: primaryInfo.varName,
                xMin: domainMin,
                xMax: domainMax,
                count: Self.analysisSampleCount,
                includeIntegral: wantIntegral,
                includeDeriv: wantDeriv
            )
            guard !Task.isCancelled else { return }

            analysis = fnAnalysis
            analyzedWithIntegral = wantIntegral
            analyzedWithDerivative = wantDeriv

            if wantDeriv {
                let derivPairs: [(x: Double, y: Double?)] = fnAnalysis.derivSamples.map { sample in
                    (x: sample.x, y: sample.y.isFinite ? sample.y : nil)
                }
                let (builtDeriv, _) = Self.buildSegments(
                    from: derivPairs,
                    fittedMin: fittedMin,
                    fittedMax: fittedMax
                )
                derivSegments = builtDeriv
            } else {
                derivSegments = []
            }

            features = Self.buildFeatures(
                from: fnAnalysis,
                primaryRaw: rawSamples,
                overlayRaw: overlayRaw,
                hasOverlay: activeOverlay != nil,
                domainMin: domainMin,
                domainMax: domainMax,
                ySpan: max(1e-9, fittedMax - fittedMin)
            )

            if let sel = crosshair.selectedPoint {
                updateCrosshair(near: sel.x, silent: true)
            }
        }
    }

    private static func buildFeatures(
        from fnAnalysis: ScalkFnAnalysis,
        primaryRaw: [(x: Double, y: Double?)],
        overlayRaw: [(x: Double, y: Double?)],
        hasOverlay: Bool,
        domainMin: Double,
        domainMax: Double,
        ySpan: Double
    ) -> [SnappableFeature] {
        var result: [SnappableFeature] = []
        let dedupTol = max(1e-6, (domainMax - domainMin) * 0.008)

        if fnAnalysis.ok {
            for (idx, root) in fnAnalysis.roots.prefix(16).enumerated() where root.x.isFinite && root.y.isFinite {
                result.append(
                    SnappableFeature(
                        id: "root_\(idx)_\(Self.formatCompact(root.x))",
                        x: root.x,
                        y: root.y,
                        kind: .root
                    )
                )
            }

            for (idx, ext) in fnAnalysis.extrema.prefix(16).enumerated() where ext.x.isFinite && ext.y.isFinite {
                let kind: FeatureKind = (ext.kind?.lowercased().contains("max") == true) ? .localMax : .localMin
                result.append(
                    SnappableFeature(
                        id: "ext_\(kind.rawValue)_\(idx)_\(Self.formatCompact(ext.x))",
                        x: ext.x,
                        y: ext.y,
                        kind: kind
                    )
                )
            }

            if let yInt = fnAnalysis.yIntercept, yInt.isFinite, domainMin <= 0.0 && domainMax >= 0.0 {
                let alreadyAtOrigin = result.contains { abs($0.x) <= dedupTol && abs($0.y - yInt) <= ySpan * 0.03 }
                if !alreadyAtOrigin {
                    result.append(
                        SnappableFeature(
                            id: "yint_0",
                            x: 0.0,
                            y: yInt,
                            kind: .yIntercept
                        )
                    )
                }
            }
        }

        // Auto-detect f(x) - g(x) zero crossings when overlay is active
        if hasOverlay, primaryRaw.count == overlayRaw.count, primaryRaw.count >= 2 {
            var intersectionXs: [Double] = []
            let asymptoteGuard = ySpan * 0.9

            for i in 0..<(primaryRaw.count - 1) {
                guard let f0 = primaryRaw[i].y, f0.isFinite,
                      let f1 = primaryRaw[i + 1].y, f1.isFinite,
                      let g0 = overlayRaw[i].y, g0.isFinite,
                      let g1 = overlayRaw[i + 1].y, g1.isFinite
                else { continue }

                if abs(f1 - f0) > asymptoteGuard || abs(g1 - g0) > asymptoteGuard {
                    continue
                }

                let d0 = f0 - g0
                let d1 = f1 - g1
                let x0 = primaryRaw[i].x
                let x1 = primaryRaw[i + 1].x

                if abs(d0) < 1e-12 {
                    if !intersectionXs.contains(where: { abs($0 - x0) <= dedupTol }) {
                        intersectionXs.append(x0)
                        result.append(
                            SnappableFeature(
                                id: "ix_\(intersectionXs.count)_\(Self.formatCompact(x0))",
                                x: x0,
                                y: f0,
                                kind: .intersection
                            )
                        )
                    }
                } else if d0 * d1 < 0 {
                    let denom = abs(d0) + abs(d1)
                    guard denom > 0 else { continue }
                    let t = abs(d0) / denom
                    let xi = x0 + t * (x1 - x0)
                    let yi = f0 + t * (f1 - f0)
                    if xi.isFinite && yi.isFinite,
                       !intersectionXs.contains(where: { abs($0 - xi) <= dedupTol }) {
                        intersectionXs.append(xi)
                        result.append(
                            SnappableFeature(
                                id: "ix_\(intersectionXs.count)_\(Self.formatCompact(xi))",
                                x: xi,
                                y: yi,
                                kind: .intersection
                            )
                        )
                    }
                }
                if intersectionXs.count >= 16 { break }
            }
        }

        return result
    }

    private static func buildSegments(
        from rawSamples: [(x: Double, y: Double?)],
        fittedMin: Double,
        fittedMax: Double
    ) -> ([[PlotPoint]], [PlotPoint]) {
        let ySpan = max(1e-9, fittedMax - fittedMin)
        let asymptoteJump = ySpan * 1.4
        let yClipLo = fittedMin - ySpan * 0.6
        let yClipHi = fittedMax + ySpan * 0.6

        var builtSegments: [[PlotPoint]] = []
        var currentSegment: [PlotPoint] = []
        var flatFinite: [PlotPoint] = []
        flatFinite.reserveCapacity(rawSamples.count)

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

        return (builtSegments, flatFinite)
    }

    private static func computeRobustYBounds(from finiteYs: [Double]) -> (Double, Double) {
        guard !finiteYs.isEmpty else {
            return (-10.0, 10.0)
        }
        let sorted = finiteYs.sorted()
        let loIdx = max(0, Int(Double(sorted.count - 1) * 0.04))
        let hiIdx = min(sorted.count - 1, Int(Double(sorted.count - 1) * 0.96))
        var lo = sorted[loIdx]
        var hi = sorted[hiIdx]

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
            crosshair.selectedPoint = nil
            crosshair.snappedFeature = nil
            return
        }

        // Magnetic snap within 3% of visible domain width to roots / extrema / y-intercept / intersections
        let snapThreshold = max(1e-12, (xMax - xMin) * 0.03)
        var closestFeature: SnappableFeature?
        var closestFeatureDist = Double.greatestFiniteMagnitude
        for feat in visibleFeatures {
            let dist = abs(feat.x - targetX)
            if dist <= snapThreshold && dist < closestFeatureDist {
                closestFeature = feat
                closestFeatureDist = dist
            }
        }

        if let feat = closestFeature {
            if !silent, crosshair.lastSnappedFeatureID != feat.id {
                crosshair.lastSnappedFeatureID = feat.id
                crosshair.lastCrosshairIndex = nil
                haptics.selectionChanged()
            }
            crosshair.snappedFeature = feat
            crosshair.selectedPoint = PlotPoint(id: -1, x: feat.x, y: feat.y)
            return
        }

        crosshair.snappedFeature = nil
        crosshair.lastSnappedFeatureID = nil

        guard let best = Self.nearestPoint(in: allFinitePoints, to: targetX) else {
            return
        }
        if !silent, crosshair.lastCrosshairIndex != best.id {
            crosshair.lastCrosshairIndex = best.id
            haptics.scrubTick()
        }
        crosshair.selectedPoint = best
    }

    /// O(log N) binary search over `allFinitePoints` (monotonically ordered by ascending `x`).
    private static func nearestPoint(in sortedPoints: [PlotPoint], to targetX: Double) -> PlotPoint? {
        guard !sortedPoints.isEmpty else { return nil }
        if sortedPoints.count == 1 { return sortedPoints[0] }

        var lo = 0
        var hi = sortedPoints.count - 1
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if sortedPoints[mid].x < targetX {
                lo = mid + 1
            } else {
                hi = mid
            }
        }

        if lo == 0 {
            return sortedPoints[0]
        }
        let prev = sortedPoints[lo - 1]
        let curr = sortedPoints[lo]
        return abs(prev.x - targetX) <= abs(curr.x - targetX) ? prev : curr
    }

    fileprivate static func formatCompact(_ value: Double) -> String {
        if abs(value) < 1e-12 { return "0" }
        if abs(value) >= 1e5 || abs(value) < 1e-3 {
            return String(format: "%.3g", value)
        }
        return String(format: "%.4g", value)
    }

    private static func formatAxisTick(_ value: Double) -> String {
        if abs(value) < 1e-9 { return "0" }
        if abs(value.rounded() - value) < 1e-6 && abs(value) < 1e5 {
            return String(format: "%.0f", value)
        }
        return String(format: "%.3g", value)
    }
}

/// Isolated header child view that observes `InlinePlotCrosshairState` without invalidating the Chart canvas.
private struct InlinePlotHeaderView: View {
    let store: ScalkSessionStore
    let fontChoice: ScalkFontChoice
    let haptics: HapticsEngine
    let palette: ScalkPalette
    let info: PlottableFunctionInfo
    let overlayFunctionName: String?
    let crosshair: InlinePlotCrosshairState
    let isPanMode: Bool
    let isZoomedOrPanned: Bool
    let onTogglePanMode: @MainActor () -> Void
    let onReset: @MainActor () -> Void
    let onCollapse: @MainActor () -> Void

    var body: some View {
        let controlFill = palette.bgChrome.opacity(palette.isDark ? 0.85 : 0.96)
        let controlBorder = palette.isHighContrast ? palette.borderControl : palette.borderSubtle
        let selectedPoint = crosshair.selectedPoint
        let snappedFeature = crosshair.snappedFeature

        HStack(spacing: 6) {
            if let pt = selectedPoint {
                Button {
                    haptics.evalSuccess()
                    let val = InlinePlotCardView.formatCompact(pt.y)
                    let xStr = InlinePlotCardView.formatCompact(pt.x)
                    store.copyText(val, label: "Copied \(info.functionName)(\(xStr)) = \(val)")
                } label: {
                    HStack(spacing: 5) {
                        if let snapped = snappedFeature {
                            let featColor = inlinePlotFeatureColor(for: snapped.kind, palette: palette)
                            Text(snapped.kind.rawValue)
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(featColor)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    Capsule()
                                        .fill(featColor.opacity(palette.isDark ? 0.22 : 0.14))
                                )
                                .transition(.opacity.combined(with: .scale(scale: 0.9)))
                        }

                        Text("\(info.varName)=\(InlinePlotCardView.formatCompact(pt.x))  \(info.functionName)=\(InlinePlotCardView.formatCompact(pt.y))")
                            .scalkMonoFont(fontChoice, size: 11, weight: .semibold, relativeTo: .caption2)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .foregroundStyle(snappedFeature.map { inlinePlotFeatureColor(for: $0.kind, palette: palette) } ?? palette.ok)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .animation(.snappy(duration: 0.14), value: pt.x)
                .accessibilityLabel("Copy traced value \(InlinePlotCardView.formatCompact(pt.y))")
            } else {
                HStack(spacing: 6) {
                    Text("\(info.functionName)(\(info.varName))")
                        .scalkMonoFont(fontChoice, size: 12, weight: .semibold, relativeTo: .caption)
                        .foregroundStyle(palette.accent)
                        .lineLimit(1)

                    if let overlayName = overlayFunctionName {
                        Text("vs \(overlayName)")
                            .scalkMonoFont(fontChoice, size: 11, weight: .semibold, relativeTo: .caption2)
                            .foregroundStyle(palette.ok)
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 4)

            Button(action: onTogglePanMode) {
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
                Button(action: onReset) {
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

            Button(action: onCollapse) {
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
}

/// Isolated `.chartOverlay` crosshair renderer using `ChartProxy.position(for:)` so dragging
/// never re-diffs the underlying ~660 `.catmullRom` Swift Charts marks.
private struct InlinePlotCrosshairOverlayView: View {
    let proxy: ChartProxy
    let plotRect: CGRect
    let crosshair: InlinePlotCrosshairState
    let palette: ScalkPalette

    var body: some View {
        if let pt = crosshair.selectedPoint,
           let xPos = proxy.position(forX: pt.x),
           let yPos = proxy.position(forY: pt.y),
           xPos.isFinite, yPos.isFinite {
            let crosshairColor: Color = crosshair.snappedFeature.map {
                inlinePlotFeatureColor(for: $0.kind, palette: palette)
            } ?? palette.ok

            ZStack(alignment: .topLeading) {
                Path { path in
                    path.move(to: CGPoint(x: xPos, y: 0))
                    path.addLine(to: CGPoint(x: xPos, y: plotRect.height))
                }
                .stroke(
                    palette.fgMuted.opacity(palette.isDark ? 0.6 : 0.75),
                    style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                )

                Path { path in
                    path.move(to: CGPoint(x: 0, y: yPos))
                    path.addLine(to: CGPoint(x: plotRect.width, y: yPos))
                }
                .stroke(
                    palette.fgMuted.opacity(palette.isDark ? 0.4 : 0.55),
                    style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                )

                ZStack {
                    Circle()
                        .fill(crosshairColor.opacity(palette.isHighContrast ? 0.38 : 0.24))
                        .frame(width: 16, height: 16)
                    Circle()
                        .fill(palette.bgSurface)
                        .frame(width: 11, height: 11)
                    Circle()
                        .fill(crosshairColor)
                        .frame(width: 7.5, height: 7.5)
                }
                .position(x: xPos, y: yPos)
            }
            .frame(width: plotRect.width, height: plotRect.height)
            .clipped()
            .position(x: plotRect.midX, y: plotRect.midY)
            .allowsHitTesting(false)
        }
    }
}

// MARK: - Inline Data & Signal Plots (Vectors, linreg, fft, ode-table)

/// Compact inline Swift Charts card for numeric vectors (sparkline / histogram + `μ` & `±1σ`),
/// `linreg` OLS fits (scatter + trendline + `R²`), `fft` magnitude spectra, and `ode-table` trajectories.
public struct InlineDataPlotCardView: View {
    let entry: TapeEntry
    let palette: ScalkPalette
    let fontChoice: ScalkFontChoice
    let haptics: HapticsEngine

    private struct IndexedPoint: Identifiable, Sendable {
        let id: Int
        let x: Double
        let y: Double
        let secondaryText: String?
    }

    private struct HistogramBin: Identifiable, Sendable {
        let id: Int
        let lo: Double
        let hi: Double
        let mid: Double
        let count: Int
    }

    private enum VectorStyle: String, Sendable {
        case sparkline = "Line"
        case histogram = "Hist"
    }

    private enum ParsedDataPlot: Sendable {
        case vector(values: [Double], mean: Double, stdev: Double)
        case linreg(slope: Double, intercept: Double, r2: Double, r: Double?, scatter: [IndexedPoint])
        case fft(bins: [IndexedPoint])
        case odeTable(points: [IndexedPoint])
    }

    private enum CachedDataPlot: Sendable {
        case vector(
            values: [Double],
            mean: Double,
            stdev: Double,
            minVal: Double,
            maxVal: Double,
            points: [IndexedPoint],
            yLo: Double,
            yHi: Double,
            bins: [HistogramBin],
            binMaxCount: Int
        )
        case linreg(
            slope: Double,
            intercept: Double,
            r2: Double,
            r: Double?,
            scatter: [IndexedPoint],
            xMin: Double,
            xMax: Double,
            linePoints: [IndexedPoint],
            yLo: Double,
            yHi: Double,
            traceTargets: [IndexedPoint]
        )
        case fft(
            bins: [IndexedPoint],
            peakID: Int,
            maxMag: Double
        )
        case odeTable(
            points: [IndexedPoint],
            xLo: Double,
            xHi: Double,
            yLo: Double,
            yHi: Double
        )
    }

    @State private var cachedPlot: CachedDataPlot?
    @State private var vectorStyle: VectorStyle = .sparkline
    @State private var tracedIndex: Int?
    @State private var tracedPoint: IndexedPoint?
    @State private var tracedBin: HistogramBin?
    @State private var hasInteracted: Bool = false

    public init(
        entry: TapeEntry,
        palette: ScalkPalette,
        fontChoice: ScalkFontChoice,
        haptics: HapticsEngine
    ) {
        self.entry = entry
        self.palette = palette
        self.fontChoice = fontChoice
        self.haptics = haptics
        self._cachedPlot = State(initialValue: Self.buildCachedPlot(entry: entry))
    }

    /// Returns `true` for plottable numeric vectors (`[1, 2, 3, ...]`), `linreg`, `fft`, and `ode-table` rows.
    public static func canPlot(entry: TapeEntry) -> Bool {
        parse(entry: entry) != nil
    }

    private static func buildCachedPlot(entry: TapeEntry) -> CachedDataPlot? {
        guard let parsed = parse(entry: entry) else { return nil }
        switch parsed {
        case .vector(let values, let mean, let stdev):
            let minVal = values.min() ?? 0
            let maxVal = values.max() ?? 1
            let points: [IndexedPoint] = values.enumerated().map { idx, val in
                IndexedPoint(id: idx, x: Double(idx), y: val, secondaryText: nil)
            }
            let loRaw = min(minVal, mean - stdev)
            let hiRaw = max(maxVal, mean + stdev)
            let (yLo, yHi) = paddedBounds(lo: loRaw, hi: hiRaw)
            let bins = values.count >= 4 ? buildHistogramBins(values: values) : []
            let binMaxCount = max(1, bins.map(\.count).max() ?? 1)
            return .vector(
                values: values,
                mean: mean,
                stdev: stdev,
                minVal: minVal,
                maxVal: maxVal,
                points: points,
                yLo: yLo,
                yHi: yHi,
                bins: bins,
                binMaxCount: binMaxCount
            )

        case .linreg(let slope, let intercept, let r2, let r, let scatter):
            let xMin: Double
            let xMax: Double
            if let lo = scatter.map(\.x).min(), let hi = scatter.map(\.x).max(), hi > lo {
                let pad = (hi - lo) * 0.08
                xMin = lo - pad
                xMax = hi + pad
            } else {
                xMin = 0
                xMax = 10
            }
            let sampleCount = 48
            let linePoints: [IndexedPoint] = (0..<sampleCount).map { i in
                let t = Double(i) / Double(sampleCount - 1)
                let x = xMin + t * (xMax - xMin)
                return IndexedPoint(id: i, x: x, y: slope * x + intercept, secondaryText: nil)
            }
            let allYs = linePoints.map(\.y) + scatter.map(\.y)
            let (yLo, yHi) = paddedBounds(lo: allYs.min() ?? 0, hi: allYs.max() ?? 1)
            let traceTargets = scatter.isEmpty ? linePoints : scatter
            return .linreg(
                slope: slope,
                intercept: intercept,
                r2: r2,
                r: r,
                scatter: scatter,
                xMin: xMin,
                xMax: xMax,
                linePoints: linePoints,
                yLo: yLo,
                yHi: yHi,
                traceTargets: traceTargets
            )

        case .fft(let bins):
            let peakID = bins.max(by: { $0.y < $1.y })?.id ?? 0
            let maxMag = max(1e-6, bins.map(\.y).max() ?? 1)
            return .fft(bins: bins, peakID: peakID, maxMag: maxMag)

        case .odeTable(let points):
            let xs = points.map(\.x)
            let ys = points.map(\.y)
            let xLo = xs.min() ?? 0
            let xHi = max(xLo + 1e-6, xs.max() ?? 1)
            let (yLo, yHi) = paddedBounds(lo: ys.min() ?? 0, hi: ys.max() ?? 1)
            return .odeTable(points: points, xLo: xLo, xHi: xHi, yLo: yLo, yHi: yHi)
        }
    }

    public var body: some View {
        Group {
            if let data = cachedPlot {
                VStack(alignment: .leading, spacing: 8) {
                    headerView(for: data)
                    chartBody(for: data)
                    footerView(for: data)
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
            }
        }
        .onChange(of: entry) { _, newEntry in
            cachedPlot = Self.buildCachedPlot(entry: newEntry)
            tracedIndex = nil
            tracedPoint = nil
            tracedBin = nil
        }
    }

    // MARK: - Header

    @ViewBuilder
    private func headerView(for data: CachedDataPlot) -> some View {
        let controlFill = palette.bgChrome.opacity(palette.isDark ? 0.85 : 0.96)
        let controlBorder = palette.isHighContrast ? palette.borderControl : palette.borderSubtle

        HStack(spacing: 6) {
            switch data {
            case .vector(let values, let mean, let stdev, _, _, _, _, _, _, _):
                if vectorStyle == .histogram, let bin = tracedBin {
                    Text("[\(Self.formatCompact(bin.lo)), \(Self.formatCompact(bin.hi))]  n=\(bin.count)")
                        .scalkMonoFont(fontChoice, size: 11, weight: .semibold, relativeTo: .caption2)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .foregroundStyle(palette.ok)
                        .lineLimit(1)
                } else if let pt = tracedPoint {
                    Text("i=\(pt.id)  y=\(Self.formatCompact(pt.y))")
                        .scalkMonoFont(fontChoice, size: 11, weight: .semibold, relativeTo: .caption2)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .foregroundStyle(palette.ok)
                        .lineLimit(1)
                } else {
                    Text("n=\(values.count)  μ=\(Self.formatCompact(mean))  σ=\(Self.formatCompact(stdev))")
                        .scalkMonoFont(fontChoice, size: 11, weight: .semibold, relativeTo: .caption2)
                        .monospacedDigit()
                        .foregroundStyle(palette.accent)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                Spacer(minLength: 4)

                if values.count >= 4 {
                    HStack(spacing: 2) {
                        ForEach([VectorStyle.sparkline, VectorStyle.histogram], id: \.rawValue) { style in
                            let active = vectorStyle == style
                            Button {
                                haptics.selectionChanged()
                                vectorStyle = style
                                tracedPoint = nil
                                tracedBin = nil
                                tracedIndex = nil
                            } label: {
                                Text(style.rawValue)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(active ? palette.accent : palette.fgMuted)
                                    .padding(.horizontal, 8)
                                    .frame(minHeight: 24)
                                    .background(
                                        Capsule()
                                            .fill(active ? palette.accent.opacity(palette.isDark ? 0.22 : 0.14) : Color.clear)
                                    )
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(2)
                    .background(Capsule().fill(controlFill))
                    .overlay(Capsule().strokeBorder(controlBorder, lineWidth: 1))
                }

            case .linreg(let slope, let intercept, let r2, _, _, _, _, _, _, _, _):
                if let pt = tracedPoint {
                    Text("x=\(Self.formatCompact(pt.x))  ŷ=\(Self.formatCompact(pt.y))")
                        .scalkMonoFont(fontChoice, size: 11, weight: .semibold, relativeTo: .caption2)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .foregroundStyle(palette.ok)
                        .lineLimit(1)
                } else {
                    let sign = intercept >= 0 ? "+" : "−"
                    Text("y = \(Self.formatCompact(slope))x \(sign) \(Self.formatCompact(abs(intercept)))")
                        .scalkMonoFont(fontChoice, size: 11, weight: .semibold, relativeTo: .caption2)
                        .foregroundStyle(palette.accent)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }

                Spacer(minLength: 4)

                Text("R² = \(Self.formatR2(r2))")
                    .scalkMonoFont(fontChoice, size: 10.5, weight: .bold, relativeTo: .caption2)
                    .monospacedDigit()
                    .foregroundStyle(palette.ok)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(palette.ok.opacity(palette.isDark ? 0.20 : 0.14)))
                    .overlay(Capsule().strokeBorder(palette.ok.opacity(0.45), lineWidth: 1))

            case .fft(let bins, let peakID, _):
                if let pt = tracedPoint {
                    Text("k=\(pt.id)  |X|=\(Self.formatCompact(pt.y))")
                        .scalkMonoFont(fontChoice, size: 11, weight: .semibold, relativeTo: .caption2)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .foregroundStyle(palette.ok)
                        .lineLimit(1)
                } else {
                    Text("FFT · N=\(bins.count)  peak k=\(peakID)")
                        .scalkMonoFont(fontChoice, size: 11, weight: .semibold, relativeTo: .caption2)
                        .foregroundStyle(palette.accent)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)

            case .odeTable(let points, _, _, _, _):
                if let pt = tracedPoint {
                    Text("t=\(Self.formatCompact(pt.x))  y=\(Self.formatCompact(pt.y))")
                        .scalkMonoFont(fontChoice, size: 11, weight: .semibold, relativeTo: .caption2)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .foregroundStyle(palette.ok)
                        .lineLimit(1)
                } else {
                    Text("ODE Trajectory · \(points.count) pts")
                        .scalkMonoFont(fontChoice, size: 11, weight: .semibold, relativeTo: .caption2)
                        .foregroundStyle(palette.accent)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: - Chart Renderers

    @ViewBuilder
    private func chartBody(for data: CachedDataPlot) -> some View {
        switch data {
        case .vector(_, let mean, let stdev, _, _, let points, let yLo, let yHi, let bins, let binMaxCount):
            if vectorStyle == .histogram && !bins.isEmpty {
                histogramChart(bins: bins, maxCount: binMaxCount, mean: mean, stdev: stdev)
            } else {
                vectorSparklineChart(points: points, yLo: yLo, yHi: yHi, mean: mean, stdev: stdev)
            }
        case .linreg(_, _, _, _, let scatter, let xMin, let xMax, let linePoints, let yLo, let yHi, let traceTargets):
            linregChart(
                scatter: scatter,
                xMin: xMin,
                xMax: xMax,
                linePoints: linePoints,
                yLo: yLo,
                yHi: yHi,
                traceTargets: traceTargets
            )
        case .fft(let bins, _, let maxMag):
            fftSpectrumChart(bins: bins, maxMag: maxMag)
        case .odeTable(let points, let xLo, let xHi, let yLo, let yHi):
            odeTrajectoryChart(points: points, xLo: xLo, xHi: xHi, yLo: yLo, yHi: yHi)
        }
    }

    private func vectorSparklineChart(
        points: [IndexedPoint],
        yLo: Double,
        yHi: Double,
        mean: Double,
        stdev: Double
    ) -> some View {
        let baselineY = min(max(yLo, mean), yHi)

        return Chart {
            // μ & ±1σ dashed guides
            RuleMark(y: .value("Mean", mean))
                .foregroundStyle(palette.ok.opacity(palette.isHighContrast ? 0.95 : 0.8))
                .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [4, 3]))

            if stdev > 1e-12 {
                RuleMark(y: .value("+1σ", mean + stdev))
                    .foregroundStyle(palette.warn.opacity(palette.isHighContrast ? 0.85 : 0.55))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))

                RuleMark(y: .value("-1σ", mean - stdev))
                    .foregroundStyle(palette.warn.opacity(palette.isHighContrast ? 0.85 : 0.55))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
            }

            if !palette.isHighContrast {
                ForEach(points) { pt in
                    AreaMark(
                        x: .value("Index", pt.x),
                        yStart: .value("Base", baselineY),
                        yEnd: .value("Value", pt.y)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [palette.accent.opacity(0.14), Color.clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.catmullRom)
                }
            }

            ForEach(points) { pt in
                LineMark(
                    x: .value("Index", pt.x),
                    y: .value("Value", pt.y)
                )
                .foregroundStyle(palette.accent)
                .lineStyle(StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round))
                .interpolationMethod(.catmullRom)

                if points.count <= 24 {
                    PointMark(
                        x: .value("Index", pt.x),
                        y: .value("Value", pt.y)
                    )
                    .foregroundStyle(palette.accent)
                    .symbolSize(24)
                }
            }

            if let pt = tracedPoint {
                crosshairMarks(x: pt.x, y: pt.y)
            }
        }
        .chartYScale(domain: yLo...yHi)
        .modifier(DataChartChromeModifier(palette: palette))
        .chartOverlay { proxy in
            dragTraceOverlay(proxy: proxy, points: points)
        }
        .frame(height: 146)
        .clipped()
    }

    private func histogramChart(
        bins: [HistogramBin],
        maxCount: Int,
        mean: Double,
        stdev: Double
    ) -> some View {
        let xLo = bins.first?.lo ?? 0
        let xHi = bins.last?.hi ?? 1

        return Chart {
            ForEach(bins) { bin in
                let isSelected = tracedBin?.id == bin.id
                let inset = (bin.hi - bin.lo) * 0.06
                RectangleMark(
                    xStart: .value("Lo", bin.lo + inset),
                    xEnd: .value("Hi", bin.hi - inset),
                    yStart: .value("Zero", 0.0),
                    yEnd: .value("Count", Double(bin.count))
                )
                .foregroundStyle(
                    isSelected
                        ? palette.ok.opacity(0.88)
                        : palette.accent.opacity(palette.isHighContrast ? 0.9 : 0.68)
                )
                .cornerRadius(4)
            }

            if mean >= xLo && mean <= xHi {
                RuleMark(x: .value("Mean", mean))
                    .foregroundStyle(palette.ok)
                    .lineStyle(StrokeStyle(lineWidth: 1.4, dash: [4, 3]))
            }
            if stdev > 1e-12 {
                if mean - stdev >= xLo && mean - stdev <= xHi {
                    RuleMark(x: .value("-1σ", mean - stdev))
                        .foregroundStyle(palette.warn.opacity(0.75))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                }
                if mean + stdev >= xLo && mean + stdev <= xHi {
                    RuleMark(x: .value("+1σ", mean + stdev))
                        .foregroundStyle(palette.warn.opacity(0.75))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                }
            }
        }
        .chartXScale(domain: xLo...max(xLo + 1e-6, xHi))
        .chartYScale(domain: 0...Double(maxCount) * 1.18)
        .modifier(DataChartChromeModifier(palette: palette))
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle()
                    .fill(Color.clear)
                    .contentShape(Rectangle())
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                markInteracted()
                                guard let plotFrame = proxy.plotFrame else { return }
                                let frame = geo[plotFrame]
                                let localX = min(max(0, value.location.x - frame.origin.x), frame.width)
                                guard let targetX: Double = proxy.value(atX: localX) else { return }
                                if let match = bins.min(by: { abs($0.mid - targetX) < abs($1.mid - targetX) }) {
                                    if tracedBin?.id != match.id {
                                        tracedBin = match
                                        haptics.scrubTick()
                                    }
                                }
                            }
                    )
            }
        }
        .frame(height: 146)
        .clipped()
    }

    private func linregChart(
        scatter: [IndexedPoint],
        xMin: Double,
        xMax: Double,
        linePoints: [IndexedPoint],
        yLo: Double,
        yHi: Double,
        traceTargets: [IndexedPoint]
    ) -> some View {
        return Chart {
            ForEach(linePoints) { pt in
                LineMark(
                    x: .value("x", pt.x),
                    y: .value("y", pt.y)
                )
                .foregroundStyle(palette.accent)
                .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round))
            }

            ForEach(scatter) { pt in
                PointMark(
                    x: .value("x", pt.x),
                    y: .value("y", pt.y)
                )
                .foregroundStyle(palette.bgSurface)
                .symbolSize(60)

                PointMark(
                    x: .value("x", pt.x),
                    y: .value("y", pt.y)
                )
                .foregroundStyle(palette.ok)
                .symbolSize(34)
            }

            if let pt = tracedPoint {
                crosshairMarks(x: pt.x, y: pt.y)
            }
        }
        .chartXScale(domain: xMin...xMax)
        .chartYScale(domain: yLo...yHi)
        .modifier(DataChartChromeModifier(palette: palette))
        .chartOverlay { proxy in
            dragTraceOverlay(proxy: proxy, points: traceTargets)
        }
        .frame(height: 146)
        .clipped()
    }

    private func fftSpectrumChart(bins: [IndexedPoint], maxMag: Double) -> some View {
        return Chart {
            ForEach(bins) { bin in
                let isSelected = tracedPoint?.id == bin.id
                BarMark(
                    x: .value("Bin", bin.x),
                    y: .value("|X|", bin.y),
                    width: bins.count <= 24 ? .ratio(0.55) : .automatic
                )
                .foregroundStyle(
                    isSelected
                        ? palette.ok
                        : palette.accent.opacity(palette.isHighContrast ? 0.95 : 0.78)
                )
                .cornerRadius(3)
            }

            if let pt = tracedPoint {
                crosshairMarks(x: Double(pt.id), y: pt.y)
            }
        }
        .chartYScale(domain: 0...(maxMag * 1.15))
        .modifier(DataChartChromeModifier(palette: palette))
        .chartOverlay { proxy in
            dragTraceOverlay(proxy: proxy, points: bins)
        }
        .frame(height: 146)
        .clipped()
    }

    private func odeTrajectoryChart(
        points: [IndexedPoint],
        xLo: Double,
        xHi: Double,
        yLo: Double,
        yHi: Double
    ) -> some View {
        let baselineY = min(max(0.0, yLo), yHi)

        return Chart {
            if yLo <= 0 && yHi >= 0 {
                RuleMark(y: .value("Zero", 0.0))
                    .foregroundStyle(palette.borderControl.opacity(0.55))
                    .lineStyle(StrokeStyle(lineWidth: 1))
            }

            if !palette.isHighContrast {
                ForEach(points) { pt in
                    AreaMark(
                        x: .value("t", pt.x),
                        yStart: .value("Base", baselineY),
                        yEnd: .value("y", pt.y)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [palette.accent.opacity(0.14), Color.clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.catmullRom)
                }
            }

            ForEach(points) { pt in
                LineMark(
                    x: .value("t", pt.x),
                    y: .value("y", pt.y)
                )
                .foregroundStyle(palette.accent)
                .lineStyle(StrokeStyle(lineWidth: 2.1, lineCap: .round, lineJoin: .round))
                .interpolationMethod(.catmullRom)

                if points.count <= 32 {
                    PointMark(
                        x: .value("t", pt.x),
                        y: .value("y", pt.y)
                    )
                    .foregroundStyle(palette.accent)
                    .symbolSize(22)
                }
            }

            if let pt = tracedPoint {
                crosshairMarks(x: pt.x, y: pt.y)
            }
        }
        .chartXScale(domain: xLo...xHi)
        .chartYScale(domain: yLo...yHi)
        .modifier(DataChartChromeModifier(palette: palette))
        .chartOverlay { proxy in
            dragTraceOverlay(proxy: proxy, points: points)
        }
        .frame(height: 146)
        .clipped()
    }

    @ChartContentBuilder
    private func crosshairMarks(x: Double, y: Double) -> some ChartContent {
        RuleMark(x: .value("Trace X", x))
            .foregroundStyle(palette.fgMuted.opacity(0.65))
            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))

        PointMark(x: .value("Trace X", x), y: .value("Trace Y", y))
            .foregroundStyle(palette.ok.opacity(0.24))
            .symbolSize(196)

        PointMark(x: .value("Trace X", x), y: .value("Trace Y", y))
            .foregroundStyle(palette.bgSurface)
            .symbolSize(88)

        PointMark(x: .value("Trace X", x), y: .value("Trace Y", y))
            .foregroundStyle(palette.ok)
            .symbolSize(44)
    }

    private func dragTraceOverlay(proxy: ChartProxy, points: [IndexedPoint]) -> some View {
        GeometryReader { geo in
            Rectangle()
                .fill(Color.clear)
                .contentShape(Rectangle())
                .highPriorityGesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            markInteracted()
                            guard !points.isEmpty, let plotFrame = proxy.plotFrame else { return }
                            let frame = geo[plotFrame]
                            let localX = min(max(0, value.location.x - frame.origin.x), frame.width)
                            let targetX: Double
                            if let val: Double = proxy.value(atX: localX) {
                                targetX = val
                            } else if let idxVal: Int = proxy.value(atX: localX) {
                                targetX = Double(idxVal)
                            } else {
                                return
                            }
                            if let best = points.min(by: { abs($0.x - targetX) < abs($1.x - targetX) }) {
                                if tracedIndex != best.id {
                                    tracedIndex = best.id
                                    tracedPoint = best
                                    haptics.scrubTick()
                                }
                            }
                        }
                )
        }
    }

    // MARK: - Footer

    private func footerView(for data: CachedDataPlot) -> some View {
        HStack {
            switch data {
            case .vector(_, _, _, let minVal, let maxVal, _, _, _, _, _):
                Text("min \(Self.formatCompact(minVal)) · max \(Self.formatCompact(maxVal))")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(palette.fgMuted)
            case .linreg(_, _, _, let r, let scatter, _, _, _, _, _, _):
                let rText = r.map { "r = \(Self.formatR2($0))" } ?? "OLS fit"
                Text(scatter.isEmpty ? rText : "\(scatter.count) pts · \(rText)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(palette.fgMuted)
            case .fft(_, _, let maxMag):
                Text("max |X| = \(Self.formatCompact(maxMag))")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(palette.fgMuted)
            case .odeTable(let points, _, _, _, _):
                let t0 = points.first?.x ?? 0
                let t1 = points.last?.x ?? 0
                Text("t ∈ [\(Self.formatCompact(t0)), \(Self.formatCompact(t1))]")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(palette.fgMuted)
            }

            Spacer(minLength: 4)

            if !hasInteracted {
                Text("Drag to inspect")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(palette.fgMuted.opacity(palette.isHighContrast ? 1.0 : 0.85))
                    .transition(.opacity)
            }
        }
    }

    private func markInteracted() {
        guard !hasInteracted else { return }
        withAnimation(.easeOut(duration: 0.22)) {
            hasInteracted = true
        }
    }

    // MARK: - Safe Zero-Crash Data Parsers

    private static func parse(entry: TapeEntry) -> ParsedDataPlot? {
        guard !entry.isComment, let res = entry.result, res.ok else { return nil }

        let exprLower = entry.expression.lowercased()
        let rawText = (res.copyAscii.isEmpty ? res.primary : res.copyAscii)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawText.isEmpty else { return nil }

        // 1. `linreg` output: `((slope m) (intercept b) (r2 r2) (r r))`
        if let linreg = parseLinreg(rawText: rawText, expression: entry.expression) {
            return linreg
        }

        // 2. `ode-table` or nested `[[t0 y0] [t1 y1] ...]` trajectory pairs
        let isOdeExpr = exprLower.contains("ode-table")
        if isOdeExpr || (res.typeName.lowercased() == "vector" && rawText.hasPrefix("[[")) {
            if let pairs = parsePairTable(rawText), pairs.count >= 2 {
                return .odeTable(points: pairs)
            }
        }

        // 3. `fft` / `ifft` or complex vector `[re+imi ...]`
        let isFFTExpr = exprLower.contains("fft")
        if rawText.hasPrefix("["), rawText.hasSuffix("]"), !rawText.hasPrefix("[[") {
            let tokens = splitFlatBracketTokens(rawText)
            guard tokens.count >= 2, tokens.count <= 512 else { return nil }

            let hasImaginary = tokens.contains(where: { $0.contains("i") || $0.contains("I") })
            if isFFTExpr || hasImaginary {
                var bins: [IndexedPoint] = []
                bins.reserveCapacity(tokens.count)
                var allParsed = true
                for (idx, tok) in tokens.enumerated() {
                    guard let c = parseComplexToken(tok) else {
                        allParsed = false
                        break
                    }
                    let mag = hypot(c.re, c.im)
                    guard mag.isFinite else {
                        allParsed = false
                        break
                    }
                    bins.append(IndexedPoint(id: idx, x: Double(idx), y: mag, secondaryText: tok))
                }
                if allParsed && bins.count >= 2 {
                    return .fft(bins: bins)
                }
            }

            // 4. Real numeric vector `[1 2 3 ...]` or `[1, 2, 3, ...]`
            var reals: [Double] = []
            reals.reserveCapacity(tokens.count)
            for tok in tokens {
                guard let v = parseRealToken(tok), v.isFinite else {
                    return nil
                }
                reals.append(v)
            }
            guard reals.count >= 2 else { return nil }
            let mean = reals.reduce(0, +) / Double(reals.count)
            let sumSq = reals.reduce(0.0) { acc, v in
                let d = v - mean
                return acc + d * d
            }
            let stdev = reals.count > 1 ? sqrt(sumSq / Double(reals.count - 1)) : 0.0
            return .vector(values: reals, mean: mean, stdev: stdev)
        }

        return nil
    }

    private static func parseLinreg(rawText: String, expression: String) -> ParsedDataPlot? {
        guard rawText.contains("slope"), rawText.contains("intercept") else { return nil }
        guard let slope = extractAssocNumber(key: "slope", from: rawText),
              let intercept = extractAssocNumber(key: "intercept", from: rawText)
        else { return nil }

        let r = extractAssocNumber(key: "r", from: rawText)
        let r2 = extractAssocNumber(key: "r2", from: rawText) ?? (r.map { $0 * $0 } ?? 1.0)
        guard slope.isFinite, intercept.isFinite, r2.isFinite else { return nil }

        // Opportunistically extract inline scatter vectors e.g. `(linreg [1 2 3] [2.1 3.9 6.2])`
        let inlineVectors = extractInlineNumericVectors(from: expression)
        var scatter: [IndexedPoint] = []
        if inlineVectors.count >= 2 {
            let xs = inlineVectors[0]
            let ys = inlineVectors[1]
            if xs.count == ys.count && xs.count >= 2 {
                scatter = zip(xs, ys).enumerated().map { idx, pair in
                    IndexedPoint(id: idx, x: pair.0, y: pair.1, secondaryText: nil)
                }
            }
        }
        return .linreg(slope: slope, intercept: intercept, r2: r2, r: r, scatter: scatter)
    }

    private static func extractAssocNumber(key: String, from raw: String) -> Double? {
        let needle = "(\(key) "
        guard let range = raw.range(of: needle) else { return nil }
        let after = raw[range.upperBound...]
        guard let closeIdx = after.firstIndex(of: ")") else { return nil }
        let valToken = String(after[..<closeIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
        return parseRealToken(valToken)
    }

    private static func extractInlineNumericVectors(from expr: String) -> [[Double]] {
        var result: [[Double]] = []
        var current = ""
        var depth = 0
        for ch in expr {
            if ch == "[" {
                if depth == 0 {
                    current = "["
                } else {
                    current.append(ch)
                }
                depth += 1
            } else if ch == "]" {
                if depth > 0 {
                    depth -= 1
                    current.append(ch)
                    if depth == 0 {
                        let tokens = splitFlatBracketTokens(current)
                        let reals = tokens.compactMap(parseRealToken)
                        if reals.count == tokens.count && reals.count >= 2 {
                            result.append(reals)
                        }
                        current = ""
                    }
                }
            } else if depth > 0 {
                current.append(ch)
            }
        }
        return result
    }

    private static func parsePairTable(_ raw: String) -> [IndexedPoint]? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("["), trimmed.hasSuffix("]") else { return nil }
        trimmed.removeFirst()
        trimmed.removeLast()

        var points: [IndexedPoint] = []
        var inside = false
        var current = ""
        for ch in trimmed {
            if ch == "[" {
                inside = true
                current = ""
            } else if ch == "]" {
                if inside {
                    let parts = current
                        .replacingOccurrences(of: ",", with: " ")
                        .split(whereSeparator: { $0.isWhitespace })
                        .map(String.init)
                    guard parts.count == 2,
                          let t = parseRealToken(parts[0]), t.isFinite,
                          let y = parseRealToken(parts[1]), y.isFinite
                    else { return nil }
                    points.append(IndexedPoint(id: points.count, x: t, y: y, secondaryText: nil))
                    inside = false
                    if points.count > 512 { break }
                }
            } else if inside {
                current.append(ch)
            }
        }
        return points.count >= 2 ? points : nil
    }

    private static func splitFlatBracketTokens(_ raw: String) -> [String] {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.hasPrefix("["), s.hasSuffix("]") else { return [] }
        s.removeFirst()
        s.removeLast()
        if s.contains("[") || s.contains("]") || s.contains("\"") {
            return []
        }
        return s
            .replacingOccurrences(of: ",", with: " ")
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
    }

    private static func parseRealToken(_ raw: String) -> Double? {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "−", with: "-")
        guard !cleaned.isEmpty else { return nil }
        if let direct = Double(cleaned), direct.isFinite {
            return direct
        }
        // Exact rational `a/b`
        if let slash = cleaned.firstIndex(of: "/"),
           cleaned.firstIndex(of: "/") == cleaned.lastIndex(of: "/") {
            let numStr = String(cleaned[..<slash])
            let denStr = String(cleaned[cleaned.index(after: slash)...])
            if let num = Double(numStr), let den = Double(denStr), den != 0 {
                let ratio = num / den
                return ratio.isFinite ? ratio : nil
            }
        }
        return nil
    }

    private static func parseComplexToken(_ raw: String) -> (re: Double, im: Double)? {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: "I", with: "i")
        guard !cleaned.isEmpty else { return nil }

        if let real = parseRealToken(cleaned) {
            return (re: real, im: 0.0)
        }
        guard cleaned.hasSuffix("i") else { return nil }
        let body = String(cleaned.dropLast())

        if body.isEmpty || body == "+" { return (re: 0.0, im: 1.0) }
        if body == "-" { return (re: 0.0, im: -1.0) }

        // Find last binary `+` or `-` not at index 0 and not immediately after `e`/`E`
        let chars = Array(body)
        var splitIdx: Int?
        for i in stride(from: chars.count - 1, through: 1, by: -1) {
            let c = chars[i]
            if c == "+" || c == "-" {
                let prev = chars[i - 1]
                if prev != "e" && prev != "E" {
                    splitIdx = i
                    break
                }
            }
        }

        if let splitIdx {
            let rePart = String(chars[0..<splitIdx])
            let imPart = String(chars[splitIdx..<chars.count])
            guard let re = parseRealToken(rePart) else { return nil }
            let im: Double
            if imPart == "+" {
                im = 1.0
            } else if imPart == "-" {
                im = -1.0
            } else if let parsedIm = parseRealToken(imPart) {
                im = parsedIm
            } else {
                return nil
            }
            return (re: re, im: im)
        } else {
            // Pure imaginary like `3.5i` or `-2/3i`
            guard let im = parseRealToken(body) else { return nil }
            return (re: 0.0, im: im)
        }
    }

    private static func buildHistogramBins(values: [Double]) -> [HistogramBin] {
        guard let lo = values.min(), let hi = values.max(), !values.isEmpty else { return [] }
        let n = values.count
        let binCount = min(max(4, Int(ceil(log2(Double(n)) + 1.0))), 12)
        let span = max(1e-6, hi - lo)
        let step = span / Double(binCount)
        var counts = [Int](repeating: 0, count: binCount)

        for v in values {
            var idx = Int((v - lo) / step)
            if idx < 0 { idx = 0 }
            if idx >= binCount { idx = binCount - 1 }
            counts[idx] += 1
        }

        return (0..<binCount).map { i in
            let bLo = lo + Double(i) * step
            let bHi = lo + Double(i + 1) * step
            return HistogramBin(id: i, lo: bLo, hi: bHi, mid: (bLo + bHi) * 0.5, count: counts[i])
        }
    }

    private static func paddedBounds(lo: Double, hi: Double) -> (Double, Double) {
        if abs(hi - lo) < 1e-9 {
            let pad = max(1.0, abs(lo) * 0.2)
            return (lo - pad, hi + pad)
        }
        let pad = (hi - lo) * 0.14
        return (lo - pad, hi + pad)
    }

    private static func formatCompact(_ value: Double) -> String {
        if abs(value) < 1e-12 { return "0" }
        if abs(value) >= 1e5 || abs(value) < 1e-3 {
            return String(format: "%.3g", value)
        }
        return String(format: "%.4g", value)
    }

    private static func formatR2(_ value: Double) -> String {
        String(format: "%.4f", value)
    }
}

private struct DataChartChromeModifier: ViewModifier {
    let palette: ScalkPalette

    func body(content: Content) -> some View {
        let gridOpacity: Double = palette.isHighContrast ? 0.85 : (palette.isDark ? 0.55 : 0.78)
        let plotFill: Color = palette.isDark ? palette.bgCanvas.opacity(0.65) : palette.bgChrome.opacity(0.55)

        content
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        .foregroundStyle(palette.borderSubtle.opacity(gridOpacity))
                    AxisValueLabel {
                        if let d = value.as(Double.self) {
                            Text(Self.tick(d))
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(palette.fgMuted)
                        } else if let i = value.as(Int.self) {
                            Text("\(i)")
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
                            Text(Self.tick(d))
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(palette.fgMuted)
                        } else if let i = value.as(Int.self) {
                            Text("\(i)")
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
    }

    private static func tick(_ value: Double) -> String {
        if abs(value) < 1e-9 { return "0" }
        if abs(value.rounded() - value) < 1e-6 && abs(value) < 1e5 {
            return String(format: "%.0f", value)
        }
        return String(format: "%.3g", value)
    }
}
