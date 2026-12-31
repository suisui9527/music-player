import SwiftUI

@main
struct FoliaPlayerApp: App {
    @StateObject private var store: SourceStore
    @StateObject private var player: Player

    init() {
        let store = SourceStore()
        let player = Player()
        player.store = store
        MockSeed.applyIfNeeded(store: store, player: player)
        _store = StateObject(wrappedValue: store)
        _player = StateObject(wrappedValue: player)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(player)
                .onAppear { player.store = store }
        }
    }
}
