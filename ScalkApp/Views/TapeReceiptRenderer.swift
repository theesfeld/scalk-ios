// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

import CoreGraphics
import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Receipt Format, Scope, Appearance & Payload

/// Export format options for the themed visual tape receipt card.
public enum TapeReceiptExportFormat: String, CaseIterable, Identifiable, Sendable {
    case png
    case pdf

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .png: "PNG (3×)"
        case .pdf: "Vector PDF"
        }
    }

    public func displayName(forPNGScale scale: CGFloat) -> String {
        switch self {
        case .png:
            if abs(scale - 3.0) < 0.05 { return "PNG (3×)" }
            if abs(scale - 2.0) < 0.05 { return "PNG (2×)" }
            return String(format: "PNG (%.1f×)", scale)
        case .pdf:
            return "Vector PDF"
        }
    }
}

/// Scope toggle when a notebook contains section dividers (`; ---`, `;; ---`, `# ---`, `// ---`).
public enum TapeReceiptScope: String, CaseIterable, Identifiable, Sendable {
    case section
    case fullTape

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .section: "This Section"
        case .fullTape: "Full Tape"
        }
    }
}

/// Visual paper style toggle for exported receipt cards.
public enum TapeReceiptAppearance: String, CaseIterable, Identifiable, Sendable {
    case theme
    case lightPaper

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .theme: "Theme"
        case .lightPaper: "Light Paper"
        }
    }
}

/// Immutable snapshot rendered into a themed visual tape receipt card (PNG or vector PDF).
public struct TapeReceiptPayload: Identifiable, Sendable {
    public let id: UUID
    public let title: String
    public let generatedAt: Date
    public let entries: [TapeEntry]
    public let sectionTitle: String?
    public let sectionEntries: [TapeEntry]?
    public let defaultToSection: Bool
    public let palette: ScalkPalette
    public let fontChoice: ScalkFontChoice
    public let thousandsSeparator: ScalkThousandsSeparator

    public init(
        id: UUID = UUID(),
        title: String,
        generatedAt: Date = Date(),
        entries: [TapeEntry],
        sectionTitle: String? = nil,
        sectionEntries: [TapeEntry]? = nil,
        defaultToSection: Bool = false,
        palette: ScalkPalette,
        fontChoice: ScalkFontChoice,
        thousandsSeparator: ScalkThousandsSeparator
    ) {
        self.id = id
        self.title = title
        self.generatedAt = generatedAt
        self.entries = entries
        self.sectionTitle = sectionTitle
        self.sectionEntries = sectionEntries
        self.defaultToSection = defaultToSection
        self.palette = palette
        self.fontChoice = fontChoice
        self.thousandsSeparator = thousandsSeparator
    }

    /// True when the notebook has section dividers and a distinct section slice is available.
    public var hasSectionOption: Bool {
        guard let slice = sectionEntries, !slice.isEmpty else { return false }
        return slice.count != entries.count || slice.map(\.id) != entries.map(\.id)
    }

    /// Returns a resolved single-view payload for the selected scope and paper appearance.
    public func resolved(
        scope: TapeReceiptScope,
        appearance: TapeReceiptAppearance,
        increasedContrast: Bool
    ) -> TapeReceiptPayload {
        let useSection = (scope == .section) && hasSectionOption
        let chosenEntries = useSection ? (sectionEntries ?? entries) : entries
        let chosenTitle = useSection ? (sectionTitle ?? title) : title

        let chosenPalette: ScalkPalette
        switch appearance {
        case .theme:
            chosenPalette = palette
        case .lightPaper:
            chosenPalette = (palette.isHighContrast || increasedContrast)
                ? .highContrastLight
                : .daylightLight
        }

        return TapeReceiptPayload(
            id: id,
            title: chosenTitle,
            generatedAt: generatedAt,
            entries: chosenEntries,
            sectionTitle: nil,
            sectionEntries: nil,
            defaultToSection: false,
            palette: chosenPalette,
            fontChoice: fontChoice,
            thousandsSeparator: thousandsSeparator
        )
    }
}

// MARK: - Renderer (Adaptive PNG + Vector PDF via SwiftUI ImageRenderer)

