// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

import Foundation
import SwiftUI

/// Selectable fixed integer bit-widths for the interactive bit-grid card.
public enum ScalkBitWidth: Int, CaseIterable, Identifiable, Sendable {
    case bit8 = 8
    case bit16 = 16
    case bit32 = 32
    case bit64 = 64

    public var id: Int { rawValue }

    public var shortLabel: String {
        "\(rawValue)b"
    }

    public var bitMask: UInt64 {
        switch self {
        case .bit8: return 0xFF
        case .bit16: return 0xFFFF
        case .bit32: return 0xFFFF_FFFF
        case .bit64: return UInt64.max
        }
    }

    public var hexDigits: Int {
        rawValue / 4
    }

    public static func bestFit(magnitude: UInt64, isNegative: Bool) -> ScalkBitWidth {
        if isNegative {
            if magnitude <= 128 { return .bit8 }
            if magnitude <= 32_768 { return .bit16 }
            if magnitude <= 2_147_483_648 { return .bit32 }
            return .bit64
        } else {
            if magnitude <= 0xFF { return .bit8 }
            if magnitude <= 0xFFFF { return .bit16 }
            if magnitude <= 0xFFFF_FFFF { return .bit32 }
            return .bit64
        }
    }
}

/// Interactive expandable 8/16/32/64-bit toggle grid card for integer tape entries.
/// Tapping any bit flips it live with haptic feedback and updates Unsigned, Signed, and Hex readouts.
public struct InteractiveBitGridCardView: View {
    let palette: ScalkPalette
    let fontChoice: ScalkFontChoice
    let haptics: HapticsEngine
    let onInsertValue: @MainActor (String) -> Void
    let onCopyValue: @MainActor (String, String) -> Void
    let onCollapse: @MainActor () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    @State private var rawBits: UInt64
    @State private var width: ScalkBitWidth

    public init(
        initialMagnitude: UInt64,
        initialIsNegative: Bool,
        palette: ScalkPalette,
        fontChoice: ScalkFontChoice,
        haptics: HapticsEngine,
        onInsertValue: @escaping @MainActor (String) -> Void,
        onCopyValue: @escaping @MainActor (String, String) -> Void,
        onCollapse: @escaping @MainActor () -> Void
    ) {
        self.palette = palette
        self.fontChoice = fontChoice
        self.haptics = haptics
        self.onInsertValue = onInsertValue
        self.onCopyValue = onCopyValue
        self.onCollapse = onCollapse

        let twoComplement: UInt64 = initialIsNegative ? (0 &- initialMagnitude) : initialMagnitude
        let initialWidth = ScalkBitWidth.bestFit(magnitude: initialMagnitude, isNegative: initialIsNegative)
        self._rawBits = State(initialValue: twoComplement)
        self._width = State(initialValue: initialWidth)
    }

    private var isHighContrastActive: Bool {
        palette.isHighContrast || colorSchemeContrast == .increased
    }

    private var maskedUnsigned: UInt64 {
        rawBits & width.bitMask
    }

    private var signedValue: Int64 {
        switch width {
        case .bit8:
            return Int64(Int8(truncatingIfNeeded: maskedUnsigned))
        case .bit16:
            return Int64(Int16(truncatingIfNeeded: maskedUnsigned))
        case .bit32:
            return Int64(Int32(truncatingIfNeeded: maskedUnsigned))
        case .bit64:
            return Int64(bitPattern: maskedUnsigned)
        }
    }

    private var hexString: String {
        let raw = String(maskedUnsigned, radix: 16).uppercased()
        return "0x" + raw
    }

    private var paddedHexString: String {
        let raw = String(maskedUnsigned, radix: 16).uppercased()
        let pad = max(0, width.hexDigits - raw.count)
        return "0x" + String(repeating: "0", count: pad) + raw
    }

