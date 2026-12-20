// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

import SwiftUI

/// Fast visual `cv` Unit Converter sheet with live as-you-type preview evaluation,
/// `±` / `Done` keyboard toolbar for negative temperatures, flat scroll-safe unit grids,
/// and a docked Liquid Glass action bar.
public struct UnitConverterSheet: View {
    @Bindable var store: ScalkSessionStore
    let preferences: AppPreferences
    let haptics: HapticsEngine
    let palette: ScalkPalette
    let initialValue: String?
    let initialUnit: String?

    @Environment(\.dismiss) private var dismiss

    @State private var selectedCategory: UnitCategory = .temperature
    @State private var valueText: String = "100"
    @State private var fromUnit: String = "degF"
    @State private var toUnit: String = "degC"
    @State private var searchQuery: String = ""
    @State private var livePreview: ScalkEvalResult?
    @State private var didCopyPreview: Bool = false
    @State private var copyFeedbackTask: Task<Void, Never>?
    @State private var swapRotationDegrees: Double = 0
    @State private var didInitializePrefill: Bool = false
    @State private var isRefreshingFX: Bool = false
    @State private var fxRefreshTask: Task<Void, Never>?

    @FocusState private var focusedField: FocusField?

    public init(
        store: ScalkSessionStore,
        preferences: AppPreferences,
        haptics: HapticsEngine,
        palette: ScalkPalette,
        initialValue: String? = nil,
        initialUnit: String? = nil
    ) {
        self._store = Bindable(wrappedValue: store)
        self.preferences = preferences
        self.haptics = haptics
        self.palette = palette
        self.initialValue = initialValue
        self.initialUnit = initialUnit
    }

    private enum FocusField: Hashable {
        case value
        case search
    }

    private struct UnitOption: Identifiable, Hashable, Sendable {
        let code: String
        let label: String
        var id: String { code }
    }

