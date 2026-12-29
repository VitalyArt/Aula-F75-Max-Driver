import SwiftUI
import XCTest
@testable import AulaF75MaxDriver

final class LightingLayoutTests: XCTestCase {
    @MainActor
    func testEffectsStageStaysCenteredAndKeepsScene() throws {
        _ = NSApplication.shared
        let model = AppViewModel()
        let profiles = LightingProfileStore()
        let root = LightingView(section: .constant(.effects))
            .environmentObject(model)
            .environmentObject(profiles)
        let host = NSHostingView(rootView: root)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 500),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        func settle() {
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            host.layoutSubtreeIfNeeded()
        }
        func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
            if let match = view as? T { return match }
            for child in view.subviews {
                if let match = find(type, in: child) { return match }
            }
            return nil
        }
        settle()
        let scroll = try XCTUnwrap(find(NSScrollView.self, in: host))
        // A non-overlay scrollbar takes space away from the keyboard preview.
        func viewportCenterX() -> CGFloat {
            let viewport = scroll.contentView
            return viewport.convert(viewport.bounds, to: host).midX
        }
        let scene = try XCTUnwrap(find(KeyboardScene.self, in: host))
        for width: CGFloat in [600, 1200, 1600] {
            window.setContentSize(NSSize(width: width, height: 500))
            settle()
            let full = scene.convert(scene.bounds, to: host)
            XCTAssertEqual(full.midX, viewportCenterX(), accuracy: 2)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: 550))
            settle()
            let compact = scene.convert(scene.bounds, to: host)
            XCTAssertLessThan(compact.height, full.height)
            XCTAssertTrue(host.bounds.contains(compact))
            XCTAssertEqual(compact.midX, viewportCenterX(), accuracy: 2)
            XCTAssertTrue(find(KeyboardScene.self, in: host) === scene)
            scroll.contentView.scroll(to: .zero)
            settle()
            XCTAssertEqual(scene.bounds.height, full.height, accuracy: 1)
        }
    }
}
