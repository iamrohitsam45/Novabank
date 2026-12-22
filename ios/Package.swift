// swift-tools-version: 6.0
import PackageDescription

// The platform-neutral half of the app (domain, data, networking, view models) as a package.
// The Xcode app target compiles the same files. This manifest exists so that
// `swift test` checks the logic in seconds, without a simulator, on macOS or Linux.
let package = Package(
    name: "NovaBankCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    targets: [
        .target(
            name: "NovaBankCore",
            path: "NovaBank-iOS",
            exclude: [
                "DesignSystem", "Resources", "Widgets", "LiveActivities", "NovaBankTests", "NovaBankUITests",
                "Core/Security/KeychainStore.swift", "Core/Security/PBKDF2Hasher.swift", "Core/Security/SecureEnclaveSigner.swift", "Core/Storage/SwiftDataCache.swift", "Core/Networking/NetworkMonitor.swift",
            ],
            sources: ["Domain", "Data", "Core", "App/DeepLink.swift", "Features/AIInsights/ViewModels", "Features/Accounts/ViewModels", "Features/Analytics/ViewModels", "Features/Authentication/ViewModels", "Features/BillPayments/ViewModels", "Features/Cards/ViewModels", "Features/Dashboard/ViewModels", "Features/Notifications/ViewModels", "Features/Profile/ViewModels", "Features/SavingsGoals/ViewModels", "Features/Transactions/ViewModels", "Features/Transfers/ViewModels"]
        ),
        .testTarget(name: "NovaBankCoreTests", dependencies: ["NovaBankCore"], path: "NovaBank-iOS/NovaBankTests/Core"),
    ]
)