@MainActor
public enum TapeReceiptRenderer {
    public static let cardWidth: CGFloat = 390

    /// Caps PNG render scale on tall tapes to prevent memory spikes / Jetsam kills.
    public nonisolated static func recommendedPNGScale(forEntryCount count: Int) -> CGFloat {
        if count > 80 { return 1.5 }
        if count > 35 { return 2.0 }
        return 3.0
    }

    /// Parses a section divider comment line (`; ---`, `;; ---`, `# ---`, or `// ---` with optional title),
    /// returning the trimmed section title (empty string for a bare hairline), or `nil` for normal comments.
    public nonisolated static func sectionDividerTitle(for expression: String) -> String? {
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        let afterMarker: Substring
        if trimmed.hasPrefix(";") {
            afterMarker = trimmed.drop(while: { $0 == ";" })
        } else if trimmed.hasPrefix("#") {
            afterMarker = trimmed.drop(while: { $0 == "#" })
        } else if trimmed.hasPrefix("//") {
            afterMarker = trimmed.dropFirst(2)
        } else {
            return nil
        }

        let afterSpace = afterMarker.trimmingCharacters(in: .whitespaces)
        guard afterSpace.hasPrefix("---") else { return nil }
        var title = String(afterSpace.drop(while: { $0 == "-" })).trimmingCharacters(in: .whitespaces)
        while title.hasSuffix("-") {
            title = String(title.dropLast()).trimmingCharacters(in: .whitespaces)
        }
        return title
    }

    #if canImport(UIKit)
    /// Renders the tape receipt card to a retina `UIImage`, automatically capping scale on tall tapes.
    public static func renderPNGImage(
        payload: TapeReceiptPayload,
        scale: CGFloat? = nil
    ) -> UIImage? {
        let effectiveScale = scale ?? recommendedPNGScale(forEntryCount: payload.entries.count)
        let view = TapeReceiptCardView(payload: payload)
        let renderer = ImageRenderer(content: view)
        renderer.scale = effectiveScale
        renderer.proposedSize = ProposedViewSize(width: cardWidth, height: nil)
        return renderer.uiImage
    }

    /// Renders the tape receipt card to a temporary `.png` file URL suitable for `ShareLink`.
    public static func writePNGTempURL(
        payload: TapeReceiptPayload,
        scale: CGFloat? = nil
    ) -> URL? {
        guard let image = renderPNGImage(payload: payload, scale: scale),
              let data = image.pngData()
        else {
            return nil
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(sanitizedFilename(base: payload.title, ext: "png"))
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
    #endif

    /// Renders the tape receipt card to a crisp vector `.pdf` file URL suitable for `ShareLink`.
    public static func writePDFTempURL(payload: TapeReceiptPayload) -> URL? {
        let view = TapeReceiptCardView(payload: payload)
        let renderer = ImageRenderer(content: view)
        renderer.proposedSize = ProposedViewSize(width: cardWidth, height: nil)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(sanitizedFilename(base: payload.title, ext: "pdf"))

        var didWrite = false
        renderer.render { size, renderInContext in
            guard size.width > 0, size.height > 0 else { return }
            var mediaBox = CGRect(origin: .zero, size: size)
            guard let pdfContext = CGContext(url as CFURL, mediaBox: &mediaBox, nil) else {
                return
            }
            pdfContext.beginPDFPage(nil)
            renderInContext(pdfContext)
            pdfContext.endPDFPage()
            pdfContext.closePDF()
            didWrite = true
        }
        return didWrite ? url : nil
    }

    private static func sanitizedFilename(base: String, ext: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = base
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "-")
            .unicodeScalars
            .filter { allowed.contains($0) }
        let stem = String(String.UnicodeScalarView(cleaned)).prefix(40)
        let resolvedStem = stem.isEmpty ? "tape" : String(stem).lowercased()
        let stamp = Int(Date().timeIntervalSince1970)
        return "scalk-\(resolvedStem)-\(stamp).\(ext)"
    }
}

// MARK: - Rendered Visual Receipt Card View

public struct TapeReceiptCardView: View {
    let payload: TapeReceiptPayload

    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    public init(payload: TapeReceiptPayload) {
        self.payload = payload
    }

