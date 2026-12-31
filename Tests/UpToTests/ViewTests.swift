import SwiftUI
import XCTest
@testable import UpTo

final class AgentLogoTests: XCTestCase {
    @MainActor
    func testEveryLogoDraws() throws {
        for agent in AgentKind.allCases {
            let renderer = ImageRenderer(content: AgentLogo(agent: agent).frame(width: 18, height: 18))
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.cgImage, agent.name)
            let bitmap = NSBitmapImageRep(cgImage: image)
            var opaque = 0
            for x in 0..<bitmap.pixelsWide {
                for y in 0..<bitmap.pixelsHigh where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 { opaque += 1 }
            }
            XCTAssertGreaterThan(opaque, 100, agent.name)
        }
    }
}

final class PopoverPanelTests: XCTestCase {
    @Observable final class Content { var height: CGFloat = 100 }

    private struct Popover: View {
        let content: Content
        var body: some View { Color.clear.frame(width: 320, height: content.height) }
    }

    @MainActor
    func testFollowsItsContentAndKeepsItsTop() {
        let content = Content()
        let panel = PopoverPanel(content: Popover(content: content), below: NSRect(x: 500, y: 700, width: 24, height: 24), on: nil)
        XCTAssertEqual(panel.popoverFrame.height, 100)
        let top = panel.popoverFrame.maxY, window = panel.frame
        for height in [300.0, 80.0] {
            content.height = height
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            XCTAssertEqual(panel.popoverFrame.height, height)
            XCTAssertEqual(panel.popoverFrame.maxY, top)
            XCTAssertEqual(panel.frame, window)
        }
    }

    @MainActor
    func testIsGoneAfterClosing() {
        weak var panel: PopoverPanel?
        autoreleasepool {
            let opened = PopoverPanel(content: Color.clear.frame(height: 50), below: .zero, on: nil)
            panel = opened
            opened.dismiss()
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        }
        XCTAssertNil(panel)
    }
}
