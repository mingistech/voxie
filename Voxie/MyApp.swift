import SwiftUI

@main struct VoxieApp: App {
    var body: some Scene {
        WindowGroup("Voxie", id: "voice") {
            ContentView()
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}
