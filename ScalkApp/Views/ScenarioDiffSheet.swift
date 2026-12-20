// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

import SwiftUI

/// Side-by-side Scenario Snapshot Comparison sheet ("Option A vs Option B").
/// Lets users capture named immutable snapshots of the active notebook, compare any two snapshots
/// (or any snapshot against the current Live Tape) with exact & percentage delta pills,
/// and restore or delete snapshots in 1 tap.
public struct ScenarioDiffSheet: View {
    @Bindable var store: ScalkSessionStore
    let preferences: AppPreferences
    let haptics: HapticsEngine
    let palette: ScalkPalette

    @Environment(\.dismiss) private var dismiss
    @FocusState private var isNameFieldFocused: Bool

    @State private var snapshotNameDraft: String = ""
    @State private var lhsSnapshotID: UUID?
    /// `nil` represents comparing against the active **Live Tape**.
    @State private var rhsSnapshotID: UUID? = nil
    @State private var showChangedOnly: Bool = false
    @State private var restoringSnapshot: ScalkNotebookSnapshot?
    @State private var deletingSnapshot: ScalkNotebookSnapshot?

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

    private var snapshots: [ScalkNotebookSnapshot] {
        store.activeNotebook.snapshots
    }

    private var selectedLHS: ScalkNotebookSnapshot? {
        if let id = lhsSnapshotID, let match = snapshots.first(where: { $0.id == id }) {
            return match
        }
        return snapshots.first
    }

    private var selectedRHS: ScalkNotebookSnapshot? {
        guard let id = rhsSnapshotID else { return nil }
        return snapshots.first(where: { $0.id == id })
    }

    private var allDiffRows: [ScalkSnapshotDiffRow] {
        guard let lhs = selectedLHS else { return [] }
        return store.diffSnapshots(lhs: lhs, rhs: selectedRHS)
    }

    private var visibleDiffRows: [ScalkSnapshotDiffRow] {
        if showChangedOnly {
            return allDiffRows.filter(\.changed)
        }
        return allDiffRows
    }

    private var changedCount: Int {
        allDiffRows.filter(\.changed).count
    }

    private var lhsTitle: String {
        selectedLHS?.name ?? "Snapshot A"
    }

    private var rhsTitle: String {
        selectedRHS?.name ?? "Live Tape"
    }

