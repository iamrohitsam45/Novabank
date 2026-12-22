import XCTest

/// Runs against the in-app demo server, so no backend is needed.
@MainActor
final class NovaBankUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-uiTesting"]
        app.launch()
    }

    // MARK: Steps

    private func find(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    private func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let element = find(id)
        XCTAssertTrue(element.waitForExistence(timeout: 8), "\(id) not found", file: file, line: line)
        for _ in 0..<4 where !element.isHittable { app.swipeUp() }
        element.tap()
    }

    private func type(_ text: String, into id: String) {
        let container = find(id)
        XCTAssertTrue(container.waitForExistence(timeout: 8), "\(id) not found")
        let field = [container.textFields.firstMatch, container.secureTextFields.firstMatch].first { $0.exists } ?? container
        field.tap()
        field.typeText(text)
    }

    private func signIn() {
        tap("skipOnboarding")
        tap("login")
        type("aarav@demo.novabank.app", into: "email")
        type("DemoPass2026", into: "password")
        tap("submitLogin")
        type("246810", into: "pin")
        XCTAssertTrue(find("greeting").waitForExistence(timeout: 10))
    }

    private func tab(_ name: String) { app.tabBars.buttons[name].tap() }

    // MARK: Flows

    func testLogin() {
        signIn()
        XCTAssertTrue(find("totalBalance").exists)
    }

    func testRegistration() {
        tap("skipOnboarding")
        tap("signUp")
        type("Asha Rao", into: "fullName")
        type("asha@example.com", into: "email")
        type("DemoPass2026", into: "password")
        app.swipeUp()
        find("acceptTerms").switches.firstMatch.tap()
        tap("submitSignUp")
        type("123456", into: "otp")
        tap("verifyOTP")
        type("135790", into: "pin")
        type("135790", into: "pin")
        XCTAssertTrue(find("greeting").waitForExistence(timeout: 10))
    }

    func testDashboardNavigation() {
        signIn()
        for (name, title) in [("Payments", "Payments"), ("Cards", "Cards"), ("Spending", "Spending"), ("Profile", "Profile")] {
            tab(name)
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
        }
        tab("Home")
        tap("toggleBalance")
        XCTAssertEqual(find("totalBalance").label, "Balance hidden")
    }

    func testMoneyTransfer() {
        signIn()
        tap("sendMoney")
        tap("beneficiary-Diya Sharma")
        type("250", into: "amount")
        tap("reviewTransfer")
        type("000000", into: "pin")
        XCTAssertTrue(find("confirmationError").waitForExistence(timeout: 5), "A wrong PIN must be refused")
        type("246810", into: "pin")
        XCTAssertTrue(find("paymentSuccess").waitForExistence(timeout: 8))
        tap("closePayment")
        XCTAssertTrue(find("greeting").waitForExistence(timeout: 5))
    }

    func testTransactionFiltering() {
        signIn()
        tab("Payments")
        tap("hubTransactions")
        XCTAssertTrue(find("transactionRow").waitForExistence(timeout: 5))
        let all = app.buttons.matching(identifier: "transactionRow").count
        tap("filters")
        tap("categoryPicker")
        app.buttons["Food"].firstMatch.tap()
        tap("applyFilters")
        let filtered = expectation(for: NSPredicate { [app] _, _ in
            MainActor.assumeIsolated { app!.buttons.matching(identifier: "transactionRow").count < all }
        }, evaluatedWith: nil)
        wait(for: [filtered], timeout: 5)
    }

    func testCardFreeze() {
        signIn()
        tab("Cards")
        let button = find("toggleFreeze")
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        XCTAssertEqual(button.label, "Freeze card")
        button.tap()
        let frozen = expectation(for: NSPredicate(format: "label == 'Unfreeze card'"), evaluatedWith: button)
        wait(for: [frozen], timeout: 5)
    }

    func testLogout() {
        signIn()
        tab("Profile")
        tap("logout")
        app.buttons["confirmLogout"].firstMatch.tap()
        XCTAssertTrue(find("login").waitForExistence(timeout: 5))
    }
}
