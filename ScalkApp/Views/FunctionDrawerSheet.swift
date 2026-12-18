// SPDX-License-Identifier: GPL-3.0-or-later
// 🄯 COPYLEFT 2027 william@theesfeld.net — scalk for iOS & iPadOS

import SwiftUI

/// Searchable categorized Function, CAS, Linear Algebra, Chemistry, CODATA Constants & Stats drawer
/// powered live by `store.catalog`.
public struct FunctionDrawerSheet: View {
    @Bindable var store: ScalkSessionStore
    let preferences: AppPreferences
    let haptics: HapticsEngine
    let palette: ScalkPalette

    @Environment(\.dismiss) private var dismiss

    @State private var searchText: String = ""
    @State private var selectedTab: DrawerTab = .all

    private enum DrawerTab: String, CaseIterable, Identifiable, Sendable {
        case all = "All"
        case algebraTrig = "Algebra & Trig"
        case calculusCAS = "Calculus / CAS"
        case linearAlgebra = "Linear Algebra"
        case chemistry = "Chemistry"
        case codata = "CODATA phys:*"
        case stats = "Stats"
        case financeEng = "Eng & Finance"

        var id: String { rawValue }
    }

    private struct DrawerItem: Identifiable, Hashable, Sendable {
        let id: String
        let title: String
        let signature: String
        let summary: String
        let badge: String
        let snippet: String
        let tab: DrawerTab
    }

    private var allItems: [DrawerItem] {
        var items: [DrawerItem] = []

        for fn in store.catalog.functions {
            items.append(
                DrawerItem(
                    id: "fn-\(fn.id)",
                    title: fn.name,
                    signature: fn.signature.isEmpty ? "(\(fn.name) ...)" : fn.signature,
                    summary: fn.summary,
                    badge: fn.category,
                    snippet: fn.snippet.isEmpty ? "\(fn.name) " : fn.snippet,
                    tab: classifyFunction(fn)
                )
            )
        }

        for c in store.catalog.constants {
            let unitTag = c.unit.map { " [\($0)]" } ?? ""
            items.append(
                DrawerItem(
                    id: "const-\(c.id)",
                    title: c.symbol ?? c.name,
                    signature: c.signature.isEmpty ? "\(c.symbol ?? c.id)\(unitTag)" : c.signature,
                    summary: c.summary.isEmpty ? c.name : c.summary,
                    badge: "CODATA",
                    snippet: c.snippet.isEmpty ? (c.symbol ?? c.id) : c.snippet,
                    tab: .codata
                )
            )
        }

        for elem in store.catalog.elements {
            let massText = String(format: "%.4g g/mol", elem.mass)
            items.append(
                DrawerItem(
                    id: "elem-\(elem.number)",
                    title: "\(elem.number) · \(elem.symbol) (\(elem.name))",
                    signature: "(element \"\(elem.symbol)\") · \(massText)",
                    summary: elem.category,
                    badge: "Element",
                    snippet: "(element \"\(elem.symbol)\")",
                    tab: .chemistry
                )
            )
        }

        // Curated quick templates if live catalog hasn't loaded yet (e.g. SwiftUI previews)
        if items.isEmpty {
            items = Self.curatedFallbackItems
        }

        return items
    }

    private var filteredItems: [DrawerItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return allItems.filter { item in
            let matchesTab = (selectedTab == .all) || (item.tab == selectedTab)
            guard matchesTab else { return false }
            if q.isEmpty { return true }
            return item.title.lowercased().contains(q)
                || item.signature.lowercased().contains(q)
                || item.summary.lowercased().contains(q)
                || item.badge.lowercased().contains(q)
        }
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Category filter chips
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(DrawerTab.allCases) { tab in
                            let active = selectedTab == tab
                            Button {
                                haptics.selectionChanged()
                                selectedTab = tab
                            } label: {
                                Text(tab.rawValue)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(active ? palette.accent : palette.fgPrimary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                            }
                            .buttonStyle(.plain)
                            .scalkGlassPill(
                                palette: palette,
                                tint: active ? palette.accent.opacity(0.24) : nil,
                                isActive: active,
                                interactive: true
                            )
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }

                // Quick-insert CAS & Chemistry spotlight bar
                if searchText.isEmpty && (selectedTab == .all || selectedTab == .calculusCAS || selectedTab == .chemistry) {
                    quickSpotlightStrip
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                }

                // Filtered results list
                List {
                    ForEach(filteredItems) { item in
                        Button {
                            haptics.utilityTap()
                            store.appendToken(item.snippet)
                            dismiss()
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.signature)
                                        .scalkMonoFont(preferences.fontChoice, size: 14, weight: .bold, relativeTo: .callout)
                                        .foregroundStyle(palette.tokBuiltin)
                                    if !item.summary.isEmpty {
                                        Text(item.summary)
                                            .font(.caption)
                                            .foregroundStyle(palette.fgMuted)
                                            .lineLimit(2)
                                    }
                                }
                                Spacer(minLength: 8)
                                Text(item.badge)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(
                                        Capsule().fill(palette.accent.opacity(0.14))
                                    )
                            }
                            .padding(.vertical, 3)
                        }
                        .listRowBackground(palette.bgSurface.opacity(0.55))
                        .contextMenu {
                            Button {
                                haptics.utilityTap()
                                store.appendToken(item.snippet)
                                dismiss()
                            } label: {
                                Label("Insert into Tape", systemImage: "plus.circle")
                            }
                            Button {
                                haptics.evalSuccess()
                                store.copyText(item.signature, label: "Copied \(item.title)")
                            } label: {
                                Label("Copy Signature", systemImage: "doc.on.doc")
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(palette.bgCanvas)
            }
            .background(palette.bgCanvas.ignoresSafeArea())
            .searchable(text: $searchText, prompt: "Search sin, sym-deriv, det, molar-mass, phys:c…")
            .navigationTitle("Functions & CAS")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }

    private struct SpotlightTemplate: Identifiable, Sendable {
        let label: String
        let expr: String
        var id: String { label }
    }

    private var quickSpotlightStrip: some View {
        let templates: [SpotlightTemplate] = [
            SpotlightTemplate(label: "d/dx x³", expr: "(sym-deriv '(^ x 3) 'x)"),
            SpotlightTemplate(label: "∫ sin x", expr: "(integrate (fn (x) (sin x)) 0 pi)"),
            SpotlightTemplate(label: "det 2×2", expr: "(det [[1 2] [3 4]])"),
            SpotlightTemplate(label: "CuSO₄·5H₂O", expr: "(molar-mass \"CuSO4·5H2O\")"),
            SpotlightTemplate(label: "c (light)", expr: "phys:c"),
        ]
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(templates) { tpl in
                    Button {
                        haptics.utilityTap()
                        store.appendToken(tpl.expr)
                        dismiss()
                    } label: {
                        Text(tpl.label)
                            .scalkMonoFont(preferences.fontChoice, size: 12, weight: .semibold, relativeTo: .caption)
                            .foregroundStyle(palette.ok)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                    .scalkGlassPill(palette: palette, tint: palette.ok.opacity(0.16), isActive: false, interactive: true)
                }
            }
        }
    }

