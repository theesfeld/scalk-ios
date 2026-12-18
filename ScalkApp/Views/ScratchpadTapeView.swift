// SPDX-License-Identifier: GPL-3.0-or-later
// 🄯 COPYLEFT 2027 william@theesfeld.net — scalk for iOS & iPadOS

import SwiftUI

/// Top 40–45% flagship live scrollable Scratchpad Tape + collapsible full Scratchpad Editor Mode.
public struct ScratchpadTapeView: View {
    @Bindable var store: ScalkSessionStore
    @Bindable var preferences: AppPreferences
    let haptics: HapticsEngine
    let palette: ScalkPalette
    let showSidebarToggle: Bool
    let onToggleSidebar: @MainActor () -> Void
    let onOpenAppearance: @MainActor () -> Void
    let onOpenNotebooks: @MainActor () -> Void
    let onOpenHelp: @MainActor () -> Void
    let onOpenConverter: @MainActor () -> Void
    let onImportFile: @MainActor () -> Void
    let onExportFormat: @MainActor (ScalkExportFormat) -> Void

    @FocusState private var isScratchpadFocused: Bool

    private struct StarterHint: Identifiable, Sendable {
        let label: String
        let expr: String
        var id: String { expr }
    }

    private let starterHints: [StarterHint] = [
        StarterHint(label: "* 5 6", expr: "* 5 6"),
        StarterHint(label: "cv 100 fpm m/s", expr: "cv 100 fpm m/s"),
        StarterHint(label: "/ 355 226", expr: "/ 355 226"),
        StarterHint(label: "f(x) = x^2 + 1", expr: "f(x) = x^2 + 1"),
    ]

    public var body: some View {
        VStack(spacing: 0) {
            topUtilityBar
                .padding(.horizontal, 14)
                .padding(.top, 6)
                .padding(.bottom, 6)

            if store.isScratchpadMode {
                scratchpadEditorBody
            } else {
                liveTapeBody
            }
        }
        .background(palette.bgCanvas)
        .onChange(of: store.isScratchpadMode) { _, newValue in
            isScratchpadFocused = newValue
        }
    }

    // MARK: - Ultra-Minimal Top Bar (Zero Visual Clutter)

