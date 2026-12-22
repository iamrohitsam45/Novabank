import SwiftUI

/// SF Pro through Dynamic Type text styles, so everything scales with the reader's setting.
extension Font {
    static let novaBalance = Font.system(.largeTitle, weight: .bold).monospacedDigit()
    static let novaTitle = Font.system(.title2, weight: .bold)
    static let novaHeadline = Font.system(.headline, weight: .semibold)
    static let novaAmount = Font.system(.body, weight: .semibold).monospacedDigit()
    static let novaCaption = Font.system(.footnote)
}
