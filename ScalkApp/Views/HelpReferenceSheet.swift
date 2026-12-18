// SPDX-License-Identifier: GPL-3.0-or-later
// 🄯 COPYLEFT 2027 william@theesfeld.net — scalk for iOS & iPadOS

import SwiftUI

/// Interactive iOS & iPadOS Help Guide and searchable Reference Card covering
/// prefix math, custom functions, unit conversions, calculus/CAS, notebooks,
/// built-in functions, CODATA constants, and the 118 IUPAC elements.
public struct HelpReferenceSheet: View {
    @Bindable var store: ScalkSessionStore
    let preferences: AppPreferences
    let haptics: HapticsEngine
    let palette: ScalkPalette

    @Environment(\.dismiss) private var dismiss

    @State private var searchText: String = ""
    @State private var activeTab: ReferenceTab = .guide

    private enum ReferenceTab: String, CaseIterable, Identifiable, Sendable {
        case guide = "Guide"
        case math = "Math"
        case symStats = "Sym/Stats"
        case eng = "Eng"
        case units = "Units"
        case constElem = "Const/Elem"
        case all = "All"

        var id: String { rawValue }
    }

    private struct GuideExample: Identifiable, Hashable, Sendable {
        let id: String
        let code: String
        let resultHint: String
        let note: String
    }

    private struct GuideCard: Identifiable, Hashable, Sendable {
        let id: String
        let icon: String
        let title: String
        let summary: String
        let tips: [String]
        let examples: [GuideExample]
    }

    private struct ReferenceRow: Identifiable, Hashable, Sendable {
        let id: String
        let primary: String
        let detail: String
        let badge: String
        let snippet: String
        let tab: ReferenceTab
    }

