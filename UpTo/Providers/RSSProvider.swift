import Foundation

/// Status pages that publish incidents as an RSS feed, xAI's among them.
struct RSSProvider: StatusProvider {
    func parseStatus(from data: Data, url: URL) throws -> ServiceStatusResult? {
        let reader = FeedReader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse(), reader.isFeed else { return nil }

        // xAI tags resolved incidents with a category, so an untagged one is still open. Most
        // other feeds have no such tag and only say it in the text.
        let usesTags = reader.items.contains(where: \.isTaggedResolved)
        var components: [String: HealthStatus] = [:]
        for incident in reader.items where !(usesTags ? incident.isTaggedResolved : incident.saysResolved) {
            components[incident.component] = max(components[incident.component] ?? .operational, incident.status)
        }
        return ServiceStatusResult(
            serviceName: reader.title.isEmpty ? (url.host ?? "Custom") : reader.title,
            overallStatus: components.values.max() ?? .operational,
            components: components.sorted { $0.key < $1.key }.map { ComponentStatus(name: $0.key, status: $0.value) },
            statusPageURL: url.absoluteString
        )
    }
}

private struct FeedItem {
    var title = ""
    var details = ""
    var categories: [String] = []

    var isTaggedResolved: Bool { categories.contains { $0.lowercased() == "resolved" } }

    var saysResolved: Bool {
        details.localizedCaseInsensitiveContains("resolved") || details.localizedCaseInsensitiveContains("completed")
    }

    var status: HealthStatus {
        categories.contains { ["unavailable", "outage"].contains($0.lowercased()) } ? .majorOutage : .degraded
    }

    /// xAI writes "[Grok Build: Desktop] Elevated errors"; the part in brackets is what is affected.
    var component: String {
        if title.hasPrefix("["), let end = title.firstIndex(of: "]") {
            return String(title[title.index(after: title.startIndex)..<end])
        }
        return title
    }
}

private final class FeedReader: NSObject, XMLParserDelegate {
    private(set) var items: [FeedItem] = []
    private(set) var title = ""
    private(set) var isFeed = false

    private var item: FeedItem?
    private var text = ""

    func parser(
        _ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
        qualifiedName: String?, attributes: [String: String] = [:]
    ) {
        text = ""
        if element == "rss" { isFeed = true }
        if element == "item" { item = FeedItem() }
    }

    // Text can arrive in several pieces, so it is only used once the element ends.
    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    func parser(_ parser: XMLParser, foundCDATA data: Data) { text += String(decoding: data, as: UTF8.self) }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = ""
        switch element {
        case "title" where item == nil: if title.isEmpty { title = value }
        case "title": item?.title = value
        case "description": item?.details = value
        case "category": item?.categories.append(value)
        case "item":
            if let item { items.append(item) }
            item = nil
        default: break
        }
    }
}
