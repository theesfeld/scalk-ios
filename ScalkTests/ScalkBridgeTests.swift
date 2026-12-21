// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

import Foundation
import SwiftUI
import Testing
import UniformTypeIdentifiers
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
        #expect(prefs.showDecimalPreview == true)
        #expect(prefs.showHexPreview == false)
        #expect(prefs.showOctalPreview == false)
        #expect(prefs.showBinaryPreview == false)
        #expect(prefs.showGhostPreview == true)

        prefs.showDecimalPreview = false
        prefs.showHexPreview = true
        prefs.showOctalPreview = true
        prefs.showBinaryPreview = true
        prefs.showGhostPreview = false
        prefs.setMacro("cv fpm m/s", for: "^")

        let reloaded = AppPreferences(defaults: defaults)
        #expect(reloaded.showDecimalPreview == false)
        #expect(reloaded.showHexPreview == true)
        #expect(reloaded.showOctalPreview == true)
        #expect(reloaded.showBinaryPreview == true)
        #expect(reloaded.showGhostPreview == false)
        #expect(reloaded.macro(for: "^") == "cv fpm m/s")

        reloaded.resetAllToDefaults()
        #expect(reloaded.showDecimalPreview == true)
        #expect(reloaded.showHexPreview == false)
        #expect(reloaded.showOctalPreview == false)
        #expect(reloaded.showBinaryPreview == false)
        #expect(reloaded.showGhostPreview == true)
        #expect(reloaded.macro(for: "^") == nil)
    }

    @Test("AppPreferences persists custom templates add, reload, and remove")
    @MainActor
    func customTemplatesPersistence() {
        let suiteName = "com.theesfeld.scalk.tests.templates.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let prefs = AppPreferences(defaults: defaults)
        #expect(prefs.customTemplates.isEmpty)

        // Blank title or body is rejected cleanly
        #expect(prefs.addCustomTemplate(title: "   ", body: "* 5 6") == nil)
        #expect(prefs.addCustomTemplate(title: "Empty", body: "\n  ") == nil)
        #expect(prefs.customTemplates.isEmpty)

        let added = prefs.addCustomTemplate(
            title: "  HVAC CFM  ",
            body: "area = 2.5\nvel = 600\n* area vel"
        )
        #expect(added != nil)
        #expect(added?.title == "HVAC CFM")
        #expect(prefs.customTemplates.count == 1)

        // Persistence round-trip
        let reloaded = AppPreferences(defaults: defaults)
        #expect(reloaded.customTemplates.count == 1)
        #expect(reloaded.customTemplates.first?.title == "HVAC CFM")
        #expect(reloaded.customTemplates.first?.body == "area = 2.5\nvel = 600\n* area vel")

        // Remove persists cleanly
        if let id = reloaded.customTemplates.first?.id {
            reloaded.removeCustomTemplate(id: id)
        }
        #expect(reloaded.customTemplates.isEmpty)
        let afterRemove = AppPreferences(defaults: defaults)
        #expect(afterRemove.customTemplates.isEmpty)
    }

    @Test("Undo banner supports clear/restore/dismiss and yields cleanly to user interaction")
    @MainActor
    func sessionStoreUndoLifecycle() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scalk-undo-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let io = ScalkDocumentIO(baseDirectory: tempDir)
        let store = ScalkSessionStore(bridge: ScalkBridge(), documentIO: io)

        store.evaluateExpression("* 5 6")
        store.evaluateExpression("/ 5 2")
        #expect(store.entries.count == 2)

        // Clear tape arms Undo banner and clears any competing status toast
        store.showStatus("Copied")
        #expect(store.statusMessage == "Copied")
        store.clearTapeWithUndo()
        #expect(store.entries.isEmpty)
        #expect(store.canUndoClear == true)
        #expect(store.lastUndoLabel == "Tape cleared")
        #expect(store.statusMessage == nil)

        // Undo restores all entries and shows confirmation toast
        store.undoLastClear()
        #expect(store.canUndoClear == false)
        #expect(store.lastUndoLabel == nil)
        #expect(store.entries.count == 2)
        #expect(store.lastResult?.primary == "5/2")
        #expect(store.statusMessage == "Restored")

        // Explicit dismissUndo() clears banner without restoring
        store.clearTapeWithUndo()
        #expect(store.canUndoClear == true)
        store.dismissUndo()
        #expect(store.canUndoClear == false)
        #expect(store.lastUndoLabel == nil)
        #expect(store.entries.isEmpty)

        // Typing/interaction immediately dismisses an active Undo toast
        store.evaluateExpression("* 3 4")
        store.clearTapeWithUndo()
        #expect(store.canUndoClear == true)
        store.appendToken("7")
        #expect(store.canUndoClear == false)

        store.evaluateCurrentInput()
        store.clearTapeWithUndo()
        #expect(store.canUndoClear == true)
        store.appendOperator("+")
        #expect(store.canUndoClear == false)

        store.clearInput()
        store.evaluateExpression("+ 1 2")
        store.clearTapeWithUndo()
        #expect(store.canUndoClear == true)
        store.insertAns()
        #expect(store.canUndoClear == false)

        store.clearInput()
        store.evaluateExpression("+ 1 2")
        store.clearTapeWithUndo()
        #expect(store.canUndoClear == true)
        store.insertSmartParens()
        #expect(store.canUndoClear == false)

        store.clearInput()
        store.evaluateExpression("+ 1 2")
        store.clearTapeWithUndo()
        #expect(store.canUndoClear == true)
        store.insertSpace()
        #expect(store.canUndoClear == false)

        store.evaluateExpression("+ 1 2")
        store.clearTapeWithUndo()
        #expect(store.canUndoClear == true)
        store.evaluateCurrentInput()
        #expect(store.canUndoClear == false)

        store.evaluateExpression("+ 1 2")
        store.createNotebook(title: "Second")
        let secondID = store.activeNotebookID
        store.evaluateExpression("* 2 9")
        store.clearTapeWithUndo()
        #expect(store.canUndoClear == true)
        if let firstID = store.notebooks.first(where: { $0.id != secondID })?.id {
            store.selectNotebook(firstID)
        }
        #expect(store.canUndoClear == false)
    }

    @Test("Session store QoL: empty equals, deduped errors, operator backspace, smart spacing")
    @MainActor
    func sessionStoreQoLBehaviors() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scalk-qol-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let io = ScalkDocumentIO(baseDirectory: tempDir)
        let store = ScalkSessionStore(bridge: ScalkBridge(), documentIO: io)

        // Pressing `=` on empty or whitespace input stays completely calm
        store.inputText = "   "
        let emptyRes = store.evaluateCurrentInput()
        #expect(emptyRes == nil)
        #expect(store.entries.isEmpty)
        #expect(store.lastError == nil)
        #expect(store.inputText.isEmpty)

        // Pressing `=` twice on an error does not duplicate error rows
        store.inputText = "(/ 1 0)"
        let err1 = store.evaluateCurrentInput()
        #expect(err1?.ok == false)
        #expect(store.entries.count == 1)
        let err2 = store.evaluateCurrentInput()
        #expect(err2?.ok == false)
        #expect(store.entries.count == 1)

        // Backspace removes operator + trailing space cleanly in 1 tap
        store.clearInput()
        store.appendOperator("+")
        #expect(store.inputText == "+ ")
        store.backspace()
        #expect(store.inputText.isEmpty)

        store.insertSmartParens()
        store.appendOperator("+")
        #expect(store.inputText == "(+ ")
        store.backspace()
        #expect(store.inputText == "(")

        store.clearInput()
        store.appendToken("5")
        store.appendOperator("+")
        #expect(store.inputText == "5 + ")
        store.backspace()
        #expect(store.inputText == "5 ")
        store.backspace()
        #expect(store.inputText == "5")

        // Smart spacing prevents token gluing while preserving digits, decimals, fractions, and exponents
        store.clearInput()
        store.appendToken("5")
        store.insertAns()
        #expect(store.inputText == "5 ans")
        store.appendToken("6")
        #expect(store.inputText == "5 ans 6")

        store.clearInput()
        store.appendToken("5")
        store.appendToken("30")
        #expect(store.inputText == "5 30")

        store.clearInput()
        store.appendToken("5")
        store.appendToken("6")
        store.appendToken(".")
        store.appendToken("2")
        #expect(store.inputText == "56.2")

        store.clearInput()
        store.appendToken("5")
        store.appendToken("/")
        store.appendToken("2")
        #expect(store.inputText == "5/2")
    }

    @Test("Widget secondary preview respects all 4 preview toggles and never leaks 0x1e")
    @MainActor
    func widgetSecondaryPreviewFiltering() {
        let suiteName = "com.theesfeld.scalk.tests.widget.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let prefs = AppPreferences(defaults: defaults)
        let intRes = ScalkEvalResult(
            ok: true,
            primary: "30",
            secondary: "0x1e",
            tertiary: "0b11110",
            secondaryIsExact: true,
            typeName: "int",
            exact: true
        )
        let ratRes = ScalkEvalResult(
            ok: true,
            primary: "5/2",
            secondary: "= 2.5",
            secondaryIsExact: true,
            typeName: "rat",
            exact: true
        )

        // Defaults: decimal ON, hex/oct/bin OFF -> no 0x1e leak, clean `= 2.5` without double `= =`
        #expect(ScalkSessionStore.formattedWidgetSecondaryPreview(for: intRes, preferences: prefs) == nil)
        #expect(ScalkSessionStore.formattedWidgetSecondaryPreview(for: ratRes, preferences: prefs) == "= 2.5")

        // Turning decimal OFF hides `= 2.5`
        prefs.showDecimalPreview = false
        #expect(ScalkSessionStore.formattedWidgetSecondaryPreview(for: ratRes, preferences: prefs) == nil)

        // Enabling each base individually surfaces only the requested base(s)
        prefs.showHexPreview = true
        #expect(ScalkSessionStore.formattedWidgetSecondaryPreview(for: intRes, preferences: prefs) == "0x1e")

        prefs.showHexPreview = false
        prefs.showOctalPreview = true
        #expect(ScalkSessionStore.formattedWidgetSecondaryPreview(for: intRes, preferences: prefs) == "0o36")

        prefs.showOctalPreview = false
        prefs.showBinaryPreview = true
        #expect(ScalkSessionStore.formattedWidgetSecondaryPreview(for: intRes, preferences: prefs) == "0b11110")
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

    @Test("Dynamic Island compact formatter stays <= 7 chars, formats sci/rationals/symbolic cleanly, and extracts smart Copy payloads")
    func dynamicIslandCompactFormatterAndStepper() {
        // Short results pass through verbatim
        #expect(ScalkCompactResultFormatter.compactText(primary: "30", secondary: nil) == "30")
        #expect(ScalkCompactResultFormatter.compactText(primary: "355/226", secondary: "≈ 1.5707963268") == "355/226")
        #expect(ScalkCompactResultFormatter.compactText(primary: "1482.35", secondary: nil) == "1482.35")

        // Huge integers & tiny floats format as compact scientific notation (<= 7 chars, no `...`)
        let huge = ScalkCompactResultFormatter.compactText(primary: "1267650600228229401496703205376", secondary: nil)
        #expect(huge.count <= 7)
        #expect(huge.contains("e30"))
        #expect(!huge.contains("..."))

        let tiny = ScalkCompactResultFormatter.compactText(primary: "0.0000000421", secondary: nil)
        #expect(tiny.count <= 7)
        #expect(tiny.contains("e-8"))

        // Long exact rational with unit uses approx decimal <= 7 chars
        let longRatUnit = ScalkCompactResultFormatter.compactText(
            primary: "52752792631/15000000000 kW",
            secondary: "≈ 3.516852842 kW"
        )
        #expect(longRatUnit.count <= 7)
        #expect(longRatUnit.hasPrefix("≈"))
        #expect(!longRatUnit.contains("..."))

        // Long decimal rounds cleanly to <= 7 chars
        let longDec = ScalkCompactResultFormatter.compactText(primary: "1.5707963268", secondary: nil)
        #expect(longDec.count <= 7)
        #expect(longDec == "1.5708")

        // Symbolic / matrix / vector / function tokens never truncate awkwardly
        #expect(ScalkCompactResultFormatter.compactText(primary: "2*x + cos(x)", secondary: nil) == "f(x)")
        #expect(ScalkCompactResultFormatter.compactText(primary: "[[1, 2], [3, 4]]", secondary: nil) == "mat")
        #expect(ScalkCompactResultFormatter.compactText(primary: "[10, 20, 30, 40]", secondary: nil) == "vec")
        #expect(ScalkCompactResultFormatter.compactText(primary: "#<fn f(x)>", secondary: nil) == "fn")

        // Smart alternate copy payloads
        let ratAlt = ScalkCompactResultFormatter.alternateCopy(primary: "355/226", secondary: "≈ 1.5707963268")
        #expect(ratAlt?.label == "Copy ≈")
        #expect(ratAlt?.value == "1.5707963268")

        let unitAlt = ScalkCompactResultFormatter.alternateCopy(primary: "0.508 m/s", secondary: nil)
        #expect(unitAlt?.label == "Copy #")
        #expect(unitAlt?.value == "0.508")

        let plainAlt = ScalkCompactResultFormatter.alternateCopy(primary: "1482.35", secondary: nil)
        #expect(plainAlt == nil)

        // Last-5 ring buffer stepping
        let items = [
            ScalkIslandAnswerItem(expression: "* 5 6", primaryResult: "30"),
            ScalkIslandAnswerItem(expression: "/ 355 226", primaryResult: "355/226", secondaryPreview: "≈ 1.5707963268"),
            ScalkIslandAnswerItem(expression: "cv 100 fpm m/s", primaryResult: "0.508 m/s"),
        ]
        let state = ScalkActivityAttributes.ContentState(
            expression: items[2].expression,
            primaryResult: items[2].primaryResult,
            history: items,
            selectedIndex: 2
        )
        #expect(state.hasHistoryNavigation)
        #expect(!state.isSteppedBack)
        #expect(state.historyPositionLabel == "3/3")

        let prev = state.stepped(by: -1)
        #expect(prev.isSteppedBack)
        #expect(prev.primaryResult == "355/226")
        #expect(prev.alternateCopyLabel == "Copy ≈")
        #expect(prev.historyPositionLabel == "2/3")

        let next = prev.stepped(by: 1)
        #expect(!next.isSteppedBack)
        #expect(next.primaryResult == "0.508 m/s")
        #expect(next.alternateCopyLabel == "Copy #")
    }

    @Test("Session store cursor navigation clamps cleanly and reports movement accurately")
    @MainActor
    func sessionStoreCursorNavigation() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scalk-cursor-nav-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let io = ScalkDocumentIO(baseDirectory: tempDir)
        let store = ScalkSessionStore(bridge: ScalkBridge(), documentIO: io)

        #expect(store.cursorOffset == 0)
        #expect(store.moveCursor(by: -1) == false)
        #expect(store.moveCursor(by: 1) == false)
        #expect(store.moveCursor(by: 0) == false)

        store.appendOperator("*")
        store.appendToken("5")
        store.insertSpace()
        store.appendToken("6")
        #expect(store.inputText == "* 5 6")
        #expect(store.cursorOffset == 5)

        // At end: moving right is a no-op returning false
        #expect(store.moveCursor(by: 1) == false)
        #expect(store.cursorOffset == 5)

        // Step left and clamp bounds
        #expect(store.moveCursor(by: -1) == true)
        #expect(store.cursorOffset == 4)
        #expect(store.moveCursor(by: -2) == true)
        #expect(store.cursorOffset == 2)
        #expect(store.moveCursor(by: -10) == true)
        #expect(store.cursorOffset == 0)
        #expect(store.moveCursor(by: -1) == false)

        // Explicit setCursorOffset clamps to 0...inputText.count
        store.setCursorOffset(999)
        #expect(store.cursorOffset == 5)
        store.setCursorOffset(-42)
        #expect(store.cursorOffset == 0)
        store.setCursorOffset(3)
        #expect(store.cursorOffset == 3)

        // Direct external inputText replacement syncs cursorOffset to end, clearInput resets to 0
        store.inputText = "+ 10 20"
        #expect(store.cursorOffset == 7)
        store.clearInput()
        #expect(store.cursorOffset == 0)
    }

    @Test("Session store supports mid-string cursor insert and mid-string backspace")
    @MainActor
    func sessionStoreMidStringCursorEditing() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scalk-cursor-edit-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let io = ScalkDocumentIO(baseDirectory: tempDir)
        let store = ScalkSessionStore(bridge: ScalkBridge(), documentIO: io)

        // Mid-string digit insert: `* 5| 6` -> `* 50| 6`
        store.inputText = "* 5 6"
        store.setCursorOffset(3)
        store.appendToken("0")
        #expect(store.inputText == "* 50 6")
        #expect(store.cursorOffset == 4)

        // Mid-string backspace deletes char immediately before cursor: `* 50| 6` -> `* 5| 6`
        store.backspace()
        #expect(store.inputText == "* 5 6")
        #expect(store.cursorOffset == 3)

        // Mid-string auto-spaced operator backspace: `* |5 6` -> `|5 6`
        store.setCursorOffset(2)
        store.backspace()
        #expect(store.inputText == "5 6")
        #expect(store.cursorOffset == 0)

        // Backspace at offset 0 is a safe no-op
        store.backspace()
        #expect(store.inputText == "5 6")
        #expect(store.cursorOffset == 0)

        // Prepending operator at cursor 0 restores `* 5 6`
        store.appendOperator("×")
        #expect(store.inputText == "* 5 6")
        #expect(store.cursorOffset == 2)

        // Mid-string space + operand insert: `* 5| 6` -> space -> `7` -> `* 5 7 6`
        store.setCursorOffset(3)
        store.insertSpace()
        #expect(store.inputText == "* 5  6")
        #expect(store.cursorOffset == 4)
        store.appendToken("7")
        #expect(store.inputText == "* 5 7 6")
        #expect(store.cursorOffset == 5)

        // Mid-string insertAns and insertSnippet respect character before cursor
        store.inputText = "(+  1)"
        store.setCursorOffset(3)
        store.insertAns()
        #expect(store.inputText == "(+ ans 1)")
        #expect(store.cursorOffset == 6)

        store.inputText = "* 5 6"
        store.setCursorOffset(3)
        store.insertSnippet("42")
        #expect(store.inputText == "* 5 42 6")
        #expect(store.cursorOffset == 6)

        // Mid-string smart parens at start & end
        store.inputText = "+ 1 2"
        store.setCursorOffset(0)
        store.insertSmartParens()
        #expect(store.inputText == "(+ 1 2")
        #expect(store.cursorOffset == 1)
        store.setCursorOffset(store.inputText.count)
        store.insertSmartParens()
        #expect(store.inputText == "(+ 1 2)")
        #expect(store.cursorOffset == 7)

        // Evaluating resets cursorOffset to 0
        let evalRes = store.evaluateCurrentInput()
        #expect(evalRes?.ok == true)
        #expect(evalRes?.primary == "3")
        #expect(store.inputText.isEmpty)
        #expect(store.cursorOffset == 0)
    }

    @Test("evaluateAndCopyCurrentInput evaluates & copies, or copies lastResult when input is empty")
    @MainActor
    func sessionStoreEvaluateAndCopyCurrentInput() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scalk-eval-copy-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let io = ScalkDocumentIO(baseDirectory: tempDir)
        let store = ScalkSessionStore(bridge: ScalkBridge(), documentIO: io)

        // Empty input with no prior result returns nil calmly
        let initialEmpty = store.evaluateAndCopyCurrentInput()
        #expect(initialEmpty == nil)
        #expect(store.entries.isEmpty)

        // Non-empty valid input evaluates, clears input/cursor, and copies answer
        store.inputText = "* 6 7"
        let res = store.evaluateAndCopyCurrentInput()
        #expect(res?.ok == true)
        #expect(res?.primary == "42")
        #expect(store.inputText.isEmpty)
        #expect(store.cursorOffset == 0)
        #expect(store.statusMessage == "Copied 42")
        #expect(store.entries.count == 1)

        // Empty input with valid lastResult copies lastResult directly without duplicating tape entries
        store.showStatus("Ready")
        let copiedLast = store.evaluateAndCopyCurrentInput()
        #expect(copiedLast?.ok == true)
        #expect(copiedLast?.primary == "42")
        #expect(store.statusMessage == "Copied 42")
        #expect(store.entries.count == 1)

        // Whitespace-only input clears whitespace and copies lastResult
        store.inputText = "   "
        let copiedWhitespace = store.evaluateAndCopyCurrentInput()
        #expect(copiedWhitespace?.primary == "42")
        #expect(store.inputText.isEmpty)
        #expect(store.cursorOffset == 0)
        #expect(store.statusMessage == "Copied 42")

        // Failing expression returns error without copying
        store.showStatus("Before error")
        store.inputText = "(/ 1 0)"
        let errRes = store.evaluateAndCopyCurrentInput()
        #expect(errRes?.ok == false)
        #expect(store.statusMessage == "Before error")
        #expect(store.inputText == "(/ 1 0)")

        // Unit conversion evaluates & sets Copied status with formatted primary
        store.inputText = "cv 100 fpm m/s"
        let unitRes = store.evaluateAndCopyCurrentInput()
        #expect(unitRes?.ok == true)
        #expect(unitRes?.primary == "127/250 m/s")
        #expect(store.statusMessage == "Copied 127/250 m/s")
    }

    // MARK: - Rust v3 Math & Engineering Engine Tests

    @Test("v3 math: inline units, conversion arrows, SI suffixes, and Eng auto-scaling")
    func v3InlineUnitsSISuffixesAndEngMode() {
        let bridge = ScalkBridge()

        let lenCm = bridge.eval("5ft + 18in -> cm")
        #expect(lenCm.ok)
        let lenCombined = "\(lenCm.primary) \(lenCm.secondary ?? "")"
        #expect(lenCombined.contains("198.12"))
        #expect(lenCombined.contains("cm"))

        let pwrKW = bridge.eval("120V * 12.5A -> kW")
        #expect(pwrKW.ok)
        let pwrCombined = "\(pwrKW.primary) \(pwrKW.secondary ?? "")"
        #expect(pwrCombined.contains("1.5"))
        #expect(pwrCombined.contains("kW"))

        let siK = bridge.eval("4.7k")
        #expect(siK.ok)
        #expect(siK.primary.hasPrefix("4700"))

        let siM = bridge.eval("10M")
        #expect(siM.ok)
        #expect(siM.primary == "10000000")

        let siN = bridge.eval("100n")
        #expect(siN.ok)
        #expect(siN.primary.contains("1e-7"))

        // Global Engineering mode (formatMode == 3) auto-scales SI quantities cleanly
        bridge.configure(exactMode: true, degMode: false, displayDigits: 12, formatMode: 3, prettyUnits: true)
        let micro = bridge.eval("(u 250e-6 s)")
        #expect(micro.ok)
        #expect(micro.primary == "250 μs")
    }

    @Test("v3 math: unified equation solver handles linear, quadratic, nonlinear without mutating vars")
    func v3UnifiedEquationSolver() {
        let bridge = ScalkBridge()

        let lin = bridge.eval("solve(2*x + 5 = 13, x)")
        #expect(lin.ok)
        #expect(lin.primary == "4")

        let quad = bridge.eval("solve(x^2 - 5*x + 6 = 0, x)")
        #expect(quad.ok)
        #expect(quad.primary == "[2 3]")

        let nonlinear = bridge.eval("solve(cos(x) = x, x)")
        #expect(nonlinear.ok)
        #expect(nonlinear.primary.hasPrefix("0.739085"))

        // `=` inside solve(...) must not overwrite an existing variable binding
        let bindX = bridge.eval("x = 99")
        #expect(bindX.ok)
        let solvedAgain = bridge.eval("solve(2*x + 5 = 13, x)")
        #expect(solvedAgain.ok)
        #expect(solvedAgain.primary == "4")
        let checkX = bridge.eval("x")
        #expect(checkX.ok)
        #expect(checkX.primary == "99")
    }

    @Test("v3 math: native phasor literals and GUM uncertainty percent secondary chip")
    func v3PhasorsAndUncertaintyPercentChip() {
        let bridge = ScalkBridge()

        let p0 = bridge.eval("120∠0°")
        #expect(p0.ok)
        #expect(p0.typeName == "complex")
        #expect(p0.primary.hasPrefix("120.0+0.0i"))

        let p60 = bridge.eval("10@60°")
        #expect(p60.ok)
        #expect(p60.primary.hasPrefix("5.0+8.660254"))

        let pDiv = bridge.eval("120∠0° / (4+3i)")
        #expect(pDiv.ok)
        #expect(pDiv.primary == "19.2-14.4i")

        let unc = bridge.eval("(+- 10 0.5)")
        #expect(unc.ok)
        #expect(unc.secondary == "±5%")
    }

    @Test("v3 math: compound durations and exact Gregorian calendar date arithmetic")
    func v3CompoundDurationsAndGregorianDates() {
        let bridge = ScalkBridge()

        let dur = bridge.eval("2h30m + 45m")
        #expect(dur.ok)
        #expect(dur.primary == "195 min")
        #expect(dur.secondary == "3h 15m")

        let legs = bridge.eval("2h35m + 1h45m + 50m")
        #expect(legs.ok)
        #expect(legs.primary == "310 min")
        #expect(legs.secondary == "5h 10m")

        let futureDate = bridge.eval("@2026-05-01 + 90d")
        #expect(futureDate.ok)
        #expect(futureDate.typeName == "date")
        #expect(futureDate.primary == "2026-07-30")

        let earlierDate = bridge.eval("@2026-05-01 - 2wk")
        #expect(earlierDate.ok)
        #expect(earlierDate.primary == "2026-04-17")

        let diff = bridge.eval("date-diff(@2026-01-01, @2026-01-31)")
        #expect(diff.ok)
        #expect(diff.primary == "30 day")
    }

    @Test("v3 FFI: bridge.analyzeFunction finds roots, extrema, y-intercept, integral, and derivative of x^2 - 4")
    func v3BridgeAnalyzeFunction() {
        let bridge = ScalkBridge()
        let analysis = bridge.analyzeFunction(
            expr: "x^2 - 4",
            variable: "x",
            xMin: -5.0,
            xMax: 5.0,
            count: 60
        )

        #expect(analysis.ok)
        #expect(analysis.roots.count == 2)
        if analysis.roots.count == 2 {
            #expect(abs(analysis.roots[0].x + 2.0) < 1e-5)
            #expect(abs(analysis.roots[1].x - 2.0) < 1e-5)
        }

        #expect(analysis.extrema.count == 1)
        if let minimum = analysis.extrema.first {
            #expect(minimum.kind == "min")
            #expect(abs(minimum.x) < 1e-4)
            #expect(abs(minimum.y + 4.0) < 1e-4)
        }

        #expect(abs((analysis.yIntercept ?? 0.0) + 4.0) < 1e-6)
        #expect(abs((analysis.integral ?? 0.0) - (130.0 / 3.0)) < 1e-4)

        #expect(analysis.derivSamples.count == 60)
        if let first = analysis.derivSamples.first, let last = analysis.derivSamples.last {
            #expect(abs(first.y + 10.0) < 1e-3)
            #expect(abs(last.y - 10.0) < 1e-3)
        }
    }

    // MARK: - v3 Creature Comforts & Persistence Tests

    @Test("ScalkSessionStore.sanitizePastedExpression normalizes currency, commas, Unicode ops, temps, and multi-line sums")
    @MainActor
    func sessionStoreSanitizePastedExpression() {
        #expect(ScalkSessionStore.sanitizePastedExpression("$1,482.35") == "1482.35")
        #expect(ScalkSessionStore.sanitizePastedExpression("1,200 × 3.5") == "1200 * 3.5")
        #expect(ScalkSessionStore.sanitizePastedExpression("−40°F") == "-40 degF")
        #expect(ScalkSessionStore.sanitizePastedExpression("24,000 BTU/hr") == "24000 BTU/h")
        #expect(
            ScalkSessionStore.sanitizePastedExpression("$12.50\n$45.00\n$8.99")
                == "(+ 12.50 45.00 8.99)"
        )
        // Vector and function argument commas must remain untouched
        #expect(ScalkSessionStore.sanitizePastedExpression("[1, 2, 3]") == "[1, 2, 3]")
    }

    @Test("ScalkSessionStore.smartFixSuggestion repairs unclosed parens, pasted symbols, trailing operators, and unit casing")
    @MainActor
    func sessionStoreSmartFixSuggestion() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scalk-smartfix-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let io = ScalkDocumentIO(baseDirectory: tempDir)
        let store = ScalkSessionStore(bridge: ScalkBridge(), documentIO: io)

        let unclosed = store.smartFixSuggestion(for: "(* 5 (+ 2 3)", error: "Unclosed parenthesis")
        #expect(unclosed?.fixed == "(* 5 (+ 2 3))")
        if let fixed = unclosed?.fixed {
            let evalFixed = store.evaluateExpression(fixed)
            #expect(evalFixed.ok)
            #expect(evalFixed.primary == "25")
        }

        let pasted = store.smartFixSuggestion(for: "$1,200 × 3", error: "Unexpected character")
        #expect(pasted?.fixed == "1200 * 3")

        let trailingOp = store.smartFixSuggestion(for: "10 + 5 +", error: "Unexpected end of input")
        #expect(trailingOp?.fixed == "10 + 5")

        let unitCasing = store.smartFixSuggestion(for: "cv 100 CFM L/s", error: "Unknown unit: CFM")
        #expect(unitCasing?.fixed == "cv 100 cfm L/s")

        // Comment lines produce no fix suggestion
        #expect(store.smartFixSuggestion(for: ";; note", error: "Error") == nil)
    }

    @Test("ScalkSessionStore.bindNextVariable auto-assigns unused single-letter variables from input or last answer")
    @MainActor
    func sessionStoreBindNextVariable() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scalk-bindvar-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let io = ScalkDocumentIO(baseDirectory: tempDir)
        let store = ScalkSessionStore(bridge: ScalkBridge(), documentIO: io)

        // Empty input with no prior answer returns nil cleanly
        #expect(store.bindNextVariable(fromInputOrLastAnswer: true) == nil)

        // Non-empty input binds to `x` and clears input bar
        store.inputText = "42"
        let firstVar = store.bindNextVariable(fromInputOrLastAnswer: true)
        #expect(firstVar == "x")
        #expect(store.inputText.isEmpty)
        #expect(store.lastResult?.primary == "42")

        // Empty input with prior answer binds `ans` to next unused variable `y`
        let secondVar = store.bindNextVariable(fromInputOrLastAnswer: true)
        #expect(secondVar == "y")

        // Subsequent expression binds to `z`
        store.inputText = "x + y"
        let thirdVar = store.bindNextVariable(fromInputOrLastAnswer: true)
        #expect(thirdVar == "z")
        #expect(store.lastResult?.primary == "84")
    }

    @Test("AppPreferences.recentUnitPairs seeds defaults, deduplicates, caps at 8, persists, and resets")
    @MainActor
    func preferencesRecentUnitPairsPersistence() {
        let suiteName = "com.theesfeld.scalk.tests.unitpairs.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let prefs = AppPreferences(defaults: defaults)
        #expect(prefs.recentUnitPairs == AppPreferences.defaultRecentUnitPairs)
        #expect(prefs.recentUnitPairs.count == 4)

        // Recording a new pair puts it first and persists across reloads
        prefs.recordUnitPair(from: "psi", to: "kPa", category: "Pressure")
        #expect(prefs.recentUnitPairs.first?.fromUnit == "psi")
        #expect(prefs.recentUnitPairs.first?.toUnit == "kPa")
        #expect(prefs.recentUnitPairs.count == 5)

        let reloaded = AppPreferences(defaults: defaults)
        #expect(reloaded.recentUnitPairs.first == ScalkUnitPair(fromUnit: "psi", toUnit: "kPa", category: "Pressure"))
        #expect(reloaded.recentUnitPairs.count == 5)

        // Deduplicates when recording an existing pair again (moves to front without duplicating)
        reloaded.recordUnitPair(from: "fpm", to: "m/s", category: "Velocity")
        #expect(reloaded.recentUnitPairs.first?.fromUnit == "fpm")
        #expect(reloaded.recentUnitPairs.count == 5)

        // Caps at AppPreferences.maxRecentUnitPairs (8)
        for i in 1...6 {
            reloaded.recordUnitPair(from: "u\(i)", to: "v\(i)", category: "Custom")
        }
        #expect(reloaded.recentUnitPairs.count == AppPreferences.maxRecentUnitPairs)
        #expect(reloaded.recentUnitPairs.first?.fromUnit == "u6")

        // Reset restores default pairs cleanly
        reloaded.resetAllToDefaults()
        #expect(reloaded.recentUnitPairs == AppPreferences.defaultRecentUnitPairs)
    }

    // MARK: - v1.2.0 / Rust v4 Display Formatter, Math Frontier, Currency, Subtotal & Undo/Redo Tests

    @Test("v4 display: ScalkNumberDisplayFormatter groups >= 4-digit integers and strictly skips radix, exponents, dates, and feet-inches")
    func v4NumberDisplayFormatterAndSnapshotCompat() throws {
        // Off returns verbatim
        #expect(ScalkNumberDisplayFormatter.format("1482350.25", style: .off) == "1482350.25")

        // Comma & thin-space grouping on integers, decimals, units, and fractions
        #expect(ScalkNumberDisplayFormatter.format("1482350.25", style: .comma) == "1,482,350.25")
        #expect(ScalkNumberDisplayFormatter.format("1482350.25", style: .thinSpace) == "1\u{2009}482\u{2009}350.25")
        #expect(ScalkNumberDisplayFormatter.format("1482.35 kW", style: .comma) == "1,482.35 kW")
        #expect(ScalkNumberDisplayFormatter.format("1482.35 kW", style: .thinSpace) == "1\u{2009}482.35 kW")
        #expect(ScalkNumberDisplayFormatter.format("1024/3", style: .comma) == "1,024/3")
        #expect(ScalkNumberDisplayFormatter.format("-10000.12345", style: .comma) == "-10,000.12345")
        #expect(ScalkNumberDisplayFormatter.format("999.9999", style: .comma) == "999.9999")
        #expect(ScalkNumberDisplayFormatter.format("≈ 12345.6789", style: .comma) == "≈ 12,345.6789")

        // Strictly skip radix literals (0x / 0b / 0o)
        #expect(ScalkNumberDisplayFormatter.format("0x1234ABCD", style: .comma) == "0x1234ABCD")
        #expect(ScalkNumberDisplayFormatter.format("0b10101100", style: .comma) == "0b10101100")
        #expect(ScalkNumberDisplayFormatter.format("0o77777", style: .thinSpace) == "0o77777")

        // Strictly skip scientific exponents (e+ / e-)
        #expect(ScalkNumberDisplayFormatter.format("12345e+6", style: .comma) == "12345e+6")
        #expect(ScalkNumberDisplayFormatter.format("1.2345e-8", style: .comma) == "1.2345e-8")
        #expect(ScalkNumberDisplayFormatter.format("10000E-3", style: .thinSpace) == "10000E-3")

        // Strictly skip ISO dates (2026-05-01 and @2026-05-01)
        #expect(ScalkNumberDisplayFormatter.format("2026-05-01", style: .comma) == "2026-05-01")
        #expect(ScalkNumberDisplayFormatter.format("@2026-05-01", style: .comma) == "@2026-05-01")
        #expect(ScalkNumberDisplayFormatter.format("2026-05-01", style: .thinSpace) == "2026-05-01")

        // Strictly skip feet-inches construction notation
        #expect(ScalkNumberDisplayFormatter.format("5' 6 7/8\"", style: .comma) == "5' 6 7/8\"")
        #expect(ScalkNumberDisplayFormatter.format("1200' 6 7/8\"", style: .comma) == "1200' 6 7/8\"")

        // Backward-compatible decoding of v1.1.1 snapshots/content states missing `thousandsSeparator`
        let legacySnapshotJSON = """
        {
            "expression": "* 5 6",
            "primaryResult": "30",
            "notebookName": "Scratchpad",
            "themeBgHex": "#16161E",
            "themeFgHex": "#C0CAF5",
            "outputAccentHex": "#A6E3A1",
            "isDark": true,
            "exactMode": true,
            "isError": false,
            "updatedAt": 0
        }
        """
        let decodedLegacySnap = try JSONDecoder().decode(
            ScalkWidgetSnapshot.self,
            from: Data(legacySnapshotJSON.utf8)
        )
        #expect(decodedLegacySnap.thousandsSeparator == .off)

        let legacyIslandJSON = """
        {
            "expression": "* 5 6",
            "primaryResult": "30",
            "compactText": "30",
            "history": [],
            "selectedIndex": 0,
            "accentHex": "#A6E3A1",
            "bgHex": "#16161E",
            "fgHex": "#C0CAF5",
            "isError": false,
            "isAutoSession": false,
            "updatedAt": 0
        }
        """
        let decodedLegacyIsland = try JSONDecoder().decode(
            ScalkActivityAttributes.ContentState.self,
            from: Data(legacyIslandJSON.utf8)
        )
        #expect(decodedLegacyIsland.thousandsSeparator == .off)
    }

    @Test("v4 math: natural percentage and relative tolerance arithmetic preserve modulo")
    func v4PercentageAndTolerance() {
        let bridge = ScalkBridge()

        let addPct = bridge.eval("200 + 15%")
        #expect(addPct.ok)
        #expect(addPct.primary == "230")

        let subPct = bridge.eval("200 - 20%")
        #expect(subPct.ok)
        #expect(subPct.primary == "160")

        let pctOf = bridge.eval("15% of 80")
        #expect(pctOf.ok)
        #expect(pctOf.primary == "12")

        let standalonePct = bridge.eval("15%")
        #expect(standalonePct.ok)
        #expect(standalonePct.primary == "0.15")

        let modulo = bridge.eval("10 % 3")
        #expect(modulo.ok)
        #expect(modulo.primary == "1")

        let tolAscii = bridge.eval("4.7kOhm +- 5%")
        #expect(tolAscii.ok)
        #expect(tolAscii.primary == "4.7 ± 0.235 kΩ")
        #expect(tolAscii.secondary == "±5%")

        let tolUnicode = bridge.eval("4.7kOhm ± 5%")
        #expect(tolUnicode.ok)
        #expect(tolUnicode.primary == "4.7 ± 0.235 kΩ")
        #expect(tolUnicode.secondary == "±5%")

        let pctChange = bridge.eval("pct-change(120, 150)")
        #expect(pctChange.ok)
        #expect(pctChange.primary == "25%")

        let pctDiff = bridge.eval("pct-diff(100, 150)")
        #expect(pctDiff.ok)
        #expect(pctDiff.primary == "40%")
    }

    @Test("v4 math: simultaneous linear and nonlinear equation systems")
    func v4SimultaneousSystems() {
        let bridge = ScalkBridge()

        let linear2x2 = bridge.eval("solve([x + y = 10, 2*x - y = 5], [x, y])")
        #expect(linear2x2.ok)
        #expect(linear2x2.primary == "[5 5]")

        let rational2x2 = bridge.eval("solve([3*x + 2*y = 5, x - y = 1], [x, y])")
        #expect(rational2x2.ok)
        #expect(rational2x2.primary == "[7/5 2/5]")

        let nonlinear2x2 = bridge.eval("solve([x^2 + y^2 = 25, x - y = 1], [x, y])")
        #expect(nonlinear2x2.ok)
        #expect(nonlinear2x2.primary == "[4.0 3.0]" || nonlinear2x2.primary == "[-3.0 -4.0]")
    }

    @Test("v4 math: programmer bitwise infix operators and fixed-width casts")
    func v4BitwiseInfixAndFixedWidthCasts() {
        let bridge = ScalkBridge()

        let andRes = bridge.eval("0xFF & 0x0F")
        #expect(andRes.ok)
        #expect(andRes.primary == "15")

        let shlRes = bridge.eval("1 << 4")
        #expect(shlRes.ok)
        #expect(shlRes.primary == "16")

        let shrRes = bridge.eval("32 >> 2")
        #expect(shrRes.ok)
        #expect(shrRes.primary == "8")

        let orRes = bridge.eval("0xF0 | 0x0F")
        #expect(orRes.ok)
        #expect(orRes.primary == "255")

        let xorRes = bridge.eval("0xFF xor 0x0F")
        #expect(xorRes.ok)
        #expect(xorRes.primary == "240")

        let notRes = bridge.eval("~0")
        #expect(notRes.ok)
        #expect(notRes.primary == "-1")

        let u8Wrap = bridge.eval("u8(256)")
        #expect(u8Wrap.ok)
        #expect(u8Wrap.primary == "0")

        let i8Sign = bridge.eval("i8(255)")
        #expect(i8Sign.ok)
        #expect(i8Sign.primary == "-1")

        let bswap16 = bridge.eval("bswap(0x1234, 16)")
        #expect(bswap16.ok)
        #expect(bswap16.primary == "13330")

        let popcntRes = bridge.eval("popcnt(0xFF)")
        #expect(popcntRes.ok)
        #expect(popcntRes.primary == "8")

        let clzRes = bridge.eval("clz(1, 8)")
        #expect(clzRes.ok)
        #expect(clzRes.primary == "7")
    }

    @Test("v4 math: feet-inches construction math and mixed fractions")
    func v4FeetInchesAndMixedFractions() {
        let bridge = ScalkBridge()

        let feetSum = bridge.eval("3' 7 3/8\" + 1' 11 1/2\"")
        #expect(feetSum.ok)
        #expect(feetSum.primary == "535/96 ft")
        #expect(feetSum.tertiary == "5' 6 7/8\"")

        let mixedUnit = bridge.eval("2 1/2 cup * 1.5")
        #expect(mixedUnit.ok)
        #expect(mixedUnit.primary == "3.75 cup")

        let improper = bridge.eval("2 1/2")
        #expect(improper.ok)
        #expect(improper.primary == "5/2")
        #expect(improper.tertiary == "2 1/2")

        let tapeSnap = bridge.eval("66.875 in")
        #expect(tapeSnap.ok)
        #expect(tapeSnap.secondary == "5' 6 7/8\"")
    }

    @Test("v4 math: parallel operator ||, psychrometrics dew-point, and parametric table(...)")
    func v4ParallelPsychrometricsAndTable() {
        let bridge = ScalkBridge()

        let parScalar = bridge.eval("10k || 10k")
        #expect(parScalar.ok)
        #expect(parScalar.primary == "5000")

        let parOhm = bridge.eval("100Ohm || 100Ohm")
        #expect(parOhm.ok)
        #expect(parOhm.primary == "50 Ω")

        let parSolve = bridge.eval("solve(10k || R = 3.3k, R)")
        #expect(parSolve.ok)
        #expect(parSolve.primary.contains("4925.37") || parSolve.primary == "330000/67")

        let dewF = bridge.eval("dew-point(75 degF, 55)")
        #expect(dewF.ok)
        #expect(dewF.primary.hasPrefix("57.7"))
        #expect(dewF.primary.contains("°F"))

        let dewC = bridge.eval("dew-point(25, 50)")
        #expect(dewC.ok)
        #expect(dewC.primary.hasPrefix("13.8"))

        let tbl = bridge.eval("table(x^2, 0, 5, 1)")
        #expect(tbl.ok)
        #expect(tbl.typeName == "table")
        #expect(tbl.primary.contains("x^2"))
        #expect(tbl.primary.contains("25"))

        let multiTbl = bridge.eval("table([sin, cos], [0, 1])")
        #expect(multiTbl.ok)
        #expect(multiTbl.typeName == "table")
        #expect(multiTbl.primary.contains("sin(x)"))
        #expect(multiTbl.primary.contains("cos(x)"))
    }

    @Test("v4 currency: offline ISO conversions and live FX override via scalk_set_fx_rates_json")
    func v4CurrencyAndLiveFXOverride() {
        let bridge = ScalkBridge()

        let offline = bridge.eval("cv 100 USD EUR")
        #expect(offline.ok)
        #expect(offline.primary == "92 EUR")

        let mixedCurrency = bridge.eval("149.99 EUR + 20 USD")
        #expect(mixedCurrency.ok)
        #expect(mixedCurrency.primary.hasPrefix("168.39"))
        #expect(mixedCurrency.primary.contains("EUR"))

        // Override EUR rate at runtime via FFI
        #expect(bridge.setFXRatesJSON(#"{"EUR": 0.80, "JPY": 100.0}"#))
        let liveEur = bridge.eval("cv 100 USD EUR")
        #expect(liveEur.ok)
        #expect(liveEur.primary == "80.0 EUR" || liveEur.primary == "80 EUR")

        // FX overrides survive reset()
        bridge.reset()
        let eurAfterReset = bridge.eval("cv 100 USD EUR")
        #expect(eurAfterReset.ok)
        #expect(eurAfterReset.primary == "80.0 EUR" || eurAfterReset.primary == "80 EUR")

        // Frankfurter nested `{"rates": {...}}` JSON is also accepted
        #expect(bridge.setFXRatesJSON(#"{"base":"USD","rates":{"GBP":0.5}}"#))
        let liveGbp = bridge.eval("cv 100 USD GBP")
        #expect(liveGbp.ok)
        #expect(liveGbp.primary == "50.0 GBP" || liveGbp.primary == "50 GBP")

        // Malformed / empty JSON rejected safely
        #expect(!bridge.setFXRatesJSON("not valid json"))
        #expect(!bridge.setFXRatesJSON("{}"))
    }

    @Test("v4 subtotal: buffer section dividers and ScalkSessionStore.evaluateBlockSubtotal")
    @MainActor
    func v4BlockSubtotalAndDividers() {
        let bridge = ScalkBridge()
        let buf = """
        100
        250
        subtotal
        ; --- Currency Block
        50 USD
        25 USD
        subtotal
        """
        let resp = bridge.evalBuffer(buf)
        #expect(resp.ok)
        let subtotalPrimaries = resp.entries
            .filter { $0.source == "subtotal" }
            .compactMap { $0.result?.primary }
        #expect(subtotalPrimaries == ["350", "75 USD"])

        // End-to-end ScalkSessionStore section divider + block subtotal workflow
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scalk-subtotal-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let io = ScalkDocumentIO(baseDirectory: tempDir)
        let store = ScalkSessionStore(bridge: ScalkBridge(), documentIO: io)

        store.evaluateExpression("120")
        store.evaluateExpression("80")
        let firstSub = store.evaluateBlockSubtotal()
        #expect(firstSub.ok)
        #expect(firstSub.primary == "200")

        store.insertSectionDivider(title: "Parts")
        store.evaluateExpression("45")
        store.evaluateExpression("55")
        let secondSub = store.evaluateBlockSubtotal()
        #expect(secondSub.ok)
        #expect(secondSub.primary == "100")
    }

    @Test("v4 store: 50-step per-notebook Undo/Redo ring buffer and scrub coalescing")
    @MainActor
    func v4FiftyStepUndoRedoRingBuffer() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scalk-50undo-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let io = ScalkDocumentIO(baseDirectory: tempDir)
        let store = ScalkSessionStore(bridge: ScalkBridge(), documentIO: io)

        #expect(!store.canUndo)
        #expect(!store.canRedo)

        // Push 55 evaluations; ring buffer must retain up to 50 steps cleanly
        for i in 1...55 {
            store.evaluateExpression("\(i)")
        }
        #expect(store.entries.count == 55)
        #expect(store.canUndo)
        #expect(!store.canRedo)

        // Undo 3 times and verify Redo restores exact order
        store.undo()
        #expect(store.entries.count == 54)
        #expect(store.lastResult?.primary == "54")
        #expect(store.canRedo)

        store.undo()
        store.undo()
        #expect(store.entries.count == 52)
        #expect(store.lastResult?.primary == "52")

        store.redo()
        #expect(store.entries.count == 53)
        #expect(store.lastResult?.primary == "53")

        // Drain the remaining undo stack to confirm cap <= 50 steps
        var undoCount = 0
        while store.canUndo && undoCount < 60 {
            store.undo()
            undoCount += 1
        }
        #expect(undoCount <= 50)
        #expect(undoCount >= 48)
        #expect(!store.canUndo)
        #expect(store.canRedo)
    }

    @Test("v4 FFI: opt-in scalk_analyze_fn_opts_json skips integral and derivative when disabled")
    func v4OptInPlotAnalysisFFI() {
        let bridge = ScalkBridge()

        let bare = bridge.analyzeFunction(
            expr: "x^2 - 4",
            variable: "x",
            xMin: -5.0,
            xMax: 5.0,
            count: 60,
            includeIntegral: false,
            includeDeriv: false
        )
        #expect(bare.ok)
        #expect(bare.roots.count == 2)
        #expect(bare.extrema.count == 1)
        #expect(abs((bare.yIntercept ?? 0.0) + 4.0) < 1e-6)
        #expect(bare.integral == nil)
        #expect(bare.derivSamples.isEmpty)

        let integralOnly = bridge.analyzeFunction(
            expr: "x^2 - 4",
            variable: "x",
            xMin: -5.0,
            xMax: 5.0,
            count: 60,
            includeIntegral: true,
            includeDeriv: false
        )
        #expect(integralOnly.ok)
        #expect(abs((integralOnly.integral ?? 0.0) - (130.0 / 3.0)) < 1e-4)
        #expect(integralOnly.derivSamples.isEmpty)

        let derivOnly = bridge.analyzeFunction(
            expr: "x^2 - 4",
            variable: "x",
            xMin: -5.0,
            xMax: 5.0,
            count: 60,
            includeIntegral: false,
            includeDeriv: true
        )
        #expect(derivOnly.ok)
        #expect(derivOnly.integral == nil)
        #expect(derivOnly.derivSamples.count == 60)
    }

    // MARK: - v1.2.0 Round-2: Finance Schedules, FX Reset, OLED, Glass, Personal Library, Diff & Pins

    @Test("v5 finance: amort computes schedule with and without extra payment and invest computes compound growth")
    func v5AmortAndInvestSchedules() {
        let bridge = ScalkBridge()

        // Base 30-year mortgage amortization without extra payment
        let baseAmort = bridge.eval("amort(300000, 6.5%, 360)")
        #expect(baseAmort.ok)
        #expect(baseAmort.typeName == "table")
        let amortHeader = baseAmort.primary.split(separator: "\n").first.map(String.init) ?? ""
        #expect(amortHeader.contains("Mo"))
        #expect(amortHeader.contains("Payment"))
        #expect(amortHeader.contains("Principal"))
        #expect(amortHeader.contains("Interest"))
        #expect(amortHeader.contains("Balance"))
        #expect(baseAmort.secondary?.contains("Pmt: 1896.20") == true)
        #expect(baseAmort.secondary?.contains("Int:") == true)
        #expect(baseAmort.secondary?.contains("Saved:") == false)
        #expect(baseAmort.copyAscii.hasPrefix("Mo,Payment,Principal,Interest,Balance"))

        // Same loan with $300/mo extra principal saves interest and pays off earlier
        let extraAmort = bridge.eval("amort(300000, 0.065, 360, 300)")
        #expect(extraAmort.ok)
        #expect(extraAmort.typeName == "table")
        #expect(extraAmort.secondary?.contains("Pmt: 1896.20") == true)
        #expect(extraAmort.secondary?.contains("Saved:") == true)
        #expect(extraAmort.secondary?.contains("mo)") == true)
        let baseRows = baseAmort.primary.split(separator: "\n").count
        let extraRows = extraAmort.primary.split(separator: "\n").count
        #expect(extraRows < baseRows)

        // Investment compound growth schedule
        let growth = bridge.eval("invest(10000, 500, 7%, 10)")
        #expect(growth.ok)
        #expect(growth.typeName == "table")
        let investHeader = growth.primary.split(separator: "\n").first.map(String.init) ?? ""
        #expect(investHeader.contains("Yr"))
        #expect(investHeader.contains("Contributed"))
        #expect(investHeader.contains("Growth"))
        #expect(investHeader.contains("Balance"))
        #expect(growth.secondary?.contains("Final:") == true)
        #expect(growth.secondary?.contains("Gain: +") == true)
        #expect(growth.copyAscii.hasPrefix("Yr,Contributed,Growth,Balance"))

        // Zero-rate investment growth edge case
        let zeroRate = bridge.eval("invest(1000, 100, 0%, 2)")
        #expect(zeroRate.ok)
        #expect(zeroRate.typeName == "table")
        #expect(zeroRate.secondary == "Final: 3400.00 · Gain: +0.00")
    }

    @Test("v5 currency: bridge.resetFXRates() and liveFXEnabled=false restore bundled offline rates immediately")
    @MainActor
    func v5ResetFXRatesAndLiveFXToggleOff() {
        let bridge = ScalkBridge()
        let baseline = bridge.eval("cv 100 USD EUR")
        #expect(baseline.ok)
        #expect(baseline.primary == "92 EUR")

        #expect(bridge.setFXRatesJSON(#"{"EUR": 0.50}"#))
        let overridden = bridge.eval("cv 100 USD EUR")
        #expect(overridden.ok)
        #expect(overridden.primary == "50 EUR" || overridden.primary == "50.0 EUR")

        bridge.resetFXRates()
        let restored = bridge.eval("cv 100 USD EUR")
        #expect(restored.ok)
        #expect(restored.primary == "92 EUR")

        // Verify ScalkSessionStore.applyCachedFXRates honors liveFXEnabled = false
        let suiteName = "com.theesfeld.scalk.tests.fxreset.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scalk-fxreset-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let prefs = AppPreferences(defaults: defaults)
        prefs.fxRatesJSON = #"{"EUR": 0.50}"#
        prefs.liveFXEnabled = true

        let store = ScalkSessionStore(bridge: ScalkBridge(), documentIO: ScalkDocumentIO(baseDirectory: tempDir))
        store.applyCachedFXRates(preferences: prefs)
        let liveEval = store.evaluateExpression("cv 100 USD EUR")
        #expect(liveEval.ok)
        #expect(liveEval.primary == "50 EUR" || liveEval.primary == "50.0 EUR")

        prefs.liveFXEnabled = false
        store.applyCachedFXRates(preferences: prefs)
        let offlineEval = store.evaluateExpression("cv 100 USD EUR")
        #expect(offlineEval.ok)
        #expect(offlineEval.primary == "92 EUR")
    }

    @Test("v5 appearance: pureBlackOLED overrides dark canvas to #000000 and ScalkGlassFinish persists cleanly")
    @MainActor
    func v5PureBlackOLEDAndGlassFinishPersistence() {
        let oledPalette = ScalkPalette.resolve(
            theme: .noctalia,
            colorScheme: .dark,
            contrast: .standard,
            outputAccent: .themeDefault,
            customOutputHex: nil,
            pureBlackOLED: true
        )
        #expect(oledPalette.isDark)
        #expect(oledPalette.bgCanvasHex == "#000000")
        #expect(oledPalette.bgChromeHex == "#000000")
        #expect(oledPalette.bgSurfaceHex == "#0C0D12")
        #expect(oledPalette.meetsWCAGAA)

        let standardDark = ScalkPalette.resolve(
            theme: .noctalia,
            colorScheme: .dark,
            contrast: .standard,
            outputAccent: .themeDefault,
            customOutputHex: nil,
            pureBlackOLED: false
        )
        #expect(standardDark.bgCanvasHex != "#000000")

        // Light themes ignore pureBlackOLED
        let lightPalette = ScalkPalette.resolve(
            theme: .daylight,
            colorScheme: .light,
            contrast: .standard,
            outputAccent: .themeDefault,
            customOutputHex: nil,
            pureBlackOLED: true
        )
        #expect(!lightPalette.isDark)
        #expect(lightPalette.bgCanvasHex != "#000000")

        // Persistence round-trip for ScalkGlassFinish and pureBlackOLED
        let suiteName = "com.theesfeld.scalk.tests.glass.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let prefs = AppPreferences(defaults: defaults)
        #expect(prefs.pureBlackOLED == false)
        #expect(prefs.glassFinish == .frosted)

        prefs.pureBlackOLED = true
        prefs.glassFinish = .clear
        let reloadedClear = AppPreferences(defaults: defaults)
        #expect(reloadedClear.pureBlackOLED == true)
        #expect(reloadedClear.glassFinish == .clear)

        reloadedClear.glassFinish = .matte
        let reloadedMatte = AppPreferences(defaults: defaults)
        #expect(reloadedMatte.glassFinish == .matte)

        reloadedMatte.resetAllToDefaults()
        #expect(reloadedMatte.pureBlackOLED == false)
        #expect(reloadedMatte.glassFinish == .frosted)
    }

    @Test("v5 personal library: ScalkPersonalLibraryStore round-trips and store.applyPersonalLibrary injects global definitions")
    @MainActor
    func v5PersonalLibraryStoreAndSessionIntegration() {
        let original = ScalkPersonalLibraryStore.load()
        defer { ScalkPersonalLibraryStore.save(original) }

        let librarySource = """
        tax_rate = 0.0825
        dbl(n) = n * 2
        """
        ScalkPersonalLibraryStore.save(librarySource)
        #expect(ScalkPersonalLibraryStore.load() == librarySource)

        let suiteName = "com.theesfeld.scalk.tests.personallib.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scalk-personallib-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let prefs = AppPreferences(defaults: defaults)
        let store = ScalkSessionStore(bridge: ScalkBridge(), documentIO: ScalkDocumentIO(baseDirectory: tempDir))
        store.applyPersonalLibrary(librarySource, preferences: prefs)
        #expect(prefs.personalLibraryText == librarySource)

        let fnEval = store.evaluateExpression("dbl(21)")
        #expect(fnEval.ok)
        #expect(fnEval.primary == "42")

        let varEval = store.evaluateExpression("100 * tax_rate")
        #expect(varEval.ok)
        #expect(abs((Double(varEval.primary) ?? 0) - 8.25) < 1e-6)

        // Personal library survives resetAllToDefaults() just like custom templates
        prefs.resetAllToDefaults()
        #expect(prefs.personalLibraryText == librarySource)
    }

    @Test("v5 snapshots & diff: saveScenarioSnapshot, diffSnapshots delta/percent math, restore, and delete")
    @MainActor
    func v5ScenarioSnapshotsAndDiffMath() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scalk-diff-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let io = ScalkDocumentIO(baseDirectory: tempDir)
        let store = ScalkSessionStore(bridge: ScalkBridge(), documentIO: io)

        store.evaluateExpression("100")
        store.evaluateExpression("200")
        let snapA = store.saveScenarioSnapshot(name: "Option A")
        #expect(snapA.name == "Option A")
        #expect(snapA.lines.count == 2)
        #expect(store.activeNotebook.snapshots.count == 1)

        // Switch tape to Option B values and save Snapshot B
        store.clearTapeWithUndo()
        store.evaluateExpression("125")
        store.evaluateExpression("180")
        let snapB = store.saveScenarioSnapshot(name: "Option B")
        #expect(store.activeNotebook.snapshots.count == 2)

        let diff = store.diffSnapshots(lhs: snapA, rhs: snapB)
        #expect(diff.count == 2)
        #expect(diff[0].changed)
        #expect(diff[0].lhsResult == "100")
        #expect(diff[0].rhsResult == "125")
        #expect(diff[0].deltaText == "+25")
        #expect(diff[0].percentDeltaText == "+25%")

        #expect(diff[1].changed)
        #expect(diff[1].lhsResult == "200")
        #expect(diff[1].rhsResult == "180")
        #expect(diff[1].deltaText == "-20")
        #expect(diff[1].percentDeltaText == "-10%")

        // Diff against live tape (rhs == nil) matches snapB
        let liveDiff = store.diffSnapshots(lhs: snapA, rhs: nil)
        #expect(liveDiff == diff)

        // Restore Option A and delete Option B
        store.restoreScenarioSnapshot(id: snapA.id)
        #expect(store.lastResult?.primary == "200")

        store.deleteScenarioSnapshot(id: snapB.id)
        #expect(store.activeNotebook.snapshots.count == 1)
    }

    @Test("v5 notebooks & subtotal: togglePinNotebook persists pinned-first order and evaluateBlockSubtotal auto-commits pending input")
    @MainActor
    func v5TogglePinNotebookAndAutoCommitSubtotal() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scalk-pin-sub-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let io = ScalkDocumentIO(baseDirectory: tempDir)
        let store = ScalkSessionStore(bridge: ScalkBridge(), documentIO: io)

        store.createNotebook(title: "Project B")
        let projectBID = store.activeNotebookID
        #expect(store.notebooks.count == 2)

        // Pin Project B -> rises to first slot and persists across DocumentIO reload
        store.togglePinNotebook(projectBID)
        #expect(store.notebooks.first?.id == projectBID)
        #expect(store.notebooks.first?.isPinned == true)

        let reloaded = io.loadNotebooks()
        #expect(reloaded.first?.id == projectBID)
        #expect(reloaded.first?.isPinned == true)

        // Unpin clears pinned flag
        store.togglePinNotebook(projectBID)
        #expect(store.notebooks.first(where: { $0.id == projectBID })?.isPinned == false)

        // evaluateBlockSubtotal() auto-commits uncommitted inputText before summing block
        store.evaluateExpression("120")
        store.evaluateExpression("80")
        store.inputText = "50"
        let sub = store.evaluateBlockSubtotal()
        #expect(sub.ok)
        #expect(sub.primary == "250")
        #expect(store.inputText.isEmpty)
        #expect(store.entries.contains(where: { $0.expression == "50" }))
        #expect(store.entries.last?.expression == "subtotal")
    }

    @Test("v5 widgets & intents: splitUnitSuffix and QuickTransformResultIntent expression builder")
    func v5WidgetUnitSplitAndQuickTransformExpressions() {
        let splitUnit = ScalkCompactResultFormatter.splitUnitSuffix(from: "1,482.35 kW")
        #expect(splitUnit.value == "1,482.35")
        #expect(splitUnit.unit == "kW")

        let splitPlain = ScalkCompactResultFormatter.splitUnitSuffix(from: "355/226")
        #expect(splitPlain.value == "355/226")
        #expect(splitPlain.unit == nil)

        let splitSym = ScalkCompactResultFormatter.splitUnitSuffix(from: "2 + 3i")
        #expect(splitSym.value == "2 + 3i")
        #expect(splitSym.unit == nil)

        // Validate QuickTransformResultIntent expression builder against live Rust engine
        let bridge = ScalkBridge()
        if let pct = QuickTransformResultIntent.buildExpression(primaryResult: "200", transform: "+15%") {
            let res = bridge.eval(pct.evalExpr)
            #expect(res.ok)
            #expect(res.primary == "230")
        } else {
            Issue.record("Expected +15% transform expression")
        }

        if let div = QuickTransformResultIntent.buildExpression(primaryResult: "100 USD", transform: "/2") {
            let res = bridge.eval(div.evalExpr)
            #expect(res.ok)
            #expect(res.primary == "50 USD")
        } else {
            Issue.record("Expected /2 transform expression")
        }

        if let temp = QuickTransformResultIntent.buildExpression(primaryResult: "68", transform: "degF->degC") {
            let res = bridge.eval(temp.evalExpr)
            #expect(res.ok)
            #expect(res.primary == "20 °C")
        } else {
            Issue.record("Expected degF->degC transform expression")
        }

        if let fx = QuickTransformResultIntent.buildExpression(primaryResult: "100", transform: "USD->EUR") {
            let res = bridge.eval(fx.evalExpr)
            #expect(res.ok)
            #expect(res.primary == "92 EUR")
        } else {
            Issue.record("Expected USD->EUR transform expression")
        }

        if let mm = QuickTransformResultIntent.buildExpression(primaryResult: "10", transform: "in->mm") {
            let res = bridge.eval(mm.evalExpr)
            #expect(res.ok)
            #expect(res.primary == "254 mm")
        } else {
            Issue.record("Expected in->mm transform expression")
        }
    }

    @Test("Constrained Dynamic Island formatter tightens answers to <= 5 chars and command context routes actions")
    @MainActor
    func sdk27DynamicIslandTightFormatterAndCommandContext() {
        // Landscape Dynamic Island constrained width (`maxCharacters: 5`)
        #expect(ScalkCompactResultFormatter.compactText(primary: "30", secondary: nil, maxCharacters: 5) == "30")
        let tightUnit = ScalkCompactResultFormatter.compactText(primary: "420 cfm", secondary: nil, maxCharacters: 5)
        #expect(tightUnit.count <= 5)
        #expect(tightUnit == "420")

        let tightDecimal = ScalkCompactResultFormatter.compactText(primary: "1482.35", secondary: nil, maxCharacters: 5)
        #expect(tightDecimal.count <= 5)
        #expect(tightDecimal == "1482")

        let tightRational = ScalkCompactResultFormatter.compactText(
            primary: "355/226",
            secondary: "≈ 1.5707963268",
            maxCharacters: 5
        )
        #expect(tightRational.count <= 5)
        #expect(tightRational.hasPrefix("≈"))

        // Menu bar command context routes directly to ScalkSessionStore and sheet triggers
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scalk-menu-cmd-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let io = ScalkDocumentIO(baseDirectory: tempDir)
        let store = ScalkSessionStore(bridge: ScalkBridge(), documentIO: io)
        let haptics = HapticsEngine(isEnabled: { false })
        let ctx = ScalkSceneCommandContext(store: store, haptics: haptics)

        #expect(!ctx.canCopyLastAnswer)
        #expect(!ctx.canClearTape)
        #expect(!ctx.isScratchpadMode)

        ctx.requestUnitConverter()
        ctx.requestFunctions()
        ctx.requestAppearance()
        #expect(ctx.openConverterTrigger == 1)
        #expect(ctx.openFunctionsTrigger == 1)
        #expect(ctx.openAppearanceTrigger == 1)

        store.evaluateExpression("* 6 7")
        #expect(ctx.canCopyLastAnswer)
        #expect(ctx.canClearTape)
        ctx.copyLastAnswer()
        #expect(store.statusMessage == "Copied 42")

        ctx.toggleScratchpadMode()
        #expect(ctx.isScratchpadMode)
        ctx.toggleScratchpadMode()
        #expect(!ctx.isScratchpadMode)

        let beforeNotebooks = store.notebooks.count
        ctx.createNewNotebook()
        #expect(store.notebooks.count == beforeNotebooks + 1)

        store.evaluateExpression("+ 1 2")
        ctx.clearTape()
        #expect(store.entries.isEmpty)
        #expect(store.canUndoClear)
    }

    @Test("v1.2.4 optimizations: hasBuffer, Transferable export doc, palette memoization, logical snapshot equality, and trailing sheet flag")
    @MainActor
    func v124StoreThemeAndSDK27Compliance() throws {
        // 1. ScalkExportDocument Transferable conformance, text/content API, and specific-first UTTypes
        let fromText = ScalkExportDocument(text: "* 5 6")
        #expect(fromText.text == "* 5 6")
        #expect(fromText.content == "* 5 6")
        let types = ScalkExportDocument.exportableContentTypes
        #expect(types.contains(.scalkNotebook))
        #expect(types.contains(.scalkMarkdown))
        #expect(types.contains(.json))
        #expect(types.contains(.commaSeparatedText))
        #expect(types.last == .plainText)

        // 2. ScalkPalette.resolve static preset fast path, memoization, and canonical Equatable
        let defaultDark = ScalkPalette.resolve(
            theme: .noctalia,
            colorScheme: .dark,
            contrast: .standard,
            outputAccent: .themeDefault,
            customOutputHex: nil,
            pureBlackOLED: false
        )
        #expect(defaultDark == ScalkPalette.noctaliaDark)

        let autoDark = ScalkPalette.resolve(
            theme: .auto,
            colorScheme: .dark,
            contrast: .standard,
            outputAccent: .themeDefault,
            customOutputHex: nil,
            pureBlackOLED: false
        )
        #expect(autoDark == ScalkPalette.noctaliaDark)

        let oled1 = ScalkPalette.resolve(
            theme: .noctalia,
            colorScheme: .dark,
            contrast: .standard,
            outputAccent: .emerald,
            customOutputHex: "#88FFAA",
            pureBlackOLED: true
        )
        let oled2 = ScalkPalette.resolve(
            theme: .noctalia,
            colorScheme: .dark,
            contrast: .standard,
            outputAccent: .emerald,
            customOutputHex: "  #88ffaa ",
            pureBlackOLED: true
        )
        #expect(oled1 == oled2)
        #expect(oled1 != defaultDark)

        // 3. hasBuffer & ScalkSceneCommandContext.canClearTape
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scalk-v124-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let io = ScalkDocumentIO(baseDirectory: tempDir)
        let store = ScalkSessionStore(bridge: ScalkBridge(), documentIO: io)
        let haptics = HapticsEngine(isEnabled: { false })
        let ctx = ScalkSceneCommandContext(store: store, haptics: haptics)

        #expect(!store.hasInput)
        #expect(!store.hasBuffer)
        #expect(!ctx.canClearTape)

        store.bufferText = "* 7 8"
        #expect(store.hasBuffer)
        #expect(ctx.canClearTape)
        store.flushPersistence()
        let reloaded = io.loadNotebooks()
        #expect(reloaded.first?.bufferText == "* 7 8")

        store.clearTapeWithUndo()
        #expect(!store.hasBuffer)
        #expect(!store.hasInput)
        #expect(!ctx.canClearTape)

        // 4. Logical equality ignores `updatedAt` for WidgetKit & ActivityKit deduplication
        let snapA = ScalkWidgetSnapshot(
            expression: "* 5 6",
            primaryResult: "30",
            updatedAt: Date(timeIntervalSince1970: 100)
        )
        let snapB = ScalkWidgetSnapshot(
            expression: "* 5 6",
            primaryResult: "30",
            updatedAt: Date(timeIntervalSince1970: 999)
        )
        #expect(snapA.isLogicallyEqual(to: snapB))

        let stateA = ScalkActivityAttributes.ContentState(
            expression: "* 5 6",
            primaryResult: "30",
            updatedAt: Date(timeIntervalSince1970: 100)
        )
        let stateB = ScalkActivityAttributes.ContentState(
            expression: "* 5 6",
            primaryResult: "30",
            updatedAt: Date(timeIntervalSince1970: 999)
        )
        #expect(stateA.isLogicallyEqual(to: stateB))

        // 5. scalkTrailingSheet(enabled:) overload compiles cleanly for both regular & compact widths
        _ = Text("Sheet").scalkTrailingSheet(enabled: true)
        _ = Text("Sheet").scalkTrailingSheet(enabled: false)
    }
}
