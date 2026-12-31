import Foundation
import Observation
import UserNotifications

@MainActor
@Observable
final class StatusMonitor {
    private(set) var services: [MonitoredService] = []
    private(set) var lastRefreshTime: Date?

    /// The worst status of any service, shown in the menu bar.
    var overallStatus: HealthStatus { services.map(\.overallStatus).max() ?? .unknown }

    /// After this many failed checks in a row the last known status is too old to show.
    static let failuresBeforeUnknown = 3

    @ObservationIgnored private var poller: Poller?
    @ObservationIgnored private var failures: [UUID: Int] = [:]
    @ObservationIgnored private var notificationsAvailable = false

    /// `URLSession.shared` keeps every response in a cache. These are only read once.
    @ObservationIgnored private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 10
        configuration.httpAdditionalHeaders = ["User-Agent": "upto/1.0 (macOS)"]
        return URLSession(configuration: configuration)
    }()

    init() {
        loadServices()
        requestNotificationPermission()
        poller = Poller(visible: 60, hidden: 60) { [weak self] in await self?.checkAll() }
        poller?.refresh()
    }

    func setVisible(_ visible: Bool) { poller?.isVisible = visible }
    func refresh() { poller?.refresh() }

    // MARK: - Checking

    private func checkAll() async {
        let session = session
        await withTaskGroup(of: (UUID, ServiceStatusResult?).self) { group in
            for service in services {
                group.addTask { (service.id, await Self.fetchStatus(for: service, session: session)) }
            }
            for await (id, result) in group { apply(result, to: id) }
        }
        saveServices()
    }

    private func apply(_ result: ServiceStatusResult?, to id: UUID) {
        guard let index = services.firstIndex(where: { $0.id == id }) else { return }
        var service = services[index]
        let oldStatus = service.overallStatus

        if let result {
            failures[id] = 0
            service.overallStatus = result.overallStatus
            service.components = result.components
            service.lastChecked = Date()
            lastRefreshTime = service.lastChecked
        } else {
            failures[id, default: 0] += 1
            if failures[id]! >= Self.failuresBeforeUnknown { service.overallStatus = .unknown }
        }
        if service != services[index] { services[index] = service }

        // Losing or regaining the network is not news about the service.
        let newStatus = service.overallStatus
        if oldStatus != newStatus, oldStatus != .unknown, newStatus != .unknown {
            sendNotification(serviceName: service.name, status: newStatus)
        }
    }

    nonisolated private static func fetchStatus(
        for service: MonitoredService, session: URLSession
    ) async -> ServiceStatusResult? {
        guard let url = URL(string: service.dataURL),
              let (data, response) = try? await session.data(from: url),
              let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode)
        else { return nil }

        let provider: StatusProvider? = switch service.providerType {
        case .atlassian: AtlassianProvider()
        case .xaiRSS: RSSProvider()
        case .googleCloud: GoogleCloudProvider()
        case .htmlFallback: nil
        }
        return try? provider?.parseStatus(from: data, url: url)
    }

    // MARK: - Services

    func addService(_ service: MonitoredService) {
        services.append(service)
        saveServices()
        refresh()
    }

    func removeService(id: UUID) {
        services.removeAll { $0.id == id }
        failures[id] = nil
        saveServices()
    }

    // MARK: - Notifications

    private func requestNotificationPermission() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        Task {
            notificationsAvailable =
                (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])) ?? false
        }
    }

    private func sendNotification(serviceName: String, status: HealthStatus) {
        guard notificationsAvailable else { return }
        let content = UNMutableNotificationContent()
        content.title = serviceName
        content.body = status == .operational ? "Back to operational" : status.label
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        )
    }

    // MARK: - Persistence

    private static let storageKey = "monitoredServices"

    private func saveServices() {
        if let data = try? JSONEncoder().encode(services) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }

    private func loadServices() {
        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           let saved = try? JSONDecoder().decode([MonitoredService].self, from: data), !saved.isEmpty {
            services = saved
        } else {
            services = Self.defaultServices
            saveServices()
        }
    }

    static let defaultServices: [MonitoredService] = [
        MonitoredService(
            name: "Claude",
            url: "https://status.claude.com",
            dataURL: "https://status.claude.com/api/v2/summary.json",
            providerType: .atlassian,
            statusPageURL: "https://status.claude.com"
        ),
        MonitoredService(
            name: "OpenAI",
            url: "https://status.openai.com",
            dataURL: "https://status.openai.com/api/v2/summary.json",
            providerType: .atlassian,
            statusPageURL: "https://status.openai.com"
        ),
        MonitoredService(
            name: "xAI",
            url: "https://status.x.ai",
            dataURL: "https://status.x.ai/feed.xml",
            providerType: .xaiRSS,
            statusPageURL: "https://status.x.ai"
        ),
        MonitoredService(
            name: "Gemini",
            url: "https://status.cloud.google.com",
            dataURL: "https://status.cloud.google.com/incidents.json",
            providerType: .googleCloud,
            statusPageURL: "https://status.cloud.google.com"
        ),
    ]
}
