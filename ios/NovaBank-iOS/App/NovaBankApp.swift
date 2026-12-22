import BackgroundTasks
import CoreSpotlight
import SwiftUI

@main
struct NovaBankApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var container: AppContainer?
    private static let refreshID = "com.novabank.demo.refresh"

    var body: some Scene {
        WindowGroup {
            Group {
                if let container {
                    RootView().environment(container)
                } else {
                    SplashView()
                }
            }
            .task { if container == nil { container = await AppContainer.make() } }
        }
        .backgroundTask(.appRefresh(Self.refreshID)) {
            await Self.scheduleRefresh()
            await AppContainer.make().refreshInBackground()
        }
    }

    @MainActor
    static func scheduleRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: refreshID)
        request.earliestBeginDate = .now + 4 * 3_600
        try? BGTaskScheduler.shared.submit(request)
    }
}
