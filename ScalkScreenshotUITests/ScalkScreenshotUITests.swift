import Foundation
import XCTest

/// Deterministic App Store screenshot capture suite for `scalk` (iPhone 6.9" & iPad 13").
///
/// Drives the real compiled `ScalkApp` target through curated scenes using public `scalk://`
/// deep links and real accessibility-labelled controls, saving raw simulator-resolution PNG
/// captures to `SCALK_SCREENSHOT_DIR` (and XCTest attachments).
final class ScalkScreenshotUITests: XCTestCase {
    @MainActor
    func testCaptureAppStoreScreenshots() throws {
        continueAfterFailure = true
        let outputDir = try resolvedOutputDirectory()

        let app = XCUIApplication()
        app.launch()
        _ = app.wait(for: .runningForeground, timeout: 20)
        pause(2.0)

        // 1. Prefix & Exact Rational Tape + Clean Keypad (all 4 hero lines visible simultaneously)
        try openNotebook(
            app: app,
            title: "Quick Math",
            body: """
            * 5 6
            / 355 113
            200 + 15%
            3' 7 3/8" + 1' 11 1/2"
            """
        )
        capture(named: "01-prefix-tape", outputDir: outputDir)

        // 2. Unit Converter (`cv`) Sheet
        if tapIfExists(app: app, label: "Unit Converter, hold for recent unit conversions", timeout: 8) {
            pause(1.2)
            capture(named: "02-unit-converter", outputDir: outputDir)
            dismissSheet(app: app)
        }

        // 3. Symbolic CAS + Live Interactive Function Plot (scroll down to frame the live plot card)
        try openNotebook(
            app: app,
            title: "Calculus",
            body: """
            (sym-deriv '(+ (- (expt x 3) (* 3 x)) 2) 'x)
            f(x) = sin(x) * exp(-0.12 * x)
            """
        )
        if tapIfExists(app: app, label: "Plot Function", timeout: 6) {
            pause(1.5)
            let lowerTape = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42))
            let upperTape = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.14))
            lowerTape.press(forDuration: 0.05, thenDragTo: upperTape)
            pause(0.8)
        }
        capture(named: "03-calculus-plot", outputDir: outputDir)

        // 4. Loan Amortization Schedule & Interactive Table Card (scroll up to frame headline pills + chart)
        try openNotebook(
            app: app,
            title: "Mortgage",
            body: """
            ; 30-Year Fixed Mortgage + $250/mo Extra
            amort(350000, 6.5%, 360, 250)
            """
        )
        pause(0.8)
        let topPoint = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.18))
        let midPoint = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.52))
        topPoint.press(forDuration: 0.05, thenDragTo: midPoint)
        pause(0.5)
        topPoint.press(forDuration: 0.05, thenDragTo: midPoint)
        pause(0.6)
        capture(named: "04-amortization-table", outputDir: outputDir)

        // 5. Syntax-Highlighted Scratchpad Editor + Live `; =>` Gutter (spaced cleanly with zero overlap)
        try openNotebook(
            app: app,
            title: "Engineering",
            body: """
            ; HVAC Psychrometrics
            dew-point(75 degF, 55)

            wet-bulb(75 degF, 55)

            ; Custom Function
            area(r) = pi * r^2

            area(6)

            ; Programmer Bitwise
            (0xDEAD << 16) | 0xBEEF

            popcnt(0xDEADBEEF)
            """
        )
        if tapIfExists(app: app, label: "Collapse Keypad to Scratchpad Editor", timeout: 6) {
            pause(1.0)
            dismissKeyboardIfPresent(app: app)
            pause(0.8)
            capture(named: "05-scratchpad-editor", outputDir: outputDir)
            _ = tapIfExists(app: app, label: "Return to Calculator Keypad", timeout: 6)
            pause(0.8)
        } else {
            capture(named: "05-scratchpad-editor", outputDir: outputDir)
        }

        // 6. Grouped Functions & Templates (`fx`) Drawer
        if tapIfExists(app: app, label: "Functions & Templates, hold for quick templates", timeout: 8) {
            pause(1.2)
            capture(named: "06-functions-drawer", outputDir: outputDir)
            dismissSheet(app: app)
        }
    }

    @MainActor
    func testCaptureIPadScreenshots() throws {
        continueAfterFailure = true
        let outputDir = try resolvedOutputDirectory()

        let app = XCUIApplication()
        app.launch()
        _ = app.wait(for: .runningForeground, timeout: 25)
        pause(2.5)

        // 1. iPad Adaptive Split Layout — Prefix & Exact Rational Tape + Floating Scientific Deck
        try openNotebook(
            app: app,
            title: "Quick Math",
            body: """
            * 5 6
            / 355 113
            200 + 15%
            3' 7 3/8" + 1' 11 1/2"
            (10kOhm || 4.7kOhm)
            """
        )
        capture(named: "01-prefix-tape", outputDir: outputDir)

        // 2. iPad Symbolic CAS + Simultaneous Systems + Plottable Function
        try openNotebook(
            app: app,
            title: "Calculus",
            body: """
            (sym-deriv '(+ (- (expt x 3) (* 3 x)) 2) 'x)
            solve([x + y = 10, 2*x - y = 5], [x, y])
            f(x) = sin(x) * exp(-0.12 * x)
            """
        )
        capture(named: "02-symbolic-cas", outputDir: outputDir)

        // 3. iPad Loan Amortization Schedule (full headline pills + payoff schedule)
        try openNotebook(
            app: app,
            title: "Mortgage",
            body: """
            ; 30-Year Fixed Mortgage + $250/mo Extra
            amort(350000, 6.5%, 360, 250)
            """
        )
        pause(0.8)
        capture(named: "03-amortization-table", outputDir: outputDir)

        // 4. iPad Engineering, HVAC Psychrometrics & Bitwise
        try openNotebook(
            app: app,
            title: "Engineering",
            body: """
            ; HVAC Psychrometrics
            dew-point(75 degF, 55)
            wet-bulb(75 degF, 55)
            ; Custom Function
            area(r) = pi * r^2
            area(6)
            ; Programmer Bitwise
            (0xDEAD << 16) | 0xBEEF
            popcnt(0xDEADBEEF)
            """
        )
        capture(named: "04-engineering-bitwise", outputDir: outputDir)
    }

    // MARK: - Helpers

    @MainActor
    private func resolvedOutputDirectory() throws -> URL? {
        guard let dirPath = ProcessInfo.processInfo.environment["SCALK_SCREENSHOT_DIR"],
              !dirPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        let url = URL(fileURLWithPath: dirPath, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @MainActor
    private func openNotebook(app: XCUIApplication, title: String, body: String) throws {
        let encodedCode = base64URLEncode(body)
        var components = URLComponents()
        components.scheme = "scalk"
        components.host = "import"
        components.queryItems = [
            URLQueryItem(name: "title", value: title),
            URLQueryItem(name: "code", value: encodedCode)
        ]
        guard let url = components.url else {
            XCTFail("Failed to construct scalk://import URL for \(title)")
            return
        }
        app.open(url)
        // Wait for the 1.6s "Imported ..." status banner to auto-dismiss cleanly.
        pause(2.6)
    }

    @MainActor
    @discardableResult
    private func tapIfExists(app: XCUIApplication, label: String, timeout: TimeInterval = 5) -> Bool {
        let button = app.buttons[label].firstMatch
        if button.waitForExistence(timeout: timeout) {
            button.tap()
            pause(0.35)
            return true
        }
        return false
    }

    @MainActor
    private func dismissSheet(app: XCUIApplication) {
        if tapIfExists(app: app, label: "Close", timeout: 4) {
            pause(0.6)
            return
        }
        if tapIfExists(app: app, label: "Done", timeout: 3) {
            pause(0.6)
        }
    }

    @MainActor
    private func dismissKeyboardIfPresent(app: XCUIApplication) {
        if app.keyboards.count > 0 {
            let hideKey = app.keyboards.buttons["Hide keyboard"].firstMatch
            if hideKey.exists {
                hideKey.tap()
                return
            }
            let doneKey = app.buttons["Done"].firstMatch
            if doneKey.exists {
                doneKey.tap()
            }
        }
    }

    @MainActor
    private func capture(named name: String, outputDir: URL?) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)

        if let dir = outputDir {
            let fileURL = dir.appendingPathComponent("\(name).png")
            do {
                try shot.pngRepresentation.write(to: fileURL, options: .atomic)
            } catch {
                XCTFail("Failed to write screenshot \(name): \(error)")
            }
        }
    }

    private func base64URLEncode(_ text: String) -> String {
        Data(text.utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private func pause(_ seconds: TimeInterval) {
        Thread.sleep(forTimeInterval: seconds)
    }
}
