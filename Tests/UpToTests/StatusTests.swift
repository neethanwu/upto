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

final class ConditionalRequestTests: XCTestCase {
    /// Answers with the feed once, and with "not modified" to anyone who has it already.
    private final class Server: URLProtocol {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            let isKnown = request.value(forHTTPHeaderField: "If-None-Match") == "\"v1\""
            let body = "<rss><channel><title>S</title><item><title>Down</title><category>outage</category></item></channel></rss>"
            let response = HTTPURLResponse(
                url: request.url!, statusCode: isKnown ? 304 : 200, httpVersion: nil, headerFields: ["ETag": "\"v1\""]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if !isKnown { client?.urlProtocol(self, didLoad: Data(body.utf8)) }
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    func testUnchangedFeedKeepsTheLastAnswer() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Server.self]
        let session = URLSession(configuration: configuration)
        let service = MonitoredService(
            name: "S", url: "https://s.test", dataURL: "https://s.test/feed.xml", providerType: .xaiRSS, statusPageURL: "https://s.test"
        )
        let first = await StatusMonitor.fetchStatus(for: service, last: nil, session: session)
        let second = await StatusMonitor.fetchStatus(for: service, last: first, session: session)
        XCTAssertEqual(first?.result.overallStatus, .majorOutage)
        XCTAssertEqual(first?.entityTag, "\"v1\"")
        XCTAssertEqual(second?.result.overallStatus, .majorOutage)
    }
}
