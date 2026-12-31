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

final class MotionTests: XCTestCase {
    @Observable final class Model { var isOpen = false; var selection = 0 }

    private struct Page: View {
        @Bindable var model: Model
        var body: some View {
            VStack(spacing: 0) {
                Color.red.frame(height: 50)
                Reveal(isOpen: model.isOpen) { Color.blue.frame(height: 200) }
                Switcher(selection: $model.selection) { Color.green.frame(height: $0 == 0 ? 100 : 240) }
            }
            .frame(width: 200)
        }
    }

    /// The popover's height at every frame after a change.
    @MainActor
    private func heights(_ panel: PopoverPanel, after change: () -> Void) -> [CGFloat] {
        var heights = [panel.popoverHeight]
        change()
        let end = Date().addingTimeInterval(1)
        while Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
            if panel.popoverHeight != heights.last { heights.append(panel.popoverHeight) }
        }
        return heights
    }

    @MainActor
    func testThePopoverMovesInSmallStepsAndNeverBack() throws {
        try XCTSkipIf(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        let model = Model()
        let panel = PopoverPanel(content: Page(model: model), below: NSRect(x: 500, y: 900, width: 24, height: 24), on: nil)
        panel.alphaValue = 0.01
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil) }
        XCTAssertEqual(panel.popoverHeight, 150)

        let opening = heights(panel) { withAnimation(Timing.resize) { model.isOpen = true } }
        let switching = heights(panel) { model.selection = 1 }
        let closing = heights(panel) { withAnimation(Timing.resize) { model.isOpen = false } }
        let back = heights(panel) { model.selection = 0 }
        XCTAssertEqual([opening, switching, closing, back].map(\.last), [350, 490, 290, 150])
        for (steps, isGrowing) in [(opening, true), (switching, true), (closing, false), (back, false)] {
            XCTAssertGreaterThan(steps.count, 4)
            XCTAssertEqual(steps, isGrowing ? steps.sorted() : steps.sorted(by: >))
        }
    }
}
