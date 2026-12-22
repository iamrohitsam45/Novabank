import XCTest

/// Walks through the main screens and attaches a picture of each. Used by ios/scripts/capture_screenshots.sh.
@MainActor
final class ScreenshotTests: XCTestCase {
    func testCaptureMainScreens() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CAPTURE_SCREENSHOTS"] == "1", "Set CAPTURE_SCREENSHOTS=1 to run")
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting"]
        app.launch()
        capture("01-onboarding", waitingFor: app.buttons["skipOnboarding"])
        app.buttons["skipOnboarding"].tap()
        capture("02-welcome", waitingFor: app.buttons["login"])
        app.buttons["login"].tap()
        let email = app.textFields.firstMatch
        XCTAssertTrue(email.waitForExistence(timeout: 5))
        email.tap()
        email.typeText("aarav@demo.novabank.app")
        app.secureTextFields.firstMatch.tap()
        app.secureTextFields.firstMatch.typeText("DemoPass2026")
        app.buttons["submitLogin"].firstMatch.tap()
        let pin = app.textFields["pin"]
        XCTAssertTrue(pin.waitForExistence(timeout: 8))
        pin.typeText("246810")
        capture("03-home", waitingFor: app.tabBars.firstMatch)
        for (index, name) in ["Payments", "Cards", "Spending", "Profile"].enumerated() {
            app.tabBars.buttons[name].tap()
            capture("0\(index + 4)-\(name.lowercased())", waitingFor: app.navigationBars[name])
        }
    }

    private func capture(_ name: String, waitingFor element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 8))
        Thread.sleep(forTimeInterval: 1) // Lets charts and transitions finish.
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
