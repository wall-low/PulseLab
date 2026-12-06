import SwiftUI
#if os(macOS)
import AppKit
#endif

@main
struct PulseLabApp: App {
    @State private var store = PulseLabStore()

    init() {
        #if os(macOS)
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView(store: store)
                #if os(macOS)
                .frame(minWidth: 960, minHeight: 640)
                #endif
        }
        #if os(macOS)
        .windowStyle(.automatic)
        .defaultSize(width: 1180, height: 760)
        #endif
    }
}
