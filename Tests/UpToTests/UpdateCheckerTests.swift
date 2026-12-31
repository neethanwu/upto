import XCTest
@testable import UpTo

final class UpdateCheckerTests: XCTestCase {
    @MainActor
    func testOnlyNewerReleasesAreMentioned() {
        let updates = UpdateChecker(installed: "0.9.1")
        func newer(_ answer: String) -> String? {
            updates.learn(from: Data(answer.utf8))
            return updates.newer?.version
        }
        XCTAssertEqual(newer(#"{"tag_name":"v0.10.0","html_url":"https://example.com"}"#), "0.10.0")
        XCTAssertEqual(newer(#"{"message":"rate limited"}"#), "0.10.0")
        XCTAssertNil(newer(#"{"tag_name":"v0.9.1"}"#))
        XCTAssertNil(newer(#"{"tag_name":"0.9.0"}"#))
    }
}
