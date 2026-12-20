// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

import SwiftUI

/// Unified `fx` Command Palette: surfaces user-defined functions & variables, 1-tap reactive
/// scratchpad templates, and a cached searchable catalog across Math, Sym/Stats, Eng, Units,
/// and CODATA Constants / 118 IUPAC Elements.
public struct FunctionDrawerSheet: View {
    @Bindable var store: ScalkSessionStore
    @Bindable var preferences: AppPreferences
    let haptics: HapticsEngine
    let palette: ScalkPalette

    @Environment(\.dismiss) private var dismiss

    @State private var searchText: String = ""
    @State private var selectedTab: DrawerTab = .all
    @State private var selectedTemplateCategory: TemplateCategory = .all
    @State private var collapsedCategories: Set<TemplateCategory> = []
    @State private var cachedItems: [DrawerItem] = []

    // Custom Template Composer Sheet
    @State private var showCustomComposer = false
    @State private var editingCustomTemplateID: UUID?
    @State private var customTitleDraft: String = ""
    @State private var customBodyDraft: String = ""
    @FocusState private var composerField: ComposerField?

    // Compact Matrix Builder (2x2 / 3x3 / 4x4)
    @State private var matrixSize: Int = 2
    @State private var matrixCells: [[String]] = [
        ["3", "1", "0", "0"],
        ["1", "2", "0", "0"],
        ["0", "0", "1", "0"],
        ["0", "0", "0", "1"],
    ]
    @State private var matrixDetPreview: ScalkEvalResult?
    @FocusState private var focusedMatrixCell: MatrixCellCoord?

    // Global Personal Library ("My Library")
    @State private var personalLibraryDraft: String = ""
    @State private var didSaveLibrary: Bool = false
    @State private var libraryFeedbackTask: Task<Void, Never>?
    @FocusState private var isLibraryEditorFocused: Bool

    private struct MatrixCellCoord: Hashable, Sendable {
        let row: Int
        let col: Int
    }

    private enum ComposerField: Hashable {
        case title
        case body
    }

    public init(
        store: ScalkSessionStore,
        preferences: AppPreferences,
        haptics: HapticsEngine,
        palette: ScalkPalette
    ) {
        self._store = Bindable(wrappedValue: store)
        self._preferences = Bindable(wrappedValue: preferences)
        self.haptics = haptics
        self.palette = palette
    }

    private enum DrawerTab: String, CaseIterable, Identifiable, Sendable {
        case all = "All"
        case myLibrary = "My Library"
        case templates = "Templates"
        case matrix = "Matrix"
        case math = "Math"
        case symStats = "Sym/Stats"
        case eng = "Eng"
        case units = "Units"
        case constElem = "Const/Elem"

        var id: String { rawValue }
    }

    private enum TemplateCategory: String, CaseIterable, Identifiable, Sendable {
        case all = "All"
        case custom = "Custom"
        case calculus = "Calculus"
        case stats = "Statistics"
        case finance = "Finance"
        case units = "Conversions"
        case engSci = "Engineering & Science"

        var id: String { rawValue }

        var shortChipLabel: String {
            switch self {
            case .all: "All"
            case .custom: "Custom"
            case .calculus: "Calculus"
            case .stats: "Statistics"
            case .finance: "Finance"
            case .units: "Conversions"
            case .engSci: "Eng & Sci"
            }
        }

        var sectionTitle: String {
            switch self {
            case .all: "All Templates"
            case .custom: "Custom"
            case .calculus: "Calculus & Algebra"
            case .stats: "Statistics & Probability"
            case .finance: "Finance"
            case .units: "Conversions"
            case .engSci: "Engineering & Science"
            }
        }

        var icon: String {
            switch self {
            case .all: "square.grid.2x2"
            case .custom: "star.square.on.square"
            case .calculus: "function"
            case .stats: "chart.bar.xaxis"
            case .finance: "dollarsign.circle"
            case .units: "arrow.left.arrow.right"
            case .engSci: "cpu"
            }
        }

        static let builtInCategories: [TemplateCategory] = [
            .calculus, .stats, .finance, .units, .engSci,
        ]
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
        let category: TemplateCategory
        let isFeatured: Bool
        let title: String
        let subtitle: String
        let icon: String
        let previewCode: String
        let block: String
        let searchHaystack: String
    }

