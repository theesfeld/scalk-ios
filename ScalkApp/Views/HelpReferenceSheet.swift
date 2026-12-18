// SPDX-License-Identifier: GPL-3.0-or-later
// 🄯 COPYLEFT 2027 william@theesfeld.net — scalk for iOS & iPadOS

import SwiftUI

/// Full searchable Reference Card across built-in functions, units, CODATA constants,
/// 118 IUPAC periodic table elements, and Emacs/iPadOS hardware keyboard shortcuts.
public struct HelpReferenceSheet: View {
    @Bindable var store: ScalkSessionStore
    let preferences: AppPreferences
    let haptics: HapticsEngine
    let palette: ScalkPalette

    @Environment(\.dismiss) private var dismiss

    @State private var searchText: String = ""
    @State private var activeTab: ReferenceTab = .all

    private enum ReferenceTab: String, CaseIterable, Identifiable, Sendable {
        case all = "All"
        case keys = "Keys"
        case math = "Math"
        case symStats = "Sym/Stats"
        case eng = "Eng"
        case units = "Units"
        case constElem = "Const/Elem"

        var id: String { rawValue }
    }

    private struct ReferenceRow: Identifiable, Hashable, Sendable {
        let id: String
        let primary: String
        let detail: String
        let badge: String
        let snippet: String?
        let tab: ReferenceTab
    }

    private static let shortcutRows: [ReferenceRow] = [
        ReferenceRow(id: "key-eval", primary: "Ctrl+J  /  ⌘ Return", detail: "Evaluate current line or active scratchpad", badge: "Eval", snippet: nil, tab: .keys),
        ReferenceRow(id: "key-eval-all", primary: "⌘ ⇧ Return", detail: "Evaluate entire notebook top-to-bottom", badge: "Eval", snippet: nil, tab: .keys),
        ReferenceRow(id: "key-comment", primary: "⌘ /  or  ⌥ ;", detail: "Toggle `;` comment on current line(s)", badge: "Edit", snippet: nil, tab: .keys),
        ReferenceRow(id: "key-appearance", primary: "⌘ ,", detail: "Open Appearance, Themes & Settings", badge: "App", snippet: nil, tab: .keys),
        ReferenceRow(id: "key-import", primary: "⌘ O", detail: "Import .scalk, .txt, or .md notebook", badge: "File", snippet: nil, tab: .keys),
        ReferenceRow(id: "key-export", primary: "⌘ S", detail: "Export active notebook (.scalk)", badge: "File", snippet: nil, tab: .keys),
        ReferenceRow(id: "key-clear", primary: "⌘ K", detail: "Clear tape / reset session", badge: "Edit", snippet: nil, tab: .keys),
        ReferenceRow(id: "key-help", primary: "⌘ ?", detail: "Open this Help & Reference Card", badge: "Help", snippet: nil, tab: .keys),
        ReferenceRow(id: "key-prefix", primary: "* 5 ␣ 6 =", detail: "Bare prefix evaluation (`* 5 6` -> 30)", badge: "Syntax", snippet: "* 5 6", tab: .keys),
        ReferenceRow(id: "key-pemdas", primary: "(2 + 3) * 4 + 2^10", detail: "Standard PEMDAS infix math works natively", badge: "Syntax", snippet: "(2 + 3) * 4 + 2^10", tab: .keys),
        ReferenceRow(id: "key-fn", primary: "f(x) = x^2 + 2*x + 1", detail: "Algebraic function definition & call `f(5)`", badge: "Syntax", snippet: "f(x) = x^2 + 2*x + 1", tab: .keys),
        ReferenceRow(id: "key-cv", primary: "cv 100 fpm m/s", detail: "Dimensional unit conversion with SI/Imperial/HVAC units", badge: "Units", snippet: "cv 100 fpm m/s", tab: .keys),
    ]

