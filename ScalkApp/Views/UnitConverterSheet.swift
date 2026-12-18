// SPDX-License-Identifier: GPL-3.0-or-later
// 🄯 COPYLEFT 2027 william@theesfeld.net — scalk for iOS & iPadOS

import SwiftUI

/// Fast visual `cv` Unit Converter sheet — tap value + From + To to insert and evaluate `cv ...`.
public struct UnitConverterSheet: View {
    @Bindable var store: ScalkSessionStore
    let preferences: AppPreferences
    let haptics: HapticsEngine
    let palette: ScalkPalette

    @Environment(\.dismiss) private var dismiss

    @State private var selectedCategory: UnitCategory = .velocity
    @State private var valueText: String = "100"
    @State private var fromUnit: String = "fpm"
    @State private var toUnit: String = "m/s"
    @State private var searchQuery: String = ""

    private struct UnitOption: Identifiable, Hashable, Sendable {
        let code: String
        let label: String
        var id: String { code }
    }

    private enum UnitCategory: String, CaseIterable, Identifiable, Sendable {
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

    private var commandString: String {
        let trimmed = valueText.trimmingCharacters(in: .whitespacesAndNewlines)
        let val = trimmed.isEmpty ? "1" : trimmed
        return "cv \(val) \(fromUnit) \(toUnit)"
    }

    private var filteredCatalogUnits: [CatalogEntry] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return [] }
        return store.catalog.units.filter { unit in
            unit.id.lowercased().contains(q)
                || unit.name.lowercased().contains(q)
                || unit.category.lowercased().contains(q)
                || unit.summary.lowercased().contains(q)
        }
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Live cv expression preview card
                    VStack(alignment: .leading, spacing: 8) {
                        Text("EXPRESSION")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(palette.fgMuted)

                        HStack(spacing: 10) {
                            Text(
                                ScalkSyntaxHighlighter.highlight(
                                    commandString,
                                    palette: palette,
                                    fontChoice: preferences.fontChoice,
                                    fontSize: 18
                                )
                            )
                            Spacer()
                            Button {
                                haptics.utilityTap()
                                let oldFrom = fromUnit
                                fromUnit = toUnit
                                toUnit = oldFrom
                            } label: {
                                Image(systemName: "arrow.left.arrow.right")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(palette.accent)
                                    .padding(8)
                            }
                            .buttonStyle(.plain)
                            .scalkGlassPill(palette: palette, tint: palette.accent.opacity(0.18), isActive: false, interactive: true)
                            .accessibilityLabel("Swap From and To units")
                        }
                    }
                    .padding(14)
                    .scalkGlassSurface(palette: palette, cornerRadius: 18)

                    // Value input + quick presets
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
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4)
                                }
                                .buttonStyle(.plain)
                                .scalkGlassPill(palette: palette, tint: palette.ok.opacity(0.16), isActive: false, interactive: true)
                            }
                        }

                        TextField("Value (e.g. 100)", text: $valueText)
                            .keyboardType(.decimalPad)
                            .scalkMonoFont(preferences.fontChoice, size: 20, weight: .semibold, relativeTo: .title3)
                            .foregroundStyle(palette.fgPrimary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(palette.bgSurface)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(palette.borderSubtle, lineWidth: 1)
                            )
                    }

                    // Category horizontal strip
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
                    }

                    // From & To unit chip pickers
                    unitSelectionGrid(title: "FROM", selected: $fromUnit, options: selectedCategory.options)
                    unitSelectionGrid(title: "TO", selected: $toUnit, options: selectedCategory.options)

                    // Search all engine units from live catalog
                    if !store.catalog.units.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("SEARCH ALL UNITS (\(store.catalog.units.count))")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(palette.fgMuted)

                            TextField("Search fpm, inH2O, eV, kWh, MPa…", text: $searchQuery)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                                .scalkMonoFont(preferences.fontChoice, size: 14, relativeTo: .callout)
                                .foregroundStyle(palette.fgPrimary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(palette.bgSurface)
                                )

                            if !filteredCatalogUnits.isEmpty {
                                VStack(spacing: 6) {
                                    ForEach(filteredCatalogUnits.prefix(12)) { unit in
                                        HStack {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(unit.symbol ?? unit.id)
                                                    .scalkMonoFont(preferences.fontChoice, size: 14, weight: .bold, relativeTo: .callout)
                                                    .foregroundStyle(palette.tokUnit)
                                                Text(unit.name)
                                                    .font(.caption)
                                                    .foregroundStyle(palette.fgMuted)
                                            }
                                            Spacer()
                                            Button("From") {
                                                haptics.selectionChanged()
                                                fromUnit = unit.snippet.isEmpty ? unit.id : unit.snippet
                                            }
                                            .font(.caption.weight(.semibold))
                                            .buttonStyle(.bordered)
                                            .tint(palette.accent)

                                            Button("To") {
                                                haptics.selectionChanged()
                                                toUnit = unit.snippet.isEmpty ? unit.id : unit.snippet
                                            }
                                            .font(.caption.weight(.semibold))
                                            .buttonStyle(.bordered)
                                            .tint(palette.ok)
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .fill(palette.bgSurface.opacity(0.65))
                                        )
                                    }
                                }
                            }
                        }
                    }

                    // Action buttons
                    HStack(spacing: 12) {
                        Button {
                            haptics.utilityTap()
                            store.appendToken(commandString)
                            dismiss()
                        } label: {
                            Text("Insert")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(palette.fgPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                        }
                        .buttonStyle(.plain)
                        .scalkGlassKey(palette: palette, cornerRadius: 16, tint: nil, interactive: true)

                        Button {
                            haptics.equalsTap()
                            store.evaluateExpression(commandString)
                            if store.lastError != nil {
                                haptics.evalError()
                            } else {
                                haptics.evalSuccess()
                            }
                            dismiss()
                        } label: {
                            Text("Convert & Eval")
                                .font(.callout.weight(.bold))
                                .foregroundStyle(palette.isDark ? palette.bgCanvas : Color.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                        }
                        .buttonStyle(.plain)
                        .scalkGlassKey(palette: palette, cornerRadius: 16, tint: palette.accent.opacity(0.85), interactive: true)
                    }
                    .padding(.top, 4)
                }
                .padding(16)
            }
            .background(palette.bgCanvas.ignoresSafeArea())
            .navigationTitle("Unit Converter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .onAppear {
            if let scalar = store.lastResult?.copyScalar, !scalar.isEmpty, Double(scalar) != nil {
                valueText = scalar
            }
        }
    }

    private func unitSelectionGrid(
        title: String,
        selected: Binding<String>,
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
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)
                    .scalkGlassKey(
                        palette: palette,
                        cornerRadius: 14,
                        tint: isSelected ? palette.accent.opacity(0.24) : nil,
                        interactive: true
                    )
                }
            }
        }
    }
}
