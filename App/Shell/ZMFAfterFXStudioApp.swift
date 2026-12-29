import SwiftUI

@main struct ZMFAfterFXStudioApp: App {
    @State private var model = AppModel()
    var body: some Scene {
        WindowGroup {
            HomeView()
                .environment(model)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .onOpenURL { model.openExternal($0) }
                #if DEBUG
                .task { await SampleMedia.seedIfRequested(model) }
                #endif
        }
    }
}
