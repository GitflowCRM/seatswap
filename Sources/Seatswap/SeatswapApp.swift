import SwiftUI

@main
struct SeatswapApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup("Seatswap") {
            ContentView()
                .environment(model)
                .frame(minWidth: model.demoRoot == nil ? 820 : 1200, maxWidth: model.demoRoot == nil ? .infinity : 1200,
                       minHeight: model.demoRoot == nil ? 520 : 780, maxHeight: model.demoRoot == nil ? .infinity : 780)
        }
        .windowResizability(model.demoRoot == nil ? .automatic : .contentSize)
    }
}
