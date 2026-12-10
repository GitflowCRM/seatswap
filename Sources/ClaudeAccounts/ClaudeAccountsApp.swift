import SwiftUI

@main
struct ClaudeAccountsApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup("Claude Accounts") {
            ContentView()
                .environment(model)
                .frame(minWidth: 820, minHeight: 520)
        }
    }
}
