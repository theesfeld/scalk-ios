// SPDX-License-Identifier: GPL-3.0-or-later
// 🄯 COPYLEFT 2027 william@theesfeld.net — scalk for iOS & iPadOS

import SwiftUI

/// Fast visual `cv` Unit Converter sheet with live as-you-type preview evaluation,
/// `±` / `Done` keyboard toolbar for negative temperatures, flat scroll-safe unit grids,
/// and a docked Liquid Glass action bar.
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
    @State private var livePreview: ScalkEvalResult?
    @State private var didCopyPreview: Bool = false
    @State private var copyFeedbackTask: Task<Void, Never>?

    @FocusState private var focusedField: FocusField?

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
            if let scalar = store.lastResult?.copyScalar, !scalar.isEmpty, Double(scalar) != nil {
                valueText = scalar
            }
            refreshLivePreview()
        }
        .onChange(of: commandString) { _, _ in
            refreshLivePreview()
        }
        .onChange(of: isPartialNumberEntry) { _, _ in
            refreshLivePreview()
        }
        .onDisappear {
            copyFeedbackTask?.cancel()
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
                    let oldFrom = fromUnit
                    fromUnit = toUnit
                    toUnit = oldFrom
                } label: {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(palette.accent)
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
                        Text(preview.primary)
                            .scalkMonoFont(preferences.fontChoice, size: 26, weight: .bold, relativeTo: .title2)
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
                    let needsSpace = store.inputText.last.map { !$0.isWhitespace && $0 != "(" } ?? false
                    store.appendToken(needsSpace ? " \(commandString)" : commandString)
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

    // MARK: - Helpers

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
