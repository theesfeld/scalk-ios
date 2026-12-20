// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Live syntax-highlighted multi-line Scratchpad Editor paired with a synchronized,
/// line-aligned muted right-margin `; => answer` gutter (Soulver / desktop `scalk` parity).
public struct SyntaxScratchpadView: View {
    @Binding var text: String
    @Binding var isFocused: Bool
    let entries: [TapeEntry]
    let palette: ScalkPalette
    let fontChoice: ScalkFontChoice
    let fontSize: CGFloat
    let thousandsSeparator: ScalkThousandsSeparator
    let onAutoEvaluate: @MainActor () -> Void
    let onCopyGutterResult: @MainActor (String, String) -> Void

    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    public init(
        text: Binding<String>,
        isFocused: Binding<Bool>,
        entries: [TapeEntry],
        palette: ScalkPalette,
        fontChoice: ScalkFontChoice,
        fontSize: CGFloat,
        thousandsSeparator: ScalkThousandsSeparator,
        onAutoEvaluate: @escaping @MainActor () -> Void,
        onCopyGutterResult: @escaping @MainActor (String, String) -> Void
    ) {
        self._text = text
        self._isFocused = isFocused
        self.entries = entries
        self.palette = palette
        self.fontChoice = fontChoice
        self.fontSize = fontSize
        self.thousandsSeparator = thousandsSeparator
        self.onAutoEvaluate = onAutoEvaluate
        self.onCopyGutterResult = onCopyGutterResult
    }

    private var gutterItemsByLine: [Int: GutterLineItem] {
        var map: [Int: GutterLineItem] = [:]
        var fallbackLine = 1
        for entry in entries {
            let lineNum = entry.sourceLine ?? fallbackLine
            fallbackLine = max(fallbackLine + 1, lineNum + 1)
            guard !entry.isComment, let res = entry.result else { continue }
            if res.ok {
                let compactPrimary: String
                if res.primary.contains("\n") {
                    let lineCount = res.primary.components(separatedBy: .newlines).count
                    compactPrimary = "[\(lineCount) rows]"
                } else {
                    compactPrimary = ScalkNumberDisplayFormatter.format(
                        res.primary,
                        style: thousandsSeparator
                    )
                }
                let copyPayload = res.copyAscii.isEmpty ? res.primary : res.copyAscii
                map[lineNum] = GutterLineItem(
                    lineNumber: lineNum,
                    displayText: "; => \(compactPrimary)",
                    copyValue: copyPayload,
                    copyLabel: "Copied \(res.primary)",
                    isError: false
                )
            } else {
                map[lineNum] = GutterLineItem(
                    lineNumber: lineNum,
                    displayText: "; ! \(res.error ?? "Error")",
                    copyValue: nil,
                    copyLabel: nil,
                    isError: true
                )
            }
        }
        return map
    }

    public var body: some View {
        #if canImport(UIKit)
        SyntaxScratchpadTextViewRepresentable(
            text: $text,
            isFocused: $isFocused,
            gutterItemsByLine: gutterItemsByLine,
            palette: palette,
            fontChoice: fontChoice,
            fontSize: fontSize,
            isHighContrast: palette.isHighContrast || colorSchemeContrast == .increased,
            onCopyGutterResult: onCopyGutterResult
        )
        .background(palette.bgCanvas)
        .task(id: text) {
            // Debounced live re-evaluation so right-margin answers track edits smoothly
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled else { return }
            onAutoEvaluate()
        }
        #else
        TextEditor(text: $text)
            .scalkMonoFont(fontChoice, size: fontSize, relativeTo: .body)
            .foregroundStyle(palette.fgPrimary)
            .scrollContentBackground(.hidden)
            .background(palette.bgCanvas)
            .padding(.horizontal, 12)
        #endif
    }
}

private struct GutterLineItem: Equatable, Sendable {
    let lineNumber: Int
    let displayText: String
    let copyValue: String?
    let copyLabel: String?
    let isError: Bool
}