    private static let reactiveTemplates: [ReactiveTemplate] = [
        // MARK: Calculus & Algebra
        ReactiveTemplate(
            id: "tpl-derivatives",
            category: .calculus,
            isFeatured: true,
            title: "Derivatives",
            subtitle: "Symbolic f′(x), numerical slope & plot",
            icon: "chart.xyaxis.line",
            previewCode: "sym-deriv & deriv f x0",
            block: """
            ; Derivatives (Symbolic & Numerical)
            f(x) = x^3 - 3*x + 2
            x0 = 2
            (sym-deriv '(+ (- (expt x 3) (* 3 x)) 2) 'x)
            (deriv f x0)
            """,
            searchHaystack: "calculus algebra derivative symbolic numerical slope diff sym-deriv deriv plot curve"
        ),
        ReactiveTemplate(
            id: "tpl-integrals",
            category: .calculus,
            isFeatured: false,
            title: "Integrals",
            subtitle: "Antiderivative & definite integral",
            icon: "sum",
            previewCode: "sym-integrate & integrate",
            block: """
            ; Definite & Symbolic Integrals
            f(x) = x^2 + 1
            a = 0
            b = 3
            (sym-integrate '(+ (expt x 2) 1) 'x)
            (integrate f a b)
            """,
            searchHaystack: "calculus algebra definite symbolic integral antiderivative area under curve integrate"
        ),
        ReactiveTemplate(
            id: "tpl-taylor",
            category: .calculus,
            isFeatured: false,
            title: "Taylor Series",
            subtitle: "Polynomial expansion for sin & exp",
            icon: "waveform.path",
            previewCode: "(taylor '(sin x) 'x 0 n)",
            block: """
            ; Taylor Series Expansion
            n = 5
            (taylor '(sin x) 'x 0 n)
            (taylor '(exp x) 'x 0 n)
            """,
            searchHaystack: "calculus taylor maclaurin series polynomial expansion sin exp approximation"
        ),
        ReactiveTemplate(
            id: "tpl-quadratic",
            category: .calculus,
            isFeatured: false,
            title: "Quadratic Roots",
            subtitle: "Parabola f(x) & exact/complex roots",
            icon: "x.squareroot",
            previewCode: "(solve-quad a b c)",
            block: """
            ; Quadratic Roots & Vertex
            a = 1
            b = -5
            c = 6
            f(x) = a*x^2 + b*x + c
            (solve-quad a b c)
            """,
            searchHaystack: "algebra quadratic equation roots vertex parabola solve-quad polynomial"
        ),
        ReactiveTemplate(
            id: "tpl-simultaneous-system",
            category: .calculus,
            isFeatured: false,
            title: "Simultaneous System",
            subtitle: "Linear & nonlinear multi-variable solve",
            icon: "equal.square",
            previewCode: "solve([x + y = 10, 2*x - y = 5], [x, y])",
            block: """
            ; Simultaneous System of Equations
            solve([x + y = 10, 2*x - y = 5], [x, y])
            solve([x^2 + y^2 = 25, x - y = 1], [x, y])
            """,
            searchHaystack: "algebra calculus simultaneous system equations linear nonlinear solve x y variables"
        ),
        ReactiveTemplate(
            id: "tpl-parametric-sweep",
            category: .calculus,
            isFeatured: false,
            title: "Parametric Sweep",
            subtitle: "Tabular (x, f(x)) sweep across a range",
            icon: "tablecells",
            previewCode: "table(x^2, 0, 5, 1)",
            block: """
            ; Parametric Function Sweep
            f(x) = x^2 + 2*x
            table(x^2, 0, 5, 1)
            table(f, -2, 2, 1)
            """,
            searchHaystack: "calculus algebra parametric sweep table function range values step csv plot"
        ),

        // MARK: Statistics & Probability
        ReactiveTemplate(
            id: "tpl-desc-stats",
            category: .stats,
            isFeatured: true,
            title: "Descriptive Stats",
            subtitle: "Mean, median, stdev, variance & P90",
            icon: "chart.bar.xaxis",
            previewCode: "(mean xs) · (stdev xs)",
            block: """
            ; Descriptive Statistics
            xs = [12 15 18 22 25 31]
            (mean xs)
            (median xs)
            (stdev xs)
            (variance xs)
            (percentile xs 90)
            """,
            searchHaystack: "statistics descriptive mean average median stdev standard deviation variance percentile quantile data"
        ),
        ReactiveTemplate(
            id: "tpl-linreg",
            category: .stats,
            isFeatured: false,
            title: "Linear Regression",
            subtitle: "Pearson r, OLS slope, intercept & R²",
            icon: "chart.dots.scatter",
            previewCode: "(corr xs ys) · (linreg)",
            block: """
            ; Linear Regression & Correlation
            xs = [1 2 3 4 5]
            ys = [2.1 3.9 6.2 8.1 9.8]
            (corr xs ys)
            (linreg xs ys)
            """,
            searchHaystack: "statistics linear regression ols correlation pearson slope intercept r2 trendline fit"
        ),
        ReactiveTemplate(
            id: "tpl-normal-dist",
            category: .stats,
            isFeatured: false,
            title: "Normal & Z-Score",
            subtitle: "Z-score, PDF, CDF & 95th quantile",
            icon: "bell.and.waves.left.and.right",
            previewCode: "(norm-cdf x mu sigma)",
            block: """
            ; Normal Distribution & Z-Score
            mu = 100
            sigma = 15
            x = 120
            z = / (- x mu) sigma
            (norm-pdf x mu sigma)
            (norm-cdf x mu sigma)
            (norm-icdf 0.95 mu sigma)
            """,
            searchHaystack: "statistics probability normal gaussian distribution z-score zscore pdf cdf icdf quantile bell curve"
        ),
        ReactiveTemplate(
            id: "tpl-combinatorics",
            category: .stats,
            isFeatured: false,
            title: "Binomial & nCr",
            subtitle: "Combinations, permutations & PMF/CDF",
            icon: "die.face.5",
            previewCode: "(ncr n k) · (binom-pmf)",
            block: """
            ; Combinatorics & Binomial Probability
            n = 10
            k = 3
            p = 0.25
            (ncr n k)
            (npr n k)
            (binom-pmf k n p)
            (binom-cdf k n p)
            """,
            searchHaystack: "statistics probability combinatorics binomial ncr npr choose permutations combinations pmf cdf"
        ),

        // MARK: Finance
        ReactiveTemplate(
            id: "tpl-compound",
            category: .finance,
            isFeatured: true,
            title: "Compound Interest",
            subtitle: "Growth & total gain over time",
            icon: "chart.line.uptrend.xyaxis",
            previewCode: "principal = 10000 · 7%",
            block: """
            ; Compound Interest
            principal = 10000
            rate = 0.07
            compounds = 12
            years = 10
            total = * principal (^ (+ 1 (/ rate compounds)) (* compounds years))
            gain = - total principal
            """,
            searchHaystack: "finance compound interest investment growth principal rate apr years yield"
        ),
        ReactiveTemplate(
            id: "tpl-loan-pmt",
            category: .finance,
            isFeatured: false,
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
            searchHaystack: "finance loan payment mortgage auto pmt apr interest principal months amortization"
        ),
        ReactiveTemplate(
            id: "tpl-amort-schedule",
            category: .finance,
            isFeatured: true,
            title: "30yr Mortgage Amortization",
            subtitle: "Full payoff schedule, interest & extra-payment savings",
            icon: "house.fill",
            previewCode: "amort(350000, 6.5%, 360, 250)",
            block: """
            ; 30-Year Mortgage Amortization Schedule
            principal = 350000
            apr = 6.5%
            months = 360
            extra = 250
            amort(principal, apr, months, extra)
            """,
            searchHaystack: "finance mortgage loan amortization schedule amort principal interest payment payoff extra house"
        ),
        ReactiveTemplate(
            id: "tpl-invest-growth",
            category: .finance,
            isFeatured: false,
            title: "Compound Growth Schedule",
            subtitle: "Year-by-year contributions, growth & ending balance",
            icon: "chart.bar.fill",
            previewCode: "invest(10000, 500, 7%, 20)",
            block: """
            ; Compound Investment Growth Schedule
            initial = 10000
            monthly = 500
            apr = 7%
            years = 20
            invest(initial, monthly, apr, years)
            """,
            searchHaystack: "finance invest investment compound growth schedule retirement portfolio monthly contributions balance"
        ),
        ReactiveTemplate(
            id: "tpl-tip-split",
            category: .finance,
            isFeatured: false,
            title: "Tip & Split",
            subtitle: "Bill, tip %, per-person split",
            icon: "dollarsign.circle",
            previewCode: "bill = 84.50 · tip = 0.20",
            block: """
            ; Tip & Split
            bill = 84.50
            tip = 0.20
            people = 3
            total = * bill (+ 1 tip)
            each = / total people
            """,
            searchHaystack: "finance tip split bill restaurant people percent dinner check"
        ),
        ReactiveTemplate(
            id: "tpl-savings-fv",
            category: .finance,
            isFeatured: false,
            title: "Savings Goal (FV)",
            subtitle: "Monthly deposits + starting balance",
            icon: "building.columns",
            previewCode: "(fv r n monthly -5000)",
            block: """
            ; Savings Goal & Future Value
            monthly = -500
            apr = 0.06
            years = 10
            r = / apr 12
            n = * years 12
            (fv r n monthly -5000)
            """,
            searchHaystack: "finance savings goal future value fv retirement tvm monthly deposit contribution"
        ),
        ReactiveTemplate(
            id: "tpl-percentage-discount",
            category: .finance,
            isFeatured: false,
            title: "Percentage & Discount",
            subtitle: "Markup, discount, % of, and % change",
            icon: "percent",
            previewCode: "200 + 15%",
            block: """
            ; Percentage, Markup & Discount
            200 + 15%
            200 - 20%
            15% of 80
            pct-change(120, 150)
            """,
            searchHaystack: "finance percentage percent discount markup tax tip pct-change pct-diff off"
        ),

        // MARK: Unit Conversions
        ReactiveTemplate(
            id: "tpl-hvac",
            category: .units,
            isFeatured: true,
            title: "HVAC & Static",
            subtitle: "fpm → m/s, BTU/h → kW, inH₂O → Pa",
            icon: "wind",
            previewCode: "cv duct_fpm fpm m/s",
            block: """
            ; HVAC Airflow & Cooling
            duct_fpm = 800
            cv duct_fpm fpm m/s
            btuh = 24000
            cv btuh BTU/h kW
            static_in = 0.5
            cv static_in inH2O Pa
            """,
            searchHaystack: "units hvac airflow cooling duct fpm btuh btu kw static pressure inh2o pa velocity"
        ),
        ReactiveTemplate(
            id: "tpl-temp-pressure",
            category: .units,
            isFeatured: false,
            title: "Temp & Pressure",
            subtitle: "°F → °C and psi → kPa & bar",
            icon: "thermometer.medium",
            previewCode: "cv temp_f degF degC",
            block: """
            ; Temperature & Pressure
            temp_f = 72
            cv temp_f degF degC
            psi_val = 35
            cv psi_val psi kPa
            cv psi_val psi bar
            """,
            searchHaystack: "units temperature fahrenheit celsius degf degc pressure psi kpa bar tire"
        ),
        ReactiveTemplate(
            id: "tpl-speed-fuel",
            category: .units,
            isFeatured: false,
            title: "Speed & Fuel",
            subtitle: "mph → km/h, mi → km, mpg → L/100km",
            icon: "gauge.with.dots.needle.67percent",
            previewCode: "cv car_mpg mpg L/100km",
            block: """
            ; Speed, Distance & Fuel Economy
            speed_mph = 65
            cv speed_mph mph km/h
            dist_mi = 26.2
            cv dist_mi mi km
            car_mpg = 32
            cv car_mpg mpg L/100km
            """,
            searchHaystack: "units speed velocity mph kmh distance miles kilometers marathon fuel economy mpg l/100km"
        ),
        ReactiveTemplate(
            id: "tpl-torque-rf",
            category: .units,
            isFeatured: false,
            title: "Torque, Energy & RF",
            subtitle: "N·m → ft·lbf, kWh → MJ, dBm → mW",
            icon: "antenna.radiowaves.left.and.right",
            previewCode: "cv rf_dbm dBm mW",
            block: """
            ; Torque, Energy & RF Power
            torque_nm = 120
            cv torque_nm Nm ft*lbf
            energy_kwh = 15
            cv energy_kwh kWh MJ
            rf_dbm = 20
            cv rf_dbm dBm mW
            """,
            searchHaystack: "units torque nm ftlbf energy kwh mj megajoule rf power dbm mw wireless"
        ),
        ReactiveTemplate(
            id: "tpl-feet-inches",
            category: .units,
            isFeatured: false,
            title: "Construction Feet-Inches",
            subtitle: "Imperial lumber & tape-measure fractions",
            icon: "ruler.fill",
            previewCode: "3' 7 3/8\" + 1' 11 1/2\"",
            block: """
            ; Construction Feet-Inches Math
            3' 7 3/8" + 1' 11 1/2"
            12' 6" - 4' 9 1/4"
            """,
            searchHaystack: "units construction carpentry framing feet inches imperial fractions tape measure length"
        ),

        // MARK: Engineering & Science
        ReactiveTemplate(
            id: "tpl-ohms-law",
            category: .engSci,
            isFeatured: false,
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
            searchHaystack: "engineering electrical ohms law power volts amps watts resistance circuit"
        ),
        ReactiveTemplate(
            id: "tpl-rc-filter",
            category: .engSci,
            isFeatured: false,
            title: "RC Filter Cutoff",
            subtitle: "Time constant τ & −3 dB frequency",
            icon: "waveform.path.ecg",
            previewCode: "fc_hz = / 1 (* 2 pi tau)",
            block: """
            ; RC Filter & Cutoff Freq
            res_ohm = 10000
            cap_f = 1e-7
            tau = * res_ohm cap_f
            fc_hz = / 1 (* 2 pi tau)
            """,
            searchHaystack: "engineering electronics rc filter lowpass highpass cutoff frequency tau time constant hertz"
        ),
        ReactiveTemplate(
            id: "tpl-chemistry",
            category: .engSci,
            isFeatured: false,
            title: "Chemistry & IUPAC",
            subtitle: "Molar mass (H₂SO₄, glucose) & Fe",
            icon: "atom",
            previewCode: "(molar-mass \"H2SO4\")",
            block: """
            ; Chemistry Molar Mass
            (molar-mass "H2SO4")
            (molar-mass "C6H12O6")
            (element "Fe")
            """,
            searchHaystack: "science chemistry molar mass formula h2so4 glucose element iron periodic table iupac"
        ),
        ReactiveTemplate(
            id: "tpl-matrix",
            category: .engSci,
            isFeatured: false,
            title: "Matrix & Solve",
            subtitle: "2×2 determinant & linear system Ax = b",
            icon: "square.grid.3x3",
            previewCode: "(det A) · (solve A b)",
            block: """
            ; Matrix & Linear Systems
            A = [[3 1] [1 2]]
            b = [9 8]
            (det A)
            (solve A b)
            """,
            searchHaystack: "engineering linear algebra matrix determinant det solve system equations vector"
        ),
        ReactiveTemplate(
            id: "tpl-parallel-resistors",
            category: .engSci,
            isFeatured: false,
            title: "Parallel Resistors",
            subtitle: "Infix || networks & nearest E24 standard",
            icon: "point.3.connected.trianglepath.dotted",
            previewCode: "10k || 10k",
            block: """
            ; Parallel Resistors & E24 Standard
            10k || 10k
            100Ohm || 100Ohm
            e24(4820)
            """,
            searchHaystack: "engineering electrical electronics parallel resistors par ohms e12 e24 e96 circuit"
        ),
        ReactiveTemplate(
            id: "tpl-hvac-dew-point",
            category: .engSci,
            isFeatured: false,
            title: "HVAC Dew Point",
            subtitle: "Dew point, wet-bulb & moist air enthalpy",
            icon: "humidity",
            previewCode: "dew-point(75 degF, 55)",
            block: """
            ; HVAC Psychrometrics
            dew-point(75 degF, 55)
            wet-bulb(75 degF, 55)
            air-enthalpy(75 degF, 55)
            """,
            searchHaystack: "engineering hvac psychrometrics dew point dew-point wet-bulb air-enthalpy humidity temperature"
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

    private var filteredCustomTemplates: [ScalkCustomTemplate] {
        let q = trimmedQuery
        let all = preferences.customTemplates
        guard !q.isEmpty else { return all }
        return all.filter { tpl in
            tpl.title.lowercased().contains(q)
                || tpl.body.lowercased().contains(q)
                || "custom".contains(q)
        }
    }

    private var filteredTemplates: [ReactiveTemplate] {
        let q = trimmedQuery
        let matchingSearch: [ReactiveTemplate]
        if q.isEmpty {
            matchingSearch = Self.reactiveTemplates
        } else {
            matchingSearch = Self.reactiveTemplates.filter { tpl in
                tpl.searchHaystack.contains(q)
                    || tpl.title.lowercased().contains(q)
                    || tpl.subtitle.lowercased().contains(q)
                    || tpl.previewCode.lowercased().contains(q)
                    || tpl.category.rawValue.lowercased().contains(q)
                    || tpl.category.sectionTitle.lowercased().contains(q)
            }
        }

        switch selectedTab {
        case .templates:
            if selectedTemplateCategory == .custom {
                return []
            }
            if selectedTemplateCategory == .all {
                return matchingSearch
            }
            return matchingSearch.filter { $0.category == selectedTemplateCategory }
        case .all:
            if q.isEmpty {
                return matchingSearch.filter(\.isFeatured)
            }
            return matchingSearch
        default:
            return q.isEmpty ? [] : matchingSearch
        }
    }

    private var filteredItems: [DrawerItem] {
        guard selectedTab != .templates && selectedTab != .matrix && selectedTab != .myLibrary else { return [] }
        let q = trimmedQuery
        return cachedItems.filter { item in
            let matchesTab = (selectedTab == .all) || (item.tab == selectedTab)
            guard matchesTab else { return false }
            if q.isEmpty { return true }
            return item.searchHaystack.contains(q)
        }
    }

    private var hasAnyVisibleResult: Bool {
        if selectedTab == .matrix || selectedTab == .myLibrary {
            return true
        }
        if selectedTab == .templates {
            if selectedTemplateCategory == .custom {
                return true
            }
            return !filteredTemplates.isEmpty || !filteredCustomTemplates.isEmpty || !filteredUserBindings.isEmpty
        }
        return !filteredUserBindings.isEmpty
            || !filteredCustomTemplates.isEmpty
            || !filteredTemplates.isEmpty
            || !filteredItems.isEmpty
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                tabStrip

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        if selectedTab == .myLibrary {
                            personalLibrarySection
                        } else if selectedTab == .matrix {
                            matrixBuilderSection
                        } else if selectedTab == .templates {
                            templateCategoryStrip
                            groupedTemplatesContent
                        } else {
                            if !filteredUserBindings.isEmpty {
                                userBindingsSection
                            }

                            if !filteredCustomTemplates.isEmpty && (selectedTab == .all || !trimmedQuery.isEmpty) {
                                savedCustomTemplatesPreviewSection
                            }

                            if !filteredTemplates.isEmpty {
                                templatesSection
                            }

                            if !filteredItems.isEmpty {
                                catalogSection
                            } else if !hasAnyVisibleResult {
                                emptySearchCard
                            }
                        }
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
                ToolbarItemGroup(placement: .keyboard) {
                    if let cell = focusedMatrixCell {
                        Button {
                            haptics.utilityTap()
                            toggleMatrixCellSign(row: cell.row, col: cell.col)
                        } label: {
                            Text("±")
                                .font(.body.weight(.bold))
                                .frame(minWidth: 44, minHeight: 32)
                        }
                        .accessibilityLabel("Negate matrix cell")

                        Button {
                            haptics.selectionChanged()
                            advanceMatrixCellFocus(from: cell)
                        } label: {
                            Label("Next", systemImage: "arrow.right")
                                .font(.caption.weight(.semibold))
                        }
                    }
                    Spacer()
                    Button("Done") {
                        focusedMatrixCell = nil
                        isLibraryEditorFocused = false
                    }
                    .fontWeight(.semibold)
                }
            }
            .sheet(isPresented: $showCustomComposer) {
                customTemplateComposerSheet
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                    .presentationCornerRadius(28)
                    .presentationBackground(palette.bgCanvas)
            }
        }
        .onAppear {
            store.ensureCatalogLoaded()
            rebuildCatalogCache()
            refreshMatrixDetPreview()
            personalLibraryDraft = preferences.personalLibraryText
        }
        .onDisappear {
            libraryFeedbackTask?.cancel()
        }
        .onChange(of: preferences.personalLibraryText) { _, updated in
            if !isLibraryEditorFocused && personalLibraryDraft != updated {
                personalLibraryDraft = updated
            }
        }
        .onChange(of: catalogFingerprint) { _, _ in
            rebuildCatalogCache()
        }
        .onChange(of: matrixLiteral) { _, _ in
            if selectedTab == .matrix {
                refreshMatrixDetPreview()
            }
        }
        .onChange(of: selectedTab) { _, newTab in
            if newTab == .matrix {
                refreshMatrixDetPreview()
            } else {
                focusedMatrixCell = nil
            }
            if newTab != .myLibrary {
                isLibraryEditorFocused = false
            }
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
                        HStack(spacing: 5) {
                            Text(tab.rawValue)
                                .font(.caption.weight(.semibold))
                            if tab == .myLibrary && !preferences.personalLibraryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                Circle()
                                    .fill(palette.ok)
                                    .frame(width: 6, height: 6)
                            }
                        }
                        .foregroundStyle(active ? palette.accent : palette.fgPrimary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .frame(minHeight: 40)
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

    // MARK: - Global Personal Library ("My Library")

    private struct LibraryStarter: Identifiable, Sendable {
        let id: String
        let title: String
        let icon: String
        let line: String
    }

    private static let personalLibraryStarters: [LibraryStarter] = [
        LibraryStarter(id: "tax", title: "Sales Tax", icon: "percent", line: "tax = 0.0825"),
        LibraryStarter(id: "rate", title: "Hourly Rate", icon: "clock", line: "hourly = 145"),
        LibraryStarter(id: "unit", title: "Custom Unit", icon: "cube.box", line: "(defunit pallet 48 boxes)"),
        LibraryStarter(id: "fn-tax", title: "with_tax(x)", icon: "function", line: "with_tax(x) = x * (1 + tax)"),
        LibraryStarter(id: "fn-margin", title: "margin(c, p)", icon: "chart.line.uptrend.xyaxis", line: "margin(cost, price) = (price - cost) / price"),
    ]

    private var activeLibraryDefinitionCount: Int {
        personalLibraryDraft
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix(";") && !$0.hasPrefix("#") && !$0.hasPrefix("//") }
            .count
    }

    private var hasUnsavedLibraryChanges: Bool {
        personalLibraryDraft != preferences.personalLibraryText
    }

    private var personalLibrarySection: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header & Scope Summary Card
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "books.vertical.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(palette.accent)
                    Text("Global Personal Library")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(palette.fgPrimary)
                    Spacer()
                    Text("\(activeLibraryDefinitionCount) active")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(activeLibraryDefinitionCount > 0 ? palette.ok : palette.fgMuted)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            Capsule().fill((activeLibraryDefinitionCount > 0 ? palette.ok : palette.fgMuted).opacity(0.14))
                        )
                }

                Text("Define personal constants, custom (defunit …) conversions, and f(x) helpers once. Auto-loaded silently across every notebook, Widgets, Siri, and Share Sheet.")
                    .font(.caption)
                    .foregroundStyle(palette.fgMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(palette.bgSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(palette.borderSubtle, lineWidth: 1)
            )

            // Quick Starter Pills
            VStack(alignment: .leading, spacing: 8) {
                Text("QUICK STARTERS")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(palette.fgMuted)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Self.personalLibraryStarters) { starter in
                            Button {
                                haptics.utilityTap()
                                appendPersonalLibraryStarter(starter.line)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: starter.icon)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(palette.accent)
                                    Text("+ \(starter.title)")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.fgPrimary)
                                }
                                .padding(.horizontal, 11)
                                .frame(minHeight: 36)
                                .background(
                                    Capsule().fill(palette.bgSurface)
                                )
                                .overlay(
                                    Capsule().strokeBorder(palette.accent.opacity(0.35), lineWidth: 1)
                                )
                                .contentShape(Capsule())
                            }
                            .buttonStyle(PaletteTapButtonStyle())
                            .accessibilityLabel("Add \(starter.title) definition to personal library")
                        }
                    }
                }
            }

            // Monospace Definitions Editor
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("GLOBAL DEFINITIONS")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(palette.fgMuted)
                    Spacer()
                    if hasUnsavedLibraryChanges {
                        Text("Unsaved changes")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.warn)
                    } else if didSaveLibrary {
                        Label("Applied everywhere", systemImage: "checkmark.circle.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.ok)
                    }
                }

                ZStack(alignment: .topLeading) {
                    TextEditor(text: $personalLibraryDraft)
                        .focused($isLibraryEditorFocused)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .scalkMonoFont(preferences.fontChoice, size: 14, relativeTo: .callout)
                        .foregroundStyle(palette.fgPrimary)
                        .scrollContentBackground(.hidden)
                        .padding(10)
                        .frame(minHeight: 190)

                    if personalLibraryDraft.isEmpty {
                        Text("; Example global definitions\ntax = 0.0825\n(defunit pallet 48 boxes)\nwith_tax(x) = x * (1 + tax)")
                            .scalkMonoFont(preferences.fontChoice, size: 13.5, italic: true, relativeTo: .callout)
                            .foregroundStyle(palette.fgMuted.opacity(0.65))
                            .padding(.horizontal, 15)
                            .padding(.vertical, 18)
                            .allowsHitTesting(false)
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(palette.bgSurface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            isLibraryEditorFocused
                                ? palette.accent
                                : (palette.isHighContrast ? palette.borderControl : palette.borderSubtle),
                            lineWidth: isLibraryEditorFocused ? 1.5 : 1
                        )
                )
            }

            // Save & Apply / Revert / Clear Actions
            VStack(spacing: 10) {
                Button {
                    isLibraryEditorFocused = false
                    saveAndApplyPersonalLibrary()
                } label: {
                    Label(
                        didSaveLibrary && !hasUnsavedLibraryChanges ? "Saved & Applied" : "Save & Apply Library",
                        systemImage: didSaveLibrary && !hasUnsavedLibraryChanges ? "checkmark.circle.fill" : "checkmark.shield.fill"
                    )
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.isDark ? palette.bgCanvas : Color.white)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(didSaveLibrary && !hasUnsavedLibraryChanges ? palette.ok : palette.accent)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(PaletteTapButtonStyle())

                HStack(spacing: 10) {
                    if hasUnsavedLibraryChanges {
                        Button {
                            haptics.utilityTap()
                            isLibraryEditorFocused = false
                            personalLibraryDraft = preferences.personalLibraryText
                        } label: {
                            Text("Revert")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.fgPrimary)
                                .frame(maxWidth: .infinity, minHeight: 42)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(palette.bgSurface)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(palette.borderSubtle, lineWidth: 1)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(PaletteTapButtonStyle())
                    }

                    if !personalLibraryDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button(role: .destructive) {
                            haptics.destructiveTap()
                            isLibraryEditorFocused = false
                            personalLibraryDraft = ""
                            store.applyPersonalLibrary("", preferences: preferences)
                            didSaveLibrary = false
                            store.showStatus("Cleared Personal Library")
                        } label: {
                            Label("Clear Library", systemImage: "trash")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.err)
                                .frame(maxWidth: .infinity, minHeight: 42)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(palette.err.opacity(0.12))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(palette.err.opacity(0.32), lineWidth: 1)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(PaletteTapButtonStyle())
                    }
                }
            }
        }
    }

    private func appendPersonalLibraryStarter(_ line: String) {
        let trimmed = personalLibraryDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            personalLibraryDraft = line
        } else {
            let separator = personalLibraryDraft.hasSuffix("\n") ? "" : "\n"
            personalLibraryDraft += separator + line
        }
    }

    private func saveAndApplyPersonalLibrary() {
        let normalized = personalLibraryDraft
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        personalLibraryDraft = normalized
        store.applyPersonalLibrary(normalized, preferences: preferences)
        haptics.evalSuccess()
        store.showStatus("Personal Library Applied")
        didSaveLibrary = true
        libraryFeedbackTask?.cancel()
        libraryFeedbackTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(2000))
            guard !Task.isCancelled else { return }
            didSaveLibrary = false
        }
    }

    // MARK: - Compact Matrix Grid Builder (2×2 / 3×3 / 4×4)

    private var matrixLiteral: String {
        let n = min(max(matrixSize, 2), 4)
        var rowStrings: [String] = []
        rowStrings.reserveCapacity(n)
        for r in 0..<n {
            var cols: [String] = []
            cols.reserveCapacity(n)
            for c in 0..<n {
                let cleaned = matrixCells[r][c]
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "−", with: "-")
                    .replacingOccurrences(of: ",", with: ".")
                cols.append(cleaned.isEmpty ? "0" : cleaned)
            }
            rowStrings.append("[\(cols.joined(separator: " "))]")
        }
        return "[\(rowStrings.joined(separator: " "))]"
    }

    private var matrixBuilderSection: some View {
        let n = min(max(matrixSize, 2), 4)
        let matrixOps: [(op: String, label: String, subtitle: String)] = [
            ("det", "det", "Determinant"),
            ("inv", "inv", "Inverse"),
            ("rref", "rref", "Row Echelon"),
            ("eig", "eig", "Eigenvalues"),
        ]

        return VStack(alignment: .leading, spacing: 14) {
            // Size picker + Identity / Zero quick presets
            HStack(spacing: 8) {
                ForEach([2, 3, 4], id: \.self) { size in
                    let active = matrixSize == size
                    Button {
                        haptics.selectionChanged()
                        withAnimation(.easeInOut(duration: 0.16)) {
                            matrixSize = size
                        }
                    } label: {
                        Text("\(size)×\(size)")
                            .scalkMonoFont(preferences.fontChoice, size: 13, weight: .bold, relativeTo: .caption)
                            .foregroundStyle(active ? palette.accent : palette.fgPrimary)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 38)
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

                Spacer(minLength: 4)

                Button {
                    haptics.utilityTap()
                    fillIdentityMatrix()
                } label: {
                    Text("I")
                        .scalkMonoFont(preferences.fontChoice, size: 13, weight: .bold, relativeTo: .caption)
                        .foregroundStyle(palette.ok)
                        .frame(minWidth: 38, minHeight: 38)
                        .background(Capsule().fill(palette.ok.opacity(0.14)))
                        .overlay(Capsule().strokeBorder(palette.ok.opacity(0.35), lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(PaletteTapButtonStyle())
                .accessibilityLabel("Fill identity matrix")

                Button {
                    haptics.utilityTap()
                    clearMatrixCells()
                } label: {
                    Text("0")
                        .scalkMonoFont(preferences.fontChoice, size: 13, weight: .bold, relativeTo: .caption)
                        .foregroundStyle(palette.fgMuted)
                        .frame(minWidth: 38, minHeight: 38)
                        .background(Capsule().fill(palette.bgSurface))
                        .overlay(Capsule().strokeBorder(palette.borderSubtle, lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(PaletteTapButtonStyle())
                .accessibilityLabel("Zero all matrix cells")
            }

            // Numeric cell grid card
            VStack(spacing: 8) {
                ForEach(0..<n, id: \.self) { row in
                    HStack(spacing: 8) {
                        ForEach(0..<n, id: \.self) { col in
                            let coord = MatrixCellCoord(row: row, col: col)
                            let isFocused = focusedMatrixCell == coord
                            TextField(
                                "0",
                                text: Binding(
                                    get: { matrixCells[row][col] },
                                    set: { matrixCells[row][col] = $0 }
                                )
                            )
                            .focused($focusedMatrixCell, equals: coord)
                            .keyboardType(.numbersAndPunctuation)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .multilineTextAlignment(.center)
                            .scalkMonoFont(
                                preferences.fontChoice,
                                size: n == 4 ? 14 : 16,
                                weight: .semibold,
                                relativeTo: .callout
                            )
                            .foregroundStyle(palette.fgPrimary)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .padding(.horizontal, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(palette.bgCanvas.opacity(palette.isDark ? 0.68 : 0.92))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(
                                        isFocused ? palette.accent : palette.borderSubtle,
                                        lineWidth: isFocused ? 1.5 : 1
                                    )
                            )
                            .accessibilityLabel("Row \(row + 1) Column \(col + 1)")
                        }
                    }
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(palette.bgSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(palette.borderSubtle, lineWidth: 1)
            )

            // Live syntax-highlighted preview + live determinant badge
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("MATRIX LITERAL")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(palette.fgMuted)
                    Spacer()
                    if let det = matrixDetPreview, det.ok {
                        Text("det = \(det.primary)")
                            .scalkMonoFont(preferences.fontChoice, size: 11.5, weight: .bold, relativeTo: .caption2)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .foregroundStyle(palette.ok)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(palette.ok.opacity(0.15)))
                    }
                }

                Text(
                    ScalkSyntaxHighlighter.highlight(
                        matrixLiteral,
                        palette: palette,
                        fontChoice: preferences.fontChoice,
                        fontSize: 13.5
                    )
                )
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(palette.bgSurface.opacity(0.75))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(palette.borderSubtle, lineWidth: 1)
            )

            // 1-Tap Insert & Tape Evaluation Actions
            VStack(spacing: 10) {
                Button {
                    focusedMatrixCell = nil
                    haptics.utilityTap()
                    insertTokenCleanly(matrixLiteral)
                    dismiss()
                } label: {
                    Label("Insert Matrix into Input", systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.isDark ? palette.bgCanvas : Color.white)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(palette.accent)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(PaletteTapButtonStyle())

                HStack(spacing: 8) {
                    ForEach(matrixOps, id: \.op) { item in
                        Button {
                            focusedMatrixCell = nil
                            let expr = "(\(item.op) \(matrixLiteral))"
                            let res = store.evaluateExpression(expr)
                            if res.ok {
                                haptics.equalsTap()
                            } else {
                                haptics.evalError()
                            }
                            dismiss()
                        } label: {
                            VStack(spacing: 2) {
                                Text(item.label)
                                    .scalkMonoFont(preferences.fontChoice, size: 14, weight: .bold, relativeTo: .callout)
                                    .foregroundStyle(palette.accent)
                                Text(item.subtitle)
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(palette.fgMuted)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .fill(palette.bgSurface)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .strokeBorder(palette.accent.opacity(0.35), lineWidth: 1)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        }
                        .buttonStyle(PaletteTapButtonStyle())
                        .accessibilityLabel("Evaluate \(item.subtitle) on tape")
                    }
                }
            }
        }
    }

    private func fillIdentityMatrix() {
        let n = min(max(matrixSize, 2), 4)
        for r in 0..<n {
            for c in 0..<n {
                matrixCells[r][c] = (r == c) ? "1" : "0"
            }
        }
    }

    private func clearMatrixCells() {
        let n = min(max(matrixSize, 2), 4)
        for r in 0..<n {
            for c in 0..<n {
                matrixCells[r][c] = "0"
            }
        }
    }

    private func toggleMatrixCellSign(row: Int, col: Int) {
        guard row >= 0, row < matrixCells.count, col >= 0, col < matrixCells[row].count else { return }
        var s = matrixCells[row][col]
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "−", with: "-")
        if s.hasPrefix("-") {
            s.removeFirst()
            matrixCells[row][col] = s
        } else if s.isEmpty || s == "0" {
            matrixCells[row][col] = "-"
        } else {
            matrixCells[row][col] = "-" + s
        }
    }

    private func advanceMatrixCellFocus(from cell: MatrixCellCoord) {
        let n = min(max(matrixSize, 2), 4)
        if cell.col + 1 < n {
            focusedMatrixCell = MatrixCellCoord(row: cell.row, col: cell.col + 1)
        } else if cell.row + 1 < n {
            focusedMatrixCell = MatrixCellCoord(row: cell.row + 1, col: 0)
        } else {
            focusedMatrixCell = nil
        }
    }

    private func refreshMatrixDetPreview() {
        matrixDetPreview = store.evalPreview("(det \(matrixLiteral))")
    }

    // MARK: - Top Section: Your Functions & Variables

    private var userBindingsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("YOUR FUNCTIONS & VARIABLES", count: filteredUserBindings.count)

            VStack(spacing: 8) {
                ForEach(filteredUserBindings) { binding in
                    let isFunction = binding.isFunction
                    let displaySignature = binding.signature.isEmpty ? binding.name : binding.signature
                    let insertSnippet = isFunction ? "\(binding.name)(" : binding.name
                    let badgeColor = isFunction ? palette.accent : palette.ok

                    Button {
                        haptics.utilityTap()
                        insertTokenCleanly(insertSnippet)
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
                        .frame(minHeight: 48)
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
                            insertTokenCleanly(insertSnippet)
                            dismiss()
                        } label: {
                            Label(
                                isFunction ? "Insert \(binding.name)(…)" : "Insert into Input",
                                systemImage: "plus.circle"
                            )
                        }
                        if isFunction {
                            Button {
                                haptics.utilityTap()
                                insertTokenCleanly("(\(binding.name) ")
                                dismiss()
                            } label: {
                                Label("Insert Prefix (\(binding.name) …)", systemImage: "parentheses")
                            }
                        }
                        Button {
                            haptics.utilityTap()
                            openComposer(
                                title: binding.name,
                                body: templateSource(for: binding)
                            )
                        } label: {
                            Label("Save as Template", systemImage: "star.badge.plus")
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

    // MARK: - Second Section: Quick Reactive Templates & Custom Group

    private var templateCategoryStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(TemplateCategory.allCases) { category in
                    let active = selectedTemplateCategory == category
                    let count = templateCount(for: category)
                    Button {
                        haptics.selectionChanged()
                        selectedTemplateCategory = category
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: category.icon)
                                .font(.caption2.weight(.semibold))
                            Text(count > 0 ? "\(category.shortChipLabel) (\(count))" : category.shortChipLabel)
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(active ? palette.ok : palette.fgPrimary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .frame(minHeight: 38)
                        .background(
                            Capsule()
                                .fill(active ? palette.ok.opacity(0.18) : palette.bgSurface)
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(active ? palette.ok : palette.borderSubtle, lineWidth: active ? 1.5 : 1)
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(PaletteTapButtonStyle())
                }
            }
        }
    }

    private func templateCount(for category: TemplateCategory) -> Int {
        switch category {
        case .all:
            return Self.reactiveTemplates.count + preferences.customTemplates.count
        case .custom:
            return preferences.customTemplates.count + store.userBindings.count
        default:
            return Self.reactiveTemplates.filter { $0.category == category }.count
        }
    }

    @ViewBuilder
    private var groupedTemplatesContent: some View {
        let showCustom = (selectedTemplateCategory == .all || selectedTemplateCategory == .custom)
            && (trimmedQuery.isEmpty || !filteredCustomTemplates.isEmpty || !filteredUserBindings.isEmpty || selectedTemplateCategory == .custom)

        if showCustom {
            customTemplatesGroupSection
        }

        if selectedTemplateCategory == .all {
            let matchingGroups = TemplateCategory.builtInCategories.compactMap { category -> (TemplateCategory, [ReactiveTemplate])? in
                let items = filteredTemplates.filter { $0.category == category }
                return items.isEmpty ? nil : (category, items)
            }

            if matchingGroups.isEmpty && !showCustom {
                emptySearchCard
            } else {
                ForEach(matchingGroups, id: \.0.id) { category, items in
                    collapsibleTemplateGroup(category: category, templates: items)
                }
            }
        } else if selectedTemplateCategory != .custom {
            if filteredTemplates.isEmpty {
                emptySearchCard
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    sectionHeader(selectedTemplateCategory.sectionTitle.uppercased(), count: filteredTemplates.count)
                    templateGrid(filteredTemplates)
                }
            }
        }
    }

    private var customTemplatesGroupSection: some View {
        let isExpanded = trimmedQuery.isEmpty
            ? !collapsedCategories.contains(.custom)
            : true
        let totalCount = filteredCustomTemplates.count + filteredUserBindings.count

        return VStack(alignment: .leading, spacing: 10) {
            collapsibleGroupHeader(
                category: .custom,
                count: totalCount,
                isExpanded: isExpanded
            )

            if isExpanded {
                HStack(spacing: 8) {
                    Button {
                        haptics.utilityTap()
                        openComposer(title: "", body: "")
                    } label: {
                        Label("New Template", systemImage: "plus.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(palette.accent.opacity(0.14))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(palette.accent.opacity(0.35), lineWidth: 1)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(PaletteTapButtonStyle())

                    if !store.bufferText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button {
                            haptics.utilityTap()
                            openComposer(
                                title: store.activeNotebook.title,
                                body: store.bufferText.trimmingCharacters(in: .whitespacesAndNewlines)
                            )
                        } label: {
                            Label("Save Current Tape", systemImage: "square.and.arrow.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.ok)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(palette.ok.opacity(0.14))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(palette.ok.opacity(0.35), lineWidth: 1)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(PaletteTapButtonStyle())
                    }
                }

                if !filteredCustomTemplates.isEmpty {
                    LazyVGrid(columns: templateColumns, spacing: 10) {
                        ForEach(filteredCustomTemplates) { custom in
                            customTemplateCard(custom)
                        }
                    }
                }

                if !filteredUserBindings.isEmpty {
                    userBindingsSection
                } else if filteredCustomTemplates.isEmpty {
                    Text("Save your own custom functions, constants, or multi-line workflows here for 1-tap reuse across sessions.")
                        .font(.caption)
                        .foregroundStyle(palette.fgMuted)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(palette.bgSurface.opacity(0.65))
                        )
                }
            }
        }
    }

    private var savedCustomTemplatesPreviewSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("SAVED CUSTOM TEMPLATES", count: filteredCustomTemplates.count)

            LazyVGrid(columns: templateColumns, spacing: 10) {
                ForEach(filteredCustomTemplates) { custom in
                    customTemplateCard(custom)
                }
            }
        }
    }

    private func customTemplateCard(_ custom: ScalkCustomTemplate) -> some View {
        let previewLine = custom.body
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first(where: { !$0.isEmpty && !$0.hasPrefix(";") })
            ?? custom.body.trimmingCharacters(in: .whitespacesAndNewlines)

        return Button {
            insertCustomBlock(title: custom.title, block: custom.body)
            dismiss()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "star.fill")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(palette.accent)
                    Text(custom.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.fgPrimary)
                        .lineLimit(1)
                }

                Text(previewLine)
                    .scalkMonoFont(preferences.fontChoice, size: 11, weight: .medium, relativeTo: .caption2)
                    .foregroundStyle(palette.fgMuted)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Text("Custom · Tap to run")
                    .font(.caption2)
                    .foregroundStyle(palette.accent)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 86, alignment: .topLeading)
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(palette.bgSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(palette.accent.opacity(0.32), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PaletteTapButtonStyle())
        .contextMenu {
            Button {
                insertCustomBlock(title: custom.title, block: custom.body)
                dismiss()
            } label: {
                Label("Insert & Evaluate", systemImage: "play.fill")
            }
            Button {
                haptics.utilityTap()
                openComposer(id: custom.id, title: custom.title, body: custom.body)
            } label: {
                Label("Edit Template", systemImage: "pencil")
            }
            Button {
                haptics.evalSuccess()
                store.copyText(custom.body, label: "Copied \(custom.title)")
            } label: {
                Label("Copy Template", systemImage: "doc.on.doc")
            }
            Button(role: .destructive) {
                haptics.destructiveTap()
                preferences.removeCustomTemplate(id: custom.id)
            } label: {
                Label("Delete Template", systemImage: "trash")
            }
        }
    }

    private func collapsibleTemplateGroup(category: TemplateCategory, templates: [ReactiveTemplate]) -> some View {
        let isExpanded = trimmedQuery.isEmpty
            ? !collapsedCategories.contains(category)
            : true

        return VStack(alignment: .leading, spacing: 8) {
            collapsibleGroupHeader(
                category: category,
                count: templates.count,
                isExpanded: isExpanded
            )

            if isExpanded {
                templateGrid(templates)
            }
        }
    }

    private func collapsibleGroupHeader(category: TemplateCategory, count: Int, isExpanded: Bool) -> some View {
        Button {
            haptics.selectionChanged()
            withAnimation(.easeInOut(duration: 0.18)) {
                if collapsedCategories.contains(category) {
                    collapsedCategories.remove(category)
                } else {
                    collapsedCategories.insert(category)
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: category.icon)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(category == .custom ? palette.accent : palette.ok)
                    .frame(width: 18)
                Text(category.sectionTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.fgPrimary)
                Text("\(count)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.fgMuted)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(palette.bgActiveLine.opacity(0.75)))
                Spacer()
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(palette.fgMuted)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(palette.bgSurface.opacity(0.75))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(palette.borderSubtle, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(PaletteTapButtonStyle())
    }

    private var templatesSection: some View {
        let totalTemplatesCount = Self.reactiveTemplates.count + preferences.customTemplates.count

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(trimmedQuery.isEmpty ? "FEATURED TEMPLATES" : "MATCHING TEMPLATES")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(palette.fgMuted)

                Spacer()

                if selectedTab == .all && trimmedQuery.isEmpty {
                    Button {
                        haptics.selectionChanged()
                        selectedTemplateCategory = .all
                        selectedTab = .templates
                    } label: {
                        HStack(spacing: 3) {
                            Text("Browse Templates (\(totalTemplatesCount))")
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .bold))
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PaletteTapButtonStyle())
                } else {
                    Text("\(filteredTemplates.count)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.fgMuted.opacity(0.8))
                }
            }
            .padding(.horizontal, 2)

            templateGrid(filteredTemplates)
        }
    }

    private func templateGrid(_ templates: [ReactiveTemplate]) -> some View {
        LazyVGrid(columns: templateColumns, spacing: 10) {
            ForEach(templates) { template in
                Button {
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
                    .frame(maxWidth: .infinity, minHeight: 86, alignment: .topLeading)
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

    // MARK: - Custom Template Composer Sheet

    private var customTemplateComposerSheet: some View {
        let trimmedTitle = customTitleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBody = customBodyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let canSave = !trimmedTitle.isEmpty && !trimmedBody.isEmpty

        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("TEMPLATE NAME")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(palette.fgMuted)
                        TextField("e.g. Beam Deflection or My Functions", text: $customTitleDraft)
                            .focused($composerField, equals: .title)
                            .submitLabel(.next)
                            .onSubmit { composerField = .body }
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.fgPrimary)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(palette.bgSurface)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(composerField == .title ? palette.accent : palette.borderSubtle, lineWidth: 1)
                            )
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("EXPRESSIONS & FUNCTIONS")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(palette.fgMuted)
                        TextEditor(text: $customBodyDraft)
                            .focused($composerField, equals: .body)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .scalkMonoFont(preferences.fontChoice, size: 14, relativeTo: .callout)
                            .foregroundStyle(palette.fgPrimary)
                            .scrollContentBackground(.hidden)
                            .padding(10)
                            .frame(minHeight: 160)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(palette.bgSurface)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(composerField == .body ? palette.accent : palette.borderSubtle, lineWidth: 1)
                            )
                        Text("Write any variables, f(x) = ... definitions, or multi-line prefix/PEMDAS workflow.")
                            .font(.caption2)
                            .foregroundStyle(palette.fgMuted)
                    }
                }
                .padding(16)
            }
            .background(palette.bgCanvas.ignoresSafeArea())
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(editingCustomTemplateID == nil ? "Save Custom Template" : "Edit Custom Template")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        composerField = nil
                        editingCustomTemplateID = nil
                        showCustomComposer = false
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        composerField = nil
                        if let existingID = editingCustomTemplateID {
                            preferences.updateCustomTemplate(id: existingID, title: trimmedTitle, body: trimmedBody)
                            store.showStatus("Updated \"\(trimmedTitle)\"")
                        } else {
                            preferences.addCustomTemplate(title: trimmedTitle, body: trimmedBody)
                            store.showStatus("Saved \"\(trimmedTitle)\"")
                        }
                        haptics.evalSuccess()
                        editingCustomTemplateID = nil
                        showCustomComposer = false
                    }
                    .fontWeight(.semibold)
                    .disabled(!canSave)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        composerField = nil
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }

    // MARK: - Searchable Catalog Results & Empty State

    private var emptySearchCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.title3)
                .foregroundStyle(palette.fgMuted)

            if trimmedQuery.isEmpty {
                Text("No items in this category")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.fgPrimary)
            } else {
                Text("No matches for \"\(searchText.trimmingCharacters(in: .whitespacesAndNewlines))\"")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.fgPrimary)
            }

            Text(
                selectedTab == .templates
                    ? "Try switching to All template categories or searching by math, stats, finance, or unit name."
                    : "Try switching to the All tab or searching by symbol, template, unit, constant, or element."
            )
            .font(.caption)
            .foregroundStyle(palette.fgMuted)
            .multilineTextAlignment(.center)

            HStack(spacing: 10) {
                if selectedTab == .templates && selectedTemplateCategory != .all {
                    Button {
                        haptics.selectionChanged()
                        selectedTemplateCategory = .all
                    } label: {
                        Text("All Categories")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 40)
                            .background(Capsule().fill(palette.accent.opacity(0.16)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PaletteTapButtonStyle())
                } else if selectedTab != .all {
                    Button {
                        haptics.selectionChanged()
                        selectedTab = .all
                    } label: {
                        Text("Search in All")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 40)
                            .background(Capsule().fill(palette.accent.opacity(0.16)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PaletteTapButtonStyle())
                }

                if !searchText.isEmpty {
                    Button {
                        haptics.utilityTap()
                        searchText = ""
                    } label: {
                        Text("Clear Search")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.fgPrimary)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 40)
                            .background(Capsule().fill(palette.bgActiveLine.opacity(0.75)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PaletteTapButtonStyle())
                }
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(22)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(palette.bgSurface.opacity(0.7))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(palette.borderSubtle, lineWidth: 1)
        )
    }

    private var catalogSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader(
                selectedTab == .all ? "ALL COMMANDS & CATALOG" : selectedTab.rawValue.uppercased(),
                count: filteredItems.count
            )

            LazyVStack(spacing: 8) {
                ForEach(filteredItems) { item in
                    catalogRow(item)
                }
            }
        }
    }

    private func catalogRow(_ item: DrawerItem) -> some View {
        Button {
            haptics.utilityTap()
            insertTokenCleanly(item.snippet)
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
            .frame(minHeight: 48)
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
                insertTokenCleanly(item.snippet)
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

    private func insertTokenCleanly(_ snippet: String) {
        store.insertSnippet(snippet)
    }

    private func openComposer(id: UUID? = nil, title: String, body: String) {
        editingCustomTemplateID = id
        customTitleDraft = title
        customBodyDraft = body
        showCustomComposer = true
    }

    private func templateSource(for binding: ScalkUserBinding) -> String {
        if !binding.signature.isEmpty, binding.signature.contains("=") || binding.signature.hasPrefix("(") {
            return binding.signature
        }
        if !binding.preview.isEmpty {
            return "\(binding.name) = \(binding.preview)"
        }
        return binding.signature.isEmpty ? binding.name : binding.signature
    }

    private func insertReactiveTemplate(_ template: ReactiveTemplate) {
        insertCustomBlock(title: template.title, block: template.block)
    }

    private func insertCustomBlock(title: String, block: String) {
        let trimmedExisting = store.bufferText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedExisting.isEmpty {
            store.bufferText = block
        } else {
            let separator = store.bufferText.hasSuffix("\n") ? "\n" : "\n\n"
            store.bufferText = store.bufferText + separator + block
        }
        store.evaluateBuffer()
        haptics.evalSuccess()
        store.showStatus("Inserted \(title)")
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
        if ["npv", "irr", "pmt", "fv", "pv", "cagr", "compound", "total-interest", "amort", "invest", "fft", "ifft", "db", "dbm", "undb", "parallel", "det", "inv", "solve", "transpose", "trace", "dot", "cross", "norm", "mat*", "lu", "qr", "svd", "eig", "rref"].contains(name)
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
