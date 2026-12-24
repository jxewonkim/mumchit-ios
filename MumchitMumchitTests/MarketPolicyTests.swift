import Foundation
import XCTest
@testable import MumchitMumchit

final class MarketPolicyTests: XCTestCase {
    func testDecimalStringAndNullTimestampDecodeWithoutLoss() throws {
        let payload = try JSONDecoder().decode(
            MarketMonitorResponse.self,
            from: Data(Self.staleResponseJSON.utf8)
        )

        XCTAssertEqual(payload.indices[0].lastPrice, "2812.45")
        XCTAssertEqual(payload.indices[0].decimalPrice, Decimal(string: "2812.45"))
        XCTAssertNil(payload.indices[0].timestamp)
        XCTAssertTrue(payload.stale)
        XCTAssertEqual(payload.staleAgeSeconds, 12.4)
        XCTAssertEqual(payload.retryAfterSeconds, 20)
    }

    func testNumericLastPriceViolatesTheServerContract() {
        let malformed = Self.staleResponseJSON.replacingOccurrences(
            of: "\"2812.45\"",
            with: "2812.45"
        )

        XCTAssertThrowsError(
            try JSONDecoder().decode(
                MarketMonitorResponse.self,
                from: Data(malformed.utf8)
            )
        )
    }

    func testDenseMarketSectionsDecodeAsDecimalStrings() throws {
        let payload = try JSONDecoder().decode(
            MarketMonitorResponse.self,
            from: Data(Self.denseResponseJSON.utf8)
        )

        let kospi = try XCTUnwrap(payload.benchmarks?.first)
        XCTAssertEqual(kospi.decimalPrice, Decimal(string: "2812.45"))
        XCTAssertEqual(kospi.decimalChange, Decimal(string: "14.35"))
        XCTAssertEqual(kospi.decimalChangeRate, Decimal(string: "0.0051"))
        XCTAssertEqual(kospi.decimalSparkline.count, 3)
        XCTAssertEqual(payload.exchangeRate?.decimalRate, Decimal(string: "1358.45"))
        let globalAsset = try XCTUnwrap(payload.resolvedGlobalAssets.first)
        XCTAssertEqual(globalAsset.key, "USD_KRW")
        XCTAssertEqual(globalAsset.decimalPrice, Decimal(string: "1358.45"))
        XCTAssertEqual(globalAsset.representation, "reference_rate")
        let vixProxy = try XCTUnwrap(
            payload.resolvedGlobalAssets.first { $0.key == "VIX" }
        )
        XCTAssertEqual(vixProxy.instrumentSymbol, "VIXY")
        XCTAssertEqual(vixProxy.decimalChangeRate, Decimal(string: "-0.0125"))
        XCTAssertTrue(vixProxy.isProxy)
        XCTAssertEqual(
            payload.investorFlows?.first?.foreigner?.decimalNetAmount,
            Decimal(string: "200000000000")
        )
        XCTAssertEqual(payload.rankings?.tradingAmount.rows.first?.name, "삼성전자")
        XCTAssertEqual(
            payload.rankings?.tradingAmount.rows.first?.decimalChangeRate,
            Decimal(string: "0.0131")
        )
        XCTAssertEqual(payload.warnings, [])
    }