    private func classifyFunction(_ fn: CatalogEntry) -> DrawerTab {
        let name = fn.name.lowercased()
        let cat = fn.category.lowercased()
        if name.contains("molar") || name.contains("element") || name.contains("formula") || cat.contains("chem") || cat.contains("sci") {
            return .chemistry
        }
        if name.contains("sym-") || name.contains("deriv") || name.contains("integrat") || name.contains("newton") || name.contains("root") || name.contains("simplify") || name.contains("taylor") || name.contains("expand") || cat.contains("sym") || cat.contains("calc") {
            return .calculusCAS
        }
        if ["det", "inv", "solve", "transpose", "trace", "dot", "cross", "norm", "mat*", "lu", "qr", "svd", "eig", "rref"].contains(name) || cat.contains("lin") || cat.contains("mat") {
            return .linearAlgebra
        }
        if ["mean", "median", "var", "variance", "stdev", "linreg", "percentile", "sum", "prod", "pdf", "cdf", "icdf", "norm-pdf", "norm-cdf"].contains(name) || cat.contains("stat") || cat.contains("prob") {
            return .stats
        }
        if ["npv", "irr", "pmt", "fv", "pv", "fft", "ifft", "db", "dbm", "undb", "parallel"].contains(name) || cat.contains("eng") || cat.contains("fin") || cat.contains("dsp") {
            return .financeEng
        }
        return .algebraTrig
    }

    private static let curatedFallbackItems: [DrawerItem] = [
        DrawerItem(id: "fb-sin", title: "sin", signature: "(sin x)", summary: "Sine (respects Rad/Deg mode)", badge: "Math", snippet: "sin ", tab: .algebraTrig),
        DrawerItem(id: "fb-sqrt", title: "sqrt", signature: "(sqrt x)", summary: "Square root (exact or complex)", badge: "Math", snippet: "sqrt ", tab: .algebraTrig),
        DrawerItem(id: "fb-sym-deriv", title: "sym-deriv", signature: "(sym-deriv expr var)", summary: "Symbolic derivative", badge: "CAS", snippet: "(sym-deriv '", tab: .calculusCAS),
        DrawerItem(id: "fb-integrate", title: "integrate", signature: "(integrate fn a b)", summary: "Adaptive numerical integration", badge: "Calc", snippet: "(integrate (fn (x) ", tab: .calculusCAS),
        DrawerItem(id: "fb-det", title: "det", signature: "(det matrix)", summary: "Matrix determinant", badge: "LA", snippet: "(det [[1 2] [3 4]])", tab: .linearAlgebra),
        DrawerItem(id: "fb-inv", title: "inv", signature: "(inv matrix)", summary: "Matrix inverse", badge: "LA", snippet: "(inv [[1 2] [3 4]])", tab: .linearAlgebra),
        DrawerItem(id: "fb-molar", title: "molar-mass", signature: "(molar-mass \"H2O\")", summary: "IUPAC 2021 molar mass calculator", badge: "Chem", snippet: "(molar-mass \"", tab: .chemistry),
        DrawerItem(id: "fb-element", title: "element", signature: "(element \"Fe\")", summary: "Periodic table lookup", badge: "Chem", snippet: "(element \"", tab: .chemistry),
        DrawerItem(id: "fb-c", title: "phys:c", signature: "phys:c [m/s] (exact)", summary: "Speed of light in vacuum (299792458 m/s)", badge: "CODATA", snippet: "phys:c", tab: .codata),
        DrawerItem(id: "fb-mean", title: "mean", signature: "(mean [1 2 3])", summary: "Arithmetic mean", badge: "Stats", snippet: "(mean [", tab: .stats),
    ]
}
