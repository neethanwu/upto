import XCTest
@testable import UpTo

final class StatusProviderTests: XCTestCase {
    private func feed(_ items: String) throws -> ServiceStatusResult? {
        let xml = "<?xml version=\"1.0\"?><rss version=\"2.0\"><channel><title>SpaceXAI System Status</title>\(items)</channel></rss>"
        return try RSSProvider().parseStatus(from: Data(xml.utf8), url: URL(string: "https://status.x.ai/feed.xml")!)
    }

    private let resolved = "<item><title>[Grok API: Voice] Errors</title><description><![CDATA[<h3>Status: RESOLVED</h3>]]></description><category>disruption</category><category>resolved</category></item>"

    func testResolvedIncidentsAreOperational() throws {
        let status = try XCTUnwrap(feed(resolved))
        XCTAssertEqual(status.overallStatus, .operational)
        XCTAssertEqual(status.serviceName, "SpaceXAI System Status")
    }

    func testOpenIncidentNamesWhatIsAffected() throws {
        let open = "<item><title>[Grok Build: Desktop] Down</title><description>We will post when it is resolved</description><category>outage</category></item>"
        let status = try XCTUnwrap(feed(open + resolved))
        XCTAssertEqual(status.overallStatus, .majorOutage)
        XCTAssertEqual(status.components, [ComponentStatus(name: "Grok Build: Desktop", status: .majorOutage)])
    }

    func testFeedWithoutTagsUsesItsText() throws {
        XCTAssertEqual(try feed("<item><title>API errors</title><description>Resolved - fixed.</description></item>")?.overallStatus, .operational)
        XCTAssertEqual(try feed("<item><title>API errors</title><description>Investigating</description></item>")?.overallStatus, .degraded)
    }

    func testWebPageIsNotAFeed() throws {
        XCTAssertNil(try RSSProvider().parseStatus(from: Data("<html><body>hi</body></html>".utf8), url: URL(string: "https://x.y")!))
    }
}
