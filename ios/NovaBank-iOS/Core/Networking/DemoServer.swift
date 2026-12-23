#if DEBUG
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A small in-memory imitation of the API, for UI tests, previews and running without a backend.
/// Compiled only into debug builds. It checks PINs, balances and idempotency keys like the real one.
actor DemoServer: HTTPTransport {
    static let email = "aarav@demo.novabank.app"
    static let password = "DemoPass2026"
    static let pin = "246810"
    static let otp = "123456"

    private typealias JSON = [String: Any]
    private struct Failure: Error { let status: Int; let code: String; let message: String }

    private var savings: Int64 = 150_000_00
    private var current: Int64 = 82_450_75
    private var cardStatus = "ACTIVE"
    private var cardLimits: (Int64, Int64) = (50_000_00, 200_000_00)
    private var cardControls = (online: true, international: false)
    private var goalSaved: Int64 = 25_000_00
    private var profile: JSON = [
        "id": id(1), "email": email, "fullName": "Aarav Mehta", "city": "Bengaluru", "hasPin": true, "theme": "system", "language": "en",
        "loginAlerts": true, "transactionAlerts": true, "reminderAlerts": true, "hideBalances": false, "aiInsightsEnabled": false,
    ]
    private var budgets: [String: Int64] = ["FOOD": 8_000_00, "SHOPPING": 9_000_00]
    private var transactions: [JSON]
    private var completed: [String: (Int, Data)] = [:]
    private var readIDs: Set<String> = []
    private var nextID = 500

    init(now: Date = .now) {
        let rows: [(Int, String, String, String, Int64, String)] = [
            (0, "Chai and Co", "FOOD", "CARD_PURCHASE", 320_00, "DEBIT"), (1, "QuickCab", "TRAVEL", "CARD_PURCHASE", 645_00, "DEBIT"),
            (2, "Urban Threads", "SHOPPING", "CARD_PURCHASE", 3_499_00, "DEBIT"), (4, "Demo City Power", "BILLS", "BILL_PAYMENT", 1_850_00, "DEBIT"),
            (6, "Fresh Basket Groceries", "FOOD", "CARD_PURCHASE", 2_410_00, "DEBIT"), (9, "Salary", "SALARY", "DEPOSIT", 95_000_00, "CREDIT"),
            (12, "StreamBox", "ENTERTAINMENT", "CARD_PURCHASE", 499_00, "DEBIT"),
        ]
        transactions = rows.enumerated().map { index, row in
            Self.transaction(id: Self.id(100 + index), title: row.1, category: row.2, type: row.3, amount: row.4, direction: row.5, date: now.addingTimeInterval(Double(-row.0) * 86_400 - 60))
        }
    }

    private static func id(_ number: Int) -> String { String(format: "00000000-0000-4000-8000-%012d", number) }
    private static func iso(_ date: Date) -> String { date.formatted(.iso8601) }

    private static func transaction(id: String, title: String, category: String, type: String, amount: Int64, direction: String, date: Date, status: String = "COMPLETED") -> JSON {
        ["id": id, "reference": "NBDEMO-\(id.suffix(6))", "type": type, "status": status, "category": category, "direction": direction, "description": title,
         "amountMinor": amount, "counterpartyName": title.replacingOccurrences(of: "Transfer to ", with: ""), "createdAt": iso(date)]
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await Task.sleep(for: .milliseconds(40))
        guard let url = request.url, let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw URLError(.badURL) }
        let path = String(components.path.dropFirst("/api/v1".count))
        let query = Dictionary((components.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { $1 }
        let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? JSON } ?? [:]
        let method = request.httpMethod ?? "GET"
        let key = request.value(forHTTPHeaderField: "Idempotency-Key")

        var (status, data) = (200, Data())
        if let key, let earlier = completed[key] {
            (status, data) = earlier
        } else {
            do {
                if key != nil, request.value(forHTTPHeaderField: "X-Step-Up-Token") != "demo-step-up" {
                    throw Failure(status: 403, code: "STEP_UP_REQUIRED", message: "Confirm with your PIN or biometrics to continue.")
                }
                let result = try handle(method, path.split(separator: "/").map(String.init), query, body)
                data = try result as? Data ?? JSONSerialization.data(withJSONObject: result)
            } catch let failure as Failure {
                status = failure.status
                data = try JSONSerialization.data(withJSONObject: ["error": ["code": failure.code, "message": failure.message, "requestId": "demo"]])
            }
            if let key { completed[key] = (status, data) }
        }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"]) else { throw URLError(.badServerResponse) }
        return (data, response)
    }

    // MARK: Routing

    private func handle(_ method: String, _ path: [String], _ query: [String: String], _ body: JSON) throws -> Any {
        let amount = (body["amountMinor"] as? NSNumber)?.int64Value ?? 0
        switch (method, path.first ?? "", path.dropFirst().first ?? "", path.last ?? "") {
        case ("POST", "auth", "login", _):
            guard body["email"] as? String == Self.email, body["password"] as? String == Self.password else {
                throw Failure(status: 401, code: "INVALID_CREDENTIALS", message: "The email or password is not correct.")
            }
            return signedIn()
        case ("POST", "auth", "register", _): 
            profile["fullName"] = body["fullName"]
            profile["email"] = body["email"]
            profile["hasPin"] = false
            return ["status": "OTP_REQUIRED", "challenge": challenge()]
        case ("POST", "auth", "forgot-password", _): return ["challenge": challenge()]
        case ("POST", "auth", "verify-otp", _):
            try requireOTP(body)
            return signedIn()
        case ("POST", "auth", "reset-password", _):
            try requireOTP(body)
            return [:] as JSON
        case ("POST", "auth", "step-up", "challenge"): return ["challenge": "demo-challenge"]
        case ("POST", "auth", "step-up", _):
            guard body["method"] as? String != "PIN" || body["pin"] as? String == Self.pin else { throw Failure(status: 403, code: "WRONG_PIN", message: "That PIN is not correct.") }
            return ["stepUpToken": "demo-step-up"]

        case ("GET", "dashboard", _, _):
            return [
                "fullName": profile["fullName"] ?? "", "totalAvailableMinor": savings + current, "savingsMinor": savings, "currentMinor": current, "accounts": accounts(), "card": card(),
                "recentTransactions": Array(transactions.prefix(5)), "incomeMinor": 95_000_00, "expensesMinor": 9_223_00, "topCategories": categories(), "unreadCount": 2 - readIDs.count,
            ] as JSON
        case ("GET", "accounts", "lookup", _): return ["accountNumber": query["accountNumber"] ?? "", "name": "Diya S."]
        case ("GET", "accounts", _, "statement"), ("GET", "transactions", _, "receipt"): return Data("%PDF-1.4\n%Demo document\n".utf8)
        case ("GET", "accounts", "", _), ("GET", "accounts", "accounts", _): return ["items": accounts()]
        case (_, "accounts", _, _): return accounts().first { $0["id"] as? String == path.last } ?? accounts()[0]

        case ("GET", "beneficiaries", _, _): return ["items": [["id": Self.id(20), "name": "Diya Sharma", "accountNumber": "NOVA1000000032"]]]
        case ("POST", "transfers", _, _): return try transfer(body, amount)
        case ("GET", "transfers", let id, _) where Self.isID(id), ("GET", "transactions", let id, _) where Self.isID(id):
            guard let match = transactions.first(where: { $0["id"] as? String == id }) else { throw Failure(status: 404, code: "NOT_FOUND", message: "Transaction was not found.") }
            return match
        case ("GET", "transactions", _, _): return ["items": filtered(query)]
        case ("POST", "insights", "search", _):
            let words = (body["query"] as? String ?? "").lowercased()
            return ["items": transactions.filter { words.contains(($0["category"] as? String ?? "").lowercased()) }]
        case ("GET", "money-requests", _, _): return ["items": [] as [JSON]]

        case ("GET", "cards", _, _): return ["items": [card()]]
        case ("PATCH", "cards", _, "freeze"): cardStatus = "FROZEN"; return card()
        case ("PATCH", "cards", _, "unfreeze"): cardStatus = "ACTIVE"; return card()
        case ("PATCH", "cards", _, "limits"):
            cardLimits = ((body["perTransactionLimitMinor"] as? NSNumber)?.int64Value ?? 0, (body["monthlyLimitMinor"] as? NSNumber)?.int64Value ?? 0)
            return card()
        case ("PATCH", "cards", _, "controls"):
            cardControls = (body["onlineEnabled"] as? Bool ?? true, body["internationalEnabled"] as? Bool ?? false)
            return card()
        case ("POST", "cards", _, "simulate-purchase"):
            guard cardStatus == "ACTIVE" else { throw Failure(status: 422, code: "CARD_NOT_ACTIVE", message: "This card is frozen or replaced.") }
            return try debit(amount, title: body["merchant"] as? String ?? "Shop", category: body["category"] as? String ?? "OTHERS", type: "CARD_PURCHASE")
        case ("POST", "cards", _, _): return card()

        case ("GET", "analytics", "overview", _): return overview(month: query["month"] ?? "")
        case ("GET", "analytics", "trend", _):
            let count = Int(query["months"] ?? "") ?? 6
            return ["items": MonthLabel.recent(count).reversed().enumerated().map { ["month": $1, "incomeMinor": 95_000_00, "expensesMinor": 22_000_00 + $0 * 1_400_00] as JSON }]
        case ("PUT", "budgets", let category, _): budgets[category] = (body["limitMinor"] as? NSNumber)?.int64Value; return [:] as JSON
        case ("DELETE", "budgets", let category, _): budgets[category] = nil; return [:] as JSON
        case ("GET", "insights", _, _):
            return ["source": "LOCAL", "insights": [
                ["kind": "SUMMARY", "title": "INR 9,223.00 spent this month", "detail": "That is 58% less than all of last month."],
                ["kind": "PATTERN", "title": "Shopping is your biggest category", "detail": "INR 3,499.00 across 1 payments.", "category": "SHOPPING"],
            ]] as JSON
        case ("GET", "goals", _, _): return ["items": [goal()]]
        case ("POST", "goals", _, "contribute"):
            _ = try debit(amount, title: "Saved to Emergency fund", category: "TRANSFERS", type: "GOAL_CONTRIBUTION", from: body["accountId"])
            goalSaved += amount
            return ["goal": goal()]
        case ("POST", "goals", _, "withdraw"):
            guard goalSaved >= amount else { throw Failure(status: 422, code: "INSUFFICIENT_GOAL_FUNDS", message: "The goal does not hold that much money.") }
            goalSaved -= amount
            credit(amount, to: body["accountId"])
            return ["goal": goal()]
        case ("POST", "goals", _, _): return goal()

        case ("GET", "billers", "saved", _): return ["items": [["id": Self.id(31), "nickname": "Home electricity", "consumerNumber": "DEMO-770812", "biller": biller(), "dueDay": 10, "nextDueDate": "2027-01-10", "typicalAmountMinor": 1_850_00] as JSON]]
        case ("GET", "billers", _, _): return ["items": [biller()]]
        case ("POST", "bill-payments", _, _): return try debit(amount, title: "Demo City Power", category: "BILLS", type: "BILL_PAYMENT", from: body["accountId"])
        case ("GET", "bill-payments", _, _):
            return ["items": transactions.filter { $0["type"] as? String == "BILL_PAYMENT" }.map { ["id": $0["id"] ?? "", "biller": biller(), "consumerNumber": "DEMO-770812", "transaction": $0] as JSON }]

        case ("GET", "notifications", _, _): return ["items": notifications(), "unreadCount": 2 - readIDs.count] as JSON
        case ("PATCH", "notifications", let id, _): readIDs.insert(id); return [:] as JSON
        case ("POST", "notifications", _, _): readIDs = [Self.id(41), Self.id(42)]; return [:] as JSON
        case ("GET", "profile", _, _): return profile
        case ("PATCH", "profile", _, _): profile.merge(body) { $1 }; return profile
        case ("PUT", "profile", "pin", _): profile["hasPin"] = true; return [:] as JSON
        case ("GET", "sessions", _, _):
            return ["items": [["id": Self.id(51), "deviceName": "This iPhone", "lastSeenAt": Self.iso(.now), "isCurrent": true], ["id": Self.id(52), "deviceName": "iPad Air", "lastSeenAt": Self.iso(.now.addingTimeInterval(-86_400)), "isCurrent": false]] as [JSON]]
        case ("POST", "sessions", _, _): return ["revoked": 1]
        case ("POST", "auth", _, _), ("PUT", _, _, _), ("DELETE", _, _, _), ("POST", "profile", _, _): return [:] as JSON
        default: throw Failure(status: 404, code: "ROUTE_NOT_FOUND", message: "The demo server does not support this.")
        }
    }

    private static func isID(_ text: String) -> Bool { UUID(uuidString: text) != nil }
    private func challenge() -> JSON { ["challengeId": Self.id(7), "expiresAt": Self.iso(.now.addingTimeInterval(300)), "demoCode": Self.otp] }
    private func requireOTP(_ body: JSON) throws {
        guard body["code"] as? String == Self.otp else { throw Failure(status: 400, code: "INVALID_OTP", message: "That code is wrong or has expired.") }
    }
    private func signedIn() -> JSON {
        ["status": "AUTHENTICATED", "tokens": ["accessToken": "demo-access", "refreshToken": "demo-refresh", "sessionId": Self.id(51)],
         "user": ["id": Self.id(1), "email": profile["email"], "fullName": profile["fullName"], "hasPin": profile["hasPin"]]]
    }

    // MARK: Data

    private func accounts() -> [JSON] {
        [(2, "CURRENT", "Everyday", "NOVA1000000016", current), (3, "SAVINGS", "Savings", "NOVA1000000024", savings)].map { number, type, name, account, balance in
            ["id": Self.id(number), "type": type, "nickname": name, "accountNumber": account, "status": "ACTIVE", "availableMinor": balance, "ledgerMinor": balance, "dailyTransferLimitMinor": 200_000_00, "createdAt": "2026-06-01T06:00:00Z"]
        }
    }
    private func card() -> JSON {
        ["id": Self.id(10), "accountId": Self.id(2), "maskedNumber": "DEMO •••• •••• 4821", "cardholderName": "AARAV MEHTA", "status": cardStatus, "expiryMonth": 12, "expiryYear": 2030,
         "perTransactionLimitMinor": cardLimits.0, "monthlyLimitMinor": cardLimits.1, "onlineEnabled": cardControls.online, "internationalEnabled": cardControls.international]
    }
    private func goal() -> JSON {
        ["id": Self.id(30), "name": "Emergency fund", "kind": "EMERGENCY_FUND", "targetMinor": 100_000_00, "savedMinor": goalSaved, "targetDate": "2027-12-01", "suggestedMonthlyMinor": max(0, 100_000_00 - goalSaved) / 12]
    }
    private func biller() -> JSON { ["id": Self.id(32), "name": "Demo City Power", "category": "ELECTRICITY"] }
    private func categories() -> [JSON] {
        [("SHOPPING", 3_499_00, 38), ("FOOD", 2_730_00, 30), ("BILLS", 1_850_00, 20), ("TRAVEL", 645_00, 7)].map { ["category": $0, "amountMinor": $1, "previousMinor": $1 + 400_00, "transactionCount": 2, "percentage": $2] }
    }
    private func overview(month: String) -> JSON {
        ["month": month, "incomeMinor": 95_000_00, "expensesMinor": 9_223_00, "previousExpensesMinor": 21_900_00, "savingsPercentage": 90, "highestCategory": "SHOPPING", "categories": categories(),
         "weekly": [3_100_00, 2_849_00, 3_274_00, 0, 0].enumerated().map { ["week": $0 + 1, "amountMinor": $1] },
         "budgets": budgets.sorted { $0.key < $1.key }.map { ["category": $0.key, "limitMinor": $0.value, "spentMinor": 2_730_00, "percentage": Int(2_730_00 * 100 / max(1, $0.value))] as JSON }]
    }
    private func notifications() -> [JSON] {
        [(41, "TRANSACTION", "Card payment", "INR 320.00 at Chai and Co."), (42, "LOGIN_ALERT", "New sign-in", "Your account was opened on this iPhone.")].map {
            ["id": Self.id($0), "type": $1, "title": $2, "body": $3, "isRead": readIDs.contains(Self.id($0)), "createdAt": Self.iso(.now.addingTimeInterval(-3_600))]
        }
    }
    private func filtered(_ query: [String: String]) -> [JSON] {
        transactions.filter { item in
            ["direction", "category", "status"].allSatisfy { query[$0] == nil || query[$0] == item[$0] as? String }
                && (query["search"].map { (item["description"] as? String ?? "").localizedCaseInsensitiveContains($0) || (item["reference"] as? String ?? "").localizedCaseInsensitiveContains($0) } ?? true)
        }
    }

    private func transfer(_ body: JSON, _ amount: Int64) throws -> JSON {
        let destination = body["destination"] as? JSON
        guard destination?["kind"] as? String == "OWN_ACCOUNT" else { return try debit(amount, title: "Transfer to Diya Sharma", category: "TRANSFERS", type: "TRANSFER", from: body["sourceAccountId"]) }
        let result = try debit(amount, title: isSavings(destination?["accountId"]) ? "Transfer to Savings" : "Transfer to Everyday", category: "TRANSFERS", type: "TRANSFER", direction: "INTERNAL", from: body["sourceAccountId"])
        credit(amount, to: destination?["accountId"])
        return result
    }

    private func isSavings(_ accountID: Any?) -> Bool { accountID as? String == Self.id(3) }

    private func credit(_ amount: Int64, to accountID: Any?) {
        if isSavings(accountID) { savings += amount } else { current += amount }
    }

    /// Card payments pass no account: the demo card belongs to Everyday.
    private func debit(_ amount: Int64, title: String, category: String, type: String, direction: String = "DEBIT", from accountID: Any? = nil) throws -> JSON {
        guard amount > 0, (isSavings(accountID) ? savings : current) >= amount else { throw Failure(status: 422, code: "INSUFFICIENT_FUNDS", message: "There is not enough available balance.") }
        credit(-amount, to: accountID)
        nextID += 1
        let item = Self.transaction(id: Self.id(nextID), title: title, category: category, type: type, amount: amount, direction: direction, date: .now)
        transactions.insert(item, at: 0)
        return item
    }
}
#endif
