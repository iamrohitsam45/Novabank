import Foundation
import Observation

/// Display choices only. Nothing here is secret, so UserDefaults is the right place.
@MainActor
@Observable
final class AppPreferences {
    private let defaults: UserDefaults

    var hasSeenOnboarding: Bool { didSet { defaults.set(hasSeenOnboarding, forKey: "hasSeenOnboarding") } }
    var hideBalances: Bool { didSet { defaults.set(hideBalances, forKey: "hideBalances") } }
    var showAmountsInWidgets: Bool { didSet { defaults.set(showAmountsInWidgets, forKey: "showAmountsInWidgets") } }
    var theme: UserProfile.Theme { didSet { defaults.set(theme.rawValue, forKey: "theme") } }
    var language: UserProfile.Language { didSet { defaults.set(language.rawValue, forKey: "language") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        hasSeenOnboarding = defaults.bool(forKey: "hasSeenOnboarding")
        hideBalances = defaults.bool(forKey: "hideBalances")
        showAmountsInWidgets = defaults.bool(forKey: "showAmountsInWidgets")
        theme = defaults.string(forKey: "theme").flatMap(UserProfile.Theme.init) ?? .system
        language = defaults.string(forKey: "language").flatMap(UserProfile.Language.init) ?? .english
    }

    func apply(_ profile: UserProfile) {
        hideBalances = profile.hideBalances
        theme = profile.theme
        language = profile.language
    }

    /// The next person on this device starts with private defaults.
    func resetPersonalChoices() {
        hideBalances = false
        showAmountsInWidgets = false
    }
}
