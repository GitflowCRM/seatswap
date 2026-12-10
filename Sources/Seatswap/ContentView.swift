import SwiftUI
import SeatswapCore

enum Section: String, CaseIterable, Identifiable {
    case accounts = "Accounts"
    case copy = "Copy sessions"
    var id: String { rawValue }
    var symbol: String { self == .accounts ? "person.2" : "arrow.left.arrow.right" }
}

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: Section? = .accounts

    var body: some View {
        mainView
            .onAppear {
                if model.demoScreen == "copy" || model.demoScreen == "progress" { selection = .copy }
            }
    }

    var mainView: some View {
        NavigationSplitView {
            List(Section.allCases, selection: $selection) { s in
                Label(s.rawValue, systemImage: s.symbol).tag(s)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190)
        } detail: {
            switch selection ?? .accounts {
            case .accounts: AccountsView()
            case .copy: CopyView()
            }
        }
        .task {
            await model.reloadAll(force: false)
            while !Task.isCancelled {
                await model.refreshProcesses()
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .alert("Seatswap", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(model.message ?? "") }
    }
}
