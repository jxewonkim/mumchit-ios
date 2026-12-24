import Foundation
import Observation

enum MarketPolicy {
    static let snapshotLifetime: TimeInterval = 10 * 60
    static let successCooldown: TimeInterval = 5
    static let liveRefreshInterval: TimeInterval = 5

    static func expirationDate(
        fetchedAt: Date,
        nextTransitionAt: String?
    ) -> Date {
        let lifetimeExpiry = fetchedAt.addingTimeInterval(snapshotLifetime)
        guard let transition = MarketServerDate.parse(nextTransitionAt) else {
            return lifetimeExpiry
        }
        return min(lifetimeExpiry, transition)
    }
}

@MainActor
@Observable
final class MarketStore {
    private(set) var response: MarketMonitorResponse?
    private(set) var receivedAt: Date?
    private(set) var expiresAt: Date?
    private(set) var isLoading = false
    private(set) var lastError: MarketServiceError?

    @ObservationIgnored private let service: any MarketServing
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var successCooldownUntil: Date?
    @ObservationIgnored private var serverRetryNotBefore: Date?

    convenience init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 30
        let session = URLSession(configuration: configuration)
        let configuredService: any MarketServing
        do {
            configuredService = try MarketService(bundle: .main, session: session)
        } catch {
            configuredService = UnavailableMarketService()
        }
        self.init(service: configuredService)
    }

    init(
        service: any MarketServing,
        now: @escaping () -> Date = Date.init
    ) {
        self.service = service
        self.now = now
    }

    var snapshot: MarketMonitorResponse? {
        guard hasValidSnapshot(at: now()) else { return nil }
        return response
    }

    var canRefresh: Bool {
        canRefresh(at: now())
    }

    var refreshAvailableAt: Date? {
        latest(successCooldownUntil, serverRetryNotBefore)
    }

    func hasValidSnapshot(at date: Date) -> Bool {
        response != nil && expiresAt.map { date < $0 } == true
    }

    func hasFreshData(at date: Date) -> Bool {
        hasValidSnapshot(at: date)
    }

    func homeStatus(at date: Date) -> String {
        guard hasValidSnapshot(at: date), let response else {
            return lastError == nil ? "시장 상태 보기" : "시장 정보 확인 불가"
        }
        guard let transition = MarketServerDate.parse(response.market.nextTransitionAt) else {
            return response.market.statusLabel
        }
        return "\(response.market.statusLabel) · \(Self.seoulClock.string(from: transition)) 전환"
    }

    func canRefresh(at date: Date) -> Bool {
        guard !isLoading else { return false }
        guard let refreshAvailableAt else { return true }
        return date >= refreshAvailableAt
    }

    func refreshCooldownRemaining(at date: Date) -> TimeInterval {
        guard let refreshAvailableAt else { return 0 }
        return max(refreshAvailableAt.timeIntervalSince(date), 0)
    }

    /// Call on market-screen entry. A valid snapshot causes no request.
    /// Scheduling remains owned by the visible view rather than this global store.
    func loadIfNeeded() async {
        let requestTime = now()
        guard !hasValidSnapshot(at: requestTime), !isLoading else { return }
        guard serverRetryNotBefore.map({ requestTime >= $0 }) ?? true else { return }
        await fetch()
    }

    /// User-initiated refresh. Successful requests enforce at least 5 seconds.
    func refresh() async {
        guard canRefresh(at: now()) else { return }
        await fetch()
    }

    /// Used by the visible market dashboard. It refreshes at most once per live
    /// interval and still respects the success cooldown and server Retry-After.
    func refreshAutomaticallyIfNeeded() async {
        let requestTime = now()
        guard !isLoading else { return }

        guard response != nil else {
            await loadIfNeeded()
            return
        }

        if let receivedAt,
           requestTime.timeIntervalSince(receivedAt) < MarketPolicy.liveRefreshInterval
        {
            return
        }

        guard canRefresh(at: requestTime) else { return }
        await fetch()
    }

    private func fetch() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        do {
            let result = try await service.fetchMarketMonitor()
            let completedAt = now()
            response = result
            receivedAt = completedAt
            expiresAt = MarketPolicy.expirationDate(
                fetchedAt: completedAt,
                nextTransitionAt: result.market.nextTransitionAt
            )
            successCooldownUntil = completedAt.addingTimeInterval(
                MarketPolicy.successCooldown
            )
            if let retryAfterSeconds = result.retryAfterSeconds {
                serverRetryNotBefore = completedAt.addingTimeInterval(
                    TimeInterval(max(retryAfterSeconds, 0))
                )
            } else {
                serverRetryNotBefore = nil
            }
            lastError = nil
        } catch is CancellationError {
            return
        } catch let error as MarketServiceError {
            let failedAt = now()
            if let retryAfter = error.retryAfter {
                serverRetryNotBefore = failedAt.addingTimeInterval(retryAfter)
            }
            lastError = error
        } catch {
            lastError = .transport
        }
    }

    private func latest(_ lhs: Date?, _ rhs: Date?) -> Date? {
        switch (lhs, rhs) {
        case let (lhs?, rhs?): return max(lhs, rhs)
        case let (lhs?, nil): return lhs
        case let (nil, rhs?): return rhs
        case (nil, nil): return nil
        }
    }

    private static let seoulClock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.timeZone = TimeZone(identifier: "Asia/Seoul")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
}

private struct UnavailableMarketService: MarketServing {
    func fetchMarketMonitor() async throws -> MarketMonitorResponse {
        throw MarketServiceError.configuration
    }
}
