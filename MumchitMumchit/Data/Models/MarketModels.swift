import Foundation

struct MarketMonitorResponse: Decodable, Equatable, Sendable {
    let ok: Bool
    let source: String
    let fetchedAt: String
    let asOf: String
    let market: MarketSummary
    let indices: [MarketIndex]
    let benchmarks: [MarketBenchmark]?
    let exchangeRate: MarketExchangeRate?
    let globalAssets: [MarketGlobalAsset]?
    let investorFlows: [MarketInvestorFlow]?
    let rankings: MarketRankings?
    var economicCalendar: MarketEconomicCalendar? = nil
    var usSession: MarketUSSession? = nil
    var bondYields: [MarketBondYield]? = nil
    let partial: Bool
    let stale: Bool
    let staleAgeSeconds: Double?
    let warning: String?
    let warnings: [String]?
    let retryAfterSeconds: Int?

    var resolvedBenchmarks: [MarketBenchmark] { benchmarks ?? [] }
    var resolvedGlobalAssets: [MarketGlobalAsset] { globalAssets ?? [] }
    var resolvedInvestorFlows: [MarketInvestorFlow] { investorFlows ?? [] }
}

struct MarketSummary: Decodable, Equatable, Sendable {
    let date: String
    let status: String
    let statusLabel: String
    let isTrading: Bool
    let session: String?
    let sessionStart: String?
    let sessionEnd: String?
    let nextTransitionAt: String?

    var tradingStatus: MarketTradingStatus {
        MarketTradingStatus(rawServerValue: status)
    }
}

enum MarketTradingStatus: Equatable, Sendable {
    case preMarket
    case regularMarket
    case afterMarket
    case beforeOpen
    case sessionBreak
    case closed
    case unknown(String)

    init(rawServerValue: String) {
        switch rawServerValue {
        case "pre_market": self = .preMarket
        case "regular_market": self = .regularMarket
        case "after_market": self = .afterMarket
        case "before_open": self = .beforeOpen
        case "session_break": self = .sessionBreak
        case "closed": self = .closed
        default: self = .unknown(rawServerValue)
        }
    }
}

struct MarketIndex: Decodable, Equatable, Identifiable, Sendable {
    var id: String { symbol }

    let symbol: String
    let name: String
    let lastPrice: String?
    let timestamp: String?
    let available: Bool

    /// Toss `lastPrice` is a decimal string, not a JSON number.
    var decimalPrice: Decimal? {
        guard available else { return nil }
        return MarketDecimal.value(lastPrice, mustBePositive: true)
    }
}

struct MarketBenchmark: Decodable, Equatable, Identifiable, Sendable {
    var id: String { symbol }

    let symbol: String
    let name: String
    let lastPrice: String?
    let timestamp: String?
    let available: Bool
    let openPrice: String?
    let highPrice: String?
    let lowPrice: String?
    let previousClose: String?
    let change: String?
    let changeRate: String?
    let sparkline: [String]
    let rangeContext: MarketRangeContext?

    private enum CodingKeys: String, CodingKey {
        case symbol
        case name
        case lastPrice
        case timestamp
        case available
        case openPrice
        case highPrice
        case lowPrice
        case previousClose
        case change
        case changeRate
        case sparkline
        case rangeContext
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        symbol = try container.decode(String.self, forKey: .symbol)
        name = try container.decode(String.self, forKey: .name)
        lastPrice = try container.decodeIfPresent(String.self, forKey: .lastPrice)
        timestamp = try container.decodeIfPresent(String.self, forKey: .timestamp)
        available = try container.decode(Bool.self, forKey: .available)
        openPrice = try container.decodeIfPresent(String.self, forKey: .openPrice)
        highPrice = try container.decodeIfPresent(String.self, forKey: .highPrice)
        lowPrice = try container.decodeIfPresent(String.self, forKey: .lowPrice)
        previousClose = try container.decodeIfPresent(String.self, forKey: .previousClose)
        change = try container.decodeIfPresent(String.self, forKey: .change)
        changeRate = try container.decodeIfPresent(String.self, forKey: .changeRate)
        sparkline = try container.decodeIfPresent([String].self, forKey: .sparkline) ?? []
        rangeContext = try container.decodeIfPresent(MarketRangeContext.self, forKey: .rangeContext)
    }

