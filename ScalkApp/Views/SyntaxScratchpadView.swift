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
        private struct CachedStyle {
            let signature: String
            let baseFont: UIFont
            let boldFont: UIFont
            let italicFont: UIFont
            let paragraph: NSParagraphStyle
            let defaultColor: UIColor
            let commentColor: UIColor
            let keywordColor: UIColor
            let builtinColor: UIColor
            let parenColors: [UIColor]
            let typingAttributes: [NSAttributedString.Key: Any]
            let colorToRunStyle: [Color: (color: UIColor, font: UIFont)]
        }

        var parent: SyntaxScratchpadTextViewRepresentable
        weak var container: ScalkScratchpadContainerView?
        var isApplyingInternalEdit = false
        var lastStyleSignature = ""
        var lastGutterItems: [Int: GutterLineItem] = [:]

        private var cachedStyle: CachedStyle?
        private var pendingEditedRange: NSRange?
        private var pendingEditHadNewline = false

        init(parent: SyntaxScratchpadTextViewRepresentable) {
            self.parent = parent
        }

        private func resolvedStyle() -> CachedStyle {
            let sig = parent.styleSignature
            if let existing = cachedStyle, existing.signature == sig {
                return existing
            }
            let palette = parent.palette
            let fontChoice = parent.fontChoice
            let fontSize = parent.fontSize

            let paragraph = makeParagraphStyle()
            let baseFont = ScalkFonts.uiFont(choice: fontChoice, size: fontSize, weight: .regular, italic: false, textStyle: .body)
            let boldFont = ScalkFonts.uiFont(choice: fontChoice, size: fontSize, weight: .semibold, italic: false, textStyle: .body)
            let italicFont = ScalkFonts.uiFont(choice: fontChoice, size: fontSize, weight: .regular, italic: true, textStyle: .body)

            let defaultColor = UIColor(palette.fgPrimary)
            let commentColor = UIColor(palette.tokComment)
            let keywordColor = UIColor(palette.tokKeyword)
            let builtinColor = UIColor(palette.tokBuiltin)
            let parenColors = palette.parens.map { UIColor($0) }

            let typingAttributes: [NSAttributedString.Key: Any] = [
                .font: baseFont,
                .foregroundColor: defaultColor,
                .paragraphStyle: paragraph,
            ]

            var colorMap: [Color: (color: UIColor, font: UIFont)] = [:]
            colorMap[palette.fgPrimary] = (defaultColor, baseFont)
            colorMap[palette.tokNumber] = (UIColor(palette.tokNumber), baseFont)
            colorMap[palette.tokString] = (UIColor(palette.tokString), baseFont)
            colorMap[palette.tokUnit] = (UIColor(palette.tokUnit), baseFont)
            colorMap[palette.accent] = (UIColor(palette.accent), baseFont)
            for (idx, parenColor) in palette.parens.enumerated() {
                colorMap[parenColor] = (parenColors[idx], boldFont)
            }
            colorMap[palette.tokKeyword] = (keywordColor, boldFont)
            colorMap[palette.tokBuiltin] = (builtinColor, boldFont)
            colorMap[palette.tokComment] = (commentColor, italicFont)

            let style = CachedStyle(
                signature: sig,
                baseFont: baseFont,
                boldFont: boldFont,
                italicFont: italicFont,
                paragraph: paragraph,
                defaultColor: defaultColor,
                commentColor: commentColor,
                keywordColor: keywordColor,
                builtinColor: builtinColor,
                parenColors: parenColors,
                typingAttributes: typingAttributes,
                colorToRunStyle: colorMap
            )
            cachedStyle = style
            return style
        }

        func applyStylingAndText(
            to container: ScalkScratchpadContainerView,
            text: String,
            forceUpdateText: Bool
        ) {
            let textView = container.textView
            let sig = parent.styleSignature
            let styleChanged = sig != lastStyleSignature
            let style = resolvedStyle()

            if styleChanged {
                lastStyleSignature = sig
                textView.tintColor = UIColor(parent.palette.accent)
                textView.keyboardAppearance = parent.palette.isDark ? .dark : .light
                textView.indicatorStyle = parent.palette.isDark ? .white : .black
                container.dividerView.backgroundColor = UIColor(
                    parent.isHighContrast ? parent.palette.borderControl : parent.palette.borderSubtle.opacity(0.42)
                )
                textView.typingAttributes = style.typingAttributes
            }

            // Never clobber active IME marked text composition
            guard textView.markedTextRange == nil else { return }

            if forceUpdateText {
                let savedRange = textView.selectedRange
                let savedOffset = textView.contentOffset
                let storage = textView.textStorage
                let textDiffers = storage.string != text

                isApplyingInternalEdit = true
                if textDiffers {
                    storage.beginEditing()
                    storage.replaceCharacters(
                        in: NSRange(location: 0, length: storage.length),
                        with: text
                    )
                    applyHighlightRunsInStorage(
                        storage,
                        targetRange: NSRange(location: 0, length: storage.length),
                        style: style
                    )
                    storage.endEditing()
                    container.rebuildLineOffsets(for: text)
                } else if styleChanged && storage.length > 0 {
                    storage.beginEditing()
                    applyHighlightRunsInStorage(
                        storage,
                        targetRange: NSRange(location: 0, length: storage.length),
                        style: style
                    )
                    storage.endEditing()
                }

                let maxLoc = storage.length
                let clampedLoc = min(max(0, savedRange.location), maxLoc)
                let clampedLen = min(max(0, savedRange.length), maxLoc - clampedLoc)
                let clampedRange = NSRange(location: clampedLoc, length: clampedLen)
                if textView.selectedRange != clampedRange {
                    textView.selectedRange = clampedRange
                }
                textView.typingAttributes = style.typingAttributes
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

        func textView(
            _ textView: UITextView,
            shouldChangeTextInRanges ranges: [NSValue],
            replacementText text: String
        ) -> Bool {
            if ranges.count == 1, let firstRange = ranges.first?.rangeValue {
                let replacementLen = (text as NSString).length
                pendingEditedRange = NSRange(location: firstRange.location, length: replacementLen)
            } else {
                pendingEditedRange = nil
            }
            pendingEditHadNewline = text.contains("\n") || text.contains("\r")
            return true
        }

        func textViewDidChange(_ textView: UITextView) {
            guard !isApplyingInternalEdit else { return }
            let latestText = textView.text ?? ""
            if parent.text != latestText {
                parent.text = latestText
            }

            let editedRange = pendingEditedRange
            let hadNewline = pendingEditHadNewline
            pendingEditedRange = nil
            pendingEditHadNewline = false

            guard let container else { return }
            container.rebuildLineOffsets(for: latestText)

            // Preserve IME marked text before re-highlighting
            guard textView.markedTextRange == nil else { return }

            let style = resolvedStyle()
            let storage = textView.textStorage
            let totalLen = storage.length

            if totalLen > 0 {
                let nsText = storage.string as NSString
                let targetRange: NSRange
                if let editedRange {
                    let clampedLoc = min(max(0, editedRange.location), totalLen)
                    let clampedEnd = min(totalLen, clampedLoc + max(0, editedRange.length))
                    let queryEnd = (hadNewline && clampedEnd < totalLen) ? clampedEnd + 1 : clampedEnd
                    let queryRange = NSRange(location: clampedLoc, length: queryEnd - clampedLoc)
                    targetRange = nsText.paragraphRange(for: queryRange)
                } else {
                    // Fallback (e.g. Undo/Redo, dictation, or multi-range edits)
                    targetRange = NSRange(location: 0, length: totalLen)
                }

                let savedRange = textView.selectedRange
                isApplyingInternalEdit = true
                storage.beginEditing()
                applyHighlightRunsInStorage(storage, targetRange: targetRange, style: style)
                storage.endEditing()
                if textView.selectedRange != savedRange {
                    let clampedLoc = min(max(0, savedRange.location), storage.length)
                    let clampedLen = min(max(0, savedRange.length), storage.length - clampedLoc)
                    textView.selectedRange = NSRange(location: clampedLoc, length: clampedLen)
                }
                textView.typingAttributes = style.typingAttributes
                isApplyingInternalEdit = false
            } else {
                textView.typingAttributes = style.typingAttributes
            }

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

        /// Highlights only the lines intersecting `targetRange` in-place on `NSTextStorage`
        /// (must be called inside `storage.beginEditing()` ... `storage.endEditing()`).
        private func applyHighlightRunsInStorage(
            _ storage: NSTextStorage,
            targetRange: NSRange,
            style: CachedStyle
        ) {
            let totalLen = storage.length
            guard totalLen > 0, targetRange.location < totalLen else { return }
            let safeLen = min(targetRange.length, totalLen - targetRange.location)
            guard safeLen > 0 else { return }
            let safeRange = NSRange(location: targetRange.location, length: safeLen)

            // Reset base styling across the target range once
            storage.setAttributes(style.typingAttributes, range: safeRange)

            let nsText = storage.string as NSString
            let palette = parent.palette
            let fontChoice = parent.fontChoice
            let fontSize = parent.fontSize

            var cursor = safeRange.location
            let rangeEnd = safeRange.location + safeRange.length
            while cursor < rangeEnd {
                let lineRange = nsText.lineRange(for: NSRange(location: cursor, length: 0))
                let lineEnd = min(rangeEnd, lineRange.location + lineRange.length)
                var contentEnd = lineEnd
                while contentEnd > lineRange.location {
                    let ch = nsText.character(at: contentEnd - 1)
                    if ch == 0x0A || ch == 0x0D {
                        contentEnd -= 1
                    } else {
                        break
                    }
                }
                let contentLen = contentEnd - lineRange.location
                if contentLen > 0 {
                    let lineNSRange = NSRange(location: lineRange.location, length: contentLen)
                    let lineStr = nsText.substring(with: lineNSRange)
                    let attrLine = ScalkSyntaxHighlighter.highlight(
                        lineStr,
                        palette: palette,
                        fontChoice: fontChoice,
                        fontSize: fontSize
                    )
                    var utf16Offset = lineRange.location
                    for run in attrLine.runs {
                        let runUTF16Len = attrLine[run.range].characters.reduce(0) { $0 + $1.utf16.count }
                        guard runUTF16Len > 0 else { continue }
                        let runRange = NSRange(location: utf16Offset, length: runUTF16Len)
                        utf16Offset += runUTF16Len
                        guard runRange.location + runRange.length <= contentEnd else { break }

                        let fg: UIColor
                        let resolvedFont: UIFont
                        if let swiftUIColor = run.swiftUI.foregroundColor {
                            if let mapped = style.colorToRunStyle[swiftUIColor] {
                                fg = mapped.color
                                resolvedFont = mapped.font
                            } else {
                                let bridged = UIColor(swiftUIColor)
                                fg = bridged
                                if bridged.isEqual(style.commentColor) {
                                    resolvedFont = style.italicFont
                                } else if bridged.isEqual(style.keywordColor)
                                    || bridged.isEqual(style.builtinColor)
                                    || style.parenColors.contains(where: { $0.isEqual(bridged) }) {
                                    resolvedFont = style.boldFont
                                } else {
                                    resolvedFont = style.baseFont
                                }
                            }
                        } else {
                            fg = style.defaultColor
                            resolvedFont = style.baseFont
                        }

                        // Skip runs that already match the base typing attributes set above
                        if fg !== style.defaultColor || resolvedFont !== style.baseFont {
                            storage.addAttributes(
                                [
                                    .font: resolvedFont,
                                    .foregroundColor: fg,
                                ],
                                range: runRange
                            )
                        }
                    }
                }

                let nextCursor = lineRange.location + lineRange.length
                cursor = nextCursor > cursor ? nextCursor : cursor + 1
            }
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
    private var sortedGutterLines: [Int] = []
    private var visibleGutterLines: Set<Int> = []
    /// 0-based index `(lineNumber - 1)` -> UTF-16 starting offset in `textView.text`.
    private var cachedLineOffsets: [Int] = [0]
    private var cachedTextLength: Int = 0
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

    func rebuildLineOffsets(for text: String) {
        let nsText = text as NSString
        let totalLength = nsText.length
        cachedTextLength = totalLength
        var offsets: [Int] = [0]
        var scanIdx = 0
        while scanIdx < totalLength {
            if nsText.character(at: scanIdx) == 0x0A { // '\n'
                offsets.append(scanIdx + 1)
            }
            scanIdx += 1
        }
        cachedLineOffsets = offsets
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
            visibleGutterLines.remove(lineNum)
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
                created.isHidden = true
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

        sortedGutterLines = itemsByLine.keys.sorted()
        repositionGutterButtons()
    }

    func repositionGutterButtons() {
        guard !sortedGutterLines.isEmpty else { return }

        let currentText = textView.text ?? ""
        let totalLength = (currentText as NSString).length
        if totalLength != cachedTextLength || cachedLineOffsets.isEmpty {
            rebuildLineOffsets(for: currentText)
        }

        let offsetY = textView.contentOffset.y
        let gutterW = gutterOverlay.bounds.width
        let visibleHeight = gutterOverlay.bounds.height
        guard visibleHeight > 0 else { return }

        // Determine the 1-based line range intersecting the visible viewport using O(log N) binary search
        let probeX = textView.textContainerInset.left
        let topPoint = CGPoint(x: probeX, y: max(0, offsetY - 40))
        let bottomPoint = CGPoint(x: probeX, y: max(0, offsetY + visibleHeight + 40))

        let topUTF16 = textView.closestPosition(to: topPoint)
            .map { textView.offset(from: textView.beginningOfDocument, to: $0) } ?? 0
        let bottomUTF16 = textView.closestPosition(to: bottomPoint)
            .map { textView.offset(from: textView.beginningOfDocument, to: $0) } ?? totalLength

        let firstLine = max(1, lineNumber(forUTF16Offset: topUTF16) - 1)
        let lastLine = min(cachedLineOffsets.count, lineNumber(forUTF16Offset: bottomUTF16) + 1)

        // Binary-search `sortedGutterLines` for indices within `firstLine...lastLine`
        let startIdx = lowerBound(in: sortedGutterLines, target: firstLine)
        var nextVisible = Set<Int>()
        let buttonWidth = max(20, gutterW - 14)

        var idx = startIdx
        while idx < sortedGutterLines.count {
            let lineNum = sortedGutterLines[idx]
            if lineNum > lastLine { break }
            idx += 1

            guard let button = gutterButtons[lineNum],
                  lineNum >= 1,
                  lineNum <= cachedLineOffsets.count
            else {
                continue
            }

            let startUTF16 = cachedLineOffsets[lineNum - 1]
            guard let pos = textView.position(from: textView.beginningOfDocument, offset: min(startUTF16, totalLength)) else {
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
            if isVisible {
                button.isHidden = false
                button.frame = CGRect(x: 4, y: y, width: buttonWidth, height: h)
                nextVisible.insert(lineNum)
            } else {
                button.isHidden = true
            }
        }

        // Hide buttons that scrolled out of the visible band
        for previouslyVisible in visibleGutterLines where !nextVisible.contains(previouslyVisible) {
            gutterButtons[previouslyVisible]?.isHidden = true
        }
        visibleGutterLines = nextVisible
    }

    /// Returns the 1-based line number containing `utf16Offset` via O(log N) binary search over `cachedLineOffsets`.
    private func lineNumber(forUTF16Offset utf16Offset: Int) -> Int {
        guard !cachedLineOffsets.isEmpty else { return 1 }
        var lo = 0
        var hi = cachedLineOffsets.count - 1
        while lo < hi {
            let mid = lo + (hi - lo + 1) / 2
            if cachedLineOffsets[mid] <= utf16Offset {
                lo = mid
            } else {
                hi = mid - 1
            }
        }
        return lo + 1
    }

    /// Returns the first index in sorted `array` whose element is `>= target`.
    private func lowerBound(in array: [Int], target: Int) -> Int {
        var lo = 0
        var hi = array.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if array[mid] < target {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return lo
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