#if canImport(UIKit)
private struct SyntaxScratchpadTextViewRepresentable: UIViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    let gutterItemsByLine: [Int: GutterLineItem]
    let palette: ScalkPalette
    let fontChoice: ScalkFontChoice
    let fontSize: CGFloat
    let isHighContrast: Bool
    let onCopyGutterResult: @MainActor (String, String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> ScalkScratchpadContainerView {
        let container = ScalkScratchpadContainerView()
        let textView = container.textView
        textView.delegate = context.coordinator
        textView.backgroundColor = .clear
        textView.isScrollEnabled = true
        textView.alwaysBounceVertical = true
        textView.keyboardDismissMode = .interactive
        textView.autocorrectionType = .no
        textView.autocapitalizationType = .none
        textView.spellCheckingType = .no
        textView.smartQuotesType = .no
        textView.smartDashesType = .no
        textView.smartInsertDeleteType = .no
        textView.adjustsFontForContentSizeCategory = true
        textView.textContainer.lineFragmentPadding = 0

        container.onCopyGutterResult = onCopyGutterResult
        context.coordinator.container = container
        context.coordinator.applyStylingAndText(
            to: container,
            text: text,
            forceUpdateText: true
        )
        return container
    }

    func updateUIView(_ container: ScalkScratchpadContainerView, context: Context) {
        context.coordinator.parent = self
        container.onCopyGutterResult = onCopyGutterResult

        let textView = container.textView
        let appearanceChanged = context.coordinator.lastStyleSignature != styleSignature
        let textChangedExternally = textView.text != text && !context.coordinator.isApplyingInternalEdit

        context.coordinator.applyStylingAndText(
            to: container,
            text: text,
            forceUpdateText: textChangedExternally || appearanceChanged
        )

        if context.coordinator.lastGutterItems != gutterItemsByLine || appearanceChanged || textChangedExternally {
            context.coordinator.lastGutterItems = gutterItemsByLine
            container.updateGutter(
                itemsByLine: gutterItemsByLine,
                palette: palette,
                fontChoice: fontChoice,
                fontSize: fontSize,
                isHighContrast: isHighContrast
            )
        }

        if isFocused && !textView.isFirstResponder && textView.window != nil {
            textView.becomeFirstResponder()
        } else if !isFocused && textView.isFirstResponder {
            textView.resignFirstResponder()
        }
    }

    private var styleSignature: String {
        "\(palette.bgCanvasHex)|\(palette.okHex)|\(palette.accentHex)|\(fontChoice.storageValue)|\(Int(fontSize * 10))|\(isHighContrast ? 1 : 0)"
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: SyntaxScratchpadTextViewRepresentable
        weak var container: ScalkScratchpadContainerView?
        var isApplyingInternalEdit = false
        var lastStyleSignature = ""
        var lastGutterItems: [Int: GutterLineItem] = [:]

        init(parent: SyntaxScratchpadTextViewRepresentable) {
            self.parent = parent
        }

        func applyStylingAndText(
            to container: ScalkScratchpadContainerView,
            text: String,
            forceUpdateText: Bool
        ) {
            let textView = container.textView
            let sig = parent.styleSignature
            let styleChanged = sig != lastStyleSignature

            if styleChanged {
                lastStyleSignature = sig
                textView.tintColor = UIColor(parent.palette.accent)
                textView.keyboardAppearance = parent.palette.isDark ? .dark : .light
                textView.indicatorStyle = parent.palette.isDark ? .white : .black
                container.dividerView.backgroundColor = UIColor(
                    parent.isHighContrast ? parent.palette.borderControl : parent.palette.borderSubtle.opacity(0.42)
                )
            }

            let paragraph = makeParagraphStyle()
            let baseFont = ScalkFonts.uiFont(
                choice: parent.fontChoice,
                size: parent.fontSize,
                weight: .regular,
                italic: false,
                textStyle: .body
            )
            textView.typingAttributes = [
                .font: baseFont,
                .foregroundColor: UIColor(parent.palette.fgPrimary),
                .paragraphStyle: paragraph,
            ]

            // Never clobber active IME marked text composition
            guard textView.markedTextRange == nil else { return }

            if forceUpdateText {
                let savedRange = textView.selectedRange
                let savedOffset = textView.contentOffset
                let highlighted = buildHighlightedNSAttributedString(
                    source: text,
                    palette: parent.palette,
                    fontChoice: parent.fontChoice,
                    fontSize: parent.fontSize,
                    paragraph: paragraph
                )

                isApplyingInternalEdit = true
                textView.attributedText = highlighted
                let maxLoc = (text as NSString).length
                let clampedLoc = min(max(0, savedRange.location), maxLoc)
                let clampedLen = min(max(0, savedRange.length), maxLoc - clampedLoc)
                textView.selectedRange = NSRange(location: clampedLoc, length: clampedLen)
                textView.typingAttributes = [
                    .font: baseFont,
                    .foregroundColor: UIColor(parent.palette.fgPrimary),
                    .paragraphStyle: paragraph,
                ]
                if textView.contentSize.height > textView.bounds.height {
                    textView.setContentOffset(savedOffset, animated: false)
                }
                isApplyingInternalEdit = false
                container.repositionGutterButtons()
            }
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            if !parent.isFocused {
                parent.isFocused = true
            }
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            if parent.isFocused {
                parent.isFocused = false
            }
        }

        func textViewDidChange(_ textView: UITextView) {
            guard !isApplyingInternalEdit else { return }
            let latestText = textView.text ?? ""
            if parent.text != latestText {
                parent.text = latestText
            }

            // Preserve IME marked text before re-highlighting
            guard textView.markedTextRange == nil, let container else { return }

            let savedRange = textView.selectedRange
            let paragraph = makeParagraphStyle()
            let highlighted = buildHighlightedNSAttributedString(
                source: latestText,
                palette: parent.palette,
                fontChoice: parent.fontChoice,
                fontSize: parent.fontSize,
                paragraph: paragraph
            )

            isApplyingInternalEdit = true
            textView.attributedText = highlighted
            let maxLoc = (latestText as NSString).length
            let clampedLoc = min(max(0, savedRange.location), maxLoc)
            let clampedLen = min(max(0, savedRange.length), maxLoc - clampedLoc)
            textView.selectedRange = NSRange(location: clampedLoc, length: clampedLen)
            let baseFont = ScalkFonts.uiFont(
                choice: parent.fontChoice,
                size: parent.fontSize,
                weight: .regular,
                italic: false,
                textStyle: .body
            )
            textView.typingAttributes = [
                .font: baseFont,
                .foregroundColor: UIColor(parent.palette.fgPrimary),
                .paragraphStyle: paragraph,
            ]
            isApplyingInternalEdit = false

            container.repositionGutterButtons()
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            container?.repositionGutterButtons()
        }

        private func makeParagraphStyle() -> NSParagraphStyle {
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 5
            return style
        }

        private func buildHighlightedNSAttributedString(
            source: String,
            palette: ScalkPalette,
            fontChoice: ScalkFontChoice,
            fontSize: CGFloat,
            paragraph: NSParagraphStyle
        ) -> NSAttributedString {
            let result = NSMutableAttributedString()
            guard !source.isEmpty else { return result }

            let baseFont = ScalkFonts.uiFont(choice: fontChoice, size: fontSize, weight: .regular, italic: false, textStyle: .body)
            let boldFont = ScalkFonts.uiFont(choice: fontChoice, size: fontSize, weight: .semibold, italic: false, textStyle: .body)
            let italicFont = ScalkFonts.uiFont(choice: fontChoice, size: fontSize, weight: .regular, italic: true, textStyle: .body)

            let commentColor = UIColor(palette.tokComment)
            let keywordColor = UIColor(palette.tokKeyword)
            let builtinColor = UIColor(palette.tokBuiltin)
            let parenColors = palette.parens.map { UIColor($0) }
            let defaultColor = UIColor(palette.fgPrimary)

            let lines = source.components(separatedBy: "\n")
            for (idx, line) in lines.enumerated() {
                if !line.isEmpty {
                    let attrLine = ScalkSyntaxHighlighter.highlight(
                        line,
                        palette: palette,
                        fontChoice: fontChoice,
                        fontSize: fontSize
                    )
                    for run in attrLine.runs {
                        let segment = String(attrLine[run.range].characters)
                        let fg = run.swiftUI.foregroundColor.map { UIColor($0) } ?? defaultColor
                        let resolvedFont: UIFont
                        if fg.isEqual(commentColor) {
                            resolvedFont = italicFont
                        } else if fg.isEqual(keywordColor) || fg.isEqual(builtinColor) || parenColors.contains(where: { $0.isEqual(fg) }) {
                            resolvedFont = boldFont
                        } else {
                            resolvedFont = baseFont
                        }
                        result.append(
                            NSAttributedString(
                                string: segment,
                                attributes: [
                                    .font: resolvedFont,
                                    .foregroundColor: fg,
                                    .paragraphStyle: paragraph,
                                ]
                            )
                        )
                    }
                }
                if idx + 1 < lines.count {
                    result.append(
                        NSAttributedString(
                            string: "\n",
                            attributes: [
                                .font: baseFont,
                                .foregroundColor: defaultColor,
                                .paragraphStyle: paragraph,
                            ]
                        )
                    )
                }
            }
            return result
        }
    }
}

