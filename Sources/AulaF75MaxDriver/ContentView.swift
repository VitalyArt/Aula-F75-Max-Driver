import AppKit
import AulaCore
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppViewModel
    @State private var selection: SidebarPage? = .home
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var lightingSection = LightingView.Section.effects
    @State private var layer = KeymapLayer.base
    @State private var keyID = "Q"

    private let sidebarWidth: CGFloat = 62
    @State private var tilt = 1.0

    init(initialPage: SidebarPage = .home) {
        _selection = State(initialValue: initialPage)
        _tilt = State(initialValue: initialPage == .home || initialPage == .lighting ? 1 : 0)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: sidebarWidth)
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AulaPalette.canvas)
        }
        .frame(minWidth: 820, minHeight: 560)
        .foregroundStyle(AulaPalette.ink)
        .environment(\.keyboardTilt, tilt)
        .onChange(of: selection) { _, page in
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.38)) {
                tilt = page == .home || page == .lighting ? 1 : 0
            }
        }
        .groupBoxStyle(CardGroupBoxStyle())
        .preferredColorScheme(.dark)
        .tint(AulaPalette.accent)
        .environment(\.defaultMinListRowHeight, 36)
        .background { pageShortcuts }
        .onChange(of: selection) { _, _ in model.operationResult = nil }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            // Room for the window's close/minimise/zoom buttons.
            Color.clear.frame(height: 40)

            ScrollView {
                VStack(spacing: 4) {
                    ForEach(SidebarPage.mainPages + [.settings] + SidebarPage.helpPages) { page in
                        Button { selection = page } label: {
                            Image(systemName: page.systemImage)
                                .font(.system(size: 17))
                                .frame(width: sidebarWidth, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(currentPage == page ? AulaPalette.accent : AulaPalette.ink)
                        .overlay(alignment: .leading) {
                            if currentPage == page { AulaPalette.accent.frame(width: 3, height: 32) }
                        }
                        .accessibilityLabel(page.title)
                        .accessibilityAddTraits(currentPage == page ? .isSelected : [])
                        .help("\(page.title)  ⌘\((SidebarPage.allCases.firstIndex(of: page) ?? 0) + 1)")
                    }
                }
            }
        }
        .background(AulaPalette.panel.ignoresSafeArea())
    }

    /// Invisible buttons that give each page a numbered shortcut.
    private var pageShortcuts: some View {
        ZStack {
            ForEach(Array(SidebarPage.allCases.enumerated()), id: \.element) { index, page in
                Button("") { selection = page }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
            }
        }
        .opacity(0)
        .accessibilityHidden(true)
    }

    // MARK: - Detail

    private var currentPage: SidebarPage {
        selection ?? .home
    }

    private var detail: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Text(currentPage == .home ? "A  U  L  A" : "A  U  L  A    /    F75 Max")
                    .font(.headline)
                Spacer()
                if let mode = model.reactiveMode {
                    Text(mode.title)
                    Button(L10n.text("Stop")) { Task { await model.stopReactiveLighting() } }
                }
                Label(model.connectionSummary, systemImage: "keyboard")
                Divider().frame(height: 16)
                Text(model.displayedBatteryText).monospacedDigit()
            }
            .padding(.horizontal, 28)
            .padding(.top, 12)
            if currentPage != .home {
                Text(currentPage.title)
                    .font(.system(size: 36, weight: .bold))
                    .padding(.horizontal, 28)
                    .padding(.top, 8)
                    .accessibilityAddTraits(.isHeader)
            }

            page(for: currentPage)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // A new id per page and language gives each page switch a fresh
        // view, which the transition fades in.
        .id("\(model.selectedLanguageCode)-\(currentPage.rawValue)")
        .transition(.opacity)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: selection)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if model.isWorking || model.operationResult != nil {
                StatusBar(selection: $selection)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 6)
            }
        }
    }

    @ViewBuilder
    private func page(for page: SidebarPage) -> some View {
        switch page {
        case .home: HomeView(selection: $selection)
        case .lighting: LightingView(section: $lightingSection)
        case .screen: ScreenView()
        case .performance: PerformanceView()
        case .settings: SettingsView()
        case .diagnostics: DiagnosticsView()
        case .activityLog: ActivityLogView()
        case .guide: KeyboardGuideView()
        case .keymap: KeymapView(layer: $layer, keyID: $keyID)
        }
    }
}
