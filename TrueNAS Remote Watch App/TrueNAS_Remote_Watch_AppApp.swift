import SwiftUI

@main
struct TrueNAS_Remote_Watch_AppApp: App {
    @State private var vm      = WatchViewModel()
    @State private var handler = WatchSessionHandler()

    var body: some Scene {
        WindowGroup {
            WatchContentView()
                .environment(vm)
                .onAppear { handler.activate(for: vm) }
        }
    }
}
