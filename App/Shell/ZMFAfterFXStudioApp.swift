import SwiftUI

@main struct ZMFAfterFXStudioApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            HomeView()
                .environment(model)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .onOpenURL { model.openExternal($0) }
                .onChange(of: phase) { _, p in if p == .active { model.queue.continueInterrupted() } }
                #if DEBUG
                .task { await SampleMedia.seedIfRequested(model) }
                #endif
        }
    }
}
