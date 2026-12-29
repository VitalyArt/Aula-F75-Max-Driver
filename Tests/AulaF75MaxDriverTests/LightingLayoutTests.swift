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
            let renderSize = scene.bounds.size
            XCTAssertEqual(full.midX, viewportCenterX(), accuracy: 2)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: 550))
            settle()
            let compact = scene.convert(scene.bounds, to: host)
            XCTAssertEqual(scene.bounds.size, renderSize)
            // The compact card is 96 pt plus 20 pt padding on each side.
            XCTAssertEqual(compact.midY, 68, accuracy: 2)
            XCTAssertEqual(compact.height, 68, accuracy: 2)
            XCTAssertLessThan(compact.height, full.height)
            XCTAssertTrue(host.bounds.contains(compact))
            XCTAssertEqual(compact.midX, viewportCenterX(), accuracy: 2)
            XCTAssertTrue(find(KeyboardScene.self, in: host) === scene)
            scroll.contentView.scroll(to: .zero)
            settle()
            XCTAssertEqual(scene.bounds.height, full.height, accuracy: 1)
        }
    }

    @MainActor
    func testStandardAndScreenPreviewsStayCentered() throws {
        _ = NSApplication.shared
        let model = AppViewModel()
        for screen in [false, true] {
            let root = KeyboardStageView(settings: model.lightingSettings, isScreenPreview: screen)
                .frame(width: 520, height: 220)
                .environmentObject(model)
            let host = NSHostingView(rootView: root)
            host.frame.size = NSSize(width: 520, height: 220)
            host.layoutSubtreeIfNeeded()
            let scene = try XCTUnwrap(find(KeyboardScene.self, in: host))
            let rect = scene.convert(scene.bounds, to: host)
            XCTAssertGreaterThan(rect.height, 0)
            XCTAssertEqual(rect.midX, host.bounds.midX, accuracy: 1)
            XCTAssertEqual(rect.midY, host.bounds.midY, accuracy: 1)
        }
    }

    @MainActor
    private func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let match = view as? T { return match }
        for child in view.subviews {
            if let match = find(type, in: child) { return match }
        }
        return nil
    }
}
