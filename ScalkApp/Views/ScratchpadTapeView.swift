// SPDX-License-Identifier: GPL-3.0-or-later
// 🄯 COPYLEFT 2027 william@theesfeld.net — scalk for iOS & iPadOS

import SwiftUI

/// Top flagship live scrollable Scratchpad Tape + collapsible full Scratchpad Editor Mode.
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
    @State private var scrollToBottomTrigger: Int = 0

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
                .padding(.horizontal, 12)
                .padding(.top, 4)
                .padding(.bottom, 4)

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

    // MARK: - Whisper-Clean Top Bar (≥44pt Targets, Independent Mode Pills)

    private var topUtilityBar: some View {
        HStack(spacing: 6) {
            if showSidebarToggle {
                Button {
                    haptics.utilityTap()
                    onToggleSidebar()
                } label: {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(palette.fgMuted)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Toggle Notebooks Sidebar")
            }

            // Borderless λ scalk menu trigger (houses Appearance, Notebooks, Help, Dynamic Island, I/O, Clear)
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

                Button {
                    haptics.utilityTap()
                    onOpenHelp()
                } label: {
                    Label("Quick Guide & Help", systemImage: "questionmark.circle")
                }

                if store.isLiveActivitySupported {
                    Button {
                        haptics.selectionChanged()
                        store.toggleLiveActivity(preferences: preferences, palette: palette)
                    } label: {
                        Label(
                            store.isLiveActivityPinned ? "Unpin Dynamic Island" : "Pin to Dynamic Island",
                            systemImage: store.isLiveActivityPinned ? "pin.slash" : "pin"
                        )
                    }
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
                    store.clearTapeWithUndo()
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
                .padding(.horizontal, 6)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("scalk Menu")

            Spacer(minLength: 4)

            // Independent Exact & Angle pills (≥44pt targets) + Dynamic Island pin pill ONLY when actively pinned
            ScalkGlassContainer(spacing: 6, palette: palette) {
                HStack(spacing: 6) {
                    Button {
                        preferences.exactMode.toggle()
                        store.applyPreferences(preferences)
                        haptics.selectionChanged()
                    } label: {
                        Text(preferences.exactModeLabel)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(preferences.exactMode ? palette.accent : palette.fgMuted)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .scalkGlassPill(
                                palette: palette,
                                tint: preferences.exactMode ? palette.accent.opacity(0.16) : nil,
                                isActive: preferences.exactMode,
                                interactive: true
                            )
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Toggle Exact or Float Mode, currently \(preferences.exactModeLabel)")

                    Button {
                        preferences.angleDeg.toggle()
                        store.applyPreferences(preferences)
                        haptics.selectionChanged()
                    } label: {
                        Text(preferences.angleModeLabel)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(preferences.angleDeg ? palette.warn : palette.fgMuted)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .scalkGlassPill(
                                palette: palette,
                                tint: preferences.angleDeg ? palette.warn.opacity(0.18) : nil,
                                isActive: preferences.angleDeg,
                                interactive: true
                            )
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Toggle Radians or Degrees, currently \(preferences.angleModeLabel)")

                    if store.isLiveActivityPinned {
                        Button {
                            haptics.selectionChanged()
                            store.toggleLiveActivity(preferences: preferences, palette: palette)
                        } label: {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(palette.ok)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .scalkGlassPill(
                                    palette: palette,
                                    tint: palette.ok.opacity(0.28),
                                    isActive: true,
                                    interactive: true
                                )
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Unpin Dynamic Island")
                        .transition(.scale.combined(with: .opacity))
                    }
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
                                TapeRowCardView(
                                    entry: entry,
                                    store: store,
                                    preferences: preferences,
                                    haptics: haptics,
                                    palette: palette
                                )
                                .id(entry.id)
                            }
                        }

                        Color.clear
                            .frame(height: 2)
                            .id("tape-bottom-anchor")
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 12)
                    .padding(.bottom, 10)
                }
                .mask(
                    VStack(spacing: 0) {
                        LinearGradient(
                            colors: [.clear, .black],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 16)
                        Color.black
                    }
                )
                .onChange(of: store.entries.count) { _, _ in
                    withAnimation(.easeOut(duration: 0.18)) {
                        proxy.scrollTo("tape-bottom-anchor", anchor: .bottom)
                    }
                }
                .onChange(of: scrollToBottomTrigger) { _, _ in
                    proxy.scrollTo("tape-bottom-anchor", anchor: .bottom)
                }
            }

            // Ephemeral toast / Undo Clear banner
            statusAndUndoBanner

            // Isolated live input child view so per-digit edits never re-render the tape ForEach
            LiveInputBarView(
                store: store,
                preferences: preferences,
                haptics: haptics,
                palette: palette,
                onBeginTyping: {
                    scrollToBottomTrigger += 1
                }
            )
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
        }
    }

    @ViewBuilder
    private var statusAndUndoBanner: some View {
        if store.canUndoClear {
            HStack(spacing: 8) {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .font(.caption)
                    .foregroundStyle(palette.warn)
                Text(store.lastUndoLabel ?? store.statusMessage ?? "Tape cleared")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.fgPrimary)
                Button {
                    haptics.utilityTap()
                    withAnimation(.easeOut(duration: 0.2)) {
                        store.undoLastClear()
                    }
                } label: {
                    Text("Undo")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(palette.accent.opacity(0.16)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Undo \(store.lastUndoLabel ?? "last change")")

                Button {
                    haptics.utilityTap()
                    withAnimation(.easeOut(duration: 0.15)) {
                        store.dismissUndo()
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(palette.fgMuted)
                        .frame(width: 24, height: 24)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss undo banner")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .scalkGlassPill(palette: palette, tint: palette.warn.opacity(0.14), isActive: false, interactive: false)
            .padding(.bottom, 6)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if let status = store.statusMessage, !status.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: status.lowercased().contains("hold") ? "hand.tap.fill" : "checkmark.circle.fill")
                    .font(.caption2)
                    .foregroundStyle(status.lowercased().contains("hold") ? palette.warn : palette.ok)
                Text(status)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(palette.fgPrimary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .scalkGlassPill(
                palette: palette,
                tint: (status.lowercased().contains("hold") ? palette.warn : palette.ok).opacity(0.18),
                isActive: false,
                interactive: false
            )
            .padding(.bottom, 6)
            .transition(.move(edge: .bottom).combined(with: .opacity))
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
                                .foregroundStyle(palette.fgPrimary.opacity(0.85))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 7)
                                .background(Capsule().fill(palette.bgSurface))
                                .overlay(
                                    Capsule().strokeBorder(
                                        palette.isHighContrast ? palette.borderControl : palette.borderSubtle,
                                        lineWidth: palette.isHighContrast ? 1.5 : 1
                                    )
                                )
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.vertical, 12)
    }

    // MARK: - Full Scratchpad Editor Mode

    private var scratchpadEditorBody: some View {
        VStack(spacing: 0) {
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

            scratchpadAccessoryBar
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
        }
    }

    private var scratchpadAccessoryBar: some View {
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

            ScalkGlassContainer(spacing: 6, palette: palette) {
                HStack(spacing: 6) {
                    Button {
                        store.evaluateBuffer()
                        if store.lastError != nil {
                            haptics.evalError()
                        } else {
                            haptics.equalsTap()
                        }
                    } label: {
                        Text("Eval")
                            .scalkMonoFont(preferences.fontChoice, size: 13, weight: .bold, relativeTo: .caption)
                            .foregroundStyle(palette.isDark ? palette.bgCanvas : Color.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .contentShape(Capsule())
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
                            .frame(width: 38, height: 34)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .scalkGlassPill(palette: palette, isActive: false, interactive: true)
                    .accessibilityLabel("Show Prefix Keypad")
                }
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
                .background(Capsule().fill(palette.bgSurface))
                .overlay(
                    Capsule().strokeBorder(
                        palette.isHighContrast ? palette.borderControl : palette.borderSubtle,
                        lineWidth: palette.isHighContrast ? 1.5 : 1
                    )
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Isolated Live Input Bar (Prevents Per-Digit Tape ForEach Re-renders)

private struct LiveInputBarView: View {
    @Bindable var store: ScalkSessionStore
    let preferences: AppPreferences
    let haptics: HapticsEngine
    let palette: ScalkPalette
    let onBeginTyping: @MainActor () -> Void

    private var formattedGhostAnswer: String? {
        guard preferences.showGhostPreview,
              !store.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let preview = store.previewResult,
              preview.ok,
              !preview.primary.isEmpty,
              !preview.primary.hasPrefix("#<fn ")
        else {
            return nil
        }
        let raw = preview.primary.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasPrefix("=") || raw.hasPrefix("≈") {
            return raw
        }
        return (preview.exact ? "= " : "≈ ") + raw
    }

    var body: some View {
        let inputFontSize = CGFloat(preferences.fontSize)
        HStack(spacing: 6) {
            Text("λ")
                .scalkMonoFont(preferences.fontChoice, size: inputFontSize, weight: .bold, relativeTo: .body)
                .foregroundStyle(palette.accent)
                .padding(.leading, 12)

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

                    BlinkingCaretView(color: palette.accent, height: inputFontSize + 5)
                }
                .padding(.vertical, 10)
            }
            .defaultScrollAnchor(.trailing)

            if let ghost = formattedGhostAnswer, let preview = store.previewResult {
                Button {
                    haptics.evalSuccess()
                    let copyVal = preview.copyAscii.isEmpty ? preview.primary : preview.copyAscii
                    store.copyText(copyVal, label: "Copied \(preview.primary)")
                } label: {
                    Text(ghost)
                        .scalkMonoFont(
                            preferences.fontChoice,
                            size: max(12, inputFontSize - 1),
                            weight: .semibold,
                            relativeTo: .callout
                        )
                        .foregroundStyle(palette.ok.opacity(0.58))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 135, alignment: .trailing)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Live preview \(ghost), tap to copy")
                .transition(.opacity)
            }

            if !store.inputText.isEmpty {
                Button {
                    haptics.digitTap()
                    store.backspace()
                } label: {
                    Image(systemName: "delete.left.fill")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(palette.fgMuted)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Backspace")
            } else {
                Spacer()
                    .frame(width: 10)
            }
        }
        .scalkGlassSurface(palette: palette, cornerRadius: 16, tint: palette.bgActiveLine.opacity(0.12))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .simultaneousGesture(
            DragGesture(minimumDistance: 24)
                .onEnded { value in
                    if value.translation.width < -28,
                       abs(value.translation.width) > abs(value.translation.height) * 1.4,
                       !store.inputText.isEmpty {
                        haptics.digitTap()
                        store.backspace()
                    }
                }
        )
        .onChange(of: store.inputText) { oldVal, newVal in
            if oldVal.isEmpty && !newVal.isEmpty {
                onBeginTyping()
            }
            if preferences.showGhostPreview {
                store.requestLivePreview(for: newVal)
            } else if store.previewResult != nil {
                store.requestLivePreview(for: "")
            }
        }
        .onChange(of: preferences.showGhostPreview) { _, enabled in
            if enabled {
                store.requestLivePreview(for: store.inputText)
            } else {
                store.requestLivePreview(for: "")
            }
        }
        .onChange(of: preferences.exactMode) { _, _ in
            if preferences.showGhostPreview && !store.inputText.isEmpty {
                store.requestLivePreview(for: store.inputText)
            }
        }
        .onChange(of: preferences.angleDeg) { _, _ in
            if preferences.showGhostPreview && !store.inputText.isEmpty {
                store.requestLivePreview(for: store.inputText)
            }
        }
    }
}

// MARK: - Reactive Tape Row Card (Inline Edit, Drag-to-Scrub, Swipe-to-Delete, Inline Plot, Drag & Drop)

private struct TapeRowCardView: View {
    let entry: TapeEntry
    let store: ScalkSessionStore
    let preferences: AppPreferences
    let haptics: HapticsEngine
    let palette: ScalkPalette

    @State private var isEditing = false
    @State private var editDraft = ""
    @FocusState private var isEditFieldFocused: Bool

    @State private var isPlotExpanded = false
    @State private var isScrubBarExpanded = false
    @State private var scrubScaleMultiplier: Double = 1.0

    // Direct long-press-and-drag horizontal scrubbing state
    @State private var isDirectScrubbing = false
    @State private var scrubBaselineTarget: ScrubTarget?
    @State private var lastScrubStepIndex: Int = 0
    @State private var activeScrubReadout: String?

    // Swipe-to-delete state
    @State private var swipeOffsetX: CGFloat = 0
    @State private var isDeleteRevealed = false

    private struct PreviewChipItem: Identifiable {
        let id: String
        let label: String
        let copyValue: String
        let tint: Color
    }

    private var plottableFunction: PlottableFunctionInfo? {
        PlottableFunctionInfo.detect(expression: entry.expression, result: entry.result)
    }

    private var scrubTarget: ScrubTarget? {
        guard !entry.isComment, plottableFunction == nil else { return nil }
        return ScrubTarget.detect(in: entry.expression)
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            if swipeOffsetX < -4 || isDeleteRevealed {
                Button(role: .destructive) {
                    performDelete()
                } label: {
                    Image(systemName: "trash.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .frame(width: 58)
                        .frame(maxHeight: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(palette.err)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Delete tape line")
            }

            rowCardContent
                .offset(x: swipeOffsetX)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 22)
                        .onChanged { value in
                            guard !isEditing, !isDirectScrubbing, !isPlotExpanded else { return }
                            let dx = value.translation.width
                            let dy = value.translation.height
                            guard abs(dx) > abs(dy) * 1.5 else { return }

                            if isDeleteRevealed {
                                swipeOffsetX = min(0, max(-140, -68 + dx))
                            } else if dx < 0 {
                                swipeOffsetX = max(-140, dx)
                            }
                        }
                        .onEnded { value in
                            guard !isEditing, !isDirectScrubbing, !isPlotExpanded else { return }
                            let dx = value.translation.width
                            let predicted = value.predictedEndTranslation.width
                            if (!isDeleteRevealed && (dx < -115 || predicted < -180)) ||
                                (isDeleteRevealed && dx < -70) {
                                performDelete()
                            } else if swipeOffsetX < -36 {
                                withAnimation(.spring(duration: 0.22)) {
                                    swipeOffsetX = -68
                                    isDeleteRevealed = true
                                }
                            } else {
                                withAnimation(.spring(duration: 0.22)) {
                                    swipeOffsetX = 0
                                    isDeleteRevealed = false
                                }
                            }
                        }
                )
        }
        .accessibilityAction(named: "Delete") {
            performDelete()
        }
    }

    @ViewBuilder
    private var rowCardContent: some View {
        let baseFontSize = CGFloat(preferences.fontSize)

        if entry.isComment {
            Text(entry.expression)
                .scalkMonoFont(preferences.fontChoice, size: baseFontSize - 1, italic: true, relativeTo: .body)
                .foregroundStyle(palette.tokComment)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 3)
                .padding(.horizontal, 6)
                .contentShape(Rectangle())
                .onTapGesture {
                    beginInlineEdit()
                }
        } else {
            VStack(alignment: .leading, spacing: 5) {
                if isEditing {
                    inlineEditorRow(baseFontSize: baseFontSize)
                } else {
                    expressionHeaderRow(baseFontSize: baseFontSize)
                    primaryAnswerRow(baseFontSize: baseFontSize)
                    rightAlignedPreviewChipsRow
                }

                if isScrubBarExpanded, let target = scrubTarget, !isEditing {
                    inlineScrubBar(target: target)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if isPlotExpanded, let fnInfo = plottableFunction, !isEditing {
                    InlinePlotCardView(
                        store: store,
                        preferences: preferences,
                        haptics: haptics,
                        palette: palette,
                        info: fnInfo,
                        revisionToken: store.bufferText,
                        onCollapse: {
                            withAnimation(.spring(duration: 0.24)) {
                                isPlotExpanded = false
                            }
                        }
                    )
                    .padding(.top, 4)
                    .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                }
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 10)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isDirectScrubbing ? palette.accent.opacity(0.14) : palette.bgActiveLine.opacity(0.32))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        isDirectScrubbing ? palette.accent.opacity(0.55) : Color.clear,
                        lineWidth: 1
                    )
            )
        }
    }

    // MARK: - Line 1: Expression (Left-Aligned) + Optional Scrub / Plot Indicator

    private func expressionHeaderRow(baseFontSize: CGFloat) -> some View {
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
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                if isDeleteRevealed {
                    withAnimation(.spring(duration: 0.2)) {
                        swipeOffsetX = 0
                        isDeleteRevealed = false
                    }
                } else {
                    beginInlineEdit()
                }
            }
            .gesture(directScrubGesture)

            if isDirectScrubbing, let readout = activeScrubReadout {
                Text(readout)
                    .scalkMonoFont(preferences.fontChoice, size: 11, weight: .bold, relativeTo: .caption2)
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(palette.accent.opacity(0.18)))
            } else if let target = scrubTarget, target.isAssignment {
                Button {
                    haptics.selectionChanged()
                    withAnimation(.spring(duration: 0.22)) {
                        isScrubBarExpanded.toggle()
                    }
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isScrubBarExpanded ? palette.accent : palette.fgMuted.opacity(0.75))
                        .frame(width: 28, height: 24)
                        .background(
                            Capsule()
                                .fill(isScrubBarExpanded ? palette.accent.opacity(0.16) : palette.bgSurface.opacity(0.75))
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Scrub value for \(entry.expression)")
            }
        }
    }

    // MARK: - Line 2: Primary Result (Strictly Right-Aligned Calculator Tape Style)

    @ViewBuilder
    private func primaryAnswerRow(baseFontSize: CGFloat) -> some View {
        if let res = entry.result {
            if res.ok {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Spacer(minLength: 0)

                    if plottableFunction != nil {
                        Button {
                            haptics.utilityTap()
                            withAnimation(.spring(duration: 0.26)) {
                                isPlotExpanded.toggle()
                            }
                        } label: {
                            Image(systemName: "chart.xyaxis.line")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(isPlotExpanded ? palette.bgCanvas : palette.accent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    Capsule()
                                        .fill(isPlotExpanded ? palette.accent : palette.bgSurface)
                                )
                                .overlay(
                                    Capsule()
                                        .strokeBorder(palette.accent.opacity(0.45), lineWidth: 1)
                                )
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(isPlotExpanded ? "Hide 2D Plot" : "Plot Function")
                    }

                    let dragPayload = res.copyAscii.isEmpty ? res.primary : res.copyAscii

                    Button {
                        haptics.utilityTap()
                        store.appendToken(res.copyScalar.isEmpty ? res.copyAscii : res.copyScalar)
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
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
                    .draggable(dragPayload)
                    .contextMenu {
                        resultContextMenu(res: res)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                HStack(spacing: 6) {
                    Spacer(minLength: 0)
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
                .frame(maxWidth: .infinity, alignment: .trailing)
                .contentShape(Rectangle())
                .onTapGesture {
                    beginInlineEdit()
                }
                .contextMenu {
                    Button {
                        beginInlineEdit()
                    } label: {
                        Label("Edit Line", systemImage: "pencil")
                    }
                    Button {
                        loadIntoInputBar()
                    } label: {
                        Label("Load into Input", systemImage: "arrow.down.to.line")
                    }
                    Divider()
                    Button(role: .destructive) {
                        performDelete()
                    } label: {
                        Label("Delete Line", systemImage: "trash")
                    }
                }
            }
        }
    }

    // MARK: - Line 3: Secondary / Base Preview Chips (Strictly Flush-Right, Solid Surface Capsules)

    @ViewBuilder
    private var rightAlignedPreviewChipsRow: some View {
        if let res = entry.result, res.ok {
            let chips = visiblePreviewChips(for: res)
            if !chips.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        Spacer(minLength: 0)
                        ForEach(chips) { chip in
                            previewChip(text: chip.label, tint: chip.tint, copyValue: chip.copyValue)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(chips) { chip in
                                previewChip(text: chip.label, tint: chip.tint, copyValue: chip.copyValue)
                            }
                        }
                    }
                    .defaultScrollAnchor(.trailing)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    // MARK: - Inline Expression Editor

    private func inlineEditorRow(baseFontSize: CGFloat) -> some View {
        HStack(spacing: 6) {
            TextField("Expression", text: $editDraft)
                .focused($isEditFieldFocused)
                .scalkMonoFont(preferences.fontChoice, size: baseFontSize, relativeTo: .body)
                .foregroundStyle(palette.fgPrimary)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.done)
                .onSubmit {
                    commitInlineEdit()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(palette.bgSurface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(palette.accent.opacity(0.7), lineWidth: 1)
                )

            Button {
                loadIntoInputBar()
            } label: {
                Image(systemName: "arrow.down.to.line")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.fgMuted)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(palette.bgSurface))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Load Expression into Keypad Input")

            Button {
                commitInlineEdit()
            } label: {
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(palette.isDark ? palette.bgCanvas : Color.white)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(palette.accent))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Save Edited Expression")

            Button {
                haptics.utilityTap()
                isEditFieldFocused = false
                isEditing = false
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.fgMuted)
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cancel Edit")
        }
    }

    // MARK: - Drag-to-Scrub Controls (Direct Hold-Drag + Inline Slider Bar)

    private var directScrubGesture: some Gesture {
        LongPressGesture(minimumDuration: 0.28)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onChanged { phase in
                switch phase {
                case .second(true, let drag):
                    if scrubBaselineTarget == nil {
                        guard let detected = scrubTarget else { return }
                        scrubBaselineTarget = detected
                        lastScrubStepIndex = 0
                        isDirectScrubbing = true
                        activeScrubReadout = detected.numberString
                        haptics.selectionChanged()
                    }
                    guard let baseline = scrubBaselineTarget, let drag else { return }
                    let pixelsPerStep: CGFloat = 14
                    let stepIndex = Int((drag.translation.width / pixelsPerStep).rounded())
                    if stepIndex != lastScrubStepIndex {
                        lastScrubStepIndex = stepIndex
                        applyScrubStep(baseline: baseline, stepDelta: stepIndex, scale: scrubScaleMultiplier)
                    }
                default:
                    break
                }
            }
            .onEnded { _ in
                if isDirectScrubbing {
                    isDirectScrubbing = false
                    scrubBaselineTarget = nil
                    activeScrubReadout = nil
                    lastScrubStepIndex = 0
                }
            }
    }

    private func inlineScrubBar(target: ScrubTarget) -> some View {
        HStack(spacing: 8) {
            Button {
                applyScrubStep(baseline: target, stepDelta: -1, scale: scrubScaleMultiplier)
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(palette.fgPrimary)
                    .frame(width: 30, height: 28)
                    .background(Capsule().fill(palette.bgSurface))
                    .overlay(Capsule().strokeBorder(palette.borderSubtle, lineWidth: 1))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Decrease value")

            InlineScrubTrack(
                palette: palette,
                label: target.numberString,
                onStart: {
                    scrubBaselineTarget = target
                    lastScrubStepIndex = 0
                },
                onStepDelta: { delta in
                    guard let baseline = scrubBaselineTarget else { return }
                    if delta != lastScrubStepIndex {
                        lastScrubStepIndex = delta
                        applyScrubStep(baseline: baseline, stepDelta: delta, scale: scrubScaleMultiplier)
                    }
                },
                onEnd: {
                    scrubBaselineTarget = nil
                    lastScrubStepIndex = 0
                }
            )

            Button {
                applyScrubStep(baseline: target, stepDelta: 1, scale: scrubScaleMultiplier)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(palette.fgPrimary)
                    .frame(width: 30, height: 28)
                    .background(Capsule().fill(palette.bgSurface))
                    .overlay(Capsule().strokeBorder(palette.borderSubtle, lineWidth: 1))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Increase value")

            // Step precision cycle: 0.1× / 1× / 10×
            Button {
                haptics.selectionChanged()
                if scrubScaleMultiplier < 0.5 {
                    scrubScaleMultiplier = 1.0
                } else if scrubScaleMultiplier < 5.0 {
                    scrubScaleMultiplier = 10.0
                } else {
                    scrubScaleMultiplier = 0.1
                }
            } label: {
                Text(scrubScaleLabel)
                    .scalkMonoFont(preferences.fontChoice, size: 10, weight: .semibold, relativeTo: .caption2)
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(palette.accent.opacity(0.14)))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cycle scrub step precision")
        }
        .padding(.top, 3)
    }

    private var scrubScaleLabel: String {
        if scrubScaleMultiplier < 0.5 { return "0.1×" }
        if scrubScaleMultiplier > 5.0 { return "10×" }
        return "1×"
    }

    private func applyScrubStep(baseline: ScrubTarget, stepDelta: Int, scale: Double) {
        let step = baseline.baseStep * scale
        let nextValue = baseline.value + Double(stepDelta) * step
        let formatted = baseline.format(nextValue, scale: scale)
        activeScrubReadout = formatted
        let updatedExpr = baseline.prefix + formatted + baseline.suffix
        if updatedExpr != entry.expression {
            haptics.scrubTick()
            store.updateEntryExpression(at: entry.id, newExpression: updatedExpr)
        }
    }

    // MARK: - Actions & Context Menu

    private func beginInlineEdit() {
        haptics.utilityTap()
        editDraft = entry.expression
        isEditing = true
        isEditFieldFocused = true
    }

    private func commitInlineEdit() {
        let cleaned = editDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        isEditFieldFocused = false
        isEditing = false
        guard !cleaned.isEmpty, cleaned != entry.expression else { return }
        haptics.equalsTap()
        store.updateEntryExpression(at: entry.id, newExpression: cleaned)
    }

    private func loadIntoInputBar() {
        haptics.utilityTap()
        isEditFieldFocused = false
        isEditing = false
        store.inputText = entry.expression
    }

    private func performDelete() {
        haptics.destructiveTap()
        withAnimation(.easeOut(duration: 0.2)) {
            swipeOffsetX = 0
            isDeleteRevealed = false
            store.deleteEntry(id: entry.id)
        }
    }

    @ViewBuilder
    private func resultContextMenu(res: ScalkEvalResult) -> some View {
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
            beginInlineEdit()
        } label: {
            Label("Edit Line", systemImage: "pencil")
        }
        Button {
            loadIntoInputBar()
        } label: {
            Label("Load into Input", systemImage: "arrow.down.to.line")
        }
        if scrubTarget != nil {
            Button {
                haptics.selectionChanged()
                withAnimation(.spring(duration: 0.22)) {
                    isScrubBarExpanded.toggle()
                }
            } label: {
                Label(isScrubBarExpanded ? "Hide Scrub Slider" : "Scrub Value", systemImage: "slider.horizontal.3")
            }
        }
        if plottableFunction != nil {
            Button {
                haptics.utilityTap()
                withAnimation(.spring(duration: 0.24)) {
                    isPlotExpanded.toggle()
                }
            } label: {
                Label(isPlotExpanded ? "Hide 2D Plot" : "Plot Function", systemImage: "chart.xyaxis.line")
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

        Divider()

        Button(role: .destructive) {
            performDelete()
        } label: {
            Label("Delete Line", systemImage: "trash")
        }
    }

    // MARK: - Preview Chip Formatting (Solid Surface Capsules, Zero Interactive Glass Inside ScrollView)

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

    private func previewChip(text: String, tint: Color, copyValue: String) -> some View {
        Button {
            haptics.evalSuccess()
            store.copyText(copyValue, label: "Copied \(copyValue)")
        } label: {
            Text(text)
                .scalkMonoFont(
                    preferences.fontChoice,
                    size: max(11, CGFloat(preferences.fontSize) - 4),
                    weight: .medium,
                    relativeTo: .caption2
                )
                .foregroundStyle(palette.fgPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    ZStack {
                        Capsule().fill(palette.bgSurface)
                        Capsule().fill(tint.opacity(palette.isHighContrast ? 0.22 : 0.12))
                    }
                )
                .overlay(
                    Capsule().strokeBorder(
                        palette.isHighContrast ? palette.borderControl : tint.opacity(0.35),
                        lineWidth: palette.isHighContrast ? 1.5 : 1
                    )
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .draggable(copyValue)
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
}

// MARK: - Inline Horizontal Scrub Track

private struct InlineScrubTrack: View {
    let palette: ScalkPalette
    let label: String
    let onStart: () -> Void
    let onStepDelta: (Int) -> Void
    let onEnd: () -> Void

    @State private var isDragging = false

    var body: some View {
        ZStack {
            Capsule()
                .fill(palette.bgSurface)
                .overlay(
                    Capsule().strokeBorder(
                        isDragging ? palette.accent : palette.borderSubtle,
                        lineWidth: isDragging ? 1.5 : 1
                    )
                )

            HStack(spacing: 6) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(palette.fgMuted.opacity(0.6))
                Text(label)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(isDragging ? palette.accent : palette.fgPrimary)
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(palette.fgMuted.opacity(0.6))
            }
            .padding(.horizontal, 10)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 28)
        .contentShape(Capsule())
        .gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { value in
                    if !isDragging {
                        isDragging = true
                        onStart()
                    }
                    let stepDelta = Int((value.translation.width / 12.0).rounded())
                    onStepDelta(stepDelta)
                }
                .onEnded { _ in
                    isDragging = false
                    onEnd()
                }
        )
        .accessibilityLabel("Drag left or right to scrub value \(label)")
    }
}

// MARK: - Scrubbable Number Parser

private struct ScrubTarget: Sendable, Equatable {
    let prefix: String
    let numberString: String
    let suffix: String
    let value: Double
    let decimalPlaces: Int
    let isAssignment: Bool

    var baseStep: Double {
        if decimalPlaces == 0 {
            let mag = abs(value)
            if mag >= 10_000 { return 100.0 }
            if mag >= 1_000 { return 10.0 }
            return 1.0
        }
        return pow(10.0, -Double(min(decimalPlaces, 6)))
    }

    func format(_ nextValue: Double, scale: Double) -> String {
        let extraPlaces = scale < 0.5 ? 1 : 0
        let places = min(6, decimalPlaces + extraPlaces)
        let cleaned = abs(nextValue) < 1e-12 ? 0.0 : nextValue
        if places == 0 {
            return String(Int64(cleaned.rounded()))
        }
        return String(format: "%.\(places)f", cleaned)
    }

    /// Detects a scrubbable numeric assignment (`rate = 0.0725`, `(define x 10)`)
    /// or primary numeric operand (`cv 100 fpm m/s`, `* 5 6`).
    static func detect(in expression: String) -> ScrubTarget? {
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // 1. Infix variable assignment: `name = <number>` (exclude function definitions `f(x) = ...`)
        if let eqIdx = expression.firstIndex(of: "="), !trimmed.hasPrefix("(") {
            let lhs = expression[..<eqIdx].trimmingCharacters(in: .whitespaces)
            if !lhs.isEmpty,
               !lhs.contains("("),
               !lhs.contains(" "),
               let first = lhs.first,
               first.isLetter || first == "_" {
                let rhsStart = expression.index(after: eqIdx)
                if let match = findFirstNumericLiteral(in: expression, startingAt: rhsStart) {
                    return ScrubTarget(
                        prefix: match.prefix,
                        numberString: match.numberString,
                        suffix: match.suffix,
                        value: match.value,
                        decimalPlaces: match.decimalPlaces,
                        isAssignment: true
                    )
                }
            }
        }

        // 2. Lisp variable assignment: `(define x 10)` or `(setq x 10)`
        if trimmed.hasPrefix("(define ") || trimmed.hasPrefix("(setq ") || trimmed.hasPrefix("(set! ") {
            if let match = findFirstNumericLiteral(in: expression, startingAt: expression.startIndex) {
                return ScrubTarget(
                    prefix: match.prefix,
                    numberString: match.numberString,
                    suffix: match.suffix,
                    value: match.value,
                    decimalPlaces: match.decimalPlaces,
                    isAssignment: true
                )
            }
        }

        // 3. General expression with a primary numeric operand (e.g. `cv 100 fpm m/s`, `* 5 6`)
        if let match = findFirstNumericLiteral(in: expression, startingAt: expression.startIndex) {
            return ScrubTarget(
                prefix: match.prefix,
                numberString: match.numberString,
                suffix: match.suffix,
                value: match.value,
                decimalPlaces: match.decimalPlaces,
                isAssignment: false
            )
        }

        return nil
    }

    private struct LiteralMatch {
        let prefix: String
        let numberString: String
        let suffix: String
        let value: Double
        let decimalPlaces: Int
    }

    private static func findFirstNumericLiteral(
        in text: String,
        startingAt startBound: String.Index
    ) -> LiteralMatch? {
        var idx = startBound
        let end = text.endIndex

        while idx < end {
            let ch = text[idx]
            // Stop at inline comments
            if ch == ";" || ch == "#" {
                return nil
            }
            if ch == "/" {
                let next = text.index(after: idx)
                if next < end && text[next] == "/" {
                    return nil
                }
            }

            let isSignBeforeDigit: Bool = {
                guard ch == "-" || ch == "+" else { return false }
                let next = text.index(after: idx)
                guard next < end, text[next].isNumber else { return false }
                if idx == text.startIndex { return true }
                let prev = text[text.index(before: idx)]
                return prev.isWhitespace || prev == "(" || prev == "[" || prev == "=" || prev == ","
            }()

            let isLeadingDigit: Bool = {
                guard ch.isNumber else { return false }
                if idx == text.startIndex { return true }
                let prev = text[text.index(before: idx)]
                return prev.isWhitespace || prev == "(" || prev == "[" || prev == "=" || prev == "," || prev == "*" || prev == "+" || prev == "-" || prev == "/" || prev == "^"
            }()

            if isSignBeforeDigit || isLeadingDigit {
                let numStart = idx
                var cur = text.index(after: idx)
                var sawDot = false
                var isRadixOrSci = false

                while cur < end {
                    let c = text[cur]
                    if c.isNumber {
                        cur = text.index(after: cur)
                    } else if c == "." && !sawDot {
                        let afterDot = text.index(after: cur)
                        if afterDot < end && text[afterDot].isNumber {
                            sawDot = true
                            cur = afterDot
                        } else {
                            break
                        }
                    } else if c == "x" || c == "X" || c == "b" || c == "B" || c == "o" || c == "O" || c == "e" || c == "E" {
                        isRadixOrSci = true
                        break
                    } else {
                        break
                    }
                }

                if !isRadixOrSci {
                    let raw = String(text[numStart..<cur])
                    if let parsed = Double(raw), parsed.isFinite {
                        let decimals: Int
                        if let dot = raw.firstIndex(of: ".") {
                            decimals = raw.distance(from: raw.index(after: dot), to: raw.endIndex)
                        } else {
                            decimals = 0
                        }
                        return LiteralMatch(
                            prefix: String(text[..<numStart]),
                            numberString: raw,
                            suffix: String(text[cur...]),
                            value: parsed,
                            decimalPlaces: decimals
                        )
                    }
                }
                idx = cur
                continue
            }

            idx = text.index(after: idx)
        }
        return nil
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
