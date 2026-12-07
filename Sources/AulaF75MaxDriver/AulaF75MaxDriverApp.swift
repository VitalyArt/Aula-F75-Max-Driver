import AppKit
import SwiftUI

@main
struct AulaF75MaxDriverApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppViewModel()
    @StateObject private var profiles = LightingProfileStore()

    var body: some Scene {
        WindowGroup(id: "main") {
            ContentView()
                .safeAreaInset(edge: .top, spacing: 0) { UpdateBanner() }
                .task {
                    appDelegate.model = model
                    UpdateStore.shared.checkIfDue()
                }
                .onChange(of: scenePhase) { _, phase in if phase == .active { UpdateStore.shared.checkIfDue() } }
                .environmentObject(model)
                .environmentObject(profiles)
        }
        // The title bar is hidden so the sidebar runs under the window
        // buttons; each page draws its own large title instead.
        .commands {
            CommandGroup(after: .appInfo) {
                Button(L10n.text("Check for Updates…")) { UpdateStore.shared.check() }
                if model.reactiveMode != nil {
                    Button(L10n.text("Stop Reactive Lighting")) { Task { await model.stopReactiveLighting() } }
                }
            }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1040, height: 700)
        .windowResizability(.contentMinSize)
    }
}

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppViewModel?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.reactiveMode != nil else { return .terminateNow }
        Task {
            await model.stopReactiveLighting()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