    func testUnavailableDenseSectionsHideDerivedValuesAndRankingRows() throws {
        let payload = try JSONDecoder().decode(
            MarketMonitorResponse.self,
            from: Data(Self.unavailableDenseResponseJSON.utf8)
        )

        let benchmark = try XCTUnwrap(payload.benchmarks?.first)
        XCTAssertFalse(benchmark.available)
        XCTAssertNil(benchmark.decimalPrice)
        XCTAssertNil(benchmark.decimalOpen)
        XCTAssertNil(benchmark.decimalHigh)
        XCTAssertNil(benchmark.decimalLow)
        XCTAssertNil(benchmark.decimalChange)
        XCTAssertNil(benchmark.decimalChangeRate)
        XCTAssertEqual(benchmark.decimalSparkline, [])

        let exchangeRate = try XCTUnwrap(payload.exchangeRate)
        XCTAssertFalse(exchangeRate.available)
        XCTAssertNil(exchangeRate.decimalRate)
        XCTAssertNil(exchangeRate.decimalBasisPoint)

        let globalAsset = try XCTUnwrap(payload.resolvedGlobalAssets.first)
        XCTAssertFalse(globalAsset.available)
        XCTAssertNil(globalAsset.decimalPrice)
        XCTAssertNil(globalAsset.decimalChange)
        XCTAssertNil(globalAsset.decimalChangeRate)
        XCTAssertEqual(globalAsset.decimalSparkline, [])

        let investorFlow = try XCTUnwrap(payload.investorFlows?.first)
        XCTAssertFalse(investorFlow.available)
        XCTAssertNil(investorFlow.individual)
        XCTAssertNil(investorFlow.foreigner)
        XCTAssertNil(investorFlow.institution)
        for category in MarketInvestorCategory.allCases {
            XCTAssertNil(investorFlow.amounts(for: category))
        }

        let rankings = try XCTUnwrap(payload.rankings)
        XCTAssertFalse(rankings.tradingAmount.available)
        XCTAssertEqual(rankings.tradingAmount.rows, [])
    }

    func testMissingOrNullDenseCollectionsDecodeToSafeDefaults() throws {
        let payload = try JSONDecoder().decode(
            MarketMonitorResponse.self,
            from: Data(Self.sparseDenseResponseJSON.utf8)
        )

        let benchmarks = try XCTUnwrap(payload.benchmarks)
        XCTAssertEqual(benchmarks.count, 2)
        XCTAssertEqual(benchmarks[0].sparkline, [])
        XCTAssertEqual(benchmarks[0].decimalSparkline, [])
        XCTAssertEqual(benchmarks[1].sparkline, [])
        XCTAssertEqual(benchmarks[1].decimalSparkline, [])

        let rankings = try XCTUnwrap(payload.rankings)
        XCTAssertFalse(rankings.tradingAmount.available)
        XCTAssertEqual(rankings.tradingAmount.rows, [])
        XCTAssertFalse(rankings.gainers.available)
        XCTAssertEqual(rankings.gainers.rows, [])
        XCTAssertTrue(rankings.losers.available)
        XCTAssertEqual(rankings.losers.rows, [])
        XCTAssertEqual(payload.resolvedGlobalAssets, [])
    }

    func testExpirationUsesTenMinuteUpperBound() {
        let fetchedAt = Date(timeIntervalSince1970: 1_000)

        let expiry = MarketPolicy.expirationDate(
            fetchedAt: fetchedAt,
            nextTransitionAt: nil
        )

        XCTAssertEqual(expiry, fetchedAt.addingTimeInterval(600))
    }

    func testExpirationUsesEarlierMarketTransition() {
        let fetchedAt = MarketServerDate.parse("2026-09-03T15:29:00+09:00")!

        let expiry = MarketPolicy.expirationDate(
            fetchedAt: fetchedAt,
            nextTransitionAt: "2026-09-03T15:30:00+09:00"
        )

        XCTAssertEqual(
            expiry,
            MarketServerDate.parse("2026-09-03T15:30:00+09:00")
        )
    }

    func testRetryAfterSupportsSecondsAndHTTPDate() {
        let now = Date(timeIntervalSince1970: 0)

        XCTAssertEqual(MarketService.retryDelay(from: "12", now: now), 12)
        XCTAssertEqual(
            MarketService.retryDelay(
                from: "Thu, 01 Jan 1970 00:00:20 GMT",
                now: now
            ),
            20
        )
    }

    @MainActor
    func testStoreUsesCacheAndEnforcesSuccessCooldown() async {
        let service = MarketServiceSpy(response: Self.response())
        let clock = TestClock(
            now: MarketServerDate.parse("2026-09-03T10:00:00+09:00")!
        )
        let store = MarketStore(service: service, now: { clock.now })

        await store.loadIfNeeded()
        await store.loadIfNeeded()
        var requestCount = await service.numberOfRequests()
        XCTAssertEqual(requestCount, 1)
        XCTAssertFalse(store.canRefresh)
        XCTAssertEqual(store.refreshCooldownRemaining(at: clock.now), 5)

        clock.now.addTimeInterval(4)
        await store.refresh()
        requestCount = await service.numberOfRequests()
        XCTAssertEqual(requestCount, 1)

        clock.now.addTimeInterval(1)
        await store.refresh()
        requestCount = await service.numberOfRequests()
        XCTAssertEqual(requestCount, 2)
    }

