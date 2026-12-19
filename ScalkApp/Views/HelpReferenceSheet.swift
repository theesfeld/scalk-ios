// SPDX-License-Identifier: GPL-3.0-or-later
// 🄯 COPYLEFT 2027 william@theesfeld.net — scalk for iOS & iPadOS

import SwiftUI

/// Crisp, searchable iOS & iPadOS Quick Guide covering scalk's prefix & PEMDAS syntax,
/// units & arrow conversions, keypad gestures & Spacebar cursor trackpad, reactive tape &
/// What-If Sliders, plotting, tables (`table`/`amort`/`invest`), Bit-Grid, Typeset Math/LaTeX,
/// Scenario Snapshots, Global Personal Library, sharing, Widgets, Share Sheet, and Dynamic Island.
public struct HelpReferenceSheet: View {
    @Bindable var store: ScalkSessionStore
    let preferences: AppPreferences
    let haptics: HapticsEngine
    let palette: ScalkPalette

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var searchText: String = ""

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

    private static let guideCards: [GuideCard] = [
        GuideCard(
            id: "guide-syntax",
            icon: "plus.forwardslash.minus",
            title: "Prefix, PEMDAS, Units & Arrow Syntax",
            summary: "Type prefix Lisp, standard PEMDAS, percentages, feet-inches construction lengths, parallel resistors, or arrow unit & currency conversions—all in one unified engine.",
            tips: [
                "Prefix mode puts the operator first with spaces (* 5 6); standard PEMDAS infix ((2 + 3) * 4 + 2^10) works automatically on the very same tape.",
                "Every tape row keeps your expression on the left and ; => answer on the same line, with optional decimal (= 2.5 / ≈ 1.57) and base chips tucked cleanly underneath.",
                "Use -> (or cv / conv) for inline unit and currency conversions like 100 km/h -> mph or 250 USD -> EUR.",
                "Percentages (200 + 15%), architectural feet-inches (3' 7 3/8\" + 1' 4 1/2\"), and parallel impedances (10k || 10k) evaluate natively with exact rational arithmetic.",
                "Watch the live ghost preview update inside the λ input bar as you type—tap the ghost preview to copy without adding a tape row."
            ],
            examples: [
                GuideExample(id: "ex-prefix", code: "* 5 6", resultHint: "30", note: "Prefix operator first"),
                GuideExample(id: "ex-pemdas", code: "(2 + 3) * 4 + 2^10", resultHint: "1044", note: "Standard PEMDAS infix"),
                GuideExample(id: "ex-pct", code: "200 + 15%", resultHint: "230", note: "Natural percentage math"),
                GuideExample(id: "ex-arch", code: "3' 7 3/8\" + 1' 4 1/2\"", resultHint: "4' 11 7/8\"", note: "Feet & fractional inches"),
                GuideExample(id: "ex-par", code: "10k || 10k", resultHint: "5000", note: "Parallel resistance operator"),
                GuideExample(id: "ex-arrow", code: "100 km/h -> mph", resultHint: "62.137 mph", note: "Inline arrow unit conversion")
            ]
        ),
        GuideCard(
            id: "guide-keypad-gestures",
            icon: "hand.tap",
            title: "Keypad Gestures, Trackpad & Quick Holds",
            summary: "Calm glass keys hide pro-grade cursor control, copy/subtotal shortcuts, and quick menus right under your thumb.",
            tips: [
                "Spacebar (␣) Cursor Trackpad: press & hold ␣ and slide left or right to scrub your cursor mid-expression with haptic ticks.",
                "Hold = to evaluate and immediately copy the answer (or copy your latest answer when the input bar is empty).",
                "Hold + (Σ) to auto-commit any uncommitted number in the λ bar and immediately calculate the running block subtotal since the last ; --- section divider.",
                "Hold cv for recent unit conversion pairs, hold fx for recent & pinned tools, and hold ans for a quick picker of your active variables and functions.",
                "Built-in key holds: . → /, ^ → sqrt, × → pi, − → +-, ÷ → mod, ( ) → [ ], 0 → 10^, ⌫ → clear line, and AC → clear tape (customize holds in Settings → Long-Press Key Macros).",
                "Slow swipe down on the keypad handle (or drag down on the keypad) to open the full multi-line syntax-highlighted Scratchpad Editor with a live right-margin ; => answer gutter—tap the Keypad return pill to bring the keypad back.",
                "Smart Paste: long-press the λ input bar (or paste from clipboard) to auto-clean $, thousands commas, Unicode ×/÷/−, °F/°C, and multi-line receipt columns into valid scalk syntax.",
                "On iPadOS with a Magic Keyboard, keys echo softly on screen as you type, and Shake to Undo reverses accidental clears or edits."
            ],
            examples: [
                GuideExample(id: "ex-div", code: "; --- Materials", resultHint: "section", note: "Starts a fresh subtotal block"),
                GuideExample(id: "ex-sub", code: "subtotal", resultHint: "block sum", note: "Hold + (Σ) to commit & total"),
                GuideExample(id: "ex-uncert", code: "+- 10 0.2", resultHint: "10 ± 0.2", note: "Hold − for uncertainty")
            ]
        ),
        GuideCard(
            id: "guide-tape-sliders",
            icon: "slider.horizontal.3",
            title: "Reactive Tape, Scrubbing & What-If Sliders",
            summary: "Your tape is a live reactive notebook: edit any earlier line, swipe to copy or delete, scrub numbers by touch, or sweep multiple variables at once.",
            tips: [
                "Tap any earlier expression on the tape to edit it in place—every downstream calculation updates automatically.",
                "Tap any result on the tape to insert that answer at your cursor inside the λ input bar.",
                "Swipe right on any tape row to copy (with smart Copy, Copy ≈ bare decimal, or Copy # bare scalar choices); swipe left to delete with an auto-dismissing 4.5s Undo banner and 50-step Undo/Redo.",
                "Drag horizontally directly on numeric variable rows (like rate = 0.065) to scrub values smoothly with haptic ticks.",
                "What-If Sliders: open λ scalk ▾ → What-If Sliders… when your notebook has numeric variables to adjust every parameter simultaneously with pinned live outputs and 1-tap Keep or Revert.",
                "Drag any result directly into iPad Split View apps like Notes, Numbers, or Mail."
            ],
            examples: [
                GuideExample(id: "ex-var", code: "rate = 0.065", resultHint: "0.065", note: "Direct-scrub or open What-If Sliders"),
                GuideExample(id: "ex-pmt", code: "pmt 0.065/12 360 350000", resultHint: "-2212.24", note: "Updates live as rate changes")
            ]
        ),
        GuideCard(
            id: "guide-cas-tables-finance",
            icon: "tablecells",
            title: "Solvers, Tables, Finance & Inline Plots",
            summary: "Solve equations, generate scrollable function & financial schedules with inline charts, build matrices visually, and analyze 2D curves.",
            tips: [
                "Use solve([...]) to solve linear and nonlinear equations symbolically or numerically, alongside (sym-deriv ...), (integrate ...), and (molar-mass \"H2O\").",
                "Evaluate table(expr, x, start, end, step) for an interactive scrollable data table with 1-tap CSV copy and an inline Swift Charts plot.",
                "Evaluate amort(principal, annual_rate, months [, extra_pmt]) for a full loan amortization schedule with Monthly Payment, Total Interest, and Savings headline pills plus a stacked payoff chart.",
                "Evaluate invest(initial, monthly_contrib, annual_rate, years) for compound investment growth with Final Balance & Total Gain summary pills and an interactive area chart.",
                "Define a 1-variable function like f(x) = sin(x) * x and tap the chart icon on its tape row for pinch-to-zoom 2D plots with roots, extrema, f' derivative, ∫ integral area, and + g(x) comparison overlays.",
                "Tap complex polar/rectangular chips to swap formats instantly, or open fx → Matrix Builder for visual matrix entry."
            ],
            examples: [
                GuideExample(id: "ex-solve", code: "solve([x + y == 10, x - y == 2], [x, y])", resultHint: "[6, 4]", note: "System solver"),
                GuideExample(id: "ex-table", code: "table(x^2, x, 0, 5, 1)", resultHint: "6 rows", note: "Interactive table + Plot + CSV"),
                GuideExample(id: "ex-amort", code: "amort(350000, 6.5%, 360, 200)", resultHint: "schedule", note: "Loan payoff + savings pills"),
                GuideExample(id: "ex-invest", code: "invest(10000, 500, 7%, 20)", resultHint: "growth", note: "Compound schedule + chart"),
                GuideExample(id: "ex-plot", code: "f(x) = sin(x) * x", resultHint: "plottable", note: "Tap chart icon for f', ∫ & + g(x)")
            ]
        ),
        GuideCard(
            id: "guide-bitgrid-typeset",
            icon: "cpu",
            title: "Interactive Bit-Grid & Typeset Math / LaTeX",
            summary: "Inspect integer registers bit-by-bit or render any calculation into crisp textbook notation and LaTeX.",
            tips: [
                "Interactive Bit-Grid: tap the cpu pill on integer rows (or any 0x / 0b / 0o expression, even when programmer base chips are off) to toggle bits across 8/16/32/64-bit widths, run <<, >>, ~, or 0, and use Insert ▾ for Signed, Unsigned, or Hex (0x…).",
                "Typeset Math & LaTeX: press & hold any tape row and choose Typeset Math & LaTeX… to view stacked vertical fractions, true square-root radicals, superscripts, matrices, and Greek symbols, then tap Copy LaTeX or Share Equation PNG/PDF.",
                "Toggle Decimal (= 2.5 / ≈ 1.57), Hexadecimal (0x), Octal (0o), and Binary (0b) chips independently in Appearance & Settings → Result Previews."
            ],
            examples: [
                GuideExample(id: "ex-hex", code: "0xDEAD + 0xBEEF", resultHint: "105884", note: "Tap cpu pill for Bit-Grid"),
                GuideExample(id: "ex-frac-tex", code: "(sqrt(2) + 1) / (x^2 + 3)", resultHint: "typeset", note: "Hold row → Typeset Math & LaTeX")
            ]
        ),
        GuideCard(
            id: "guide-snapshots-library-share",
            icon: "doc.on.doc",
            title: "Snapshots, Personal Library & Sharing",
            summary: "Compare \"Option A vs Option B\" scenarios, keep global constants everywhere, and share notebooks as cards, QR codes, or files.",
            tips: [
                "Scenario Snapshots & Diff: open λ scalk ▾ → Save Scenario Snapshot… to freeze a baseline, tweak your inputs, then open Notebooks → Compare Snapshots… to inspect aligned results with exact and % delta pills (and 1-tap Restore).",
                "Global Personal Library: open fx → My Library to define constants (tax = 0.0825), custom units ((defunit pallet 48 boxes)), and helper functions auto-loaded across every notebook, Home Screen Widgets, Siri, and Share Sheet.",
                "Pin favorite notebooks to the top of the Notebooks sidebar via swipe or context menu, or tap Share as QR / Link… to send a scalk://import deep link & QR code.",
                "Share Tape Card (from λ scalk ▾ or any row's hold menu) exports crisp PNG/PDF cards with This Section / Full Tape and Theme / Light Paper toggles.",
                "Link an iCloud Drive or Files folder in Appearance & Settings for plain-text .scalk sync (plus Handoff and .scalk / .md / .json / .csv export)."
            ],
            examples: [
                GuideExample(id: "ex-lib-const", code: "tax = 0.0825", resultHint: "global", note: "Save in fx → My Library"),
                GuideExample(id: "ex-lib-unit", code: "(defunit pallet 48 boxes)", resultHint: "custom unit", note: "Available in every notebook")
            ]
        ),
        GuideCard(
            id: "guide-ecosystem-fx",
            icon: "iphone.gen3.radiowaves.left.and.right",
            title: "Dynamic Island, Widgets, Share Sheet & Currency FX",
            summary: "Take scalk across iOS with 15-second Auto Dynamic Island, interactive Home Screen quick-transforms, Share Sheet math, and opt-in ECB currency rates.",
            tips: [
                "15s Auto Dynamic Island: when you switch apps after a calculation, your latest answer floats quietly in the Dynamic Island for ~15 seconds and fades away automatically (or pin manually for 45 min with a 5-answer history stepper and StandBy Giant Readout).",
                "Interactive Home Screen Widgets: tap +15%, +18%, ÷2, °F→°C, or USD→EUR right on the Medium/Large widget to transform and copy your latest answer without opening the app.",
                "Share Sheet Action Extension: select any math expression or receipt text in Safari, Notes, Messages, or Mail and choose Share → Calculate in scalk.",
                "Currency FX (USD -> EUR): bundled offline reference rates work everywhere with zero network calls; optionally opt into anonymous, cookie-less live ECB rates inside Settings or cv → Currency → Use Live ECB.",
                "Personalize scalk in Appearance & Settings with 10 WCAG themes, Pure-Black OLED mode, Liquid Glass Finish (Clear · Frosted · Matte), procedural key clicks, and Home Screen app icons."
            ],
            examples: [
                GuideExample(id: "ex-fx", code: "250 USD -> EUR", resultHint: "currency", note: "Offline default · opt-in ECB live"),
                GuideExample(id: "ex-cv-temp", code: "cv -40 degF degC", resultHint: "-40 °C", note: "Works in app, Siri & Share Sheet")
            ]
        )
    ]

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
                    $0.code.lowercased().contains(q)
                        || $0.note.lowercased().contains(q)
                        || $0.resultHint.lowercased().contains(q)
                })
        }
    }

    private var isHighContrast: Bool {
        palette.isHighContrast || colorSchemeContrast == .increased
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if trimmedSearch.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "sparkles")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accent)
                            Text("Tap any example chip to insert it at your cursor. Open fx for the full searchable command palette & My Library.")
                                .font(.caption)
                                .foregroundStyle(palette.fgMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 4)
                    } else {
                        Text("\(filteredGuideCards.count) matching guide \(filteredGuideCards.count == 1 ? "topic" : "topics")")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(palette.fgMuted)
                            .padding(.horizontal, 4)
                    }

                    if filteredGuideCards.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .font(.title2)
                                .foregroundStyle(palette.fgMuted)
                            Text("No guide topics match \"\(searchText)\"")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.fgPrimary)
                            Text("Looking for a specific function, unit, constant, or element? Open the fx Command Palette above the keypad.")
                                .font(.caption)
                                .foregroundStyle(palette.fgMuted)
                                .multilineTextAlignment(.center)
                            Button {
                                haptics.utilityTap()
                                searchText = ""
                            } label: {
                                Text("Clear Search")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                    .padding(.horizontal, 14)
                                    .frame(minHeight: 44)
                                    .background(Capsule().fill(palette.accent.opacity(0.16)))
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(GuideTapButtonStyle(reduceMotion: reduceMotion))
                            .padding(.top, 2)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(24)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(palette.bgSurface.opacity(0.72))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(
                                    isHighContrast ? palette.borderControl : palette.borderSubtle,
                                    lineWidth: isHighContrast ? 1.5 : 1
                                )
                        )
                    } else {
                        ForEach(filteredGuideCards) { card in
                            guideCardView(card)
                        }
                    }

                    copyleftFooter
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(palette.bgCanvas.ignoresSafeArea())
            .searchable(text: $searchText, prompt: "Search Quick Guide…")
            .navigationTitle("How to Use scalk")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func guideCardView(_ card: GuideCard) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: card.icon)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(palette.accent)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                Text(card.title)
                    .font(.headline)
                    .foregroundStyle(palette.fgPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityAddTraits(.isHeader)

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
                            .accessibilityHidden(true)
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
                            store.insertSnippet(example.code)
                            dismiss()
                        } label: {
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(example.code)
                                        .scalkMonoFont(preferences.fontChoice, size: 13, weight: .bold, relativeTo: .callout)
                                        .foregroundStyle(palette.fgPrimary)
                                        .lineLimit(2)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Text(example.note)
                                        .font(.caption2)
                                        .foregroundStyle(palette.fgMuted)
                                        .lineLimit(2)
                                }
                                Spacer(minLength: 6)
                                Text("→ \(example.resultHint)")
                                    .scalkMonoFont(preferences.fontChoice, size: 12, weight: .semibold, relativeTo: .caption)
                                    .foregroundStyle(palette.ok)
                                    .lineLimit(1)
                                Image(systemName: "plus.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(palette.accent)
                                    .accessibilityHidden(true)
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 9)
                            .frame(minHeight: 44)
                            .background(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(palette.bgActiveLine.opacity(0.6))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .strokeBorder(
                                        isHighContrast ? palette.borderControl : palette.borderSubtle.opacity(0.5),
                                        lineWidth: isHighContrast ? 1.25 : 0.75
                                    )
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }
                        .buttonStyle(GuideTapButtonStyle(reduceMotion: reduceMotion))
                        .accessibilityLabel("Insert example \(example.code), \(example.note)")
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(palette.bgSurface.opacity(0.84))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    isHighContrast ? palette.borderControl : palette.borderSubtle,
                    lineWidth: isHighContrast ? 1.5 : 1
                )
        )
    }

    private var copyleftFooter: some View {
        VStack(spacing: 3) {
            HStack(spacing: 4) {
                Text("\(ScalkBranding.glyph) \(ScalkBranding.appName) ·")
                ScalkCopyleftSymbol()
                Text(ScalkBranding.copyleftNoticeText)
            }
            .font(.caption2)
            .foregroundStyle(palette.fgMuted)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("scalk Copyleft 2027 william@theesfeld.net")
            Text(ScalkBranding.licenseName)
                .font(.caption2)
                .foregroundStyle(palette.fgMuted.opacity(0.75))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }
}

private struct GuideTapButtonStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1.0)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: configuration.isPressed)
    }
}
