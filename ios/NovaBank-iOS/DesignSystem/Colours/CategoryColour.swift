import SwiftUI

extension TransactionCategory {
    var colour: Color {
        switch self {
        case .shopping: .indigo
        case .food: .orange
        case .travel: .teal
        case .bills: Palette.blue
        case .entertainment: .pink
        case .healthcare: .red
        case .salary: Palette.emerald
        case .transfers: .cyan
        case .others: .gray
        }
    }
}