    var decimalPrice: Decimal? {
        guard available else { return nil }
        return MarketDecimal.value(lastPrice, mustBePositive: true)
    }

    var decimalOpen: Decimal? {
        guard available else { return nil }
        return MarketDecimal.value(openPrice, mustBePositive: true)
    }
    var decimalHigh: Decimal? {
        guard available else { return nil }
        return MarketDecimal.value(highPrice, mustBePositive: true)
    }
    var decimalLow: Decimal? {
        guard available else { return nil }
        return MarketDecimal.value(lowPrice, mustBePositive: true)
    }
    var decimalChange: Decimal? {
        guard available else { return nil }
        return MarketDecimal.value(change)
    }
    var decimalChangeRate: Decimal? {
        guard available else { return nil }
        return MarketDecimal.value(changeRate)
    }
    var decimalSparkline: [Decimal] {
        guard available else { return [] }
        return sparkline.compactMap {
            MarketDecimal.value($0, mustBePositive: true)
        }
    }
}

struct MarketExchangeRate: Decodable, Equatable, Sendable {
    let pair: String
    let rate: String?
    let midRate: String?
    let basisPoint: String?
    let changeType: String?
    let validFrom: String?
    let validUntil: String?
    let available: Bool

    var decimalRate: Decimal? {
        guard available else { return nil }
        return MarketDecimal.value(rate, mustBePositive: true)
    }

    var decimalBasisPoint: Decimal? {
        guard available else { return nil }
        return MarketDecimal.value(basisPoint)
    }
}

struct MarketGlobalAsset: Decodable, Equatable, Identifiable, Sendable {
    var id: String { key }

    let key: String
    let name: String
    let instrumentSymbol: String
    let instrumentName: String
    let representation: String
    let lastPrice: String?
    let previousClose: String?
    let change: String?
    let changeRate: String?
    let currency: String?
    let timestamp: String?
    let available: Bool
    let source: String
    let sparkline: [String]

    private enum CodingKeys: String, CodingKey {
        case key
        case name
        case instrumentSymbol
        case instrumentName
        case representation
        case lastPrice
        case previousClose
        case change
        case changeRate
        case currency
        case timestamp
        case available
        case source
        case sparkline
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        key = try container.decode(String.self, forKey: .key)
        name = try container.decode(String.self, forKey: .name)
        instrumentSymbol = try container.decode(String.self, forKey: .instrumentSymbol)
        instrumentName = try container.decode(String.self, forKey: .instrumentName)
        representation = try container.decode(String.self, forKey: .representation)
        available = try container.decode(Bool.self, forKey: .available)
        source = try container.decode(String.self, forKey: .source)
        currency = try container.decodeIfPresent(String.self, forKey: .currency)
        timestamp = try container.decodeIfPresent(String.self, forKey: .timestamp)

        if available {
            lastPrice = try container.decodeIfPresent(String.self, forKey: .lastPrice)
            previousClose = try container.decodeIfPresent(String.self, forKey: .previousClose)
            change = try container.decodeIfPresent(String.self, forKey: .change)
            changeRate = try container.decodeIfPresent(String.self, forKey: .changeRate)
            sparkline = try container.decodeIfPresent(
                [String].self,
                forKey: .sparkline
            ) ?? []
        } else {
            lastPrice = nil
            previousClose = nil
            change = nil
            changeRate = nil
            sparkline = []
        }
    }

    var decimalPrice: Decimal? {
        guard available else { return nil }
        return MarketDecimal.value(lastPrice, mustBePositive: true)
    }

    var decimalChange: Decimal? {
        guard available else { return nil }
        return MarketDecimal.value(change)
    }