    private var defaultNewSnapshotName: String {
        "Option \(snapshots.count + 1)"
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    saveCurrentSnapshotCard

                    if snapshots.isEmpty {
                        emptySnapshotsCard
                    } else {
                        comparisonPickerCard
                        diffResultsSection
                        savedSnapshotsSection
                    }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(palette.bgCanvas.ignoresSafeArea())
            .navigationTitle("Compare Scenarios")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        isNameFieldFocused = false
                        dismiss()
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        isNameFieldFocused = false
                    }
                    .fontWeight(.semibold)
                }
            }
            .alert(
                "Restore \"\(restoringSnapshot?.name ?? "Snapshot")\"?",
                isPresented: Binding(
                    get: { restoringSnapshot != nil },
                    set: { if !$0 { restoringSnapshot = nil } }
                )
            ) {
                Button("Cancel", role: .cancel) {
                    restoringSnapshot = nil
                }
                Button("Restore") {
                    if let snap = restoringSnapshot {
                        haptics.evalSuccess()
                        store.restoreScenarioSnapshot(id: snap.id)
                        store.showStatus("Restored \(snap.name)")
                    }
                    restoringSnapshot = nil
                }
            } message: {
                Text("This replaces the current live tape in \"\(store.activeNotebook.title)\" with the saved snapshot. You can Undo afterward.")
            }
            .alert(
                "Delete \"\(deletingSnapshot?.name ?? "Snapshot")\"?",
                isPresented: Binding(
                    get: { deletingSnapshot != nil },
                    set: { if !$0 { deletingSnapshot = nil } }
                )
            ) {
                Button("Cancel", role: .cancel) {
                    deletingSnapshot = nil
                }
                Button("Delete", role: .destructive) {
                    if let snap = deletingSnapshot {
                        deleteSnapshot(snap)
                    }
                    deletingSnapshot = nil
                }
            } message: {
                Text("This removes the saved scenario snapshot from this notebook.")
            }
        }
        .onAppear {
            syncSelections()
        }
        .onChange(of: snapshots.map(\.id)) { _, _ in
            syncSelections()
        }
    }

    // MARK: - 1-Tap Save Current Snapshot Card

    private var saveCurrentSnapshotCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("CAPTURE CURRENT TAPE")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(palette.fgMuted)
                Spacer()
                Text(store.activeNotebook.title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .lineLimit(1)
            }

            HStack(spacing: 8) {
                TextField(defaultNewSnapshotName, text: $snapshotNameDraft)
                    .focused($isNameFieldFocused)
                    .submitLabel(.done)
                    .onSubmit { saveCurrentSnapshot() }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.fgPrimary)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(palette.bgCanvas.opacity(palette.isDark ? 0.6 : 0.92))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                isNameFieldFocused ? palette.accent : palette.borderSubtle,
                                lineWidth: isNameFieldFocused ? 1.5 : 1
                            )
                    )

                Button {
                    saveCurrentSnapshot()
                } label: {
                    Label("Save", systemImage: "camera.aperture")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.isDark ? palette.bgCanvas : Color.white)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(palette.accent)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(ScenarioTapButtonStyle())
                .accessibilityLabel("Save current tape as scenario snapshot")
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(palette.bgSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(palette.isHighContrast ? palette.borderControl : palette.borderSubtle, lineWidth: 1)
        )
    }

    // MARK: - Empty State

    private var emptySnapshotsCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "square.split.2x1")
                .font(.largeTitle)
                .foregroundStyle(palette.accent)

            Text("No Scenarios Saved Yet")
                .font(.headline.weight(.semibold))
                .foregroundStyle(palette.fgPrimary)

            Text("Save your current tape as \"Option A\", tweak variables like rate, dimensions, or quantities, then compare every downstream answer side-by-side with exact & % deltas.")
                .font(.caption)
                .foregroundStyle(palette.fgMuted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                saveCurrentSnapshot()
            } label: {
                Label("Save Current Tape as Option 1", systemImage: "plus.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(Capsule().fill(palette.accent.opacity(0.16)))
                    .overlay(Capsule().strokeBorder(palette.accent.opacity(0.38), lineWidth: 1))
                    .contentShape(Capsule())
            }
            .buttonStyle(ScenarioTapButtonStyle())
        }
        .frame(maxWidth: .infinity)
        .padding(22)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(palette.bgSurface.opacity(0.75))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(palette.isHighContrast ? palette.borderControl : palette.borderSubtle, lineWidth: 1)
        )
    }

    // MARK: - Option A vs Option B Picker Card

    private var comparisonPickerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("OPTION A VS OPTION B")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(palette.fgMuted)
                Spacer()
                if changedCount > 0 {
                    Text("\(changedCount) changed")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(palette.ok)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(palette.ok.opacity(0.15)))
                } else {
                    Text("Identical")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.fgMuted)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(palette.bgActiveLine.opacity(0.75)))
                }
            }

            HStack(spacing: 8) {
                // Baseline A Menu
                Menu {
                    ForEach(snapshots) { snap in
                        Button {
                            haptics.selectionChanged()
                            lhsSnapshotID = snap.id
                        } label: {
                            if snap.id == selectedLHS?.id {
                                Label(snap.name, systemImage: "checkmark")
                            } else {
                                Text(snap.name)
                            }
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("BASELINE A")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(palette.fgMuted)
                        HStack(spacing: 4) {
                            Text(lhsTitle)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.fgPrimary)
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.accent)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(palette.bgCanvas.opacity(palette.isDark ? 0.55 : 0.9))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(palette.borderSubtle, lineWidth: 1)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .accessibilityLabel("Baseline scenario A, currently \(lhsTitle)")

                // Swap button (enabled when comparing two saved snapshots)
                Button {
                    guard let lhsID = selectedLHS?.id, let rhsID = rhsSnapshotID else { return }
                    haptics.utilityTap()
                    lhsSnapshotID = rhsID
                    rhsSnapshotID = lhsID
                } label: {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(rhsSnapshotID != nil ? palette.accent : palette.fgMuted.opacity(0.5))
                        .frame(width: 36, height: 36)
                        .background(
                            Circle().fill(
                                rhsSnapshotID != nil
                                    ? palette.accent.opacity(0.14)
                                    : palette.bgActiveLine.opacity(0.45)
                            )
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(ScenarioTapButtonStyle())
                .disabled(rhsSnapshotID == nil)
                .accessibilityLabel("Swap Scenario A and Scenario B")

                // Compare B Menu (Live Tape or any saved snapshot)
                Menu {
                    Button {
                        haptics.selectionChanged()
                        rhsSnapshotID = nil
                    } label: {
                        if rhsSnapshotID == nil {
                            Label("Live Tape", systemImage: "checkmark")
                        } else {
                            Label("Live Tape", systemImage: "waveform.path.ecg")
                        }
                    }

                    Divider()

                    ForEach(snapshots) { snap in
                        Button {
                            haptics.selectionChanged()
                            rhsSnapshotID = snap.id
                        } label: {
                            if snap.id == rhsSnapshotID {
                                Label(snap.name, systemImage: "checkmark")
                            } else {
                                Text(snap.name)
                            }
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("COMPARE B")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(rhsSnapshotID == nil ? palette.ok : palette.fgMuted)
                        HStack(spacing: 4) {
                            Text(rhsTitle)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.fgPrimary)
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.accent)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(palette.bgCanvas.opacity(palette.isDark ? 0.55 : 0.9))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                rhsSnapshotID == nil ? palette.ok.opacity(0.45) : palette.borderSubtle,
                                lineWidth: 1
                            )
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .accessibilityLabel("Compare scenario B, currently \(rhsTitle)")
            }

            // All vs Changed Filter Picker
            Picker("Diff Filter", selection: $showChangedOnly) {
                Text("All Lines (\(allDiffRows.count))").tag(false)
                Text("Changed Only (\(changedCount))").tag(true)
            }
            .pickerStyle(.segmented)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(palette.bgSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(palette.isHighContrast ? palette.borderControl : palette.borderSubtle, lineWidth: 1)
        )
    }

    // MARK: - Side-by-Side Diff Results

    private var diffResultsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("RESULTS COMPARISON")
                .font(.caption2.weight(.bold))
                .foregroundStyle(palette.fgMuted)

            if visibleDiffRows.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: showChangedOnly ? "checkmark.seal" : "doc.text")
                        .font(.title3)
                        .foregroundStyle(palette.fgMuted)
                    Text(showChangedOnly ? "No Differences Found" : "No Evaluated Results")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.fgPrimary)
                    Text(
                        showChangedOnly
                            ? "Every evaluated result in \"\(lhsTitle)\" and \"\(rhsTitle)\" matches."
                            : "Evaluate expressions on the tape before capturing a snapshot."
                    )
                    .font(.caption)
                    .foregroundStyle(palette.fgMuted)
                    .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(18)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(palette.bgSurface.opacity(0.7))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(palette.borderSubtle, lineWidth: 1)
                )
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(visibleDiffRows) { row in
                        diffRowCard(row)
                    }
                }
            }
        }
    }

    private func diffRowCard(_ row: ScalkSnapshotDiffRow) -> some View {
        let deltaTone = deltaColor(for: row)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(
                    ScalkSyntaxHighlighter.highlight(
                        row.expression,
                        palette: palette,
                        fontChoice: preferences.fontChoice,
                        fontSize: 13
                    )
                )
                .lineLimit(2)

                Spacer(minLength: 6)

                if row.changed {
                    HStack(spacing: 5) {
                        if let delta = row.deltaText, !delta.isEmpty {
                            deltaPill(delta, color: deltaTone)
                        }
                        if let pct = row.percentDeltaText, !pct.isEmpty {
                            deltaPill(pct, color: deltaTone)
                        }
                        if (row.deltaText?.isEmpty ?? true) && (row.percentDeltaText?.isEmpty ?? true) {
                            deltaPill("Changed", color: palette.accent)
                        }
                    }
                }
            }

            Divider().overlay(palette.borderSubtle.opacity(0.7))

            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(lhsTitle)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.fgMuted)
                        .lineLimit(1)
                    Text(displayValue(row.lhsResult))
                        .scalkMonoFont(preferences.fontChoice, size: 14, weight: .semibold, relativeTo: .callout)
                        .monospacedDigit()
                        .foregroundStyle(palette.fgPrimary.opacity(row.changed ? 0.85 : 0.95))
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Rectangle()
                    .fill(palette.borderSubtle.opacity(0.65))
                    .frame(width: 1)
                    .padding(.vertical, 2)

                VStack(alignment: .leading, spacing: 2) {
                    Text(rhsTitle)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(row.changed ? deltaTone : palette.fgMuted)
                        .lineLimit(1)
                    Text(displayValue(row.rhsResult))
                        .scalkMonoFont(preferences.fontChoice, size: 14, weight: .bold, relativeTo: .callout)
                        .monospacedDigit()
                        .foregroundStyle(row.changed ? palette.ok : palette.fgPrimary.opacity(0.95))
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(row.changed ? palette.bgSurface : palette.bgSurface.opacity(0.65))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    row.changed
                        ? deltaTone.opacity(palette.isHighContrast ? 0.85 : 0.42)
                        : (palette.isHighContrast ? palette.borderControl : palette.borderSubtle),
                    lineWidth: row.changed ? 1.25 : 1
                )
        )
        .accessibilityElement(children: .combine)
    }

    private func deltaPill(_ text: String, color: Color) -> some View {
        Text(text)
            .scalkMonoFont(preferences.fontChoice, size: 11.5, weight: .bold, relativeTo: .caption2)
            .monospacedDigit()
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.16)))
            .overlay(Capsule().strokeBorder(color.opacity(0.38), lineWidth: 1))
            .lineLimit(1)
    }

    private func deltaColor(for row: ScalkSnapshotDiffRow) -> Color {
        if let delta = row.deltaText?.trimmingCharacters(in: .whitespacesAndNewlines), !delta.isEmpty {
            if delta.hasPrefix("-") || delta.hasPrefix("−") {
                return palette.warn
            }
            if delta.hasPrefix("+") {
                return palette.ok
            }
        }
        if let pct = row.percentDeltaText?.trimmingCharacters(in: .whitespacesAndNewlines), !pct.isEmpty {
            if pct.hasPrefix("-") || pct.hasPrefix("−") {
                return palette.warn
            }
            if pct.hasPrefix("+") {
                return palette.ok
            }
        }
        return palette.accent
    }

    private func displayValue(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "—" }
        return ScalkNumberDisplayFormatter.format(trimmed, style: preferences.thousandsSeparator)
    }

    // MARK: - Saved Snapshots Management

    private var savedSnapshotsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("SAVED SNAPSHOTS")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(palette.fgMuted)
                Spacer()
                Text("\(snapshots.count)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.fgMuted)
            }

            VStack(spacing: 8) {
                ForEach(snapshots) { snap in
                    let isA = snap.id == selectedLHS?.id
                    let isB = snap.id == rhsSnapshotID
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(snap.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.fgPrimary)
                                    .lineLimit(1)
                                if isA {
                                    roleBadge("A", color: palette.accent)
                                }
                                if isB {
                                    roleBadge("B", color: palette.ok)
                                }
                            }
                            HStack(spacing: 4) {
                                Text("\(snap.lines.count) result\(snap.lines.count == 1 ? "" : "s")")
                                Text("·")
                                Text(snap.createdAt, style: .relative)
                                Text("ago")
                            }
                            .font(.caption2)
                            .foregroundStyle(palette.fgMuted)
                            .lineLimit(1)
                        }

                        Spacer(minLength: 6)

                        Button {
                            haptics.utilityTap()
                            restoringSnapshot = snap
                        } label: {
                            Label("Restore", systemImage: "arrow.uturn.backward")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 10)
                                .frame(minHeight: 36)
                                .background(Capsule().fill(palette.accent.opacity(0.14)))
                                .overlay(Capsule().strokeBorder(palette.accent.opacity(0.32), lineWidth: 1))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(ScenarioTapButtonStyle())
                        .accessibilityLabel("Restore \(snap.name) to live tape")

                        Button(role: .destructive) {
                            haptics.utilityTap()
                            deletingSnapshot = snap
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.err)
                                .frame(width: 36, height: 36)
                                .background(Circle().fill(palette.err.opacity(0.12)))
                                .contentShape(Circle())
                        }
                        .buttonStyle(ScenarioTapButtonStyle())
                        .accessibilityLabel("Delete \(snap.name)")
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(palette.bgSurface.opacity(0.75))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(palette.borderSubtle, lineWidth: 1)
                    )
                }
            }
        }
    }

    private func roleBadge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(Capsule().fill(color.opacity(0.16)))
    }

    // MARK: - Actions

    private func saveCurrentSnapshot() {
        isNameFieldFocused = false
        let trimmed = snapshotNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? defaultNewSnapshotName : trimmed
        let saved = store.saveScenarioSnapshot(name: name)
        haptics.evalSuccess()
        snapshotNameDraft = ""
        if lhsSnapshotID == nil {
            lhsSnapshotID = saved.id
            rhsSnapshotID = nil
        } else if rhsSnapshotID != nil {
            rhsSnapshotID = saved.id
        }
        store.showStatus("Saved snapshot \"\(saved.name)\"")
    }

    private func deleteSnapshot(_ snap: ScalkNotebookSnapshot) {
        haptics.destructiveTap()
        store.deleteScenarioSnapshot(id: snap.id)
        if lhsSnapshotID == snap.id {
            lhsSnapshotID = store.activeNotebook.snapshots.first?.id
        }
        if rhsSnapshotID == snap.id {
            rhsSnapshotID = nil
        }
    }

    private func syncSelections() {
        let ids = Set(snapshots.map(\.id))
        if let lhs = lhsSnapshotID, !ids.contains(lhs) {
            lhsSnapshotID = snapshots.first?.id
        } else if lhsSnapshotID == nil {
            lhsSnapshotID = snapshots.first?.id
        }
        if let rhs = rhsSnapshotID, !ids.contains(rhs) {
            rhsSnapshotID = nil
        }
    }
}

private struct ScenarioTapButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1.0)
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}
