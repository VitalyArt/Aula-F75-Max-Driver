import SwiftUI
import XCTest
@testable import AulaF75MaxDriver

@MainActor
final class IndustrialSnapshotTests: XCTestCase {
    func testPages() async throws {
        guard let path = ProcessInfo.processInfo.environment["AULA_SNAPSHOT_DIR"] else {
            throw XCTSkip("Set AULA_SNAPSHOT_DIR to render the desktop pages")
        }
        _ = NSApplication.shared
        let model = AppViewModel()
        let profiles = LightingProfileStore(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let initialLanguage = model.selectedLanguageCode
        defer { _ = L10n.configure(languageCode: initialLanguage) }
        for (width, height, language) in [(1040, 700, "ru"), (820, 560, "pt")] {
            model.selectedLanguageCode = L10n.configure(languageCode: language)
            for page in SidebarPage.allCases {
                let view = NSHostingView(rootView: ContentView(initialPage: page)
                    .environmentObject(model).environmentObject(profiles))
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                                      styleMask: [.borderless], backing: .buffered, defer: false)
                window.contentView = view
                window.appearance = NSAppearance(named: .darkAqua)
                window.display()
                try await Task.sleep(for: .milliseconds(350))
                view.layoutSubtreeIfNeeded()
                let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                try png.write(to: URL(fileURLWithPath: path).appendingPathComponent("\(page.rawValue)-\(language).png"))
                window.contentView = nil
            }
        }
    }
}