    var decimalChangeRate: Decimal? {
        guard available else { return nil }
        return MarketDecimal.value(changeRate)
    }

    var decimalSparkline: [Decimal] {
        guard available else { return [] }
        return sparkline.compactMap {
            MarketDecimal.value($0, mustBePositive: true)
        }
    }

    var isProxy: Bool {
        representation == "tracking_etf" || representation == "directional_proxy"
    }
}

struct MarketInvestorFlow: Decodable, Equatable, Identifiable, Sendable {
    var id: String { symbol }

    let symbol: String
    let name: String
    let date: String?
    let updatedAt: String?
    let available: Bool
    let individual: MarketFlowAmounts?
    let foreigner: MarketFlowAmounts?
    let institution: MarketFlowAmounts?

    private enum CodingKeys: String, CodingKey {
        case symbol
        case name
        case date
        case updatedAt
        case available
        case individual
        case foreigner
        case institution
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        symbol = try container.decode(String.self, forKey: .symbol)
        name = try container.decode(String.self, forKey: .name)
        date = try container.decodeIfPresent(String.self, forKey: .date)
        updatedAt = try container.decodeIfPresent(String.self, forKey: .updatedAt)
        available = try container.decode(Bool.self, forKey: .available)

        if available {
            individual = try container.decodeIfPresent(
                MarketFlowAmounts.self,
                forKey: .individual
            )
            foreigner = try container.decodeIfPresent(
                MarketFlowAmounts.self,
                forKey: .foreigner
            )
            institution = try container.decodeIfPresent(
                MarketFlowAmounts.self,
                forKey: .institution
            )
        } else {
            individual = nil
            foreigner = nil
            institution = nil
        }
    }

    func amounts(for category: MarketInvestorCategory) -> MarketFlowAmounts? {
        guard available else { return nil }
        switch category {
        case .individual: return individual
        case .foreigner: return foreigner
        case .institution: return institution
        }
    }
}

enum MarketInvestorCategory: String, CaseIterable, Sendable {
    case individual
    case foreigner
    case institution

    var koreanName: String {
        switch self {
        case .individual: "개인"
        case .foreigner: "외국인"
        case .institution: "기관"
        }
    }
}

struct MarketFlowAmounts: Decodable, Equatable, Sendable {
    let buyAmount: String?
    let sellAmount: String?
    let netAmount: String?

    var decimalNetAmount: Decimal? { MarketDecimal.value(netAmount) }
}

struct MarketRankings: Decodable, Equatable, Sendable {
    let tradingAmount: MarketRankingSection
    let gainers: MarketRankingSection
    let losers: MarketRankingSection

    private enum CodingKeys: String, CodingKey {
        case tradingAmount
        case gainers
        case losers
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tradingAmount = try container.decodeIfPresent(
            MarketRankingSection.self,
            forKey: .tradingAmount
        ) ?? .unavailable
        gainers = try container.decodeIfPresent(
            MarketRankingSection.self,
            forKey: .gainers
        ) ?? .unavailable
        losers = try container.decodeIfPresent(
            MarketRankingSection.self,
            forKey: .losers
        ) ?? .unavailable
    }
}

struct MarketRankingSection: Decodable, Equatable, Sendable {
    let rankedAt: String?
    let available: Bool
    let rows: [MarketRankingRow]

    static let unavailable = MarketRankingSection(
        rankedAt: nil,
        available: false,
        rows: []
    )

    private enum CodingKeys: String, CodingKey {
        case rankedAt
        case available
        case rows
    }

    private init(
        rankedAt: String?,
        available: Bool,
        rows: [MarketRankingRow]
    ) {
        self.rankedAt = rankedAt
        self.available = available
        self.rows = available ? rows : []
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let available = try container.decode(Bool.self, forKey: .available)
        self.init(
            rankedAt: try container.decodeIfPresent(String.self, forKey: .rankedAt),
            available: available,
            rows: try container.decodeIfPresent(
                [MarketRankingRow].self,
                forKey: .rows
            ) ?? []
        )
    }
}