    private var allRows: [ReferenceRow] {
        var rows: [ReferenceRow] = Self.shortcutRows

        for fn in store.catalog.functions {
            let catLower = fn.category.lowercased()
            let tab: ReferenceTab
            if catLower.contains("sym") || catLower.contains("stat") || catLower.contains("prob") {
                tab = .symStats
            } else if catLower.contains("eng") || catLower.contains("fin") || catLower.contains("dsp") {
                tab = .eng
            } else if catLower.contains("unit") {
                tab = .units
            } else if catLower.contains("sci") || catLower.contains("chem") {
                tab = .constElem
            } else {
                tab = .math
            }
            rows.append(
                ReferenceRow(
                    id: "ref-fn-\(fn.id)",
                    primary: fn.signature.isEmpty ? fn.name : fn.signature,
                    detail: fn.summary,
                    badge: fn.category.isEmpty ? "Math" : fn.category,
                    snippet: fn.snippet.isEmpty ? "\(fn.name) " : fn.snippet,
                    tab: tab
                )
            )
        }

        for unit in store.catalog.units {
            let sym = unit.symbol ?? unit.id
            let dim = unit.dimension.map { " [\($0)]" } ?? ""
            rows.append(
                ReferenceRow(
                    id: "ref-u-\(unit.id)",
                    primary: "\(sym) — \(unit.name)\(dim)",
                    detail: unit.summary.isEmpty ? unit.category : unit.summary,
                    badge: unit.category.isEmpty ? "Unit" : unit.category,
                    snippet: unit.snippet.isEmpty ? sym : unit.snippet,
                    tab: .units
                )
            )
        }

        for c in store.catalog.constants {
            let sym = c.symbol ?? c.id
            rows.append(
                ReferenceRow(
                    id: "ref-c-\(c.id)",
                    primary: c.signature.isEmpty ? sym : c.signature,
                    detail: c.summary.isEmpty ? c.name : c.summary,
                    badge: "CODATA",
                    snippet: c.snippet.isEmpty ? sym : c.snippet,
                    tab: .constElem
                )
            )
        }

        for el in store.catalog.elements {
            let massStr = String(format: "%.5g u", el.mass)
            rows.append(
                ReferenceRow(
                    id: "ref-el-\(el.number)",
                    primary: "\(el.number) \(el.symbol) — \(el.name) (\(massStr))",
                    detail: el.category,
                    badge: "Element",
                    snippet: "(element \"\(el.symbol)\")",
                    tab: .constElem
                )
            )
        }

        return rows
    }

    private var filteredRows: [ReferenceRow] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return allRows.filter { row in
            let matchesTab = (activeTab == .all) || (row.tab == activeTab)
            guard matchesTab else { return false }
            if q.isEmpty { return true }
            return row.primary.lowercased().contains(q)
                || row.detail.lowercased().contains(q)
                || row.badge.lowercased().contains(q)
        }
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Filter pill strip
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(ReferenceTab.allCases) { tab in
                            let selected = activeTab == tab
                            Button {
                                haptics.selectionChanged()
                                activeTab = tab
                            } label: {
                                Text(tab.rawValue)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(selected ? palette.accent : palette.fgPrimary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                            }
                            .buttonStyle(.plain)
                            .scalkGlassPill(
                                palette: palette,
                                tint: selected ? palette.accent.opacity(0.24) : nil,
                                isActive: selected,
                                interactive: true
                            )
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }

                // Result count micro-bar
                HStack {
                    Text("\(filteredRows.count) entries · tap any item to insert")
                        .font(.caption2)
                        .foregroundStyle(palette.fgMuted)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 6)

                List {
                    ForEach(filteredRows) { row in
                        Button {
                            if let snippet = row.snippet {
                                haptics.utilityTap()
                                store.appendToken(snippet)
                                dismiss()
                            } else {
                                haptics.evalSuccess()
                                store.copyText(row.primary, label: "Copied shortcut")
                            }
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(row.primary)
                                        .scalkMonoFont(preferences.fontChoice, size: 13.5, weight: .bold, relativeTo: .callout)
                                        .foregroundStyle(row.tab == .keys ? palette.accent : palette.fgPrimary)
                                    if !row.detail.isEmpty {
                                        Text(row.detail)
                                            .font(.caption)
                                            .foregroundStyle(palette.fgMuted)
                                            .lineLimit(2)
                                    }
                                }
                                Spacer(minLength: 6)
                                Text(row.badge)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(palette.fgMuted)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(
                                        Capsule().fill(palette.bgActiveLine.opacity(0.7))
                                    )
                            }
                            .padding(.vertical, 3)
                        }
                        .listRowBackground(palette.bgSurface.opacity(0.5))
                    }

                    // Copyleft & license notice at bottom of reference list
                    VStack(spacing: 3) {
                        Text("\(ScalkBranding.glyph) \(ScalkBranding.appName) · \(ScalkBranding.copyleftNotice)")
                            .font(.caption2)
                            .foregroundStyle(palette.fgMuted)
                        Text(ScalkBranding.licenseName)
                            .font(.caption2)
                            .foregroundStyle(palette.fgMuted.opacity(0.75))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .listRowBackground(Color.clear)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(palette.bgCanvas)
            }
            .background(palette.bgCanvas.ignoresSafeArea())
            .searchable(text: $searchText, prompt: "Search functions, units, constants, elements, shortcuts…")
            .navigationTitle("scalk Reference")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