    private enum UnitCategory: String, CaseIterable, Identifiable, Sendable {
        case currency = "Currency"
        case velocity = "Velocity"
        case flow = "Flow"
        case temperature = "Temp"
        case length = "Length"
        case area = "Area"
        case mass = "Mass"
        case pressure = "Pressure"
        case energy = "Energy"
        case power = "Power"
        case electrical = "Electrical"

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .currency: "banknote"
            case .velocity: "wind"
            case .flow: "drop.degreesign"
            case .temperature: "thermometer.medium"
            case .length: "ruler"
            case .area: "square.dashed"
            case .mass: "scalemass"
            case .pressure: "gauge.with.needle"
            case .energy: "flame"
            case .power: "bolt.circle"
            case .electrical: "bolt.fill"
            }
        }

        var options: [UnitOption] {
            switch self {
            case .currency:
                return [
                    UnitOption(code: "USD", label: "USD"),
                    UnitOption(code: "EUR", label: "EUR"),
                    UnitOption(code: "GBP", label: "GBP"),
                    UnitOption(code: "JPY", label: "JPY"),
                    UnitOption(code: "CAD", label: "CAD"),
                    UnitOption(code: "CHF", label: "CHF"),
                    UnitOption(code: "AUD", label: "AUD"),
                    UnitOption(code: "NZD", label: "NZD"),
                    UnitOption(code: "CNY", label: "CNY"),
                    UnitOption(code: "HKD", label: "HKD"),
                    UnitOption(code: "SGD", label: "SGD"),
                    UnitOption(code: "SEK", label: "SEK"),
                    UnitOption(code: "NOK", label: "NOK"),
                    UnitOption(code: "DKK", label: "DKK"),
                    UnitOption(code: "MXN", label: "MXN"),
                    UnitOption(code: "BRL", label: "BRL"),
                    UnitOption(code: "INR", label: "INR"),
                    UnitOption(code: "KRW", label: "KRW"),
                    UnitOption(code: "PLN", label: "PLN"),
                    UnitOption(code: "CZK", label: "CZK"),
                    UnitOption(code: "ZAR", label: "ZAR"),
                    UnitOption(code: "TRY", label: "TRY"),
                    UnitOption(code: "ILS", label: "ILS"),
                    UnitOption(code: "AED", label: "AED"),
                    UnitOption(code: "SAR", label: "SAR"),
                    UnitOption(code: "THB", label: "THB"),
                    UnitOption(code: "TWD", label: "TWD"),
                    UnitOption(code: "PHP", label: "PHP"),
                    UnitOption(code: "IDR", label: "IDR"),
                    UnitOption(code: "MYR", label: "MYR"),
                ]
            case .velocity:
                return [
                    UnitOption(code: "fpm", label: "ft/min"),
                    UnitOption(code: "m/s", label: "m/s"),
                    UnitOption(code: "km/h", label: "km/h"),
                    UnitOption(code: "mph", label: "mph"),
                    UnitOption(code: "ft/s", label: "ft/s"),
                    UnitOption(code: "kn", label: "knots"),
                ]
            case .flow:
                return [
                    UnitOption(code: "cfm", label: "ft³/min"),
                    UnitOption(code: "gpm", label: "gal/min"),
                    UnitOption(code: "L/s", label: "L/s"),
                    UnitOption(code: "L/min", label: "L/min"),
                    UnitOption(code: "m^3/s", label: "m³/s"),
                    UnitOption(code: "m^3/h", label: "m³/h"),
                ]
            case .temperature:
                return [
                    UnitOption(code: "degF", label: "°F"),
                    UnitOption(code: "degC", label: "°C"),
                    UnitOption(code: "K", label: "K"),
                    UnitOption(code: "degR", label: "°R"),
                ]
            case .length:
                return [
                    UnitOption(code: "m", label: "m"),
                    UnitOption(code: "ft", label: "ft"),
                    UnitOption(code: "in", label: "in"),
                    UnitOption(code: "cm", label: "cm"),
                    UnitOption(code: "mm", label: "mm"),
                    UnitOption(code: "km", label: "km"),
                    UnitOption(code: "mi", label: "mi"),
                    UnitOption(code: "yd", label: "yd"),
                ]
            case .area:
                return [
                    UnitOption(code: "m^2", label: "m²"),
                    UnitOption(code: "ft^2", label: "ft²"),
                    UnitOption(code: "in^2", label: "in²"),
                    UnitOption(code: "cm^2", label: "cm²"),
                    UnitOption(code: "acre", label: "acre"),
                    UnitOption(code: "ha", label: "ha"),
                ]
            case .mass:
                return [
                    UnitOption(code: "kg", label: "kg"),
                    UnitOption(code: "lb", label: "lb"),
                    UnitOption(code: "g", label: "g"),
                    UnitOption(code: "oz", label: "oz"),
                    UnitOption(code: "mg", label: "mg"),
                    UnitOption(code: "t", label: "tonne"),
                ]
            case .pressure:
                return [
                    UnitOption(code: "psi", label: "psi"),
                    UnitOption(code: "bar", label: "bar"),
                    UnitOption(code: "inH2O", label: "inH₂O"),
                    UnitOption(code: "Pa", label: "Pa"),
                    UnitOption(code: "kPa", label: "kPa"),
                    UnitOption(code: "MPa", label: "MPa"),
                    UnitOption(code: "atm", label: "atm"),
                    UnitOption(code: "mmHg", label: "mmHg"),
                ]
            case .energy:
                return [
                    UnitOption(code: "eV", label: "eV"),
                    UnitOption(code: "kWh", label: "kWh"),
                    UnitOption(code: "BTU", label: "BTU"),
                    UnitOption(code: "J", label: "J"),
                    UnitOption(code: "kJ", label: "kJ"),
                    UnitOption(code: "cal", label: "cal"),
                    UnitOption(code: "kcal", label: "kcal"),
                ]
            case .power:
                return [
                    UnitOption(code: "W", label: "W"),
                    UnitOption(code: "kW", label: "kW"),
                    UnitOption(code: "MW", label: "MW"),
                    UnitOption(code: "hp", label: "hp"),
                    UnitOption(code: "BTU/h", label: "BTU/h"),
                ]
            case .electrical:
                return [
                    UnitOption(code: "V", label: "V"),
                    UnitOption(code: "mV", label: "mV"),
                    UnitOption(code: "kV", label: "kV"),
                    UnitOption(code: "A", label: "A"),
                    UnitOption(code: "mA", label: "mA"),
                    UnitOption(code: "Ohm", label: "Ω"),
                    UnitOption(code: "kOhm", label: "kΩ"),
                    UnitOption(code: "Hz", label: "Hz"),
                    UnitOption(code: "kHz", label: "kHz"),
                    UnitOption(code: "MHz", label: "MHz"),
                ]
            }
        }
    }

    private var sanitizedValueText: String {
        valueText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: "−", with: "-")
    }

    private var isPartialNumberEntry: Bool {
        let s = sanitizedValueText
        return s == "-" || s == "+" || s == "." || s == "-." || s == "+."
    }

    private var commandString: String {
        let val = sanitizedValueText.isEmpty || isPartialNumberEntry ? "1" : sanitizedValueText
        return "cv \(val) \(fromUnit) \(toUnit)"
    }

    private var trimmedSearchQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var filteredCatalogUnits: [CatalogEntry] {
        let q = trimmedSearchQuery
        guard !q.isEmpty else { return [] }
        return store.catalog.units.filter { unit in
            unit.id.lowercased().contains(q)
                || (unit.symbol?.lowercased().contains(q) ?? false)
                || unit.name.lowercased().contains(q)
                || unit.category.lowercased().contains(q)
                || (unit.dimension?.lowercased().contains(q) ?? false)
                || unit.summary.lowercased().contains(q)
        }
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    livePreviewCard
                    valueInputSection
                    categoryStrip
                    if selectedCategory == .currency {
                        currencyFXStatusStrip
                    }
                    if !preferences.recentUnitPairs.isEmpty {
                        recentPairsStrip
                    }
                    unitSelectionGrid(title: "FROM", selected: $fromUnit, opposite: $toUnit, options: selectedCategory.options)
                    unitSelectionGrid(title: "TO", selected: $toUnit, opposite: $fromUnit, options: selectedCategory.options)
                    catalogSearchSection
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(palette.bgCanvas.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                bottomActionDock
            }
            .navigationTitle("Unit Converter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    if focusedField == .value {
                        Button {
                            haptics.utilityTap()
                            toggleSign()
                        } label: {
                            Text("±")
                                .font(.body.weight(.bold))
                                .frame(minWidth: 44, minHeight: 32)
                        }
                        .accessibilityLabel("Toggle positive or negative sign")
                    }
                    Spacer()
                    Button("Done") {
                        focusedField = nil
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .onAppear {
            store.ensureCatalogLoaded()
            if !didInitializePrefill {
                didInitializePrefill = true
                applyInitialPrefill()
            }
            refreshLivePreview()
        }
        .onChange(of: commandString) { _, _ in
            refreshLivePreview()
        }
        .onChange(of: isPartialNumberEntry) { _, _ in
            refreshLivePreview()
        }
        .onChange(of: preferences.fxRatesUpdatedAt) { _, _ in
            if selectedCategory == .currency {
                refreshLivePreview()
            }
        }
        .onDisappear {
            copyFeedbackTask?.cancel()
            fxRefreshTask?.cancel()
        }
    }

    // MARK: - Live Converted Preview Card

    private var livePreviewCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("LIVE CONVERSION")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(palette.fgMuted)

                    Text(
                        ScalkSyntaxHighlighter.highlight(
                            commandString,
                            palette: palette,
                            fontChoice: preferences.fontChoice,
                            fontSize: 15
                        )
                    )
                    .lineLimit(2)
                }

                Spacer(minLength: 8)

                Button {
                    haptics.utilityTap()
                    withAnimation(.spring(duration: 0.34, bounce: 0.24)) {
                        swapRotationDegrees += 180
                    }
                    let oldFrom = fromUnit
                    fromUnit = toUnit
                    toUnit = oldFrom
                } label: {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(palette.accent)
                        .rotationEffect(.degrees(swapRotationDegrees))
                        .frame(width: 44, height: 44)
                        .background(
                            Circle().fill(palette.accent.opacity(0.16))
                        )
                        .overlay(
                            Circle().strokeBorder(palette.accent.opacity(0.38), lineWidth: 1)
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(ConverterTapButtonStyle())
                .accessibilityLabel("Swap From and To units")
            }

            Divider().overlay(palette.borderSubtle)

            if isPartialNumberEntry {
                Text("Enter a number…")
                    .scalkMonoFont(preferences.fontChoice, size: 18, weight: .medium, relativeTo: .title3)
                    .foregroundStyle(palette.fgMuted)
            } else if let preview = livePreview, preview.ok {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        let formattedPrimary = ScalkNumberDisplayFormatter.format(
                            preview.primary,
                            style: preferences.thousandsSeparator
                        )
                        Text(formattedPrimary)
                            .scalkMonoFont(preferences.fontChoice, size: 26, weight: .bold, relativeTo: .title2)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .animation(.snappy(duration: 0.2), value: formattedPrimary)
                            .foregroundStyle(palette.ok)
                            .minimumScaleFactor(0.65)
                            .lineLimit(2)

                        if let sec = preview.secondary, !sec.isEmpty, !Self.isRadixLiteral(sec) {
                            Text("\(preview.secondaryIsExact ? "=" : "≈") \(sec)")
                                .scalkMonoFont(preferences.fontChoice, size: 13, weight: .medium, relativeTo: .caption)
                                .foregroundStyle(palette.fgMuted)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 6)

                    Button {
                        haptics.evalSuccess()
                        preferences.recordUnitPair(from: fromUnit, to: toUnit, category: selectedCategory.rawValue)
                        let payload = preview.copyAscii.isEmpty ? preview.primary : preview.copyAscii
                        store.copyText(payload, label: "Copied \(preview.primary)")
                        triggerCopyFeedback()
                    } label: {
                        Image(systemName: didCopyPreview ? "checkmark" : "doc.on.doc")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.ok)
                            .frame(width: 44, height: 44)
                            .background(
                                Circle().fill(palette.ok.opacity(didCopyPreview ? 0.24 : 0.14))
                            )
                            .contentShape(Circle())
                    }
                    .buttonStyle(ConverterTapButtonStyle())
                    .accessibilityLabel(didCopyPreview ? "Copied converted answer" : "Copy converted answer")
                }
            } else if let err = livePreview?.error, !err.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(palette.warn)
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(palette.warn)
                        .lineLimit(2)
                }
            } else {
                Text("—")
                    .scalkMonoFont(preferences.fontChoice, size: 22, weight: .semibold, relativeTo: .title3)
                    .foregroundStyle(palette.fgMuted)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(palette.bgSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(palette.borderSubtle, lineWidth: 1)
        )
    }

    // MARK: - Value Input

    private var valueInputSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("VALUE")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(palette.fgMuted)
                Spacer()
                if let lastScalar = store.lastResult?.copyScalar, !lastScalar.isEmpty {
                    Button {
                        haptics.utilityTap()
                        valueText = lastScalar
                    } label: {
                        Text("Use ans (\(lastScalar))")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.ok)
                            .lineLimit(1)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .frame(minHeight: 32)
                            .background(
                                Capsule().fill(palette.ok.opacity(0.16))
                            )
                            .overlay(
                                Capsule().strokeBorder(palette.ok.opacity(0.35), lineWidth: 1)
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(ConverterTapButtonStyle())
                }
            }

            HStack(spacing: 4) {
                TextField("Value (e.g. 100 or -40)", text: $valueText)
                    .focused($focusedField, equals: .value)
                    .keyboardType(.decimalPad)
                    .scalkMonoFont(preferences.fontChoice, size: 20, weight: .semibold, relativeTo: .title3)
                    .foregroundStyle(palette.fgPrimary)
                    .padding(.leading, 14)
                    .frame(minHeight: 48)

                if !valueText.isEmpty {
                    Button {
                        haptics.utilityTap()
                        valueText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(palette.fgMuted)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(ConverterTapButtonStyle())
                    .accessibilityLabel("Clear value")
                }

                Button {
                    haptics.utilityTap()
                    toggleSign()
                } label: {
                    Text("±")
                        .font(.body.weight(.bold))
                        .foregroundStyle(palette.accent)
                        .frame(width: 44, height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(palette.accent.opacity(0.14))
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(ConverterTapButtonStyle())
                .padding(.trailing, 4)
                .accessibilityLabel("Negate value")
            }
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(palette.bgSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(focusedField == .value ? palette.accent : palette.borderSubtle, lineWidth: focusedField == .value ? 1.5 : 1)
            )
        }
    }

    // MARK: - Category Strip (Flat Solid Capsules)

    private var categoryStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(UnitCategory.allCases) { category in
                    let active = selectedCategory == category
                    Button {
                        haptics.selectionChanged()
                        selectedCategory = category
                        let opts = category.options
                        if opts.count >= 2 {
                            fromUnit = opts[0].code
                            toUnit = opts[1].code
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: category.icon)
                                .font(.caption)
                            Text(category.rawValue)
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(active ? palette.accent : palette.fgPrimary)
                        .padding(.horizontal, 12)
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
                    .buttonStyle(ConverterTapButtonStyle())
                }
            }
        }
    }

    // MARK: - Currency FX Status Strip

    private var currencyFXStatusStrip: some View {
        let isLiveWithTimestamp = preferences.liveFXEnabled && preferences.fxRatesUpdatedAt != nil
        return HStack(spacing: 8) {
            Image(systemName: preferences.liveFXEnabled ? "globe" : "internaldrive")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(isLiveWithTimestamp ? palette.ok : (preferences.liveFXEnabled ? palette.accent : palette.fgMuted))

            if preferences.liveFXEnabled, let updatedAt = preferences.fxRatesUpdatedAt {
                HStack(spacing: 0) {
                    Text("ECB rates · ")
                    Text(updatedAt, style: .relative)
                    Text(" ago")
                }
                .font(.caption2.weight(.medium))
                .foregroundStyle(palette.fgMuted)
                .lineLimit(1)
            } else if preferences.liveFXEnabled {
                Text(isRefreshingFX ? "Fetching ECB rates…" : "Live ECB rates enabled")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(palette.fgMuted)
                    .lineLimit(1)
            } else {
                Text("Offline reference rates")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(palette.fgMuted)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if preferences.liveFXEnabled {
                Button {
                    triggerFXRefresh()
                } label: {
                    Group {
                        if isRefreshingFX {
                            ProgressView()
                                .controlSize(.mini)
                                .tint(palette.accent)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(palette.accent)
                        }
                    }
                    .frame(width: 32, height: 28)
                    .background(
                        Capsule()
                            .fill(palette.accent.opacity(0.14))
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(palette.accent.opacity(0.35), lineWidth: 1)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(ConverterTapButtonStyle())
                .disabled(isRefreshingFX)
                .accessibilityLabel("Refresh ECB currency exchange rates")
            } else {
                Button {
                    preferences.liveFXEnabled = true
                    triggerFXRefresh()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "globe")
                            .font(.caption2.weight(.semibold))
                        Text("Use Live ECB")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 28)
                    .background(
                        Capsule()
                            .fill(palette.accent.opacity(0.14))
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(palette.accent.opacity(0.35), lineWidth: 1)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(ConverterTapButtonStyle())
                .accessibilityLabel("Enable live ECB currency exchange rates")
                .accessibilityHint("Opts in to anonymous ECB exchange rates from frankfurter.app")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(palette.bgSurface.opacity(0.75))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(palette.borderSubtle, lineWidth: 1)
        )
    }

    private func triggerFXRefresh() {
        guard !isRefreshingFX else { return }
        haptics.utilityTap()
        isRefreshingFX = true
        fxRefreshTask?.cancel()
        fxRefreshTask = Task { @MainActor in
            let ok = await CurrencyFXService.refreshNow(preferences: preferences, store: store)
            guard !Task.isCancelled else { return }
            isRefreshingFX = false
            if ok {
                haptics.evalSuccess()
                refreshLivePreview()
            } else {
                haptics.evalError()
            }
        }
    }

    // MARK: - Recent Pairs Capsule Strip

    private var recentPairsStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("RECENT PAIRS")
                .font(.caption2.weight(.bold))
                .foregroundStyle(palette.fgMuted)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(preferences.recentUnitPairs) { pair in
                        let isActive = pair.fromUnit == fromUnit && pair.toUnit == toUnit
                        Button {
                            haptics.selectionChanged()
                            fromUnit = pair.fromUnit
                            toUnit = pair.toUnit
                            if let matchedCat = Self.resolveCategory(for: pair.category, from: pair.fromUnit, to: pair.toUnit) {
                                selectedCategory = matchedCat
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(Self.prettyLabel(for: pair.fromUnit))
                                Image(systemName: "arrow.left.arrow.right")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(isActive ? palette.accent : palette.fgMuted)
                                Text(Self.prettyLabel(for: pair.toUnit))
                            }
                            .scalkMonoFont(preferences.fontChoice, size: 12, weight: .semibold, relativeTo: .caption)
                            .foregroundStyle(isActive ? palette.accent : palette.fgPrimary)
                            .padding(.horizontal, 11)
                            .frame(minHeight: 34)
                            .background(
                                Capsule()
                                    .fill(isActive ? palette.accent.opacity(0.18) : palette.bgSurface)
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(isActive ? palette.accent : palette.borderSubtle, lineWidth: isActive ? 1.5 : 1)
                            )
                            .contentShape(Capsule())
                        }
                        .buttonStyle(ConverterTapButtonStyle())
                        .accessibilityLabel("Convert \(pair.fromUnit) to \(pair.toUnit)")
                    }
                }
            }
        }
    }

    // MARK: - From & To Grids (Flat Solid Cards)

    private func unitSelectionGrid(
        title: String,
        selected: Binding<String>,
        opposite: Binding<String>,
        options: [UnitOption]
    ) -> some View {
        let columns = [GridItem(.adaptive(minimum: 78), spacing: 8)]
        return VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption2.weight(.bold))
                .foregroundStyle(palette.fgMuted)

            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(options) { opt in
                    let isSelected = selected.wrappedValue == opt.code
                    Button {
                        haptics.selectionChanged()
                        if opt.code == opposite.wrappedValue && selected.wrappedValue != opt.code {
                            opposite.wrappedValue = selected.wrappedValue
                        }
                        selected.wrappedValue = opt.code
                    } label: {
                        VStack(spacing: 2) {
                            Text(opt.label)
                                .scalkMonoFont(preferences.fontChoice, size: 14, weight: .bold, relativeTo: .callout)
                                .foregroundStyle(isSelected ? palette.accent : palette.fgPrimary)
                            if opt.label != opt.code {
                                Text(opt.code)
                                    .font(.caption2)
                                    .foregroundStyle(palette.fgMuted)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(isSelected ? palette.accent.opacity(0.18) : palette.bgSurface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(isSelected ? palette.accent : palette.borderSubtle, lineWidth: isSelected ? 1.5 : 1)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(ConverterTapButtonStyle())
                }
            }
        }
    }

    // MARK: - Search All Engine Units

    @ViewBuilder
    private var catalogSearchSection: some View {
        if !store.catalog.units.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("SEARCH ALL UNITS (\(store.catalog.units.count))")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(palette.fgMuted)

                HStack(spacing: 4) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.fgMuted)
                        .padding(.leading, 12)

                    TextField("Search fpm, inH2O, eV, kWh, MPa…", text: $searchQuery)
                        .focused($focusedField, equals: .search)
                        .submitLabel(.search)
                        .onSubmit { focusedField = nil }
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .scalkMonoFont(preferences.fontChoice, size: 14, relativeTo: .callout)
                        .foregroundStyle(palette.fgPrimary)
                        .padding(.trailing, searchQuery.isEmpty ? 12 : 0)
                        .frame(minHeight: 44)

                    if !searchQuery.isEmpty {
                        Button {
                            haptics.utilityTap()
                            searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(palette.fgMuted)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(ConverterTapButtonStyle())
                        .accessibilityLabel("Clear unit search")
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(palette.bgSurface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(focusedField == .search ? palette.accent : palette.borderSubtle, lineWidth: focusedField == .search ? 1.5 : 1)
                )

                if !trimmedSearchQuery.isEmpty && filteredCatalogUnits.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption)
                            .foregroundStyle(palette.fgMuted)
                        Text("No units match \"\(searchQuery.trimmingCharacters(in: .whitespacesAndNewlines))\". Try symbols like fpm, degC, psi, or kWh.")
                            .font(.caption)
                            .foregroundStyle(palette.fgMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(palette.bgSurface.opacity(0.6))
                    )
                } else if !filteredCatalogUnits.isEmpty {
                    VStack(spacing: 6) {
                        ForEach(filteredCatalogUnits.prefix(12)) { unit in
                            let token = unit.snippet.isEmpty ? unit.id : unit.snippet
                            let isFrom = fromUnit == token
                            let isTo = toUnit == token

                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(unit.symbol ?? unit.id)
                                        .scalkMonoFont(preferences.fontChoice, size: 14, weight: .bold, relativeTo: .callout)
                                        .foregroundStyle(palette.tokUnit)
                                    Text(unit.name)
                                        .font(.caption)
                                        .foregroundStyle(palette.fgMuted)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 6)

                                Button {
                                    haptics.selectionChanged()
                                    fromUnit = token
                                    focusedField = nil
                                } label: {
                                    Text("From")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(isFrom ? (palette.isDark ? palette.bgCanvas : Color.white) : palette.accent)
                                        .padding(.horizontal, 12)
                                        .frame(minHeight: 36)
                                        .background(
                                            Capsule().fill(isFrom ? palette.accent : palette.accent.opacity(0.14))
                                        )
                                        .contentShape(Capsule())
                                }
                                .buttonStyle(ConverterTapButtonStyle())

                                Button {
                                    haptics.selectionChanged()
                                    toUnit = token
                                    focusedField = nil
                                } label: {
                                    Text("To")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(isTo ? (palette.isDark ? palette.bgCanvas : Color.white) : palette.ok)
                                        .padding(.horizontal, 12)
                                        .frame(minHeight: 36)
                                        .background(
                                            Capsule().fill(isTo ? palette.ok : palette.ok.opacity(0.14))
                                        )
                                        .contentShape(Capsule())
                                }
                                .buttonStyle(ConverterTapButtonStyle())
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .frame(minHeight: 52)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(palette.bgSurface.opacity(0.75))
                            )
                        }
                    }
                }
            }
        }
    }

    // MARK: - Docked Bottom Liquid Glass Bar (Outside ScrollView)

    private var bottomActionDock: some View {
        ScalkGlassContainer(spacing: 12, palette: palette) {
            HStack(spacing: 12) {
                Button {
                    haptics.utilityTap()
                    preferences.recordUnitPair(from: fromUnit, to: toUnit, category: selectedCategory.rawValue)
                    store.insertSnippet(commandString)
                    dismiss()
                } label: {
                    Text("Insert")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(palette.fgPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
                .scalkGlassKey(palette: palette, cornerRadius: 16, tint: nil, interactive: true)

                Button {
                    focusedField = nil
                    preferences.recordUnitPair(from: fromUnit, to: toUnit, category: selectedCategory.rawValue)
                    let res = store.evaluateExpression(commandString)
                    if res.ok {
                        haptics.equalsTap()
                    } else {
                        haptics.evalError()
                    }
                    dismiss()
                } label: {
                    Text("Convert & Eval")
                        .font(.callout.weight(.bold))
                        .foregroundStyle(palette.isDark ? palette.bgCanvas : Color.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
                .scalkGlassKey(palette: palette, cornerRadius: 16, tint: palette.accent.opacity(0.85), interactive: true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(
            palette.bgCanvas.opacity(0.92)
                .overlay(alignment: .top) {
                    Divider().overlay(palette.borderSubtle)
                }
                .ignoresSafeArea(edges: .bottom)
        )
    }

    // MARK: - Prefill & Helpers

    private func applyInitialPrefill() {
        // 1. Value priority: initialValue -> store.inputText numeric prefix -> store.lastResult -> default
        let parsedInput = Self.extractLeadingNumberAndUnit(from: store.inputText)

        if let initVal = initialValue?.trimmingCharacters(in: .whitespacesAndNewlines),
           !initVal.isEmpty,
           let cleanVal = Self.cleanNumericLiteral(initVal) {
            valueText = cleanVal
        } else if let inputNum = parsedInput.number {
            valueText = inputNum
        } else if let scalar = store.lastResult?.copyScalar, !scalar.isEmpty, Double(scalar) != nil {
            valueText = scalar
        }

        // 2. Unit priority: initialUnit -> inputText trailing unit -> preferences.recentUnitPairs.first -> default
        let candidateUnit = initialUnit?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedSeedUnit = (candidateUnit?.isEmpty == false) ? candidateUnit : parsedInput.unit

        if let seedUnit = resolvedSeedUnit, !seedUnit.isEmpty {
            if let match = Self.matchPresetUnit(seedUnit) {
                selectedCategory = match.category
                fromUnit = match.code
                if let paired = Self.preferredTargetUnit(for: match.code, in: match.category, recentPairs: preferences.recentUnitPairs) {
                    toUnit = paired
                }
                return
            } else {
                // Catalog or custom unit outside preset grids
                let cleaned = Self.normalizeUnitToken(seedUnit)
                fromUnit = cleaned
                if let recent = preferences.recentUnitPairs.first(where: { $0.fromUnit == cleaned }) {
                    toUnit = recent.toUnit
                    if let cat = Self.resolveCategory(for: recent.category, from: recent.fromUnit, to: recent.toUnit) {
                        selectedCategory = cat
                    }
                } else if let recent = preferences.recentUnitPairs.first(where: { $0.toUnit == cleaned }) {
                    toUnit = recent.fromUnit
                    if let cat = Self.resolveCategory(for: recent.category, from: recent.fromUnit, to: recent.toUnit) {
                        selectedCategory = cat
                    }
                } else if let catalogUnit = store.catalog.units.first(where: {
                    $0.id.caseInsensitiveCompare(cleaned) == .orderedSame
                        || ($0.symbol?.caseInsensitiveCompare(cleaned) == .orderedSame)
                }),
                          let dim = catalogUnit.dimension,
                          let peer = store.catalog.units.first(where: {
                              $0.dimension == dim && $0.id != catalogUnit.id
                          }) {
                    toUnit = peer.snippet.isEmpty ? peer.id : peer.snippet
                }
                return
            }
        }

        // 3. Sticky last-used unit pair from AppPreferences
        if let sticky = preferences.recentUnitPairs.first {
            fromUnit = sticky.fromUnit
            toUnit = sticky.toUnit
            if let matched = Self.resolveCategory(for: sticky.category, from: sticky.fromUnit, to: sticky.toUnit) {
                selectedCategory = matched
            }
        }
    }

    private static func cleanNumericLiteral(_ raw: String) -> String? {
        let normalized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "−", with: "-")
        guard !normalized.isEmpty, Double(normalized) != nil else { return nil }
        return normalized
    }

    /// Extracts a leading numeric prefix (and optional unit token) from live `store.inputText`.
    private static func extractLeadingNumberAndUnit(from input: String) -> (number: String?, unit: String?) {
        let trimmed = input
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "−", with: "-")
        guard !trimmed.isEmpty else { return (nil, nil) }

        // Scan leading signed float/scientific literal
        let chars = Array(trimmed)
        var idx = 0
        if idx < chars.count && (chars[idx] == "-" || chars[idx] == "+") {
            idx += 1
        }
        var sawDigit = false
        while idx < chars.count && chars[idx].isNumber {
            sawDigit = true
            idx += 1
        }
        if idx < chars.count && chars[idx] == "." {
            idx += 1
            while idx < chars.count && chars[idx].isNumber {
                sawDigit = true
                idx += 1
            }
        }
        guard sawDigit else { return (nil, nil) }

        if idx < chars.count && (chars[idx] == "e" || chars[idx] == "E") {
            let expStart = idx
            var expIdx = idx + 1
            if expIdx < chars.count && (chars[expIdx] == "+" || chars[expIdx] == "-") {
                expIdx += 1
            }
            var sawExpDigit = false
            while expIdx < chars.count && chars[expIdx].isNumber {
                sawExpDigit = true
                expIdx += 1
            }
            if sawExpDigit {
                idx = expIdx
            } else {
                idx = expStart
            }
        }

        let numberStr = String(chars[0..<idx])
        guard Double(numberStr) != nil else { return (nil, nil) }

        let remainder = String(chars[idx...]).trimmingCharacters(in: .whitespaces)
        if !remainder.isEmpty {
            let firstTok = remainder.split(whereSeparator: { $0.isWhitespace }).first.map(String.init)
            if let tok = firstTok, matchPresetUnit(tok) != nil {
                return (numberStr, tok)
            }
        }
        return (numberStr, nil)
    }

    private static func normalizeUnitToken(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        switch trimmed {
        case "°F", "℉", "degf", "DEGF": return "degF"
        case "°C", "℃", "degc", "DEGC": return "degC"
        case "°R", "degr", "DEGR": return "degR"
        case "Ω", "ohm", "ohms": return "Ohm"
        case "kΩ", "kohm": return "kOhm"
        case "inH₂O", "inh2o": return "inH2O"
        case "ft/min": return "fpm"
        case "ft³/min", "ft^3/min": return "cfm"
        case "gal/min": return "gpm"
        case "m²": return "m^2"
        case "ft²": return "ft^2"
        case "in²": return "in^2"
        case "cm²": return "cm^2"
        case "m³/s": return "m^3/s"
        case "m³/h": return "m^3/h"
        case "BTU/hr", "btu/hr", "btu/h": return "BTU/h"
        case "$", "US$": return "USD"
        case "€": return "EUR"
        case "£": return "GBP"
        case "¥": return "JPY"
        default: return trimmed
        }
    }

    private static func matchPresetUnit(_ raw: String) -> (category: UnitCategory, code: String)? {
        let normalized = normalizeUnitToken(raw)
        // Exact match first (important for case-sensitive units like `m` vs `M`, `mV` vs `MV`, `Pa`)
        for category in UnitCategory.allCases {
            if let exact = category.options.first(where: { $0.code == normalized || $0.label == normalized }) {
                return (category, exact.code)
            }
        }
        // Case-insensitive fallback
        for category in UnitCategory.allCases {
            if let ci = category.options.first(where: {
                $0.code.caseInsensitiveCompare(normalized) == .orderedSame
                    || $0.label.caseInsensitiveCompare(normalized) == .orderedSame
            }) {
                return (category, ci.code)
            }
        }
        return nil
    }

    private static func preferredTargetUnit(
        for fromCode: String,
        in category: UnitCategory,
        recentPairs: [ScalkUnitPair]
    ) -> String? {
        if let direct = recentPairs.first(where: { $0.fromUnit == fromCode }) {
            return direct.toUnit
        }
        if let reverse = recentPairs.first(where: { $0.toUnit == fromCode }) {
            return reverse.fromUnit
        }
        return category.options.first(where: { $0.code != fromCode })?.code
    }

    private static func resolveCategory(for categoryName: String, from: String, to: String) -> UnitCategory? {
        if let byName = UnitCategory.allCases.first(where: { $0.rawValue.caseInsensitiveCompare(categoryName) == .orderedSame }) {
            return byName
        }
        if let byFrom = matchPresetUnit(from) {
            return byFrom.category
        }
        if let byTo = matchPresetUnit(to) {
            return byTo.category
        }
        return nil
    }

    private static func prettyLabel(for code: String) -> String {
        for category in UnitCategory.allCases {
            if let opt = category.options.first(where: { $0.code == code }) {
                return opt.label
            }
        }
        switch code {
        case "degF": return "°F"
        case "degC": return "°C"
        case "degR": return "°R"
        case "Ohm": return "Ω"
        case "kOhm": return "kΩ"
        case "inH2O": return "inH₂O"
        default: return code
        }
    }

    private func toggleSign() {
        var cleaned = valueText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "−", with: "-")
        if cleaned.hasPrefix("+") {
            cleaned.removeFirst()
        }
        if cleaned.hasPrefix("-") {
            while cleaned.hasPrefix("-") {
                cleaned.removeFirst()
            }
            valueText = cleaned
        } else if cleaned.isEmpty {
            valueText = "-"
        } else {
            valueText = "-" + cleaned
        }
    }

    private func triggerCopyFeedback() {
        didCopyPreview = true
        copyFeedbackTask?.cancel()
        copyFeedbackTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1400))
            guard !Task.isCancelled else { return }
            didCopyPreview = false
        }
    }

    private static func isRadixLiteral(_ raw: String) -> Bool {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasPrefix("=") || s.hasPrefix("≈") {
            s = String(s.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if s.hasPrefix("-") || s.hasPrefix("+") {
            s.removeFirst()
        }
        return s.hasPrefix("0x") || s.hasPrefix("0b") || s.hasPrefix("0o")
    }

    private func refreshLivePreview() {
        guard !isPartialNumberEntry else {
            livePreview = nil
            return
        }
        livePreview = store.evalPreview(commandString)
    }
}

private struct ConverterTapButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1.0)
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}