struct MarketRankingRow: Decodable, Equatable, Identifiable, Sendable {
    var id: String { "\(rank)-\(symbol)" }

    let rank: Int
    let symbol: String
    let name: String
    let currency: String?
    let lastPrice: String?
    let basePrice: String?
    let changeRate: String?
    let tradingVolume: String?
    let tradingAmount: String?

    var decimalPrice: Decimal? {
        MarketDecimal.value(lastPrice, mustBePositive: true)
    }

    var decimalChangeRate: Decimal? { MarketDecimal.value(changeRate) }
    var decimalTradingAmount: Decimal? {
        MarketDecimal.value(tradingAmount, mustBePositive: true)
    }
}

private enum MarketDecimal {
    static func value(
        _ rawValue: String?,
        mustBePositive: Bool = false
    ) -> Decimal? {
        guard
            let rawValue,
            rawValue.count <= 30,
            let value = Decimal(
                string: rawValue,
                locale: Locale(identifier: "en_US_POSIX")
            ),
            !mustBePositive || value > 0
        else {
            return nil
        }
        return value
    }
}

struct MarketErrorEnvelope: Decodable, Equatable, Sendable {
    let ok: Bool
    let error: MarketAPIProblem
}

struct MarketAPIProblem: Decodable, Equatable, Sendable {
    let code: String
    let message: String
    let requestId: String?
}

enum MarketServerDate {
    static func parse(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) {
            return date
        }

        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }
}

struct MarketRangeContext: Decodable, Equatable, Sendable {
    let date: String
    let rangeRate: String
    let averageRangeRate: String?
    let sampleCount: Int

    var decimalRange: Decimal? {
        guard let value = MarketDecimal.value(rangeRate), value >= 0 else { return nil }
        return value
    }
    var decimalAverage: Decimal? {
        guard (1...20).contains(sampleCount),
              let value = MarketDecimal.value(averageRangeRate), value >= 0 else { return nil }
        return value
    }
}

extension MarketBenchmark {
    /// 서로 다른 거래일의 시세와 고저값을 섞거나 범위 밖 가격을 끝에 고정하지 않는다.
    var rangePosition: Double? {
        guard available, let context = rangeContext,
              let quoteDate = MarketServerDate.parse(timestamp),
              Self.rangeDay.string(from: quoteDate) == context.date,
              let low = decimalLow, let high = decimalHigh, let price = decimalPrice,
              high > low, price >= low, price <= high else { return nil }
        return NSDecimalNumber(decimal: (price - low) / (high - low)).doubleValue
    }

    private static let rangeDay: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Seoul")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}

struct MarketEconomicCalendar: Decodable, Equatable, Sendable {
    let available: Bool
    let verifiedAt: String?
    let coverageThrough: String?
    let events: [MarketEconomicEvent]

    func upcoming(at now: Date) -> [MarketEconomicEvent] {
        guard available else { return [] }
        return events.filter { ($0.date ?? .distantPast) > now }
            .sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
            .prefix(3).map { $0 }
    }
}

struct MarketEconomicEvent: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let scheduledAt: String
    let sourceName: String
    let sourceURL: String
    var date: Date? { MarketServerDate.parse(scheduledAt) }
    var officialURL: URL? {
        guard let url = URL(string: sourceURL), url.scheme == "https",
              ["www.bls.gov", "www.federalreserve.gov"].contains(url.host) else { return nil }
        return url
    }
}

struct MarketUSSession: Decodable, Equatable, Sendable {
    let available: Bool
    let statusLabel: String
    let nextTransitionAt: String?
}

struct MarketBondYield: Decodable, Equatable, Identifiable, Sendable {
    var id: String { symbol }
    let symbol: String
    let name: String
    let yieldPercent: String?
    let timestamp: String?
    let available: Bool
    var decimalYield: Decimal? {
        guard available, let value = MarketDecimal.value(yieldPercent),
              value >= -100, value <= 100 else { return nil }
        return value
    }
}