    private var topUtilityBar: some View {
        HStack(spacing: 8) {
            if showSidebarToggle {
                Button {
                    haptics.utilityTap()
                    onToggleSidebar()
                } label: {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.fgMuted)
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Toggle Notebooks Sidebar")
            }

            // Borderless λ scalk menu trigger
            Menu {
                Button {
                    haptics.utilityTap()
                    onOpenAppearance()
                } label: {
                    Label("Appearance & Settings", systemImage: "paintbrush")
                }

                Button {
                    haptics.utilityTap()
                    onOpenNotebooks()
                } label: {
                    Label("Notebooks (\(store.notebooks.count))", systemImage: "books.vertical")
                }

                Divider()

                Button {
                    haptics.equalsTap()
                    store.evaluateBuffer()
                } label: {
                    Label("Evaluate All", systemImage: "play.fill")
                }

                Button {
                    haptics.utilityTap()
                    store.toggleCommentInBuffer()
                } label: {
                    Label("Toggle Comment", systemImage: "text.bubble")
                }

                Divider()

                Button {
                    haptics.utilityTap()
                    onImportFile()
                } label: {
                    Label("Import File…", systemImage: "square.and.arrow.down")
                }

                Menu {
                    ForEach(ScalkExportFormat.allCases) { format in
                        Button {
                            haptics.utilityTap()
                            onExportFormat(format)
                        } label: {
                            Label("Export as \(format.displayName)", systemImage: "square.and.arrow.up")
                        }
                    }
                } label: {
                    Label("Export Notebook", systemImage: "square.and.arrow.up")
                }

                Divider()

                Button(role: .destructive) {
                    haptics.destructiveTap()
                    store.clearTape()
                } label: {
                    Label("Clear Tape", systemImage: "trash")
                }
            } label: {
                HStack(spacing: 5) {
                    Text(ScalkBranding.glyph)
                        .scalkMonoFont(preferences.fontChoice, size: 17, weight: .bold, relativeTo: .headline)
                        .foregroundStyle(palette.accent)
                    Text(ScalkBranding.appName)
                        .scalkMonoFont(preferences.fontChoice, size: 15, weight: .semibold, relativeTo: .headline)
                        .foregroundStyle(palette.fgPrimary)
                    let activeTitle = store.activeNotebook.title
                    if activeTitle != "Scratchpad", !activeTitle.isEmpty {
                        Text("· \(activeTitle)")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.fgMuted)
                            .lineLimit(1)
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.fgMuted)
                }
                .padding(.vertical, 5)
                .padding(.horizontal, 4)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("scalk Menu")

            Spacer(minLength: 4)

            // Subtle combined mode pill (Exact | Rad)
            ScalkGlassContainer(spacing: 6, palette: palette) {
                HStack(spacing: 6) {
                    HStack(spacing: 0) {
                        Button {
                            preferences.exactMode.toggle()
                            store.applyPreferences(preferences)
                            haptics.selectionChanged()
                        } label: {
                            Text(preferences.exactModeLabel)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(preferences.exactMode ? palette.accent : palette.fgMuted)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Toggle Exact or Float Mode")

                        Rectangle()
                            .fill(palette.borderSubtle)
                            .frame(width: 1, height: 12)

                        Button {
                            preferences.angleDeg.toggle()
                            store.applyPreferences(preferences)
                            haptics.selectionChanged()
                        } label: {
                            Text(preferences.angleModeLabel)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(preferences.angleDeg ? palette.warn : palette.fgMuted)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Toggle Radians or Degrees")
                    }
                    .scalkGlassPill(palette: palette, isActive: false, interactive: true)

                    // Dynamic Island pin toggle (only when supported on device)
                    if store.isLiveActivitySupported {
                        Button {
                            haptics.selectionChanged()
                            store.toggleLiveActivity(preferences: preferences, palette: palette)
                        } label: {
                            Image(systemName: store.isLiveActivityPinned ? "pin.fill" : "pin")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(store.isLiveActivityPinned ? palette.ok : palette.fgMuted)
                                .frame(width: 28, height: 26)
                        }
                        .buttonStyle(.plain)
                        .scalkGlassPill(
                            palette: palette,
                            tint: store.isLiveActivityPinned ? palette.ok.opacity(0.28) : nil,
                            isActive: store.isLiveActivityPinned,
                            interactive: true
                        )
                        .accessibilityLabel(store.isLiveActivityPinned ? "Unpin Dynamic Island" : "Pin Answer to Dynamic Island")
                    }

                    // Help reference trigger
                    Button {
                        haptics.utilityTap()
                        onOpenHelp()
                    } label: {
                        Text("?")
                            .scalkMonoFont(preferences.fontChoice, size: 13, weight: .bold, relativeTo: .caption)
                            .foregroundStyle(palette.fgMuted)
                            .frame(width: 26, height: 26)
                    }
                    .buttonStyle(.plain)
                    .scalkGlassPill(palette: palette, isActive: false, interactive: true)
                    .accessibilityLabel("Open Help Reference")
                }
            }
        }
    }

    // MARK: - Live Scrollable Scratchpad Tape

    private var liveTapeBody: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if store.entries.isEmpty {
                            emptyTapeHints
                        } else {
                            ForEach(store.entries) { entry in
                                tapeRow(for: entry)
                                    .id(entry.id)
                            }
                        }

                        Color.clear
                            .frame(height: 2)
                            .id("tape-bottom-anchor")
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 10)
                }
                .onChange(of: store.entries.count) { _, _ in
                    withAnimation(.easeOut(duration: 0.18)) {
                        proxy.scrollTo("tape-bottom-anchor", anchor: .bottom)
                    }
                }
                .onChange(of: store.inputText) { _, _ in
                    proxy.scrollTo("tape-bottom-anchor", anchor: .bottom)
                }
            }

            // Ephemeral toast/status banner (e.g. "Copied")
            if let status = store.statusMessage, !status.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(palette.ok)
                    Text(status)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.fgPrimary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .scalkGlassPill(palette: palette, tint: palette.ok.opacity(0.18), isActive: false, interactive: false)
                .padding(.bottom, 6)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // Live Input Line pinned cleanly at bottom of tape
            liveInputBar
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
        }
    }

    private var emptyTapeHints: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("; try prefix, PEMDAS, units, or f(x) = ...")
                .scalkMonoFont(preferences.fontChoice, size: max(12, CGFloat(preferences.fontSize) - 2), italic: true, relativeTo: .caption)
                .foregroundStyle(palette.tokComment)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(starterHints) { hint in
                        Button {
                            haptics.utilityTap()
                            store.evaluateExpression(hint.expr)
                        } label: {
                            Text(hint.label)
                                .scalkMonoFont(preferences.fontChoice, size: 12, weight: .medium, relativeTo: .caption)
                                .foregroundStyle(palette.fgMuted)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.plain)
                        .scalkGlassPill(palette: palette, isActive: false, interactive: true)
                    }
                }
            }
        }
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private func tapeRow(for entry: TapeEntry) -> some View {
        let baseFontSize = CGFloat(preferences.fontSize)
        if entry.isComment {
            Text(entry.expression)
                .scalkMonoFont(preferences.fontChoice, size: baseFontSize - 1, italic: true, relativeTo: .body)
                .foregroundStyle(palette.tokComment)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 2)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                // Expression + inline `; => result`
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(
                        ScalkSyntaxHighlighter.highlight(
                            entry.expression,
                            palette: palette,
                            fontChoice: preferences.fontChoice,
                            fontSize: baseFontSize
                        )
                    )
                    .fixedSize(horizontal: false, vertical: true)
                    .onTapGesture {
                        haptics.utilityTap()
                        store.appendToken(entry.expression)
                    }

                    if let res = entry.result {
                        if res.ok {
                            Spacer(minLength: 8)
                            Button {
                                haptics.utilityTap()
                                store.appendToken(res.copyScalar.isEmpty ? res.copyAscii : res.copyScalar)
                            } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 4) {
                                    Text("; =>")
                                        .scalkMonoFont(
                                            preferences.fontChoice,
                                            size: max(12, baseFontSize - 2),
                                            weight: .regular,
                                            relativeTo: .footnote
                                        )
                                        .foregroundStyle(palette.fgMuted)
                                    Text(res.primary)
                                        .scalkMonoFont(
                                            preferences.fontChoice,
                                            size: baseFontSize + 1,
                                            weight: .bold,
                                            relativeTo: .body
                                        )
                                        .foregroundStyle(palette.ok)
                                        .multilineTextAlignment(.trailing)
                                }
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button {
                                    haptics.evalSuccess()
                                    store.copyText(res.primary, label: "Copied result")
                                } label: {
                                    Label("Copy Result", systemImage: "doc.on.doc")
                                }
                                if !res.copyAscii.isEmpty && res.copyAscii != res.primary {
                                    Button {
                                        haptics.evalSuccess()
                                        store.copyText(res.copyAscii, label: "Copied ASCII")
                                    } label: {
                                        Label("Copy ASCII (\(res.copyAscii))", systemImage: "textformat")
                                    }
                                }
                                if !res.copyScalar.isEmpty {
                                    Button {
                                        haptics.evalSuccess()
                                        store.copyText(res.copyScalar, label: "Copied scalar")
                                    } label: {
                                        Label("Copy Scalar (\(res.copyScalar))", systemImage: "number")
                                    }
                                }
                                Divider()
                                Button {
                                    haptics.utilityTap()
                                    store.insertAns()
                                } label: {
                                    Label("Insert ans", systemImage: "arrow.turn.down.left")
                                }
                                Button {
                                    haptics.utilityTap()
                                    store.appendToken(res.copyScalar.isEmpty ? res.copyAscii : res.copyScalar)
                                } label: {
                                    Label("Insert Value", systemImage: "plus.circle")
                                }
                                Button {
                                    haptics.equalsTap()
                                    store.evaluateExpression(entry.expression)
                                } label: {
                                    Label("Re-evaluate", systemImage: "arrow.clockwise")
                                }
                            }
                        } else {
                            Spacer(minLength: 8)
                            Text("; ! \(res.error ?? "Error")")
                                .scalkMonoFont(
                                    preferences.fontChoice,
                                    size: max(12, baseFontSize - 2),
                                    weight: .medium,
                                    relativeTo: .footnote
                                )
                                .foregroundStyle(palette.err)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                }

                // Interactive Liquid Glass secondary/tertiary preview chips
                // (decimal approximations, unit conversions, polar form; plus optional hex/oct/bin when enabled in Settings)
                if let res = entry.result, res.ok {
                    let chips = visiblePreviewChips(for: res)
                    if !chips.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(chips) { chip in
                                    previewChip(
                                        text: chip.label,
                                        tint: chip.tint,
                                        copyValue: chip.copyValue
                                    )
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                }
            }
            .padding(.vertical, 3)
            .padding(.horizontal, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(palette.bgActiveLine.opacity(0.28))
            )
        }
    }

    private struct PreviewChipItem: Identifiable {
        let id: String
        let label: String
        let copyValue: String
        let tint: Color
    }

    private func visiblePreviewChips(for res: ScalkEvalResult) -> [PreviewChipItem] {
        var items: [PreviewChipItem] = []

        if let secondary = res.secondary, !secondary.isEmpty {
            let cleaned = stripChipPrefix(secondary)
            if isRadixLiteral(cleaned) {
                if preferences.showBaseConversions {
                    items.append(
                        PreviewChipItem(
                            id: "hex-\(cleaned)",
                            label: cleaned,
                            copyValue: cleaned,
                            tint: palette.tokUnit
                        )
                    )
                    if let oct = octalString(fromHexLiteral: cleaned) {
                        items.append(
                            PreviewChipItem(
                                id: "oct-\(oct)",
                                label: oct,
                                copyValue: oct,
                                tint: palette.accent
                            )
                        )
                    }
                }
            } else {
                items.append(
                    PreviewChipItem(
                        id: "sec-\(cleaned)",
                        label: formatSecondaryChip(secondary, isExact: res.secondaryIsExact),
                        copyValue: cleaned,
                        tint: res.secondaryIsExact ? palette.tokUnit : palette.accent
                    )
                )
            }
        }

        if let tertiary = res.tertiary, !tertiary.isEmpty {
            let cleaned = stripChipPrefix(tertiary)
            if !isRadixLiteral(cleaned) || preferences.showBaseConversions {
                items.append(
                    PreviewChipItem(
                        id: "ter-\(cleaned)",
                        label: cleaned,
                        copyValue: cleaned,
                        tint: palette.fgMuted
                    )
                )
            }
        }

        return items
    }

    private func isRadixLiteral(_ value: String) -> Bool {
        let lower = value.lowercased()
        let unsigned = lower.hasPrefix("-") || lower.hasPrefix("+")
            ? String(lower.dropFirst())
            : lower
        return unsigned.hasPrefix("0x") || unsigned.hasPrefix("0b") || unsigned.hasPrefix("0o")
    }

    private func octalString(fromHexLiteral raw: String) -> String? {
        let lower = raw.lowercased()
        let isNegative = lower.hasPrefix("-")
        let body = isNegative ? String(lower.dropFirst()) : lower
        guard body.hasPrefix("0x"),
              let mag = UInt64(body.dropFirst(2), radix: 16)
        else {
            return nil
        }
        return (isNegative ? "-0o" : "0o") + String(mag, radix: 8)
    }

    private func previewChip(text: String, tint: Color, copyValue: String) -> some View {
        Button {
            haptics.evalSuccess()
            store.copyText(copyValue, label: "Copied \(copyValue)")
        } label: {
            Text(text)
                .scalkMonoFont(preferences.fontChoice, size: max(11, CGFloat(preferences.fontSize) - 4), weight: .medium, relativeTo: .caption2)
                .foregroundStyle(palette.fgPrimary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
        .scalkGlassPill(palette: palette, tint: tint.opacity(0.18), isActive: false, interactive: true)
        .contextMenu {
            Button {
                haptics.evalSuccess()
                store.copyText(copyValue, label: "Copied \(copyValue)")
            } label: {
                Label("Copy \(copyValue)", systemImage: "doc.on.doc")
            }
            Button {
                haptics.utilityTap()
                store.appendToken(copyValue)
            } label: {
                Label("Insert into Input", systemImage: "plus.circle")
            }
        }
    }

    private func formatSecondaryChip(_ raw: String, isExact: Bool) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("≈") || trimmed.hasPrefix("=") || trimmed.hasPrefix("~") {
            return trimmed
        }
        return (isExact ? "= " : "≈ ") + trimmed
    }

    private func stripChipPrefix(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["≈ ", "= ", "~ "] {
            if s.hasPrefix(prefix) {
                s = String(s.dropFirst(prefix.count))
                break
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Live Pinned Input Line

    private var liveInputBar: some View {
        let inputFontSize = CGFloat(preferences.fontSize)
        return HStack(spacing: 8) {
            Text("λ")
                .scalkMonoFont(preferences.fontChoice, size: inputFontSize, weight: .bold, relativeTo: .body)
                .foregroundStyle(palette.accent)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 1) {
                    if store.inputText.isEmpty {
                        Text("Tap keys or * 5 ␣ 6 =")
                            .scalkMonoFont(preferences.fontChoice, size: inputFontSize, relativeTo: .body)
                            .foregroundStyle(palette.fgMuted.opacity(0.6))
                    } else {
                        Text(
                            ScalkSyntaxHighlighter.highlight(
                                store.inputText,
                                palette: palette,
                                fontChoice: preferences.fontChoice,
                                fontSize: inputFontSize + 2
                            )
                        )
                    }

                    // GPU-composited blinking caret (isolated view; zero parent re-renders)
                    BlinkingCaretView(color: palette.accent, height: inputFontSize + 5)
                }
                .padding(.vertical, 8)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                haptics.utilityTap()
                withAnimation(.spring(duration: 0.28)) {
                    store.isScratchpadMode = true
                }
            }

            if !store.inputText.isEmpty {
                Button {
                    haptics.digitTap()
                    store.backspace()
                } label: {
                    Image(systemName: "delete.left.fill")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(palette.fgMuted)
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Backspace")
            }
        }
        .padding(.horizontal, 12)
        .scalkGlassSurface(palette: palette, cornerRadius: 16, tint: palette.bgActiveLine.opacity(0.12))
    }

    // MARK: - Full Scratchpad Editor Mode

    private var scratchpadEditorBody: some View {
        VStack(spacing: 0) {
            // Multi-line monospace scratchpad editor
            TextEditor(text: $store.bufferText)
                .focused($isScratchpadFocused)
                .scalkMonoFont(preferences.fontChoice, size: CGFloat(preferences.fontSize), relativeTo: .body)
                .foregroundStyle(palette.fgPrimary)
                .scrollContentBackground(.hidden)
                .background(palette.bgCanvas)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .padding(.horizontal, 12)
                .padding(.top, 4)

            // Live evaluated gutter strip for current scratchpad entries
            if !store.entries.isEmpty {
                Divider().overlay(palette.borderSubtle)
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(store.entries.suffix(6)) { entry in
                            if !entry.isComment, let res = entry.result {
                                HStack(spacing: 6) {
                                    Text(entry.expression)
                                        .scalkMonoFont(preferences.fontChoice, size: 12, relativeTo: .caption)
                                        .foregroundStyle(palette.fgMuted)
                                        .lineLimit(1)
                                    Spacer(minLength: 6)
                                    Text(res.ok ? "; => \(res.primary)" : "; ! \(res.error ?? "Error")")
                                        .scalkMonoFont(preferences.fontChoice, size: 12, weight: .bold, relativeTo: .caption)
                                        .foregroundStyle(res.ok ? palette.ok : palette.err)
                                        .lineLimit(1)
                                }
                                .onTapGesture {
                                    if res.ok {
                                        haptics.evalSuccess()
                                        store.copyText(res.primary, label: "Copied \(res.primary)")
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
                .frame(maxHeight: 130)
                .background(palette.bgChrome.opacity(0.7))
            }

            // Slim floating Liquid Glass keyboard accessory bar
            scratchpadAccessoryBar
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
        }
    }

    private var scratchpadAccessoryBar: some View {
        ScalkGlassContainer(spacing: 6, palette: palette) {
            HStack(spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        accessoryKey("(") {
                            store.bufferText.append("(")
                        }
                        accessoryKey(")") {
                            store.bufferText.append(")")
                        }
                        accessoryKey("␣") {
                            store.bufferText.append(" ")
                        }
                        accessoryKey("cv") {
                            onOpenConverter()
                        }
                        accessoryKey("f(x)=") {
                            store.bufferText.append("f(x) = ")
                        }
                        accessoryKey(";") {
                            store.toggleCommentInBuffer()
                        }
                        accessoryKey("ans") {
                            store.bufferText.append("ans")
                        }
                    }
                }

                Button {
                    haptics.equalsTap()
                    store.evaluateBuffer()
                    if store.lastError != nil {
                        haptics.evalError()
                    } else {
                        haptics.evalSuccess()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("Eval")
                            .scalkMonoFont(preferences.fontChoice, size: 13, weight: .bold, relativeTo: .caption)
                        Text("C-j")
                            .font(.caption2.weight(.medium))
                            .opacity(0.75)
                    }
                    .foregroundStyle(palette.isDark ? palette.bgCanvas : Color.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
                .scalkGlassPill(palette: palette, tint: palette.accent.opacity(0.85), isActive: true, interactive: true)
                .accessibilityLabel("Evaluate Buffer")

                Button {
                    haptics.utilityTap()
                    isScratchpadFocused = false
                    withAnimation(.spring(duration: 0.28)) {
                        store.isScratchpadMode = false
                    }
                } label: {
                    Image(systemName: "keyboard.chevron.compact.down")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.fgPrimary)
                        .frame(width: 34, height: 32)
                }
                .buttonStyle(.plain)
                .scalkGlassPill(palette: palette, isActive: false, interactive: true)
                .accessibilityLabel("Show Prefix Keypad")
            }
        }
    }

    private func accessoryKey(_ title: String, action: @escaping () -> Void) -> some View {
        Button {
            haptics.utilityTap()
            action()
        } label: {
            Text(title)
                .scalkMonoFont(preferences.fontChoice, size: 13, weight: .semibold, relativeTo: .caption)
                .foregroundStyle(palette.fgPrimary)
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .scalkGlassPill(palette: palette, isActive: false, interactive: true)
    }
}

/// Isolated GPU-composited blinking caret so cursor animation never triggers parent view re-renders
/// or global `withAnimation` transactions while sheets are presented.
private struct BlinkingCaretView: View {
    let color: Color
    let height: CGFloat

    @State private var isDimmed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        RoundedRectangle(cornerRadius: 1.5)
            .fill(color)
            .frame(width: 2.5, height: height)
            .opacity(reduceMotion ? 1.0 : (isDimmed ? 0.2 : 1.0))
            .onAppear {
                guard !reduceMotion else { return }
                isDimmed = true
            }
            .animation(
                reduceMotion ? nil : .easeInOut(duration: 0.55).repeatForever(autoreverses: true),
                value: isDimmed
            )
            .accessibilityHidden(true)
    }
}