    private static let guideCards: [GuideCard] = [
        GuideCard(
            id: "guide-basics",
            icon: "plus.forwardslash.minus",
            title: "Prefix Math & the Keypad",
            summary: "Put the operator first, then separate your numbers with the ␣ space key and tap =. Standard parentheses and PEMDAS math work too.",
            tips: [
                "Operators (+, −, ×, ÷, ^) automatically insert a space after themselves.",
                "Tap ␣ space between numbers: tap ×, 5, ␣, 6, = to get 30.",
                "Hold the . key to type an exact fraction slash / (like 1/3).",
                "Tap C to clear your current line, or hold AC to clear the whole tape.",
                "Swipe down on the keypad (or tap ⌨) to open the full multi-line Scratchpad Editor."
            ],
            examples: [
                GuideExample(id: "ex-mul", code: "* 5 6", resultHint: "30", note: "Operator first, then numbers"),
                GuideExample(id: "ex-frac", code: "+ 1/3 1/6", resultHint: "1/2", note: "Exact fractions with zero rounding"),
                GuideExample(id: "ex-nest", code: "* (+ 2 3) 4", resultHint: "20", note: "Nest steps with ( )"),
                GuideExample(id: "ex-pemdas", code: "(2 + 3) * 4 + 2^10", resultHint: "1044", note: "Regular PEMDAS also works")
            ]
        ),
        GuideCard(
            id: "guide-functions",
            icon: "function",
            title: "Making & Running Functions",
            summary: "Define reusable equations or multi-step functions right in the scratchpad, then call them anytime in your notebook or browse them in the fx drawer.",
            tips: [
                "Equation style: type f(x) = x^2 and tap = to save it, then run f(5).",
                "Multi-argument functions separate inputs with commas, like hyp(a, b) = sqrt(a^2 + b^2).",
                "Lisp style also works: (defun area (r) (* pi (^ r 2))) then (area 3).",
                "Save named variables with = (like rate = 0.0725), or tap ans to reuse your last answer.",
                "Tap fx above the keypad to inspect your saved functions and insert built-ins."
            ],
            examples: [
                GuideExample(id: "ex-fn-def", code: "f(x) = x^2", resultHint: "defines f(x)", note: "Define an equation function"),
                GuideExample(id: "ex-fn-call", code: "f(5)", resultHint: "25", note: "Run your function"),
                GuideExample(id: "ex-fn-multi", code: "hyp(a, b) = sqrt(a^2 + b^2)", resultHint: "defines hyp", note: "Two-input function"),
                GuideExample(id: "ex-fn-defun", code: "(defun area (r) (* pi (^ r 2)))", resultHint: "defines area", note: "Lisp defun syntax"),
                GuideExample(id: "ex-var", code: "rate = 0.0725", resultHint: "0.0725", note: "Store a reusable variable")
            ]
        ),
        GuideCard(
            id: "guide-units",
            icon: "arrow.left.arrow.right",
            title: "Unit Conversions",
            summary: "Convert length, speed, airflow (fpm, m/s), temperature, pressure, power, energy, and more—either with the visual cv sheet or inline.",
            tips: [
                "Tap cv above the keypad to open the interactive Unit Converter.",
                "You can type cv, conv, or convert interchangeably.",
                "Compound engineering units like fpm, m/s, BTU/h, psi, and kPa are built in."
            ],
            examples: [
                GuideExample(id: "ex-cv-fpm", code: "cv 100 fpm m/s", resultHint: "0.508 m/s", note: "Feet per minute to m/s"),
                GuideExample(id: "ex-cv-temp", code: "cv 72 degF degC", resultHint: "22.222 °C", note: "Temperature conversion"),
                GuideExample(id: "ex-cv-dist", code: "conv 5 mi km", resultHint: "8.04672 km", note: "Miles to kilometers"),
                GuideExample(id: "ex-cv-hvac", code: "cv 12000 BTU/h kW", resultHint: "3.51685 kW", note: "HVAC cooling capacity")
            ]
        ),
        GuideCard(
            id: "guide-cas",
            icon: "sum",
            title: "Calculus, Stats, Matrices & Science",
            summary: "scalk runs an arbitrary-precision math and computer-algebra core offline right on your device.",
            tips: [
                "Use sym-deriv for symbolic derivatives, deriv/integrate for calculus, and solve-quad for quadratics.",
                "Complex numbers use i (for example: * (+ 3 4i) (- 3 4i)).",
                "Look up any of the 118 elements with (element \"Fe\") or browse the Const/Elem tab."
            ],
            examples: [
                GuideExample(id: "ex-diff", code: "(sym-deriv '(expt x 3) 'x)", resultHint: "(* 3 (expt x 2))", note: "Symbolic derivative"),
                GuideExample(id: "ex-int", code: "(integrate (fn (x) (^ x 2)) 0 3)", resultHint: "9", note: "Definite integral from 0 to 3"),
                GuideExample(id: "ex-stats", code: "(mean [10 20 35 55])", resultHint: "30", note: "Average of a vector"),
                GuideExample(id: "ex-complex", code: "* (+ 3 4i) (- 3 4i)", resultHint: "25", note: "Complex multiplication"),
                GuideExample(id: "ex-elem", code: "(element \"Fe\")", resultHint: "Iron 55.845 u", note: "Periodic table lookup")
            ]
        ),
        GuideCard(
            id: "guide-notebooks",
            icon: "doc.text",
            title: "Notes, Comments & Notebooks",
            summary: "Keep multi-step projects organized with comments, separate notebooks, and file export.",
            tips: [
                "Start any line with ;, #, or // to write a comment note—it stays highlighted and won't affect math.",
                "Tap any result on the tape to copy it, or press & hold a result to insert it into your current line.",
                "Tap the notebook name in the top bar to switch or create notebooks.",
                "Open Settings (gear icon) to import or export .scalk, .md, .json, or .csv files."
            ],
            examples: [
                GuideExample(id: "ex-comment", code: "; beam load estimate", resultHint: "comment", note: "Add a note line")
            ]
        ),
        GuideCard(
            id: "guide-settings",
            icon: "slider.horizontal.3",
            title: "Settings, Themes, Widgets & Dynamic Island",
            summary: "Tailor how scalk looks and behaves from the gear icon in the top bar.",
            tips: [
                "Tap the Exact | Rad pill in the top bar to toggle Exact fractions vs decimals, or Radians vs Degrees.",
                "Need programmer bases? Turn on Hex / Octal / Binary Previews in Settings (off by default to keep results clean).",
                "Pick from 10 WCAG themes, 8 adaptive output colors (or your own #RRGGBB hex), and bundled Intel One Mono sizing.",
                "Add scalk to your Home Screen, Lock Screen, or Control Center / Action Button, or tap the Island button to pin your live result."
            ],
            examples: [
                GuideExample(id: "ex-hex", code: "(hex 255)", resultHint: "0xff", note: "On-demand hex anytime"),
                GuideExample(id: "ex-bin", code: "(bin 42)", resultHint: "0b101010", note: "On-demand binary anytime")
            ]
        )
    ]

