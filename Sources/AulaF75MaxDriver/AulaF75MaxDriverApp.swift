import AppKit
import SwiftUI

enum AppTheme: String, CaseIterable {
    case system, light, dark

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    var title: String {
        switch self {
        case .system: L10n.text("System default")
        case .light: L10n.text("Light")
        case .dark: L10n.text("Dark")
        }
    }
}

@main
struct AulaF75MaxDriverApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppViewModel()
    @StateObject private var profiles = LightingProfileStore()

    @AppStorage("app.theme") private var theme: AppTheme = .system

    var body: some Scene {
        Window("Aula F75 Max Driver", id: "main") {
            ContentView()
                .background(MainWindowObserver { appDelegate.observeMainWindow($0) })
                .safeAreaInset(edge: .top, spacing: 0) { UpdateBanner() }
                .task {
                    appDelegate.model = model
                    UpdateStore.shared.checkIfDue()
                }
                .onChange(of: scenePhase) { _, phase in if phase == .active { UpdateStore.shared.checkIfDue() } }
                .preferredColorScheme(theme.colorScheme)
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

        MenuBarExtra("Aula F75 Max Driver", systemImage: "keyboard") {
            TrayMenu(model: model, profiles: profiles, openMainWindow: appDelegate.openMainWindow)
        }
    }
}

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppViewModel?
    private weak var mainWindow: NSWindow?

    func observeMainWindow(_ window: NSWindow) {
        guard mainWindow !== window else { return }
        mainWindow = window
        NSApp.setActivationPolicy(.regular)
        NotificationCenter.default.addObserver(self, selector: #selector(mainWindowWillClose),
                                               name: NSWindow.willCloseNotification, object: window)
    }

    func openMainWindow(_ open: OpenWindowAction) {
        NSApp.setActivationPolicy(.regular)
        if let mainWindow {
            if mainWindow.isMiniaturized { mainWindow.deminiaturize(nil) }
            mainWindow.makeKeyAndOrderFront(nil)
        } else {
            open(id: "main")
        }
        NSApp.activate()
    }

    @objc private func mainWindowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === mainWindow else { return }
        NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: window)
        if let model, model.isInputMonitoring { model.toggleInputMonitoring() }
        mainWindow = nil
        Task { @MainActor [weak self] in
            if self?.mainWindow == nil { NSApp.setActivationPolicy(.accessory) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.stopMonitoring()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.isWorking || model.reactiveMode != nil else { return .terminateNow }
        Task {
            while model.isWorking { try? await Task.sleep(for: .milliseconds(100)) }
            await model.stopReactiveLighting()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

private struct MainWindowObserver: NSViewRepresentable {
    var onAttach: @MainActor (NSWindow) -> Void

    func makeNSView(context: Context) -> ObserverView {
        ObserverView(onAttach: onAttach)
    }

    func updateNSView(_ view: ObserverView, context: Context) {
        view.onAttach = onAttach
    }

    final class ObserverView: NSView {
        var onAttach: @MainActor (NSWindow) -> Void

        init(onAttach: @escaping @MainActor (NSWindow) -> Void) {
            self.onAttach = onAttach
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { onAttach(window) }
        }
    }
}