/// Hosts the syntax-highlighted `UITextView` alongside a zero-jank, scroll-synchronized
/// right-margin `; => answer` gutter column aligned to each line's exact caret rectangle.
@MainActor
private final class ScalkScratchpadContainerView: UIView {
    let textView = UITextView()
    let gutterOverlay = UIView()
    let dividerView = UIView()

    var onCopyGutterResult: (@MainActor (String, String) -> Void)?

    private var itemsByLine: [Int: GutterLineItem] = [:]
    private var gutterButtons: [Int: UIButton] = [:]
    private var currentGutterWidth: CGFloat = 132

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        clipsToBounds = true

        textView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(textView)

        dividerView.isUserInteractionEnabled = false
        addSubview(dividerView)

        gutterOverlay.backgroundColor = .clear
        gutterOverlay.clipsToBounds = true
        addSubview(gutterOverlay)

        NSLayoutConstraint.activate([
            textView.leadingAnchor.constraint(equalTo: leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: trailingAnchor),
            textView.topAnchor.constraint(equalTo: topAnchor),
            textView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        let gutterW = min(176, max(108, floor(w * 0.36)))
        currentGutterWidth = gutterW

        let desiredInset = UIEdgeInsets(top: 10, left: 12, bottom: 28, right: gutterW + 14)
        if textView.textContainerInset != desiredInset {
            textView.textContainerInset = desiredInset
        }

        dividerView.frame = CGRect(x: w - gutterW - 4, y: 6, width: 1.0 / max(1.0, traitCollection.displayScale), height: max(0, h - 12))
        gutterOverlay.frame = CGRect(x: w - gutterW, y: 0, width: gutterW, height: h)
        repositionGutterButtons()
    }

    func updateGutter(
        itemsByLine: [Int: GutterLineItem],
        palette: ScalkPalette,
        fontChoice: ScalkFontChoice,
        fontSize: CGFloat,
        isHighContrast: Bool
    ) {
        self.itemsByLine = itemsByLine
        let activeLines = Set(itemsByLine.keys)

        // Remove stale buttons
        for (lineNum, btn) in gutterButtons where !activeLines.contains(lineNum) {
            btn.removeFromSuperview()
            gutterButtons.removeValue(forKey: lineNum)
        }

        let gutterFont = ScalkFonts.uiFont(
            choice: fontChoice,
            size: max(11, fontSize - 2),
            weight: .semibold,
            italic: false,
            textStyle: .caption1
        )
        let okColor = UIColor(palette.ok.opacity(isHighContrast ? 1.0 : 0.88))
        let errColor = UIColor(palette.err.opacity(isHighContrast ? 1.0 : 0.88))

        for (lineNum, item) in itemsByLine {
            let button: UIButton
            if let existing = gutterButtons[lineNum] {
                button = existing
            } else {
                let created = UIButton(type: .system)
                created.contentHorizontalAlignment = .right
                created.titleLabel?.lineBreakMode = .byTruncatingTail
                created.titleLabel?.adjustsFontForContentSizeCategory = true
                created.tag = lineNum
                created.addTarget(self, action: #selector(handleGutterTap(_:)), for: .touchUpInside)
                gutterOverlay.addSubview(created)
                gutterButtons[lineNum] = created
                button = created
            }

            button.setTitle(item.displayText, for: .normal)
            button.titleLabel?.font = gutterFont
            button.setTitleColor(item.isError ? errColor : okColor, for: .normal)
            button.isUserInteractionEnabled = (item.copyValue != nil)
            button.accessibilityLabel = item.isError
                ? "Line \(lineNum) error: \(item.displayText)"
                : "Line \(lineNum) answer \(item.displayText), tap to copy"
        }

        repositionGutterButtons()
    }

    func repositionGutterButtons() {
        guard !gutterButtons.isEmpty else { return }
        let fullText = (textView.text ?? "") as NSString
        let totalLength = fullText.length

        // Compute UTF-16 starting offset for every 1-based line number
        var lineOffsets: [Int: Int] = [1: 0]
        var currentLine = 1
        var scanIdx = 0
        while scanIdx < totalLength {
            let ch = fullText.character(at: scanIdx)
            if ch == 0x0A { // '\n'
                currentLine += 1
                lineOffsets[currentLine] = scanIdx + 1
            }
            scanIdx += 1
        }

        let offsetY = textView.contentOffset.y
        let gutterW = gutterOverlay.bounds.width
        let visibleHeight = gutterOverlay.bounds.height

        for (lineNum, button) in gutterButtons {
            guard let startUTF16 = lineOffsets[lineNum],
                  let pos = textView.position(from: textView.beginningOfDocument, offset: min(startUTF16, totalLength))
            else {
                button.isHidden = true
                continue
            }

            let caret = textView.caretRect(for: pos)
            guard caret.height.isFinite, caret.minY.isFinite, caret.height > 0 else {
                button.isHidden = true
                continue
            }

            let y = caret.minY - offsetY
            let h = max(22, caret.height + 2)
            let isVisible = (y + h >= -8) && (y <= visibleHeight + 8)
            button.isHidden = !isVisible
            if isVisible {
                button.frame = CGRect(x: 4, y: y, width: max(20, gutterW - 14), height: h)
            }
        }
    }

    @objc private func handleGutterTap(_ sender: UIButton) {
        let lineNum = sender.tag
        guard let item = itemsByLine[lineNum],
              let val = item.copyValue,
              let label = item.copyLabel
        else {
            return
        }
        onCopyGutterResult?(val, label)
    }
}
#endif
