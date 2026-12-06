import SwiftUI

@main
struct PulseLabWatchApp: App {
    @State private var manager = SkiWorkoutManager()

    var body: some Scene {
        WindowGroup {
            if manager.isRunning {
                SkiLiveSessionView(manager: manager)
            } else if manager.showSummary {
                SkiSummaryView(manager: manager)
            } else {
                SkiStartView(manager: manager)
            }
        }
    }
}