    private var catalogRows: [ReferenceRow] {
        var rows: [ReferenceRow] = []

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

    private var trimmedSearch: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var filteredGuideCards: [GuideCard] {
        let q = trimmedSearch
        guard !q.isEmpty else { return Self.guideCards }
        return Self.guideCards.filter { card in
            card.title.lowercased().contains(q)
                || card.summary.lowercased().contains(q)
                || card.tips.contains(where: { $0.lowercased().contains(q) })
                || card.examples.contains(where: {
                    $0.code.lowercased().contains(q) || $0.note.lowercased().contains(q)
                })
        }
    }

    private var filteredCatalogRows: [ReferenceRow] {
        let q = trimmedSearch
        return catalogRows.filter { row in
            let matchesTab = (activeTab == .all) || (activeTab == .guide && !q.isEmpty) || (row.tab == activeTab)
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
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(
                                        Capsule()
                                            .fill(selected ? palette.accent.opacity(0.20) : palette.bgSurface.opacity(0.85))
                                    )
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(selected ? palette.accent : palette.borderSubtle, lineWidth: selected ? 1.5 : 1)
                                    )
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }

                if activeTab == .guide {
                    guideScrollView
                } else {
                    catalogListView
                }
            }
            .background(palette.bgCanvas.ignoresSafeArea())
            .searchable(text: $searchText, prompt: "Search guide, functions, units, constants…")
            .navigationTitle("How to Use scalk")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    // MARK: - Interactive iOS Guide Tab

    private var guideScrollView: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if !trimmedSearch.isEmpty {
                    Text("\(filteredGuideCards.count) guide topics · \(filteredCatalogRows.count) reference matches")
                        .font(.caption2)
                        .foregroundStyle(palette.fgMuted)
                        .padding(.horizontal, 4)
                } else {
                    Text("Tap any example chip below to drop it straight into your scratchpad.")
                        .font(.caption)
                        .foregroundStyle(palette.fgMuted)
                        .padding(.horizontal, 4)
                }

                ForEach(filteredGuideCards) { card in
                    guideCardView(card)
                }

                // When searching from the Guide tab, also surface matching built-in reference entries
                if !trimmedSearch.isEmpty && !filteredCatalogRows.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("MATCHING FUNCTIONS, UNITS & CONSTANTS")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(palette.fgMuted)
                            .padding(.top, 6)
                            .padding(.horizontal, 4)

                        ForEach(filteredCatalogRows.prefix(40)) { row in
                            catalogRowButton(row)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(palette.bgSurface.opacity(0.65))
                                )
                        }
                    }
                }

                copyleftFooter
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 20)
        }
        .background(palette.bgCanvas)
    }

    private func guideCardView(_ card: GuideCard) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: card.icon)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(palette.accent)
                    .frame(width: 24)
                Text(card.title)
                    .font(.headline)
                    .foregroundStyle(palette.fgPrimary)
            }

            Text(card.summary)
                .font(.subheadline)
                .foregroundStyle(palette.fgPrimary.opacity(0.92))
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 6) {
                ForEach(card.tips, id: \.self) { tip in
                    HStack(alignment: .top, spacing: 7) {
                        Text("•")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(palette.accent)
                        Text(tip)
                            .font(.caption)
                            .foregroundStyle(palette.fgMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            if !card.examples.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(card.examples) { example in
                        Button {
                            haptics.utilityTap()
                            store.appendToken(example.code)
                            dismiss()
                        } label: {
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(example.code)
                                        .scalkMonoFont(preferences.fontChoice, size: 13, weight: .bold, relativeTo: .callout)
                                        .foregroundStyle(palette.fgPrimary)
                                        .lineLimit(1)
                                    Text(example.note)
                                        .font(.caption2)
                                        .foregroundStyle(palette.fgMuted)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 6)
                                Text("→ \(example.resultHint)")
                                    .scalkMonoFont(preferences.fontChoice, size: 12, weight: .semibold, relativeTo: .caption)
                                    .foregroundStyle(palette.ok)
                                    .lineLimit(1)
                                Image(systemName: "plus.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(palette.accent)
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(palette.bgActiveLine.opacity(0.55))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(palette.bgSurface.opacity(0.75))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(palette.borderSubtle, lineWidth: 1)
        )
    }

    // MARK: - Searchable Catalog List Tabs

    private var catalogListView: some View {
        VStack(spacing: 0) {
            HStack {
                Text("\(filteredCatalogRows.count) entries · tap any item to insert")
                    .font(.caption2)
                    .foregroundStyle(palette.fgMuted)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 6)

            List {
                ForEach(filteredCatalogRows) { row in
                    catalogRowButton(row)
                        .listRowBackground(palette.bgSurface.opacity(0.5))
                }

                copyleftFooter
                    .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(palette.bgCanvas)
        }
    }

    private func catalogRowButton(_ row: ReferenceRow) -> some View {
        Button {
            haptics.utilityTap()
            store.appendToken(row.snippet)
            dismiss()
        } label: {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.primary)
                        .scalkMonoFont(preferences.fontChoice, size: 13.5, weight: .bold, relativeTo: .callout)
                        .foregroundStyle(palette.fgPrimary)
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
        .buttonStyle(.plain)
    }

    private var copyleftFooter: some View {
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
    }
}
