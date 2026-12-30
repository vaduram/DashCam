import DashCamCore
import SwiftUI

@main
struct DashCamApp: App {
    @State private var model = AppModel(arguments: ProcessInfo.processInfo.arguments)
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .tint(Theme.accent)
                .toggleStyle(SwitchStyle())
        }
        .onChange(of: scenePhase) { _, phase in
            model.log.add(.app, "the app is \(phase)")
            if phase == .background {
                model.leaveCameraInBackground()
            }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.tab) {
            CameraScreen()
                .tabItem { Label("Camera", systemImage: "video") }
                .tag(AppModel.Tab.camera)
            DownloadsScreen()
                .tabItem { Label("Downloaded", systemImage: "arrow.down.circle") }
                .tag(AppModel.Tab.downloads)
        }
        .alert(
            "Camera",
            isPresented: Binding(get: { self.model.message != nil }, set: { if !$0 { self.model.message = nil } }),
            presenting: model.message
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { text in
            Text(verbatim: text)
        }
    }
}