    private var palette: ScalkPalette { payload.palette }
    private var fontChoice: ScalkFontChoice { payload.fontChoice }

    private var isHighContrastActive: Bool {
        palette.isHighContrast || colorSchemeContrast == .increased
    }

    private var dateLabel: String {
        payload.generatedAt.formatted(date: .abbreviated, time: .shortened)
    }

    private var calculationCount: Int {
        payload.entries.filter { !$0.isComment }.count
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            receiptHeader
            dashedDivider

            if payload.entries.isEmpty {
                Text("; empty tape")
                    .font(ScalkFonts.font(choice: fontChoice, size: 13, italic: true))
                    .foregroundStyle(palette.tokComment)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    let latestValidID = payload.entries.last(where: { !$0.isComment && $0.result?.ok == true })?.id
                    ForEach(payload.entries) { entry in
                        receiptRow(entry: entry, isLatestValid: entry.id == latestValidID)
                    }
                }
            }

            dashedDivider
            receiptFooter
        }
        .padding(20)
        .frame(width: TapeReceiptRenderer.cardWidth, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(palette.bgCanvas)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(
                    isHighContrastActive ? palette.borderControl : palette.borderSubtle.opacity(0.85),
                    lineWidth: isHighContrastActive ? 1.8 : 1
                )
        )
    }

    private var receiptHeader: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            HStack(spacing: 5) {
                Text(ScalkBranding.glyph)
                    .font(ScalkFonts.font(choice: fontChoice, size: 18, weight: .bold))
                    .foregroundStyle(palette.accent)
                Text(ScalkBranding.appName)
                    .font(ScalkFonts.font(choice: fontChoice, size: 16, weight: .bold))
                    .foregroundStyle(palette.fgPrimary)
            }

            if !payload.title.isEmpty {
                Text("· \(payload.title)")
                    .font(ScalkFonts.font(choice: fontChoice, size: 12, weight: .semibold))
                    .foregroundStyle(palette.fgMuted)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Text(dateLabel)
                .font(ScalkFonts.font(choice: fontChoice, size: 10.5, weight: .medium))
                .foregroundStyle(palette.fgMuted.opacity(0.85))
                .lineLimit(1)
        }
    }

    private var dashedDivider: some View {
        Rectangle()
            .fill(Color.clear)
            .frame(height: 1)
            .overlay(
                GeometryReader { geo in
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: 0.5))
                        path.addLine(to: CGPoint(x: geo.size.width, y: 0.5))
                    }
                    .stroke(
                        isHighContrastActive ? palette.borderControl : palette.borderSubtle.opacity(0.9),
                        style: StrokeStyle(lineWidth: isHighContrastActive ? 1.4 : 1, dash: [4, 3])
                    )
                }
            )
    }

    @ViewBuilder
    private func receiptRow(entry: TapeEntry, isLatestValid: Bool) -> some View {
        if entry.isComment {
            if let dividerTitle = TapeReceiptRenderer.sectionDividerTitle(for: entry.expression) {
                HStack(spacing: 8) {
                    Rectangle()
                        .fill(isHighContrastActive ? palette.borderControl : palette.borderSubtle.opacity(0.8))
                        .frame(height: isHighContrastActive ? 1.4 : 1)
                    if !dividerTitle.isEmpty {
                        Text(dividerTitle)
                            .font(ScalkFonts.font(choice: fontChoice, size: 11, weight: .semibold))
                            .foregroundStyle(palette.fgMuted)
                            .lineLimit(1)
                        Rectangle()
                            .fill(isHighContrastActive ? palette.borderControl : palette.borderSubtle.opacity(0.8))
                            .frame(height: isHighContrastActive ? 1.4 : 1)
                    }
                }
                .padding(.vertical, 4)
            } else {
                Text(entry.expression)
                    .font(ScalkFonts.font(choice: fontChoice, size: 12.5, italic: true))
                    .foregroundStyle(palette.tokComment)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 2)
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(
                        ScalkSyntaxHighlighter.highlight(
                            entry.expression,
                            palette: palette,
                            fontChoice: fontChoice,
                            fontSize: 13
                        )
                    )
                    .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 6)

                    if let res = entry.result {
                        if res.ok {
                            let formatted = ScalkNumberDisplayFormatter.format(
                                res.primary,
                                style: payload.thousandsSeparator
                            )
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                Text("; =>")
                                    .font(ScalkFonts.font(choice: fontChoice, size: 11, weight: .regular))
                                    .foregroundStyle(palette.fgMuted.opacity(0.6))
                                Text(formatted)
                                    .font(
                                        ScalkFonts.font(
                                            choice: fontChoice,
                                            size: isLatestValid ? 15 : 13.5,
                                            weight: .bold
                                        )
                                    )
                                    .foregroundStyle(palette.ok)
                                    .multilineTextAlignment(.trailing)
                            }
                        } else {
                            Text("; ! \(res.error ?? "Error")")
                                .font(ScalkFonts.font(choice: fontChoice, size: 11.5, weight: .medium))
                                .foregroundStyle(palette.err)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                }

                if let res = entry.result, res.ok, let sec = res.secondary, !sec.isEmpty {
                    let formattedSec = ScalkNumberDisplayFormatter.format(
                        sec,
                        style: payload.thousandsSeparator
                    )
                    HStack {
                        Spacer(minLength: 0)
                        Text(formattedSec)
                            .font(ScalkFonts.font(choice: fontChoice, size: 10.5, weight: .medium))
                            .foregroundStyle(palette.fgMuted.opacity(0.85))
                            .lineLimit(1)
                    }
                }
            }
            .padding(.vertical, isLatestValid ? 8 : 6)
            .padding(.leading, isLatestValid ? 11 : 9)
            .padding(.trailing, 9)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isLatestValid ? palette.bgSurface : palette.bgActiveLine.opacity(0.35))
            )
            .overlay(alignment: .leading) {
                if isLatestValid {
                    Rectangle()
                        .fill(palette.accent.opacity(0.9))
                        .frame(width: 2.5)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                if isHighContrastActive {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(palette.borderControl.opacity(0.85), lineWidth: 1)
                }
            }
        }
    }

    private var receiptFooter: some View {
        HStack {
            Text(calculationCount == 1 ? "1 line" : "\(calculationCount) lines")
                .font(ScalkFonts.font(choice: fontChoice, size: 10, weight: .medium))
                .foregroundStyle(palette.fgMuted.opacity(0.75))

            Spacer(minLength: 8)

            Text("scalk · exact engineering tape")
                .font(ScalkFonts.font(choice: fontChoice, size: 10, weight: .medium))
                .foregroundStyle(palette.fgMuted.opacity(0.75))
        }
    }
}

