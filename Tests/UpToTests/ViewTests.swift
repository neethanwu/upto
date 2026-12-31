import SwiftUI
import XCTest
@testable import UpTo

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
