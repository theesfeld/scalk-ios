// SPDX-License-Identifier: GPL-3.0-or-later
// 🄯 COPYLEFT 2027 william@theesfeld.net — scalk for iOS & iPadOS

import SwiftUI

/// Unified `fx` Command Palette: surfaces user-defined functions & variables, 1-tap reactive
/// scratchpad templates, and a cached searchable catalog across Math, Sym/Stats, Eng, Units,
/// and CODATA Constants / 118 IUPAC Elements.
public struct FunctionDrawerSheet: View {
    @Bindable var store: ScalkSessionStore
    let preferences: AppPreferences
    let haptics: HapticsEngine
    let palette: ScalkPalette

    @Environment(\.dismiss) private var dismiss

    @State private var searchText: String = ""
    @State private var selectedTab: DrawerTab = .all
    @State private var cachedItems: [DrawerItem] = []

    private enum DrawerTab: String, CaseIterable, Identifiable, Sendable {
        case all = "All"
        case math = "Math"
        case symStats = "Sym/Stats"
        case eng = "Eng"
        case units = "Units"
        case constElem = "Const/Elem"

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
        let searchHaystack: String
    }

    private struct ReactiveTemplate: Identifiable, Hashable, Sendable {
        let id: String
        let title: String
        let subtitle: String
        let icon: String
        let previewCode: String
        let block: String
        let searchHaystack: String
    }

    private static let reactiveTemplates: [ReactiveTemplate] = [
        ReactiveTemplate(
            id: "tpl-tip-split",
            title: "Tip & Split",
            subtitle: "Bill, tip %, per-person split",
            icon: "dollarsign.circle",
            previewCode: "bill = 84.50 · tip = 0.20",
            block: """
            ; Tip & Split
            bill = 84.50
            tip = 0.20
            people = 3
            * bill (+ 1 tip)
            / ans people
            """,
            searchHaystack: "tip split bill restaurant people percent dinner"
        ),
        ReactiveTemplate(
            id: "tpl-loan-pmt",
            title: "Loan Payment",
            subtitle: "Monthly amortizing payment",
            icon: "banknote",
            previewCode: "pmt r months principal",
            block: """
            ; Monthly Loan Payment
            principal = 25000
            apr = 0.065
            months = 60
            r = / apr 12
            pmt r months principal
            """,
            searchHaystack: "loan payment mortgage finance pmt apr interest principal months"
        ),
        ReactiveTemplate(
            id: "tpl-hvac",
            title: "HVAC Airflow & Cooling",
            subtitle: "Duct fpm → m/s & BTU/h → kW",
            icon: "wind",
            previewCode: "cv duct_fpm fpm m/s",
            block: """
            ; HVAC Airflow & Cooling
            duct_fpm = 800
            cv duct_fpm fpm m/s
            btuh = 24000
            cv btuh BTU/h kW
            """,
            searchHaystack: "hvac airflow cooling duct fpm btuh btu kw velocity engineering"
        ),
        ReactiveTemplate(
            id: "tpl-ohms-law",
            title: "Ohm's Law & Power",
            subtitle: "Volts & amps → watts & ohms",
            icon: "bolt.fill",
            previewCode: "watts = * volts amps",
            block: """
            ; Ohm's Law & Power
            volts = 120
            amps = 12.5
            watts = * volts amps
            ohms = / volts amps
            """,
            searchHaystack: "ohms law power volts amps watts resistance electrical circuit"
        ),
    ]

