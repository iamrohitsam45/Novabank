import SwiftUI
import UIKit

/// Brand colours with light and dark values. Text colours meet WCAG AA (4.5:1) on their surfaces.
enum Palette {
    static let navy = Color(red: 0.043, green: 0.106, blue: 0.231)
    static let navyLight = Color(red: 0.090, green: 0.196, blue: 0.404)
    static let blue = dynamic(light: 0x2457F5, dark: 0x7FA0FF)
    /// Button fill: white text stays readable on it in both modes.
    static let action = dynamic(light: 0x2457F5, dark: 0x3565F6)
    static let emerald = dynamic(light: 0x0B7A55, dark: 0x3DDC97)
    static let warning = dynamic(light: 0x9A5B00, dark: 0xFFC05C)
    static let danger = dynamic(light: 0xC02532, dark: 0xFF8088)
    static let background = dynamic(light: 0xF3F5FA, dark: 0x070D1C)
    static let surface = dynamic(light: 0xFFFFFF, dark: 0x111A30)
    static let field = dynamic(light: 0xE9EDF6, dark: 0x1B2745)
    static let secondaryText = dynamic(light: 0x55607A, dark: 0xA7B2CC)
    static let hero = LinearGradient(colors: [navyLight, navy], startPoint: .topLeading, endPoint: .bottomTrailing)

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? uiColor(dark) : uiColor(light) })
    }
    private static func uiColor(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
