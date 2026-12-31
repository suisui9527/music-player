import SwiftUI

@main
struct FoliaPlayerApp: App {
    @StateObject private var store = SourceStore()
    @StateObject private var player = Player()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(player)
                .onAppear { player.store = store }
        }
    }
}
