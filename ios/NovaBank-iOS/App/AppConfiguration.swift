import Foundation

/// Read from Info.plist, which gets its values from Config/*.xcconfig per build configuration.
struct AppConfiguration: Sendable {
    let apiBaseURL: URL
    /// Debug builds can run against the in-app demo server: launch argument `-demoServer`.
    let usesDemoServer: Bool
    let isUITesting: Bool

    static func current(bundle: Bundle = .main, arguments: [String] = ProcessInfo.processInfo.arguments) -> AppConfiguration {
        guard let text = bundle.object(forInfoDictionaryKey: "NovaBankAPIBaseURL") as? String, let url = URL(string: text), url.host() != nil else {
            preconditionFailure("Set NOVABANK_API_BASE_URL in Config/*.xcconfig")
        }
        #if DEBUG
        let isUITesting = arguments.contains("-uiTesting")
        return AppConfiguration(apiBaseURL: url, usesDemoServer: isUITesting || arguments.contains("-demoServer"), isUITesting: isUITesting)
        #else
        precondition(url.scheme == "https", "Release builds must use HTTPS")
        return AppConfiguration(apiBaseURL: url, usesDemoServer: false, isUITesting: false)
        #endif
    }
}
