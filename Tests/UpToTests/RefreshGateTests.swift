import XCTest
@testable import UpTo

final class RefreshGateTests: XCTestCase {
    /// Walks every sequence of requests and finishes up to a length, checking the invariants of
    /// `formal/RefreshGate.tla` on the Swift code itself.
    func testEveryShortHistory() {
        for length in 1...12 {
            for history in 0..<(1 << length) {
                var gate = RefreshGate()
                var runs = 0, requested = 0, covers = 0, served = 0
                func finish() {
                    served = covers
                    if gate.finish() { covers = requested } else { runs -= 1 }
                }
                for step in 0..<length {
                    if history >> step & 1 == 1 {
                        requested += 1
                        if gate.request() { runs += 1; covers = requested }
                    } else if runs > 0 {
                        finish()
                    }
                    XCTAssertLessThanOrEqual(runs, 1)
                    XCTAssertEqual(gate.isRunning, runs == 1)
                }
                while runs > 0 { finish() }
                XCTAssertEqual(served, requested, "a request was lost")
            }
        }
    }
}