    @MainActor
    func testAutomaticRefreshWaitsForFiveSecondInterval() async {
        let service = MarketServiceSpy(response: Self.response())
        let clock = TestClock(
            now: MarketServerDate.parse("2026-09-03T10:00:00+09:00")!
        )
        let store = MarketStore(service: service, now: { clock.now })

        XCTAssertEqual(MarketPolicy.liveRefreshInterval, 5)
        await store.refreshAutomaticallyIfNeeded()
        var requestCount = await service.numberOfRequests()
        XCTAssertEqual(requestCount, 1)

        clock.now.addTimeInterval(4)
        await store.refreshAutomaticallyIfNeeded()
        requestCount = await service.numberOfRequests()
        XCTAssertEqual(requestCount, 1)

        clock.now.addTimeInterval(1)
        await store.refreshAutomaticallyIfNeeded()
        requestCount = await service.numberOfRequests()
        XCTAssertEqual(requestCount, 2)
    }

    @MainActor
    func testStaleSuccessRespectsLongerServerRetryDelay() async {
        let service = MarketServiceSpy(response: Self.response(retryAfterSeconds: 30))
        let clock = TestClock(
            now: MarketServerDate.parse("2026-09-03T10:00:00+09:00")!
        )
        let store = MarketStore(service: service, now: { clock.now })

        await store.loadIfNeeded()

        XCTAssertEqual(store.refreshCooldownRemaining(at: clock.now), 30)
        clock.now.addTimeInterval(15)
        await store.refreshAutomaticallyIfNeeded()
        var requestCount = await service.numberOfRequests()
        XCTAssertEqual(requestCount, 1)

        clock.now.addTimeInterval(15)
        await store.refreshAutomaticallyIfNeeded()
        requestCount = await service.numberOfRequests()
        XCTAssertEqual(requestCount, 2)
    }

    func testRangePositionRejectsMismatchedDayAndOutOfRangeQuotes() throws {
        func benchmark(price: String, timestamp: String) throws -> MarketBenchmark {
            let data = try JSONSerialization.data(withJSONObject: [
                "symbol": "KOSPI", "name": "코스피", "available": true,
                "lastPrice": price, "timestamp": timestamp,
                "lowPrice": "100", "highPrice": "200", "sparkline": [],
                "rangeContext": ["date": "2026-09-07", "rangeRate": "0.1",
                                 "averageRangeRate": "0.05", "sampleCount": 20]
            ] as [String: Any])
            return try JSONDecoder().decode(MarketBenchmark.self, from: data)
        }
        let valid = try benchmark(price: "150", timestamp: "2026-09-07T10:00:00+09:00")
        XCTAssertEqual(valid.rangePosition, 0.5)
        XCTAssertNil(try benchmark(price: "150", timestamp: "2026-09-08T10:00:00+09:00").rangePosition)
        XCTAssertNil(try benchmark(price: "250", timestamp: "2026-09-07T10:00:00+09:00").rangePosition)
    }

    func testEconomicCalendarDropsPassedEventsAndRestrictsSourceLinks() throws {
        let now = try XCTUnwrap(MarketServerDate.parse("2026-09-11T21:30:00+09:00"))
        let past = MarketEconomicEvent(id: "past", title: "CPI", scheduledAt: "2026-09-11T21:30:00+09:00",
            sourceName: "BLS", sourceURL: "https://www.bls.gov/schedule/news_release/cpi.htm")
        let future = MarketEconomicEvent(id: "future", title: "FOMC", scheduledAt: "2026-09-17T03:00:00+09:00",
            sourceName: "Fed", sourceURL: "https://untrusted.example")
        let calendar = MarketEconomicCalendar(available: true, verifiedAt: "2026-09-07",
            coverageThrough: "2026-12-31", events: [future, past])
        XCTAssertEqual(calendar.upcoming(at: now).map(\.id), ["future"])
        XCTAssertNotNil(past.officialURL)
        XCTAssertNil(future.officialURL)
    }

