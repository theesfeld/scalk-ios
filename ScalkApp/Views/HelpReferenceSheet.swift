// SPDX-License-Identifier: GPL-3.0-or-later
// 🄯 COPYLEFT 2027 william@theesfeld.net — scalk for iOS & iPadOS

import SwiftUI

/// Crisp, scannable iOS & iPadOS Quick Guide covering prefix math, live ghost preview,
/// keypad gestures & macros, reactive tape scrubbing, inline 2D plotting, the unified `fx`
/// Command Palette, live `cv` Unit Converter, notebooks, iCloud Drive sync, and Siri/Shortcuts.
public struct HelpReferenceSheet: View {
    @Bindable var store: ScalkSessionStore
    let preferences: AppPreferences
    let haptics: HapticsEngine
    let palette: ScalkPalette

    @Environment(\.dismiss) private var dismiss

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
            id: "guide-basics",
            icon: "plus.forwardslash.minus",
            title: "Prefix Math, Live Preview & Gestures",
            summary: "Put the operator first, separate numbers with ␣, and watch the live ghost answer update inside the λ input bar before you tap =.",
            tips: [
                "Operators (+, −, ×, ÷, ^) insert spaces automatically; unbalanced parentheses auto-close when you tap =.",
                "Tap the faint ghost preview inside the λ input bar to copy the answer without cluttering your tape.",
                "Swipe left anywhere on the λ input bar to backspace one-handed.",
                "Tap AC to clear your current line, or press & hold AC to clear the whole tape (with instant Undo).",
                "Tap ⌨ (or pull down the keypad handle) to open the full multi-line Scratchpad Editor."
            ],
            examples: [
                GuideExample(id: "ex-mul", code: "* 5 6", resultHint: "30", note: "Prefix operator first"),
                GuideExample(id: "ex-frac", code: "+ 1/3 1/6", resultHint: "1/2", note: "Exact fractions, zero rounding"),
                GuideExample(id: "ex-nest", code: "* (+ 2 3) 4", resultHint: "20", note: "Nest expressions with ( )"),
                GuideExample(id: "ex-pemdas", code: "(2 + 3) * 4 + 2^10", resultHint: "1044", note: "Standard PEMDAS also works")
            ]
        ),
        GuideCard(
            id: "guide-macros",
            icon: "hand.tap",
            title: "Long-Press Alternates & Custom Macros",
            summary: "Every key on the 4×5 grid hides a quiet scientific or Lisp alternate on press-and-hold—keeping the surface calm.",
            tips: [
                "Built-in holds: . → /, ^ → sqrt, × → pi, − → +-, ÷ → mod, ( ) → [ ], and 0 → 10^.",
                "Press & hold ans to open a quick picker of your defined variables and functions.",
                "Customize what holding ^, ×, −, ÷, ( ), or 0 inserts in λ scalk ▾ → Appearance & Settings → Long-Press Key Macros."
            ],
            examples: [
                GuideExample(id: "ex-sqrt", code: "sqrt 144", resultHint: "12", note: "Hold ^ for sqrt"),
                GuideExample(id: "ex-uncert", code: "+- 10 0.2", resultHint: "10 ± 0.2", note: "Hold − for uncertainty"),
                GuideExample(id: "ex-mod", code: "mod 17 5", resultHint: "2", note: "Hold ÷ for remainder")
            ]
        ),
        GuideCard(
            id: "guide-reactive",
            icon: "chart.xyaxis.line",
            title: "Reactive Tape, Scrubbing & Inline 2D Plots",
            summary: "Your tape is a live reactive scratchpad: edit earlier values, scrub numbers by touch, and plot functions inline.",
            tips: [
                "Tap any earlier expression on the tape to edit it—every downstream calculation updates automatically.",
                "Press and drag horizontally on numeric variable lines (like rate = 0.0725) to scrub values with haptic ticks.",
                "Swipe left on any tape row to delete it, tap a result to copy, or drag results into iPad Split View apps.",
                "Define a 1-argument function like f(x) = sin(x) * x and tap the chart button on its tape row for an interactive pinch-to-zoom 2D graph."
            ],
            examples: [
                GuideExample(id: "ex-plot", code: "f(x) = sin(x) * x", resultHint: "plottable", note: "Tap chart icon to plot inline"),
                GuideExample(id: "ex-var", code: "rate = 0.0725", resultHint: "0.0725", note: "Scrubbable variable"),
                GuideExample(id: "ex-defun", code: "(defun area (r) (* pi (^ r 2)))", resultHint: "#<fn area>", note: "Lisp defun syntax")
            ]
        ),
        GuideCard(
            id: "guide-fx",
            icon: "function",
            title: "Unified fx Command Palette & Templates",
            summary: "Tap fx above the keypad for one fast searchable palette covering your own definitions, reactive templates, math, CAS, units, constants, and elements.",
            tips: [
                "Your saved functions and variables appear at the top of fx for instant 1-tap insertion.",
                "Insert 1-tap Quick Reactive Templates for Tip & Split, Monthly Loan Payment, HVAC Airflow & Cooling, and Ohm's Law & Power.",
                "Filter across Math, Sym/Stats, Eng, Units, and Const/Elem (CODATA physical constants & all 118 IUPAC elements)."
            ],
            examples: [
                GuideExample(id: "ex-diff", code: "(sym-deriv '(^ x 3) 'x)", resultHint: "3 * x^2", note: "Symbolic derivative"),
                GuideExample(id: "ex-int", code: "(integrate (fn (x) (^ x 2)) 0 3)", resultHint: "9", note: "Definite integral"),
                GuideExample(id: "ex-molar", code: "(molar-mass \"H2O\")", resultHint: "18.015 g/mol", note: "IUPAC molar mass")
            ]
        ),
        GuideCard(
            id: "guide-units",
            icon: "arrow.left.arrow.right",
            title: "Live cv Unit Converter",
            summary: "Tap cv above the keypad to see converted answers live as you type or switch units across Velocity, Flow, Temp, Pressure, Power, Energy, and Electrical.",
            tips: [
                "Use the ± button above the number pad for negative values like -40 degF, and tap Done or drag down to dismiss.",
                "Inline syntax accepts cv, conv, or convert with compound units like fpm, m/s, BTU/h, psi, and kWh.",
                "Tap Insert to add to your input bar or Convert & Eval to commit straight to the tape."
            ],
            examples: [
                GuideExample(id: "ex-cv-fpm", code: "cv 100 fpm m/s", resultHint: "0.508 m/s", note: "Airflow velocity"),
                GuideExample(id: "ex-cv-temp", code: "cv -40 degF degC", resultHint: "-40 °C", note: "Negative temperature"),
                GuideExample(id: "ex-cv-hvac", code: "cv 24000 BTU/h kW", resultHint: "7.0337 kW", note: "HVAC cooling capacity")
            ]
        ),
        GuideCard(
            id: "guide-workspace",
            icon: "icloud",
            title: "λ Menu, Notebooks, iCloud Drive & Siri",
            summary: "Everything stays tucked cleanly inside the λ scalk ▾ menu so the calculator screen stays focused.",
            tips: [
                "Tap λ scalk ▾ in the top bar for Appearance & Settings, Notebooks, Help, Import/Export (.scalk, .md, .json, .csv), and Pin to Dynamic Island.",
                "Tap Exact or Rad independently in the top bar to switch exact rationals vs floats or Radians vs Degrees.",
                "Link an iCloud Drive folder in Appearance & Settings to sync plain-text .scalk notebooks across iPhone, iPad, and desktop (plus Handoff).",
                "Ask Siri, Spotlight, Shortcuts, or the Action Button to evaluate expressions or convert units without even opening the app."
            ],
            examples: [
                GuideExample(id: "ex-comment", code: "; HVAC duct check", resultHint: "comment", note: "Comments start with ; # or //"),
                GuideExample(id: "ex-hex", code: "(hex 255)", resultHint: "0xff", note: "On-demand hex anytime")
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

    public var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if trimmedSearch.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "sparkles")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accent)
                            Text("Tap any example chip to insert it into your scratchpad. Use fx for the full searchable command palette.")
                                .font(.caption)
                                .foregroundStyle(palette.fgMuted)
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
                        }
                        .frame(maxWidth: .infinity)
                        .padding(24)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(palette.bgSurface.opacity(0.72))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(palette.borderSubtle, lineWidth: 1)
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
                            .padding(.vertical, 9)
                            .background(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(palette.bgActiveLine.opacity(0.6))
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }
                        .buttonStyle(GuideTapButtonStyle())
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(palette.bgSurface.opacity(0.8))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(palette.borderSubtle, lineWidth: 1)
        )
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

private struct GuideTapButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1.0)
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}