// MARK: - Interactive Receipt Preview & Share Sheet

public struct TapeReceiptPreviewSheet: View {
    let payload: TapeReceiptPayload
    let haptics: HapticsEngine

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    @State private var selectedFormat: TapeReceiptExportFormat = .png
    @State private var selectedScope: TapeReceiptScope
    @State private var selectedAppearance: TapeReceiptAppearance = .theme
    @State private var pngURL: URL?
    @State private var pdfURL: URL?
    @State private var isRenderingExport = false
    @State private var copiedConfirmation = false
    @State private var copyBadgeTask: Task<Void, Never>?
    @State private var availablePreviewWidth: CGFloat = TapeReceiptRenderer.cardWidth + 32
    @State private var naturalCardHeight: CGFloat = 0

    public init(payload: TapeReceiptPayload, haptics: HapticsEngine) {
        self.payload = payload
        self.haptics = haptics
        self._selectedScope = State(
            initialValue: (payload.defaultToSection && payload.hasSectionOption) ? .section : .fullTape
        )
    }

    private var sheetPalette: ScalkPalette { payload.palette }

    private var isHighContrastActive: Bool {
        sheetPalette.isHighContrast || colorSchemeContrast == .increased
    }

    private var activePayload: TapeReceiptPayload {
        payload.resolved(
            scope: selectedScope,
            appearance: selectedAppearance,
            increasedContrast: colorSchemeContrast == .increased
        )
    }

