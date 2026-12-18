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
}
