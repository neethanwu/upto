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

final class PopoverWindowTests: XCTestCase {
    @Observable final class Content { var height: CGFloat = 100 }

    private struct Popover: View {
        let content: Content
        var body: some View {
            Color.clear
                .frame(width: 320, height: content.height)
                .background { PopoverBackground { _ in } }
        }
    }

    /// Menu bar windows keep the height they were opened with unless told otherwise.
    @MainActor
    func testWindowFollowsItsContentAndKeepsItsTop() {
        let content = Content()
        let host = NSHostingView(rootView: Popover(content: content))
        host.sizingOptions = []
        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 300, width: 320, height: 100), styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = host
        for height in [300.0, 80.0] {
            content.height = height
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            XCTAssertEqual(window.frame.height, height)
            XCTAssertEqual(window.frame.maxY, 400)
        }
    }
}