    private static func response(
        retryAfterSeconds: Int? = nil
    ) -> MarketMonitorResponse {
        MarketMonitorResponse(
            ok: true,
            source: "toss-securities-open-api",
            fetchedAt: "2026-09-03T10:00:00+09:00",
            asOf: "2026-09-03T10:00:00+09:00",
            market: MarketSummary(
                date: "2026-09-03",
                status: "regular_market",
                statusLabel: "정규장 운영 중",
                isTrading: true,
                session: "regularMarket",
                sessionStart: "2026-09-03T09:00:00+09:00",
                sessionEnd: "2026-09-03T15:30:00+09:00",
                nextTransitionAt: "2026-09-03T15:30:00+09:00"
            ),
            indices: [
                MarketIndex(
                    symbol: "KOSPI",
                    name: "코스피",
                    lastPrice: "2812.45",
                    timestamp: nil,
                    available: true
                )
            ],
            benchmarks: nil,
            exchangeRate: nil,
            globalAssets: nil,
            investorFlows: nil,
            rankings: nil,
            partial: false,
            stale: retryAfterSeconds != nil,
            staleAgeSeconds: retryAfterSeconds == nil ? nil : 12.4,
            warning: retryAfterSeconds == nil
                ? nil
                : "마지막 값을 표시합니다.",
            warnings: nil,
            retryAfterSeconds: retryAfterSeconds
        )
    }

