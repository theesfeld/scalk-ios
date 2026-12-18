// SPDX-License-Identifier: GPL-3.0-or-later
// 🄯 COPYLEFT 2027 william@theesfeld.net — scalk for iOS & iPadOS

import Foundation
import SwiftUI
import Testing
@testable import ScalkApp

@Suite("scalk Rust Core FFI & App Integration")
struct ScalkBridgeTests {

    // MARK: - Rust FFI Evaluation Tests

    @Test("Prefix multiplication evaluates exactly")
    func prefixMultiply() {
        let bridge = ScalkBridge()
        let res = bridge.eval("* 5 6")
        #expect(res.ok)
        #expect(res.primary == "30")
        #expect(res.exact)
    }

    @Test("Exact rational arithmetic includes decimal secondary preview")
    func exactRationalWithSecondary() {
        let bridge = ScalkBridge()
        let res = bridge.eval("/ 355 226")
        #expect(res.ok)
        #expect(res.primary == "355/226")
        #expect(res.exact)
        #expect(res.secondary?.contains("1.57079") == true)
    }

    @Test("PEMDAS infix arithmetic evaluates accurately")
    func pemdasInfix() {
        let bridge = ScalkBridge()
        let res = bridge.eval("(2 + 3) * 4 + 2^10")
        #expect(res.ok)
        #expect(res.primary == "1044")
    }

    @Test("Algebraic function definition and call")
    func algebraicFunction() {
        let bridge = ScalkBridge()
        let defRes = bridge.eval("f(x) = x^2 + 2*x + 1")
        #expect(defRes.ok)
        let callRes = bridge.eval("f(5)")
        #expect(callRes.ok)
        #expect(callRes.primary == "36")
    }

    @Test("Lisp-1 S-expression closure evaluates cleanly")
    func lispClosure() {
        let bridge = ScalkBridge()
        let defRes = bridge.eval("(define sq (lambda (x) (* x x)))")
        #expect(defRes.ok)
        let callRes = bridge.eval("(sq 9)")
        #expect(callRes.ok)
        #expect(callRes.primary == "81")
    }

    @Test("Unit conversion cv 100 fpm m/s")
    func unitConversion() {
        let bridge = ScalkBridge()
        let res = bridge.eval("cv 100 fpm m/s")
        #expect(res.ok)
        #expect(res.primary == "127/250 m/s")
        #expect(res.secondary?.contains("0.508") == true)
        #expect(res.copyAscii.contains("m/s"))
    }

    @Test("Chemistry molar mass calculation")
    func chemistryMolarMass() {
        let bridge = ScalkBridge()
        let res = bridge.eval("molar-mass \"CuSO4·5H2O\"")
        #expect(res.ok)
        #expect(res.primary.contains("249.6"))
    }

    @Test("Symbolic differentiation")
    func symbolicDifferentiation() {
        let bridge = ScalkBridge()
        let res = bridge.eval("(sym-deriv '(* x (sin x)) 'x)")
        #expect(res.ok)
        #expect(!res.primary.isEmpty)
    }

    @Test("Degree angle configuration affects trig evaluation")
    func degreeModeConfiguration() {
        let bridge = ScalkBridge()
        bridge.configure(exactMode: false, degMode: true, displayDigits: 12, formatMode: 0, prettyUnits: true)
        let res = bridge.eval("(sin 90)")
        #expect(res.ok)
        #expect(res.primary == "1" || res.primary.hasPrefix("1.0"))
    }

    @Test("Division by zero returns structured error")
    func divisionByZeroError() {
        let bridge = ScalkBridge()
        let res = bridge.eval("(/ 1 0)")
        #expect(!res.ok)
        #expect(res.error?.isEmpty == false)
    }

    @Test("Multi-line buffer evaluation preserves comments and final ans")
    func bufferEvaluation() {
        let bridge = ScalkBridge()
        let buf = """
        ;; HVAC velocity check
        r = 5
        * r 6
        """
        let response = bridge.evalBuffer(buf)
        #expect(response.ok)
        #expect(response.entries.count >= 3)
        #expect(response.entries.first?.isComment == true)
        #expect(response.ans?.primary == "30")
    }

    @Test("Comment toggle round-trip comments and uncomments lines")
    func toggleCommentRoundTrip() {
        let source = "* 5 6"
        let commented = ScalkBridge.toggleComment(buffer: source, selStart: 0, selEnd: source.utf8.count)
        #expect(commented.commented)
        #expect(commented.text.hasPrefix(";"))

        let uncommented = ScalkBridge.toggleComment(
            buffer: commented.text,
            selStart: 0,
            selEnd: commented.text.utf8.count
        )
        #expect(!uncommented.commented)
        #expect(uncommented.text.trimmingCharacters(in: .whitespaces) == "* 5 6")
    }

    @Test("Catalog returns live units, functions, constants, and 118 elements")
    func catalogCompleteness() {
        let bridge = ScalkBridge()
        let catalog = bridge.catalog()
        #expect(!catalog.units.isEmpty)
        #expect(!catalog.functions.isEmpty)
        #expect(!catalog.constants.isEmpty)
        #expect(catalog.elements.count == 118)
    }

    @Test("Markdown, JSON, and CSV exports produce valid structured output")
    func exportFormats() throws {
        let bridge = ScalkBridge()
        let buf = "* 5 6\n/ 355 226"

        let md = bridge.exportMarkdown(buffer: buf, sourceName: "Demo")
        #expect(md.contains("30"))
        #expect(md.contains("355/226"))

        let json = bridge.exportSessionJSON(buffer: buf, sourceName: "Demo")
        let data = try #require(json.data(using: .utf8))
        let parsed = try JSONSerialization.jsonObject(with: data)
        #expect(parsed is [String: Any])

        let csv = bridge.exportCSV(buffer: buf)
        #expect(csv.contains("30"))
        #expect(csv.contains("355/226"))
    }

