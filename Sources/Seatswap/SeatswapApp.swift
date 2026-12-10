import SwiftUI

@main
struct SeatswapApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup("Seatswap") {
            ContentView()
                .environment(model)
                .frame(minWidth: 820, minHeight: 520)
        }
    }
}