    private static let staleResponseJSON = #"""
    {
      "ok": true,
      "source": "toss-securities-open-api",
      "fetchedAt": "2026-09-03T10:00:00+09:00",
      "asOf": "2026-09-03T10:00:00+09:00",
      "market": {
        "date": "2026-09-03",
        "status": "regular_market",
        "statusLabel": "정규장 운영 중",
        "isTrading": true,
        "session": "regularMarket",
        "sessionStart": "2026-09-03T09:00:00+09:00",
        "sessionEnd": "2026-09-03T15:30:00+09:00",
        "nextTransitionAt": "2026-09-03T15:30:00+09:00"
      },
      "calendar": { "today": {} },
      "indices": [
        {
          "symbol": "KOSPI",
          "name": "코스피",
          "lastPrice": "2812.45",
          "timestamp": null,
          "available": true
        }
      ],
      "partial": true,
      "stale": true,
      "staleAgeSeconds": 12.4,
      "warning": "마지막 값을 표시합니다.",
      "retryAfterSeconds": 20
    }
    """#

    private static let denseResponseJSON = #"""
    {
      "ok": true,
      "source": "toss-securities-open-api",
      "fetchedAt": "2026-09-03T10:00:00+09:00",
      "asOf": "2026-09-03T10:00:00+09:00",
      "market": {
        "date": "2026-09-03",
        "status": "regular_market",
        "statusLabel": "정규장 운영 중",
        "isTrading": true,
        "session": "regularMarket",
        "sessionStart": "2026-09-03T09:00:00+09:00",
        "sessionEnd": "2026-09-03T15:30:00+09:00",
        "nextTransitionAt": "2026-09-03T15:30:00+09:00"
      },
      "indices": [
        {
          "symbol": "KOSPI",
          "name": "코스피",
          "lastPrice": "2812.45",
          "timestamp": "2026-09-03T10:00:00+09:00",
          "available": true
        }
      ],
      "benchmarks": [
        {
          "symbol": "KOSPI",
          "name": "코스피",
          "lastPrice": "2812.45",
          "timestamp": "2026-09-03T10:00:00+09:00",
          "available": true,
          "openPrice": "2799.10",
          "highPrice": "2820.15",
          "lowPrice": "2790.10",
          "previousClose": "2798.10",
          "change": "14.35",
          "changeRate": "0.0051",
          "sparkline": ["2785.60", "2798.10", "2812.45"]
        }
      ],
      "exchangeRate": {
        "pair": "USD/KRW",
        "rate": "1358.45",
        "midRate": "1375",
        "basisPoint": "-10.95",
        "changeType": "DOWN",
        "validFrom": "2026-09-03T10:00:00+09:00",
        "validUntil": "2026-09-03T10:01:00+09:00",
        "available": true
      },
      "globalAssets": [
        {
          "key": "USD_KRW",
          "name": "달러/원",
          "instrumentSymbol": "USD/KRW",
          "instrumentName": "USD/KRW · 1분 참고 환율",
          "representation": "reference_rate",
          "lastPrice": "1358.45",
          "previousClose": null,
          "change": null,
          "changeRate": null,
          "currency": "KRW",
          "timestamp": "2026-09-03T10:00:00+09:00",
          "available": true,
          "source": "toss-securities-open-api",
          "sparkline": []
        },
        {
          "key": "VIX",
          "name": "VIX 단기선물 ETF",
          "instrumentSymbol": "VIXY",
          "instrumentName": "VIXY · VIX 단기선물 추종",
          "representation": "tracking_etf",
          "lastPrice": "33.18",
          "previousClose": "33.60",
          "change": "-0.42",
          "changeRate": "-0.0125",
          "currency": "USD",
          "timestamp": "2026-09-03T10:00:00+09:00",
          "available": true,
          "source": "toss-securities-open-api",
          "sparkline": ["34.10", "33.60", "33.18"]
        }
      ],
      "investorFlows": [
        {
          "symbol": "KOSPI",
          "name": "코스피",
          "date": "2026-09-03",
          "updatedAt": "2026-09-03T10:00:00+09:00",
          "available": true,
          "individual": {"buyAmount":"5200000000000","sellAmount":"5350000000000","netAmount":"-150000000000"},
          "foreigner": {"buyAmount":"3800000000000","sellAmount":"3600000000000","netAmount":"200000000000"},
          "institution": {"buyAmount":"2100000000000","sellAmount":"2180000000000","netAmount":"-80000000000"}
        }
      ],
      "rankings": {
        "tradingAmount": {
          "rankedAt": "2026-09-03T10:00:00+09:00",
          "available": true,
          "rows": [{"rank":1,"symbol":"005930","name":"삼성전자","currency":"KRW","lastPrice":"72000","basePrice":"71100","changeRate":"0.0131","tradingVolume":"4821300","tradingAmount":"927910250000"}]
        },
        "gainers": {"rankedAt":null,"available":true,"rows":[]},
        "losers": {"rankedAt":null,"available":true,"rows":[]}
      },
      "partial": false,
      "stale": false,
      "staleAgeSeconds": null,
      "warning": null,
      "warnings": [],
      "retryAfterSeconds": null
    }
    """#

    private static let unavailableDenseResponseJSON = #"""
    {
      "ok": true,
      "source": "toss-securities-open-api",
      "fetchedAt": "2026-09-03T10:00:00+09:00",
      "asOf": "2026-09-03T10:00:00+09:00",
      "market": {
        "date": "2026-09-03",
        "status": "regular_market",
        "statusLabel": "정규장 운영 중",
        "isTrading": true,
        "session": "regularMarket",
        "sessionStart": "2026-09-03T09:00:00+09:00",
        "sessionEnd": "2026-09-03T15:30:00+09:00",
        "nextTransitionAt": "2026-09-03T15:30:00+09:00"
      },
      "indices": [],
      "benchmarks": [
        {
          "symbol": "KOSPI",
          "name": "코스피",
          "lastPrice": "2812.45",
          "timestamp": "2026-09-03T10:00:00+09:00",
          "available": false,
          "openPrice": "2799.10",
          "highPrice": "2820.15",
          "lowPrice": "2790.10",
          "previousClose": "2798.10",
          "change": "14.35",
          "changeRate": "0.0051",
          "sparkline": ["2785.60", "2798.10", "2812.45"]
        }
      ],
      "exchangeRate": {
        "pair": "USD/KRW",
        "rate": "1358.45",
        "midRate": "1375",
        "basisPoint": "-10.95",
        "changeType": "DOWN",
        "validFrom": "2026-09-03T10:00:00+09:00",
        "validUntil": "2026-09-03T10:01:00+09:00",
        "available": false
      },
      "globalAssets": [
        {
          "key": "VIX",
          "name": "VIX 단기선물 ETF",
          "instrumentSymbol": "VIXY",
          "instrumentName": "VIXY · VIX 단기선물 추종",
          "representation": "tracking_etf",
          "lastPrice": "999",
          "previousClose": "1",
          "change": "998",
          "changeRate": "998",
          "currency": "USD",
          "timestamp": null,
          "available": false,
          "source": "toss-securities-open-api",
          "sparkline": ["1", "999"]
        }
      ],
      "investorFlows": [
        {
          "symbol": "KOSPI",
          "name": "코스피",
          "date": "2026-09-03",
          "updatedAt": "2026-09-03T10:00:00+09:00",
          "available": false,
          "individual": {"buyAmount":"10","sellAmount":"5","netAmount":"5"},
          "foreigner": {"buyAmount":"10","sellAmount":"20","netAmount":"-10"},
          "institution": {"buyAmount":"20","sellAmount":"20","netAmount":"0"}
        }
      ],
      "rankings": {
        "tradingAmount": {
          "rankedAt": "2026-09-03T10:00:00+09:00",
          "available": false,
          "rows": [
            {
              "rank": 1,
              "symbol": "005930",
              "name": "노출되면 안 되는 행",
              "currency": "KRW",
              "lastPrice": "72000",
              "basePrice": "71100",
              "changeRate": "0.0131",
              "tradingVolume": "4821300",
              "tradingAmount": "927910250000"
            }
          ]
        },
        "gainers": {"rankedAt":null,"available":false,"rows":[]},
        "losers": {"rankedAt":null,"available":false,"rows":[]}
      },
      "partial": true,
      "stale": false,
      "staleAgeSeconds": null,
      "warning": null,
      "warnings": ["all-optional-sections"],
      "retryAfterSeconds": null
    }
    """#

    private static let sparseDenseResponseJSON = #"""
    {
      "ok": true,
      "source": "toss-securities-open-api",
      "fetchedAt": "2026-09-03T10:00:00+09:00",
      "asOf": "2026-09-03T10:00:00+09:00",
      "market": {
        "date": "2026-09-03",
        "status": "regular_market",
        "statusLabel": "정규장 운영 중",
        "isTrading": true,
        "session": "regularMarket",
        "sessionStart": "2026-09-03T09:00:00+09:00",
        "sessionEnd": "2026-09-03T15:30:00+09:00",
        "nextTransitionAt": "2026-09-03T15:30:00+09:00"
      },
      "indices": [],
      "benchmarks": [
        {
          "symbol": "KOSPI",
          "name": "코스피",
          "lastPrice": "2812.45",
          "timestamp": null,
          "available": true,
          "openPrice": null,
          "highPrice": null,
          "lowPrice": null,
          "previousClose": null,
          "change": null,
          "changeRate": null
        },
        {
          "symbol": "KOSDAQ",
          "name": "코스닥",
          "lastPrice": "845.32",
          "timestamp": null,
          "available": true,
          "openPrice": null,
          "highPrice": null,
          "lowPrice": null,
          "previousClose": null,
          "change": null,
          "changeRate": null,
          "sparkline": null
        }
      ],
      "rankings": {
        "tradingAmount": null,
        "losers": {"rankedAt":null,"available":true,"rows":null}
      },
      "partial": true,
      "stale": false,
      "staleAgeSeconds": null,
      "warning": null,
      "warnings": [],
      "retryAfterSeconds": null
    }
    """#
}

private actor MarketServiceSpy: MarketServing {
    private let response: MarketMonitorResponse
    private var requestCount = 0

    init(response: MarketMonitorResponse) {
        self.response = response
    }

    func fetchMarketMonitor() async throws -> MarketMonitorResponse {
        requestCount += 1
        return response
    }

    func numberOfRequests() -> Int {
        requestCount
    }
}

@MainActor
private final class TestClock {
    var now: Date

    init(now: Date) {
        self.now = now
    }
}
