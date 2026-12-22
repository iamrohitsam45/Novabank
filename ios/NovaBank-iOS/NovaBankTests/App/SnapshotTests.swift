import SwiftUI
import XCTest
@testable import NovaBank

/// Renders components in light and dark mode and compares them with stored PNGs.
/// The first run records missing references and fails, so new images are always looked at.
/// To record again, delete the files in __Snapshots__.
@MainActor
final class SnapshotTests: XCTestCase {
    private let card = VirtualCard(id: "1", accountID: "1", maskedNumber: "DEMO •••• •••• 4821", cardholder: "AARAV MEHTA", expiry: "12/30", isFrozen: false, perTransactionLimit: Money(minor: 50_000_00), monthlyLimit: Money(minor: 200_000_00), onlineEnabled: true, internationalEnabled: false)
    private let transaction = Transaction(id: "1", reference: "NB261222-DEMO", kind: .cardPurchase, status: .completed, category: .food, direction: .debit, amount: Money(minor: 320_00), title: "Chai and Co", remarks: nil, counterparty: "Chai and Co", failureCode: nil, settlesAt: nil, createdAt: Date(timeIntervalSince1970: 1_797_900_000))

    func testBankCard() throws { try check("bank-card", BankCardView(card: card)) }
    func testTransactionRows() throws {
        try check("transaction-rows", VStack {
            TransactionRow(transaction: transaction)
            TransactionRow(transaction: transaction, isHidden: true)
        }.novaCard())
    }
    func testButtons() throws {
        try check("buttons", VStack {
            Button("Primary") {}.buttonStyle(.novaPrimary)
            Button("Secondary") {}.buttonStyle(.novaSecondary)
            Button("Destructive") {}.buttonStyle(.novaDestructive)
            Button("Disabled") {}.buttonStyle(.novaPrimary).disabled(true)
        })
    }
    func testStates() throws {
        try check("states", VStack {
            OfflineBanner(syncedAt: Date(timeIntervalSince1970: 1_797_900_000))
            InfoRow(label: "Reference", value: "NB261222-DEMO").novaCard()
            HStack { ForEach(Transaction.Status.allCases, id: \.self) { StatusTag(status: $0) } }
        })
    }
    func testLargestText() throws { try check("rows-accessibility-size", TransactionRow(transaction: transaction).novaCard().dynamicTypeSize(.accessibility3)) }

    private func check(_ name: String, _ view: some View, file: StaticString = #filePath, line: UInt = #line) throws {
        for scheme in [ColorScheme.light, .dark] {
            // UIKit colours resolve from the trait collection, so host the view in a window.
            let content = view.padding().frame(width: 390).background(Palette.background)
                .environment(\.locale, Locale(identifier: "en_IN")).environment(\.timeZone, TimeZone(identifier: "Asia/Kolkata")!)
            let controller = UIHostingController(rootView: content)
            controller.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            let size = controller.sizeThatFits(in: CGSize(width: 390, height: CGFloat.greatestFiniteMagnitude))
            let window = UIWindow(frame: CGRect(origin: .zero, size: size))
            window.rootViewController = controller
            window.isHidden = false
            controller.view.layoutIfNeeded()
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in controller.view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true) }
            try compare(image, name: "\(name)-\(scheme == .dark ? "dark" : "light")", file: file, line: line)
        }
    }

    private func compare(_ image: UIImage, name: String, file: StaticString, line: UInt) throws {
        let folder = URL(filePath: "\(file)").deletingLastPathComponent().appending(path: "__Snapshots__")
        let reference = folder.appending(path: "\(name).png")
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        add(attachment)
        guard let stored = (try? Data(contentsOf: reference)).flatMap(UIImage.init) else {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try XCTUnwrap(image.pngData()).write(to: reference)
            return XCTFail("Recorded \(name). Look at it, then run again.", file: file, line: line)
        }
        let difference = try Self.difference(image, stored)
        XCTAssertLessThan(difference, 0.01, "\(name) changed", file: file, line: line)
    }

    /// Share of pixels that differ visibly. Small anti-aliasing changes between machines are ignored.
    private static func difference(_ a: UIImage, _ b: UIImage) throws -> Double {
        let (first, second) = (try pixels(a), try pixels(b))
        guard first.count == second.count else { return 1 }
        let changed = zip(first, second).lazy.filter { abs(Int($0) - Int($1)) > 24 }.count
        return Double(changed) / Double(first.count)
    }

    private static func pixels(_ image: UIImage) throws -> [UInt8] {
        let source = try XCTUnwrap(image.cgImage)
        var buffer = [UInt8](repeating: 0, count: source.width * source.height * 4)
        try buffer.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: source.width, height: source.height, bitsPerComponent: 8, bytesPerRow: source.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height))
        }
        return buffer
    }
}