    private let templateColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
    ]

    private var catalogFingerprint: [Int] {
        [
            store.catalog.functions.count,
            store.catalog.units.count,
            store.catalog.constants.count,
            store.catalog.elements.count,
        ]
    }

    private var trimmedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var filteredUserBindings: [ScalkUserBinding] {
        let q = trimmedQuery
        let bindings = store.userBindings
        guard !q.isEmpty else { return bindings }
        return bindings.filter { binding in
            binding.name.lowercased().contains(q)
                || binding.signature.lowercased().contains(q)
                || binding.preview.lowercased().contains(q)
                || binding.kind.lowercased().contains(q)
        }
    }

    private var filteredTemplates: [ReactiveTemplate] {
        let q = trimmedQuery
        if q.isEmpty {
            return selectedTab == .all ? Self.reactiveTemplates : []
        }
        return Self.reactiveTemplates.filter { $0.searchHaystack.contains(q) }
    }

    private var filteredItems: [DrawerItem] {
        let q = trimmedQuery
        return cachedItems.filter { item in
            let matchesTab = (selectedTab == .all) || (item.tab == selectedTab)
            guard matchesTab else { return false }
            if q.isEmpty { return true }
            return item.searchHaystack.contains(q)
        }
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                tabStrip

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        if !filteredUserBindings.isEmpty {
                            userBindingsSection
                        }

                        if !filteredTemplates.isEmpty {
                            templatesSection
                        }

                        catalogSection
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .background(palette.bgCanvas.ignoresSafeArea())
            .searchable(text: $searchText, prompt: "Search functions, variables, templates, units, constants…")
            .navigationTitle("fx Command Palette")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .onAppear {
            store.ensureCatalogLoaded()
            rebuildCatalogCache()
        }
        .onChange(of: catalogFingerprint) { _, _ in
            rebuildCatalogCache()
        }
    }

    // MARK: - Category Filter Tabs (Flat Solid Controls — Zero Interactive Glass in ScrollView)

    private var tabStrip: some View {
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
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .frame(minHeight: 34)
                            .background(
                                Capsule()
                                    .fill(active ? palette.accent.opacity(0.20) : palette.bgSurface)
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(active ? palette.accent : palette.borderSubtle, lineWidth: active ? 1.5 : 1)
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PaletteTapButtonStyle())
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    // MARK: - Top Section: Your Functions & Variables

    private var userBindingsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("YOUR FUNCTIONS & VARIABLES", count: filteredUserBindings.count)

            VStack(spacing: 8) {
                ForEach(filteredUserBindings) { binding in
                    let isFunction = binding.isFunction
                    let displaySignature = binding.signature.isEmpty ? binding.name : binding.signature
                    let insertSnippet = isFunction ? "\(binding.name) " : binding.name
                    let badgeColor = isFunction ? palette.accent : palette.ok

                    Button {
                        haptics.utilityTap()
                        store.appendToken(insertSnippet)
                        dismiss()
                    } label: {
                        HStack(alignment: .center, spacing: 10) {
                            Text(isFunction ? "fn" : "var")
                                .scalkMonoFont(preferences.fontChoice, size: 11, weight: .bold, relativeTo: .caption2)
                                .foregroundStyle(badgeColor)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(
                                    Capsule().fill(badgeColor.opacity(0.16))
                                )

                            VStack(alignment: .leading, spacing: 2) {
                                Text(displaySignature)
                                    .scalkMonoFont(preferences.fontChoice, size: 14, weight: .bold, relativeTo: .callout)
                                    .foregroundStyle(palette.fgPrimary)
                                    .lineLimit(1)
                                if !binding.preview.isEmpty {
                                    Text(binding.preview)
                                        .scalkMonoFont(preferences.fontChoice, size: 12, relativeTo: .caption)
                                        .foregroundStyle(palette.fgMuted)
                                        .lineLimit(1)
                                }
                            }

                            Spacer(minLength: 6)

                            Image(systemName: "plus.circle.fill")
                                .font(.subheadline)
                                .foregroundStyle(badgeColor)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(palette.bgSurface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(badgeColor.opacity(0.32), lineWidth: 1)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(PaletteTapButtonStyle())
                    .contextMenu {
                        Button {
                            haptics.utilityTap()
                            store.appendToken(insertSnippet)
                            dismiss()
                        } label: {
                            Label("Insert into Input", systemImage: "plus.circle")
                        }
                        if isFunction {
                            Button {
                                haptics.utilityTap()
                                store.appendToken("\(binding.name)(")
                                dismiss()
                            } label: {
                                Label("Insert as \(binding.name)(…)", systemImage: "parentheses")
                            }
                        }
                        Button {
                            haptics.evalSuccess()
                            store.copyText(displaySignature, label: "Copied \(binding.name)")
                        } label: {
                            Label("Copy Definition", systemImage: "doc.on.doc")
                        }
                    }
                }
            }
        }
    }

    // MARK: - Second Section: Quick Reactive Templates

    private var templatesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("QUICK REACTIVE TEMPLATES", count: filteredTemplates.count)

            LazyVGrid(columns: templateColumns, spacing: 10) {
                ForEach(filteredTemplates) { template in
                    Button {
                        haptics.utilityTap()
                        insertReactiveTemplate(template)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Image(systemName: template.icon)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(palette.ok)
                                Text(template.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.fgPrimary)
                                    .lineLimit(1)
                            }

                            Text(template.subtitle)
                                .font(.caption2)
                                .foregroundStyle(palette.fgMuted)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)

                            Text(template.previewCode)
                                .scalkMonoFont(preferences.fontChoice, size: 11, weight: .medium, relativeTo: .caption2)
                                .foregroundStyle(palette.accent)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(palette.bgSurface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(palette.borderSubtle, lineWidth: 1)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(PaletteTapButtonStyle())
                    .contextMenu {
                        Button {
                            haptics.utilityTap()
                            insertReactiveTemplate(template)
                            dismiss()
                        } label: {
                            Label("Insert & Evaluate Block", systemImage: "play.fill")
                        }
                        Button {
                            haptics.evalSuccess()
                            store.copyText(template.block, label: "Copied \(template.title)")
                        } label: {
                            Label("Copy Template", systemImage: "doc.on.doc")
                        }
                    }
                }
            }
        }
    }

    // MARK: - Searchable Catalog Results

    private var catalogSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader(
                selectedTab == .all ? "ALL COMMANDS & CATALOG" : selectedTab.rawValue.uppercased(),
                count: filteredItems.count
            )

            if filteredItems.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.title3)
                        .foregroundStyle(palette.fgMuted)
                    Text("No matches for \"\(searchText)\"")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.fgPrimary)
                    Text("Try switching to the All tab or searching by symbol, unit, or element name.")
                        .font(.caption)
                        .foregroundStyle(palette.fgMuted)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(22)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(palette.bgSurface.opacity(0.7))
                )
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(filteredItems) { item in
                        catalogRow(item)
                    }
                }
            }
        }
    }

    private func catalogRow(_ item: DrawerItem) -> some View {
        Button {
            haptics.utilityTap()
            store.appendToken(item.snippet)
            dismiss()
        } label: {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.signature)
                        .scalkMonoFont(preferences.fontChoice, size: 14, weight: .bold, relativeTo: .callout)
                        .foregroundStyle(item.tab == .units ? palette.tokUnit : palette.tokBuiltin)
                        .multilineTextAlignment(.leading)

                    if !item.summary.isEmpty {
                        Text(item.summary)
                            .font(.caption)
                            .foregroundStyle(palette.fgMuted)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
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
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(palette.bgSurface.opacity(0.82))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(palette.borderSubtle.opacity(0.8), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PaletteTapButtonStyle())
        .contextMenu {
            Button {
                haptics.utilityTap()
                store.appendToken(item.snippet)
                dismiss()
            } label: {
                Label("Insert into Input", systemImage: "plus.circle")
            }
            Button {
                haptics.evalSuccess()
                store.copyText(item.signature, label: "Copied \(item.title)")
            } label: {
                Label("Copy Signature", systemImage: "doc.on.doc")
            }
        }
    }

    private func sectionHeader(_ title: String, count: Int) -> some View {
        HStack {
            Text(title)
                .font(.caption2.weight(.bold))
                .foregroundStyle(palette.fgMuted)
            Spacer()
            Text("\(count)")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(palette.fgMuted.opacity(0.8))
        }
        .padding(.horizontal, 2)
    }

    // MARK: - Actions & Cached Classification

    private func insertReactiveTemplate(_ template: ReactiveTemplate) {
        let trimmedExisting = store.bufferText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedExisting.isEmpty {
            store.bufferText = template.block
        } else {
            let separator = store.bufferText.hasSuffix("\n") ? "\n" : "\n\n"
            store.bufferText = store.bufferText + separator + template.block
        }
        store.evaluateBuffer()
    }

    private func rebuildCatalogCache() {
        var items: [DrawerItem] = []
        items.reserveCapacity(
            store.catalog.functions.count
                + store.catalog.units.count
                + store.catalog.constants.count
                + store.catalog.elements.count
        )

        for fn in store.catalog.functions {
            let sig = fn.signature.isEmpty ? "(\(fn.name) ...)" : fn.signature
            let badge = fn.category.isEmpty ? "Math" : fn.category
            let snippet = fn.snippet.isEmpty ? "\(fn.name) " : fn.snippet
            let haystack = "\(fn.name) \(sig) \(fn.summary) \(badge)".lowercased()
            items.append(
                DrawerItem(
                    id: "fn-\(fn.id)",
                    title: fn.name,
                    signature: sig,
                    summary: fn.summary,
                    badge: badge,
                    snippet: snippet,
                    tab: classifyFunction(fn),
                    searchHaystack: haystack
                )
            )
        }

        for unit in store.catalog.units {
            let sym = unit.symbol ?? unit.id
            let dim = unit.dimension.map { " [\($0)]" } ?? ""
            let sig = "\(sym) — \(unit.name)\(dim)"
            let summary = unit.summary.isEmpty ? unit.category : unit.summary
            let badge = unit.category.isEmpty ? "Unit" : unit.category
            let snippet = unit.snippet.isEmpty ? sym : unit.snippet
            let haystack = "\(unit.id) \(sym) \(unit.name) \(summary) \(badge) \(unit.dimension ?? "")".lowercased()
            items.append(
                DrawerItem(
                    id: "unit-\(unit.id)",
                    title: sym,
                    signature: sig,
                    summary: summary,
                    badge: badge,
                    snippet: snippet,
                    tab: .units,
                    searchHaystack: haystack
                )
            )
        }

        for c in store.catalog.constants {
            let sym = c.symbol ?? c.id
            let unitTag = c.unit.map { " [\($0)]" } ?? ""
            let sig = c.signature.isEmpty ? "\(sym)\(unitTag)" : c.signature
            let summary = c.summary.isEmpty ? c.name : c.summary
            let snippet = c.snippet.isEmpty ? sym : c.snippet
            let haystack = "\(c.id) \(sym) \(c.name) \(sig) \(summary) codata constant".lowercased()
            items.append(
                DrawerItem(
                    id: "const-\(c.id)",
                    title: sym,
                    signature: sig,
                    summary: summary,
                    badge: "CODATA",
                    snippet: snippet,
                    tab: .constElem,
                    searchHaystack: haystack
                )
            )
        }

        for elem in store.catalog.elements {
            let massText = String(format: "%.5g g/mol", elem.mass)
            let title = "\(elem.number) · \(elem.symbol) (\(elem.name))"
            let sig = "\(elem.number) \(elem.symbol) — \(elem.name) (\(massText))"
            let snippet = "(element \"\(elem.symbol)\")"
            let haystack = "\(elem.number) \(elem.symbol) \(elem.name) \(elem.category) element periodic".lowercased()
            items.append(
                DrawerItem(
                    id: "elem-\(elem.number)",
                    title: title,
                    signature: sig,
                    summary: elem.category,
                    badge: "Element",
                    snippet: snippet,
                    tab: .constElem,
                    searchHaystack: haystack
                )
            )
        }

        if items.isEmpty {
            items = Self.curatedFallbackItems
        }

        cachedItems = items
    }

    private func classifyFunction(_ fn: CatalogEntry) -> DrawerTab {
        let name = fn.name.lowercased()
        let cat = fn.category.lowercased()
        if name.contains("molar") || name.contains("element") || name.contains("formula")
            || cat.contains("chem") || cat.contains("sci") {
            return .constElem
        }
        if name == "cv" || name == "conv" || name == "convert" || name == "defunit"
            || name.contains("unit") || cat.contains("unit") {
            return .units
        }
        if name.contains("sym-") || name.contains("deriv") || name.contains("integrat")
            || name.contains("newton") || name.contains("root") || name.contains("simplify")
            || name.contains("taylor") || name.contains("expand")
            || ["mean", "median", "var", "variance", "stdev", "linreg", "percentile", "sum", "prod", "pdf", "cdf", "icdf", "norm-pdf", "norm-cdf"].contains(name)
            || cat.contains("sym") || cat.contains("calc") || cat.contains("stat") || cat.contains("prob") {
            return .symStats
        }
        if ["npv", "irr", "pmt", "fv", "pv", "cagr", "compound", "total-interest", "fft", "ifft", "db", "dbm", "undb", "parallel", "det", "inv", "solve", "transpose", "trace", "dot", "cross", "norm", "mat*", "lu", "qr", "svd", "eig", "rref"].contains(name)
            || cat.contains("eng") || cat.contains("fin") || cat.contains("dsp") || cat.contains("lin") || cat.contains("mat") {
            return .eng
        }
        return .math
    }

    private static let curatedFallbackItems: [DrawerItem] = [
        DrawerItem(id: "fb-sin", title: "sin", signature: "(sin x)", summary: "Sine (respects Rad/Deg mode)", badge: "Math", snippet: "sin ", tab: .math, searchHaystack: "sin sine trig math"),
        DrawerItem(id: "fb-sqrt", title: "sqrt", signature: "(sqrt x)", summary: "Square root (exact or complex)", badge: "Math", snippet: "sqrt ", tab: .math, searchHaystack: "sqrt square root math"),
        DrawerItem(id: "fb-sym-deriv", title: "sym-deriv", signature: "(sym-deriv expr var)", summary: "Symbolic derivative", badge: "CAS", snippet: "(sym-deriv '", tab: .symStats, searchHaystack: "sym-deriv symbolic derivative cas"),
        DrawerItem(id: "fb-integrate", title: "integrate", signature: "(integrate fn a b)", summary: "Adaptive numerical integration", badge: "Calc", snippet: "(integrate (fn (x) ", tab: .symStats, searchHaystack: "integrate integral calculus"),
        DrawerItem(id: "fb-mean", title: "mean", signature: "(mean [1 2 3])", summary: "Arithmetic mean", badge: "Stats", snippet: "(mean [", tab: .symStats, searchHaystack: "mean average stats"),
        DrawerItem(id: "fb-pmt", title: "pmt", signature: "(pmt rate nper pv)", summary: "Periodic loan payment (TVM)", badge: "Eng", snippet: "(pmt ", tab: .eng, searchHaystack: "pmt payment loan finance eng"),
        DrawerItem(id: "fb-det", title: "det", signature: "(det matrix)", summary: "Matrix determinant", badge: "LA", snippet: "(det [[1 2] [3 4]])", tab: .eng, searchHaystack: "det determinant matrix linear algebra"),
        DrawerItem(id: "fb-cv", title: "cv", signature: "cv value from to", summary: "Convert physical units", badge: "Units", snippet: "cv ", tab: .units, searchHaystack: "cv conv convert units"),
        DrawerItem(id: "fb-molar", title: "molar-mass", signature: "(molar-mass \"H2O\")", summary: "IUPAC 2021 molar mass calculator", badge: "Chem", snippet: "(molar-mass \"", tab: .constElem, searchHaystack: "molar-mass chemistry iupac"),
        DrawerItem(id: "fb-c", title: "phys:c", signature: "phys:c [m/s] (exact)", summary: "Speed of light in vacuum (299792458 m/s)", badge: "CODATA", snippet: "phys:c", tab: .constElem, searchHaystack: "phys:c speed of light codata constant"),
    ]
}

private struct PaletteTapButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1.0)
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}
