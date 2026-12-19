import Foundation
import XCTest

/// Deterministic App Store screenshot capture suite for `scalk` (iPhone 6.9" & iPad 13").
///
/// Drives the real compiled `ScalkApp` target through six representative scenes using
/// public `scalk://` deep links and real accessibility-labelled controls, saving raw
/// simulator-resolution PNG captures to `SCALK_SCREENSHOT_DIR` (and XCTest attachments).
final class ScalkScreenshotUITests: XCTestCase {
    @MainActor
    func testCaptureAppStoreScreenshots() throws {
        continueAfterFailure = false

        var outputDir: URL?
        if let dirPath = ProcessInfo.processInfo.environment["SCALK_SCREENSHOT_DIR"],
           !dirPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let url = URL(fileURLWithPath: dirPath, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            outputDir = url
        }

        let app = XCUIApplication()
        app.launch()
        _ = app.wait(for: .runningForeground, timeout: 15)
        pause(1.2)

        // 1. Prefix & Exact Rational Tape + Clean Keypad (with live ghost preview)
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
        tapIfExists(app: app, label: "Add, hold for block subtotal")
        tapIfExists(app: app, label: "Spacebar separator, hold and slide to move cursor")
        tapIfExists(app: app, label: "1")
        tapIfExists(app: app, label: "2")
        tapIfExists(app: app, label: "Spacebar separator, hold and slide to move cursor")
        tapIfExists(app: app, label: "1")
        tapIfExists(app: app, label: "8")
        pause(0.8)
        capture(named: "01-prefix-tape", outputDir: outputDir)
        tapIfExists(app: app, label: "Clear input, hold to clear tape")
        pause(0.4)

        // 2. Unit Converter (`cv`) Sheet
        tapIfExists(app: app, label: "Unit Converter, hold for recent unit conversions")
        pause(1.2)
        capture(named: "02-unit-converter", outputDir: outputDir)
        dismissSheet(app: app)

        // 3. Symbolic CAS + Live Interactive Function Plot
        try openNotebook(
            app: app,
            title: "Calculus",
            body: """
            diff(x^3 - 4*x, x)
            solve([x + y = 10, 2*x - y = 5], [x, y])
            f(x) = sin(x) * exp(-0.12 * x)
            """
        )
        let plotButton = app.buttons["Plot Function"].firstMatch
        if plotButton.waitForExistence(timeout: 4) {
            plotButton.tap()
            pause(1.4)
        }
        capture(named: "03-calculus-plot", outputDir: outputDir)

        // 4. Loan Amortization Schedule & Interactive Table Card
        try openNotebook(
            app: app,
            title: "Mortgage",
            body: """
            ; 30-Year Fixed Mortgage + $250/mo Extra
            amort(350000, 6.5%, 360, 250)
            """
        )
        pause(1.0)
        capture(named: "04-amortization-table", outputDir: outputDir)

        // 5. Syntax-Highlighted Scratchpad Editor + Live `; =>` Gutter
        try openNotebook(
            app: app,
            title: "Engineering",
            body: """
            ; HVAC Psychrometrics
            dew-point(75 degF, 55)
            wet-bulb(75 degF, 55)

            ; Beam Deflection Helper
            deflect(w, L, E, I) = (5 * w * L^4) / (384 * E * I)
            deflect(120, 240, 29000000, 145)

            ; Programmer Bitwise
            (0xDEAD << 16) | 0xBEEF
            popcnt(0xDEADBEEF)
            """
        )
        tapIfExists(app: app, label: "Collapse Keypad to Scratchpad Editor")
        pause(1.0)
        dismissKeyboardIfPresent(app: app)
        pause(0.8)
        capture(named: "05-scratchpad-editor", outputDir: outputDir)
        tapIfExists(app: app, label: "Return to Calculator Keypad")
        pause(0.8)

        // 6. Grouped Functions & Templates (`fx`) Drawer
        tapIfExists(app: app, label: "Functions & Templates, hold for quick templates")
        pause(1.2)
        capture(named: "06-functions-drawer", outputDir: outputDir)
        dismissSheet(app: app)
    }

    // MARK: - Helpers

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
        pause(2.5)
    }

    @MainActor
    private func tapIfExists(app: XCUIApplication, label: String, timeout: TimeInterval = 4) {
        let button = app.buttons[label].firstMatch
        if button.waitForExistence(timeout: timeout) {
            button.tap()
            pause(0.25)
        }
    }

    @MainActor
    private func dismissSheet(app: XCUIApplication) {
        let closeButton = app.buttons["Close"].firstMatch
        if closeButton.waitForExistence(timeout: 3) {
            closeButton.tap()
            pause(0.8)
            return
        }
        let doneButton = app.buttons["Done"].firstMatch
        if doneButton.waitForExistence(timeout: 2) {
            doneButton.tap()
            pause(0.8)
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