    // MARK: - Design System, Preferences & Session Store Tests

    @Test("All 10 themes meet WCAG AA contrast for output color on canvas")
    func allThemesMeetWCAGAA() {
        for themeID in ScalkThemeID.allCases {
            for scheme in [ColorScheme.dark, ColorScheme.light] {
                let palette = ScalkPalette.resolve(
                    theme: themeID,
                    colorScheme: scheme,
                    contrast: .standard,
                    outputAccent: .themeDefault,
                    customOutputHex: nil
                )
                #expect(
                    palette.meetsWCAGAA,
                    "Theme \(themeID.rawValue) (\(scheme)) failed WCAG AA: \(palette.wcagBadgeText)"
                )
            }
        }
    }

    @Test("Session store keypad auto-space prefix flow evaluates * 5 6 => 30")
    @MainActor
    func sessionStoreKeypadFlow() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scalk-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let io = ScalkDocumentIO(baseDirectory: tempDir)
        let store = ScalkSessionStore(bridge: ScalkBridge(), documentIO: io)

        store.appendOperator("×")
        store.appendToken("5")
        store.insertSpace()
        store.appendToken("6")
        #expect(store.inputText == "* 5 6")

        let res = store.evaluateCurrentInput()
        #expect(res?.ok == true)
        #expect(res?.primary == "30")
        #expect(store.inputText.isEmpty)
        #expect(store.lastResult?.primary == "30")

        // Verify persistence round-trip
        let reloaded = io.loadNotebooks()
        #expect(reloaded.count == 1)
        #expect(reloaded[0].bufferText.contains("* 5 6"))

        // Verify all export formats
        for format in ScalkExportFormat.allCases {
            let doc = store.exportDocument(format: format)
            #expect(!doc.content.isEmpty)
            #expect(format.suggestedFilename(notebookTitle: "Demo").hasSuffix(".\(format.fileExtension)"))
        }
    }

    @Test("Widget snapshot encodes and decodes cleanly")
    func widgetSnapshotCodableRoundTrip() throws {
        let snap = ScalkWidgetSnapshot(
            expression: "/ 355 226",
            primaryResult: "355/226",
            secondaryPreview: "≈ 1.5707963268",
            notebookName: "HVAC",
            themeBgHex: "#1A1B26",
            themeFgHex: "#E2E8FA",
            outputAccentHex: "#A6E3A1",
            isDark: true,
            exactMode: true,
            isError: false
        )
        let data = try JSONEncoder().encode(snap)
        let decoded = try JSONDecoder().decode(ScalkWidgetSnapshot.self, from: data)
        #expect(decoded == snap)
    }

    @Test("AppPreferences clamps font size, digits, and format mode")
    @MainActor
    func preferencesClamping() {
        let suiteName = "com.theesfeld.scalk.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let prefs = AppPreferences(defaults: defaults)
        prefs.fontSize = 99
        #expect(prefs.fontSize == AppPreferences.maxFontSize)
        prefs.fontSize = 2
        #expect(prefs.fontSize == AppPreferences.minFontSize)
        prefs.displayDigits = 200
        #expect(prefs.displayDigits == AppPreferences.maxDisplayDigits)
        prefs.formatMode = 9
        #expect(prefs.formatMode == 3)
        #expect(prefs.showBaseConversions == false)
        #expect(prefs.showGhostPreview == true)
        prefs.showBaseConversions = true
        prefs.showGhostPreview = false
        prefs.setMacro("cv fpm m/s", for: "^")
        let reloaded = AppPreferences(defaults: defaults)
        #expect(reloaded.showBaseConversions == true)
        #expect(reloaded.showGhostPreview == false)
        #expect(reloaded.macro(for: "^") == "cv fpm m/s")
    }

    @Test("v2.0 FFI: non-mutating evalPreview, userBindings, and sampleFunction")
    func v2BridgeFeatures() {
        let bridge = ScalkBridge()

        // Preview auto-closes parens, supports Unicode & compact subtraction, and does not mutate state
        let preview = bridge.evalPreview("(* 6 7")
        #expect(preview.ok)
        #expect(preview.primary == "42")

        let sub = bridge.evalPreview("10-5")
        #expect(sub.ok)
        #expect(sub.primary == "5")

        let unicode = bridge.evalPreview("× 4 9")
        #expect(unicode.ok)
        #expect(unicode.primary == "36")

        let blocked = bridge.evalPreview("secret_var = 999")
        #expect(!blocked.ok)

        // User bindings & function sampling for inline Swift Charts
        let defFn = bridge.eval("f(x) = x^2")
        #expect(defFn.ok)
        let defVar = bridge.eval("rate = 0.0725")
        #expect(defVar.ok)

        let bindings = bridge.userBindings()
        #expect(bindings.contains(where: { $0.name == "f" && $0.isFunction }))
        #expect(bindings.contains(where: { $0.name == "rate" && !$0.isFunction }))

        let points = bridge.sampleFunction(expr: "f", variable: "x", xMin: -2.0, xMax: 2.0, count: 5)
        #expect(points.count == 5)
        #expect(abs((points[0].y ?? -1) - 4.0) < 1e-6)
        #expect(abs((points[2].y ?? -1) - 0.0) < 1e-6)
        #expect(abs((points[4].y ?? -1) - 4.0) < 1e-6)
    }
}