    private var activePNGScale: CGFloat {
        TapeReceiptRenderer.recommendedPNGScale(forEntryCount: activePayload.entries.count)
    }

    private var activeShareURL: URL? {
        switch selectedFormat {
        case .png: pngURL
        case .pdf: pdfURL
        }
    }

    private var previewScale: CGFloat {
        let horizontalPadding: CGFloat = 32
        let usable = max(200, availablePreviewWidth - horizontalPadding)
        return min(1.0, usable / TapeReceiptRenderer.cardWidth)
    }

    private var exportTaskKey: String {
        "\(selectedFormat.rawValue)|\(selectedScope.rawValue)|\(selectedAppearance.rawValue)|\(colorSchemeContrast == .increased ? 1 : 0)|\(activePayload.entries.count)"
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                controlsHeader
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 0) {
                        TapeReceiptCardView(payload: activePayload)
                            .onGeometryChange(for: CGFloat.self) { proxy in
                                proxy.size.height
                            } action: { newHeight in
                                if abs(newHeight - naturalCardHeight) > 0.5 {
                                    naturalCardHeight = newHeight
                                }
                            }
                            .shadow(
                                color: Color.black.opacity(activePayload.palette.isDark ? 0.35 : 0.14),
                                radius: 14,
                                y: 6
                            )
                            .scaleEffect(previewScale, anchor: .top)
                            .frame(
                                width: TapeReceiptRenderer.cardWidth * previewScale,
                                height: naturalCardHeight > 0 ? naturalCardHeight * previewScale : nil,
                                alignment: .top
                            )
                            .padding(.vertical, 12)
                    }
                    .frame(maxWidth: .infinity)
                }
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.width
                } action: { newWidth in
                    if newWidth > 0 {
                        availablePreviewWidth = newWidth
                    }
                }

                if activePayload.entries.count > 35 && selectedFormat == .png {
                    Text("Large tape (\(activePayload.entries.count) rows) — exporting at \(String(format: "%.1f×", activePNGScale)) for fast sharing. Use Vector PDF for infinite zoom.")
                        .font(.caption2)
                        .foregroundStyle(sheetPalette.fgMuted)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                }

                actionBar
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
            }
            .background(sheetPalette.bgChrome.ignoresSafeArea())
            .navigationTitle("Share Tape Card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        haptics.utilityTap()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .preferredColorScheme(sheetPalette.isDark ? .dark : .light)
        .task(id: exportTaskKey) {
            await renderActiveExportAsync()
        }
        .onChange(of: selectedFormat) { _, _ in
            haptics.selectionChanged()
        }
        .onChange(of: selectedScope) { _, _ in
            haptics.selectionChanged()
            pngURL = nil
            pdfURL = nil
        }
        .onChange(of: selectedAppearance) { _, _ in
            haptics.selectionChanged()
            pngURL = nil
            pdfURL = nil
        }
        .onDisappear {
            copyBadgeTask?.cancel()
            copyBadgeTask = nil
        }
    }

    private var controlsHeader: some View {
        VStack(spacing: 8) {
            Picker("Export Format", selection: $selectedFormat) {
                ForEach(TapeReceiptExportFormat.allCases) { format in
                    Text(format.displayName(forPNGScale: activePNGScale)).tag(format)
                }
            }
            .pickerStyle(.segmented)

            HStack(spacing: 8) {
                if payload.hasSectionOption {
                    Picker("Tape Scope", selection: $selectedScope) {
                        ForEach(TapeReceiptScope.allCases) { scope in
                            Text(scope.displayName).tag(scope)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Picker("Card Paper", selection: $selectedAppearance) {
                    ForEach(TapeReceiptAppearance.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
    }

    private var actionBar: some View {
        HStack(spacing: 10) {
            #if canImport(UIKit)
            Button {
                copyPNGToPasteboard()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: copiedConfirmation ? "checkmark.circle.fill" : "doc.on.doc")
                        .font(.subheadline.weight(.semibold))
                    Text(copiedConfirmation ? "Copied Image" : "Copy Image")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.85)
                }
                .foregroundStyle(copiedConfirmation ? sheetPalette.ok : sheetPalette.fgPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(sheetPalette.bgSurface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            copiedConfirmation
                                ? sheetPalette.ok.opacity(0.8)
                                : (isHighContrastActive ? sheetPalette.borderControl : sheetPalette.borderSubtle),
                            lineWidth: isHighContrastActive ? 1.6 : 1
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Copy PNG tape card image to clipboard")
            #endif

            if let shareURL = activeShareURL, !isRenderingExport {
                ShareLink(
                    item: shareURL,
                    subject: Text("scalk · \(activePayload.title)"),
                    preview: SharePreview("scalk · \(activePayload.title)")
                ) {
                    HStack(spacing: 6) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.subheadline.weight(.semibold))
                        Text(selectedFormat == .png ? "Share PNG" : "Share PDF")
                            .font(.subheadline.weight(.bold))
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .minimumScaleFactor(0.85)
                    }
                    .foregroundStyle(sheetPalette.isDark ? sheetPalette.bgCanvas : Color.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(sheetPalette.accent)
                    )
                    .overlay {
                        if isHighContrastActive {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(sheetPalette.borderControl, lineWidth: 1.5)
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Share tape card as \(selectedFormat.displayName(forPNGScale: activePNGScale))")
            } else {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Preparing…")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(sheetPalette.fgMuted)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(sheetPalette.bgSurface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            isHighContrastActive ? sheetPalette.borderControl : sheetPalette.borderSubtle,
                            lineWidth: isHighContrastActive ? 1.5 : 1
                        )
                )
            }
        }
    }

    private func renderActiveExportAsync() async {
        let currentPayload = activePayload
        let currentFormat = selectedFormat
        let scale = activePNGScale

        if currentFormat == .png, pngURL != nil { return }
        if currentFormat == .pdf, pdfURL != nil { return }

        isRenderingExport = true
        // Yield so sheet presentation and segmented toggle animation complete smoothly first.
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(35))
        guard !Task.isCancelled else {
            isRenderingExport = false
            return
        }

        switch currentFormat {
        case .png:
            #if canImport(UIKit)
            let renderedImage = TapeReceiptRenderer.renderPNGImage(payload: currentPayload, scale: scale)
            let title = currentPayload.title
            guard !Task.isCancelled else {
                isRenderingExport = false
                return
            }
            if let renderedImage {
                let pngData = renderedImage.pngData()
                let url = await Task.detached(priority: .userInitiated) { () -> URL? in
                    guard let pngData else { return nil }
                    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
                    let cleaned = title
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .replacingOccurrences(of: " ", with: "-")
                        .unicodeScalars
                        .filter { allowed.contains($0) }
                    let stem = String(String.UnicodeScalarView(cleaned)).prefix(40)
                    let resolvedStem = stem.isEmpty ? "tape" : String(stem).lowercased()
                    let stamp = Int(Date().timeIntervalSince1970)
                    let targetURL = FileManager.default.temporaryDirectory
                        .appendingPathComponent("scalk-\(resolvedStem)-\(stamp).png")
                    do {
                        try pngData.write(to: targetURL, options: .atomic)
                        return targetURL
                    } catch {
                        return nil
                    }
                }.value
                if !Task.isCancelled {
                    pngURL = url
                }
            }
            #endif

        case .pdf:
            let url = TapeReceiptRenderer.writePDFTempURL(payload: currentPayload)
            if !Task.isCancelled {
                pdfURL = url
            }
        }

        isRenderingExport = false
    }

    #if canImport(UIKit)
    private func copyPNGToPasteboard() {
        guard let image = TapeReceiptRenderer.renderPNGImage(
            payload: activePayload,
            scale: activePNGScale
        ) else {
            haptics.evalError()
            return
        }
        UIPasteboard.general.image = image
        haptics.evalSuccess()
        copyBadgeTask?.cancel()
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
            copiedConfirmation = true
        }
        copyBadgeTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1600))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                copiedConfirmation = false
            }
        }
    }
    #endif
}
