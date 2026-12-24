import Foundation

protocol MarketServing: Sendable {
    func fetchMarketMonitor() async throws -> MarketMonitorResponse
}

enum MarketServiceConfigurationError: Error, Equatable, Sendable {
    case missingBaseURL
    case invalidBaseURL
}

enum MarketServiceError: Error, Equatable, Sendable {
    case configuration
    case invalidHTTPResponse
    case rejectedSuccessEnvelope
    case decoding
    case transport
    case http(statusCode: Int, problem: MarketAPIProblem?, retryAfter: TimeInterval?)

    var retryAfter: TimeInterval? {
        guard case let .http(_, _, retryAfter) = self else { return nil }
        return retryAfter
    }
}

struct MarketService: MarketServing {
    static let baseURLInfoPlistKey = "MarketAPIBaseURL"

    private let baseURL: URL
    private let session: URLSession
    private let decoder: JSONDecoder

    init(bundle: Bundle = .main, session: URLSession = .shared) throws {
        guard let value = bundle.object(
            forInfoDictionaryKey: Self.baseURLInfoPlistKey
        ) as? String else {
            throw MarketServiceConfigurationError.missingBaseURL
        }
        guard let baseURL = Self.validBaseURL(from: value) else {
            throw MarketServiceConfigurationError.invalidBaseURL
        }
        self.init(baseURL: baseURL, session: session)
    }

    init(baseURL: URL, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
        self.decoder = JSONDecoder()
    }

    func fetchMarketMonitor() async throws -> MarketMonitorResponse {
        let endpoint = baseURL
            .appendingPathComponent("api", isDirectory: true)
            .appendingPathComponent("market-monitor", isDirectory: false)
        var request = URLRequest(
            url: endpoint,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: 30
        )
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw MarketServiceError.transport
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw MarketServiceError.invalidHTTPResponse
        }

        let retryAfter = Self.retryDelay(
            from: httpResponse.value(forHTTPHeaderField: "Retry-After"),
            now: Date()
        )

        guard (200..<300).contains(httpResponse.statusCode) else {
            let problem = try? decoder.decode(MarketErrorEnvelope.self, from: data).error
            throw MarketServiceError.http(
                statusCode: httpResponse.statusCode,
                problem: problem,
                retryAfter: retryAfter
            )
        }

        let payload: MarketMonitorResponse
        do {
            payload = try decoder.decode(MarketMonitorResponse.self, from: data)
        } catch {
            throw MarketServiceError.decoding
        }
        guard payload.ok else {
            throw MarketServiceError.rejectedSuccessEnvelope
        }
        return payload
    }

    static func retryDelay(from value: String?, now: Date) -> TimeInterval? {
        guard let value else { return nil }
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return nil }

        if let seconds = TimeInterval(normalized), seconds.isFinite {
            return max(seconds, 0)
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss z"
        guard let retryDate = formatter.date(from: normalized) else { return nil }
        return max(retryDate.timeIntervalSince(now), 0)
    }

    private static func validBaseURL(from value: String) -> URL? {
        guard
            let url = URL(string: value),
            let scheme = url.scheme?.lowercased(),
            scheme == "http" || scheme == "https",
            url.host != nil,
            url.user == nil,
            url.password == nil,
            url.query == nil,
            url.fragment == nil
        else {
            return nil
        }
        return url
    }
}