    private var byteRowIndices: [Int] {
        // High byte to low byte (e.g. for 16-bit: [1, 0])
        Array((0..<(width.rawValue / 8)).reversed())
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            headerSection
            bitGridBody
            readoutGrid
            actionButtonsRow
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(palette.bgCanvas.opacity(palette.isDark ? 0.72 : 0.92))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    isHighContrastActive ? palette.borderControl : palette.borderSubtle.opacity(0.75),
                    lineWidth: isHighContrastActive ? 1.6 : 1
                )
        )
    }

    // MARK: - Two-Row Header (Row 1: Width Tabs + 44×44 Close · Row 2: Bitwise Quick Ops)

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    ForEach(ScalkBitWidth.allCases) { w in
                        let isSelected = w == width
                        Button {
                            haptics.selectionChanged()
                            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                                width = w
                            }
                        } label: {
                            Text(w.shortLabel)
                                .scalkMonoFont(fontChoice, size: 11, weight: .bold, relativeTo: .caption2)
                                .foregroundStyle(
                                    isSelected
                                        ? (palette.isDark ? palette.bgCanvas : Color.white)
                                        : palette.fgMuted
                                )
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .frame(minHeight: 28)
                                .background(
                                    Capsule().fill(isSelected ? palette.accent : palette.bgSurface)
                                )
                                .overlay(
                                    Capsule().strokeBorder(
                                        isSelected
                                            ? palette.accent
                                            : (isHighContrastActive ? palette.borderControl : palette.borderSubtle.opacity(0.65)),
                                        lineWidth: isHighContrastActive ? 1.4 : 0.9
                                    )
                                )
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(w.rawValue)-bit width")
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }

                Spacer(minLength: 4)

                Button {
                    haptics.utilityTap()
                    onCollapse()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(palette.fgMuted)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(palette.bgSurface))
                        .overlay(
                            Circle().strokeBorder(
                                isHighContrastActive ? palette.borderControl : palette.borderSubtle.opacity(0.65),
                                lineWidth: isHighContrastActive ? 1.4 : 0.8
                            )
                        )
                        .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close bit grid")
            }

            HStack(spacing: 6) {
                quickBitOpButton("<<", hint: "Shift left by 1") {
                    rawBits = (maskedUnsigned << 1) & width.bitMask
                }
                quickBitOpButton(">>", hint: "Logical shift right by 1") {
                    rawBits = (maskedUnsigned >> 1) & width.bitMask
                }
                quickBitOpButton("~", hint: "Bitwise invert all bits") {
                    rawBits = (~maskedUnsigned) & width.bitMask
                }
                quickBitOpButton("0", hint: "Clear all bits") {
                    rawBits = 0
                }
            }
        }
    }

    private func quickBitOpButton(
        _ title: String,
        hint: String,
        action: @escaping @MainActor () -> Void
    ) -> some View {
        Button {
            haptics.digitTap()
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.14)) {
                action()
            }
        } label: {
            Text(title)
                .scalkMonoFont(fontChoice, size: 11, weight: .semibold, relativeTo: .caption2)
                .foregroundStyle(palette.tokBuiltin)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, minHeight: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(palette.bgSurface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(
                            isHighContrastActive ? palette.borderControl : palette.borderSubtle.opacity(0.75),
                            lineWidth: isHighContrastActive ? 1.4 : 0.9
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(hint)
    }

    // MARK: - Nibble-Grouped Interactive Bit Grid

    @ViewBuilder
    private var bitGridBody: some View {
        let content = VStack(alignment: .leading, spacing: 6) {
            ForEach(byteRowIndices, id: \.self) { byteIndex in
                byteRow(byteIndex: byteIndex)
            }
        }

        if width == .bit64 {
            ScrollView(.vertical, showsIndicators: true) {
                content
                    .padding(.vertical, 2)
            }
            .frame(maxHeight: 204)
        } else {
            content
        }
    }

    private func byteRow(byteIndex: Int) -> some View {
        let hiStart = byteIndex * 8 + 7
        let loStart = byteIndex * 8 + 3
        return HStack(spacing: 8) {
            nibbleGroup(highBit: hiStart)
            nibbleGroup(highBit: loStart)
        }
    }

    private func nibbleGroup(highBit: Int) -> some View {
        let lowBit = highBit - 3
        return VStack(spacing: 2) {
            HStack(spacing: 3) {
                ForEach((lowBit...highBit).reversed(), id: \.self) { bitIndex in
                    bitPill(bitIndex: bitIndex)
                }
            }
            HStack {
                Text("\(highBit)")
                    .scalkMonoFont(fontChoice, size: 9.5, weight: .medium, relativeTo: .caption2)
                    .foregroundStyle(palette.fgMuted.opacity(isHighContrastActive ? 0.95 : 0.72))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 0)
                Text("\(lowBit)")
                    .scalkMonoFont(fontChoice, size: 9.5, weight: .medium, relativeTo: .caption2)
                    .foregroundStyle(palette.fgMuted.opacity(isHighContrastActive ? 0.95 : 0.72))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .padding(.horizontal, 2)
        }
        .frame(maxWidth: .infinity)
    }

    private func bitPill(bitIndex: Int) -> some View {
        let isSet = ((maskedUnsigned >> bitIndex) & 1) == 1
        return Button {
            haptics.digitTap()
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.14)) {
                rawBits ^= (UInt64(1) << bitIndex)
            }
        } label: {
            Text(isSet ? "1" : "0")
                .scalkMonoFont(fontChoice, size: 13, weight: isSet ? .bold : .medium, relativeTo: .caption)
                .monospacedDigit()
                .foregroundStyle(
                    isSet
                        ? (palette.isDark ? palette.bgCanvas : Color.white)
                        : palette.fgMuted
                )
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, minHeight: 30)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isSet ? palette.accent : palette.bgSurface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(
                            isSet
                                ? palette.accent
                                : (isHighContrastActive ? palette.borderControl : palette.borderSubtle.opacity(0.75)),
                            lineWidth: isHighContrastActive ? 1.5 : (isSet ? 1.2 : 0.9)
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Bit \(bitIndex), \(isSet ? "1" : "0")")
        .accessibilityAddTraits(isSet ? .isSelected : [])
    }

    // MARK: - Live Unsigned / Signed / Hex Readout

    private var readoutGrid: some View {
        HStack(spacing: 6) {
            readoutTile(
                title: "UNSIGNED",
                value: String(maskedUnsigned),
                tint: palette.ok
            )
            readoutTile(
                title: "SIGNED",
                value: String(signedValue),
                tint: palette.accent
            )
            readoutTile(
                title: "HEX",
                value: paddedHexString,
                tint: palette.tokUnit
            )
        }
    }

    private func readoutTile(title: String, value: String, tint: Color) -> some View {
        Button {
            haptics.evalSuccess()
            onCopyValue(value, "Copied \(value)")
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .scalkMonoFont(fontChoice, size: 9, weight: .bold, relativeTo: .caption2)
                    .foregroundStyle(palette.fgMuted.opacity(isHighContrastActive ? 0.95 : 0.8))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(value)
                    .scalkMonoFont(fontChoice, size: 11.5, weight: .bold, relativeTo: .caption2)
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(palette.bgSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isHighContrastActive ? palette.borderControl : palette.borderSubtle.opacity(0.65),
                        lineWidth: isHighContrastActive ? 1.4 : 0.9
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title) \(value), tap to copy")
    }

    // MARK: - Action Buttons (Insert ▾ Menu / Copy Hex)

    private var actionButtonsRow: some View {
        HStack(spacing: 8) {
            Menu {
                Button {
                    haptics.utilityTap()
                    onInsertValue(String(signedValue))
                } label: {
                    Label("Signed (\(signedValue))", systemImage: "plusminus")
                }

                Button {
                    haptics.utilityTap()
                    onInsertValue(String(maskedUnsigned))
                } label: {
                    Label("Unsigned (\(maskedUnsigned))", systemImage: "number")
                }

                Button {
                    haptics.utilityTap()
                    onInsertValue(hexString)
                } label: {
                    Label("Hex (\(hexString))", systemImage: "0.square")
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "plus.circle.fill")
                        .font(.caption.weight(.semibold))
                    Text("Insert")
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.bold))
                }
                .foregroundStyle(palette.isDark ? palette.bgCanvas : Color.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(
                    Capsule().fill(palette.accent)
                )
                .overlay {
                    if isHighContrastActive {
                        Capsule().strokeBorder(palette.borderControl, lineWidth: 1.5)
                    }
                }
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Insert bit grid value as Signed, Unsigned, or Hex")

            Button {
                haptics.evalSuccess()
                onCopyValue(hexString, "Copied \(hexString)")
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "doc.on.doc")
                        .font(.caption.weight(.semibold))
                    Text("Copy Hex")
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .foregroundStyle(palette.fgPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(
                    Capsule().fill(palette.bgSurface)
                )
                .overlay(
                    Capsule().strokeBorder(
                        isHighContrastActive ? palette.borderControl : palette.borderSubtle,
                        lineWidth: isHighContrastActive ? 1.5 : 1
                    )
                )
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Copy hexadecimal value \(hexString)")
        }
    }
}
