import Charts
import SwiftUI

struct MarketView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarketStore.self) private var marketStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase

    @State private var selectedFlowSymbol = "KOSPI"
    @State private var showsRankings = false
    @State private var showsCalendar = false

    @ScaledMetric(relativeTo: .title2) private var overviewPriceSize: CGFloat = 20
    @ScaledMetric(relativeTo: .headline) private var benchmarkPriceSize: CGFloat = 25

    private let globalAssetKeys = [
        "USD_KRW",
        "VIX",
        "NASDAQ_FUTURES",
        "NASDAQ",
        "SP500",
        "SOX",
        "BITCOIN",
        "GOLD"
    ]

    var body: some View {
        VStack(spacing: 0) {
            MumchitAppBar(title: "시장판")

            ScrollView {
                VStack(spacing: MumchitTheme.Spacing.large) {
                    if let message {
                        Text(message)
                            .mumchitTextStyle(.body)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(MumchitTheme.Spacing.medium)
                            .background(MumchitTheme.Palette.paper)
                            .overlay {
                                Rectangle()
                                    .stroke(
                                        MumchitTheme.Palette.ink,
                                        style: StrokeStyle(lineWidth: 2, dash: [7, 5])
                                    )
                            }
                            .accessibilityIdentifier("market.status-message")
                    }

                    marketTerminal
                }
                .padding(MumchitTheme.Spacing.large)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)

            breakActions
        }
        .foregroundStyle(MumchitTheme.Palette.ink)
        .background(MumchitTheme.Palette.paperDeep)
        .task(id: scenePhase) {
            await monitorMarketWhileVisible()
        }
        .onChange(of: response?.investorFlows) { _, flows in
            guard
                flows?.contains(where: {
                    $0.symbol == selectedFlowSymbol && $0.available
                }) != true,
                let firstAvailable = flows?.first(where: { $0.available })
            else { return }
            selectedFlowSymbol = firstAvailable.symbol
        }
    }

    private var breakActions: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: MumchitTheme.Spacing.medium) {
                    startBreakButton
                    homeButton
                }
            } else {
                HStack(spacing: MumchitTheme.Spacing.medium) {
                    homeButton
                        .frame(maxWidth: 90)
                    startBreakButton
                }
            }
        }
        .padding(MumchitTheme.Spacing.large)
        .background(MumchitTheme.Palette.paper)
        .overlay(alignment: .top) {
            Rectangle().fill(MumchitTheme.Palette.ink).frame(height: 3)
        }
    }

    private var homeButton: some View {
        Button("홈으로") {
            appState.screen = .home
        }
        .buttonStyle(.mumchitDefault)
        .accessibilityIdentifier("market.back-home")
    }

    private var startBreakButton: some View {
        Button("멈칫! · 90초") {
            appState.startOrResumeBreakFromExternalTrigger()
        }
        .buttonStyle(.mumchitPrimary)
        .accessibilityIdentifier("market.start-break")
        .accessibilityLabel("90초 브레이크 시작")
    }

    private var marketTerminal: some View {
        let usSession = response?.usSession
        return VStack(alignment: .leading, spacing: 0) {
            sessionRail
            TimelineView(.periodic(from: .now, by: 30)) { timeline in
                let session = usSession
                let transition = MarketServerDate.parse(session?.nextTransitionAt)
                VStack(alignment: .leading, spacing: 4) {
                    Text("미국 " + (session?.available == true && (transition.map { $0 > timeline.date } ?? true)
                        ? (session?.statusLabel ?? "장 정보 확인 불가") : "장 정보 확인 불가"))
                        .mumchitTextStyle(.body)
                    if let transition, transition > timeline.date {
                        Text("\(Self.dayClock.string(from: transition)) 전환 · 한국시간")
                            .mumchitTextStyle(.monoTag)
                            .foregroundStyle(Color.white.opacity(0.65))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, MumchitTheme.Spacing.medium)
                .padding(.bottom, 12)
            }
            .accessibilityIdentifier("market.us-session")
            terminalRule()
            economicCalendarPanel
            terminalRule()
            overviewBand
            terminalRule()

            benchmarkPanel(symbol: "KOSPI", name: "코스피")
            terminalRule(opacity: 0.28)
            benchmarkPanel(symbol: "KOSDAQ", name: "코스닥")
            terminalRule()

            investorFlowPanel
            terminalRule()

            globalRiskPanel
            terminalRule()
            bondPanel
            terminalRule()

            Button {
                showsRankings.toggle()
            } label: {
                HStack(spacing: MumchitTheme.Spacing.medium) {
                    Text(showsRankings ? "종목 순위 접기" : "종목 순위 펼쳐보기")
                        .mumchitTextStyle(.button)
                    Spacer(minLength: 0)
                    Image(systemName: showsRankings ? "chevron.up" : "chevron.down")
                        .fontWeight(.bold)
                }
                .padding(MumchitTheme.Spacing.medium)
                .frame(minHeight: MumchitTheme.Size.buttonHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("market.toggle-rankings")
            .accessibilityValue(showsRankings ? "펼쳐짐" : "접힘")
            .accessibilityHint("거래대금과 1일 급등·급락 순위를 표시하거나 숨깁니다")

            if showsRankings {
                rankingPanel(
                    title: "거래대금 상위",
                    section: response?.rankings?.tradingAmount,
                    showsTradingAmount: true,
                    identifier: "market.rankings.trading"
                )
                terminalRule()
                rankingPanel(
                    title: "1일 급등",
                    section: response?.rankings?.gainers,
                    showsTradingAmount: false,
                    identifier: "market.rankings.gainers"
                )
                terminalRule(opacity: 0.28)
                rankingPanel(
                    title: "1일 급락",
                    section: response?.rankings?.losers,
                    showsTradingAmount: false,
                    identifier: "market.rankings.losers"
                )
            }
            terminalRule()

            Text(updatedLabel)
                .frame(maxWidth: .infinity, alignment: .leading)
                .mumchitTextStyle(.monoTag)
                .foregroundStyle(Color.white.opacity(0.76))
                .padding(.horizontal, MumchitTheme.Spacing.medium)
                .padding(.vertical, MumchitTheme.Spacing.medium)
        }
        .foregroundStyle(MumchitTheme.Palette.white)
        .background(MumchitTheme.Palette.ink)
        .overlay {
            Rectangle()
                .stroke(MumchitTheme.Palette.ink, lineWidth: MumchitTheme.Border.standard)
        }
        .mumchitHardShadow(MumchitTheme.Shadow.standard, color: MumchitTheme.Palette.blue)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("market.dashboard")
    }

    private var economicCalendarPanel: some View {
        let calendar = response?.economicCalendar
        return TimelineView(.periodic(from: .now, by: 30)) { timeline in
            let events = calendar?.upcoming(at: timeline.date) ?? []
            VStack(alignment: .leading, spacing: 12) {
                Text("다가오는 주요 발표")
                    .mumchitTextStyle(.button)
                Text("CPI · FOMC / 한국시간")
                    .mumchitTextStyle(.monoTag)
                    .foregroundStyle(Color.white.opacity(0.65))
                if events.isEmpty {
                    Text(calendar?.available == true ? "등록된 이후 일정이 없어요" : (marketStore.isLoading ? "발표 일정 확인 중" : "발표 일정을 불러올 수 없어요"))
                        .mumchitTextStyle(.body)
                }
                ForEach(showsCalendar ? events : Array(events.prefix(1))) { event in
                    VStack(alignment: .leading, spacing: 4) {
                        if let date = event.date {
                            Text(Self.eventClock.string(from: date))
                                .mumchitTextStyle(.mono)
                                .foregroundStyle(MumchitTheme.Palette.yellow)
                        }
                        Text(event.title).mumchitTextStyle(.body)
                        if showsCalendar, let url = event.officialURL {
                            Link(destination: url) {
                                Label("\(event.sourceName) 공식 일정", systemImage: "arrow.up.right")
                                    .mumchitTextStyle(.monoTag)
                                    .frame(minHeight: 44, alignment: .leading)
                            }
                            .tint(.white.opacity(0.75))
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("market.event.\(event.id)")
                }
                if !events.isEmpty {
                    Button {
                        showsCalendar.toggle()
                    } label: {
                        Text(showsCalendar ? "일정 접기" : "예정 일정 · 출처 보기")
                            .mumchitTextStyle(.monoTag)
                            .foregroundStyle(Color.white.opacity(0.85))
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("market.toggle-calendar")
                    .accessibilityValue(showsCalendar ? "펼쳐짐" : "접힘")
                }
                if showsCalendar || events.isEmpty, let coverage = calendar?.coverageThrough {
                    Text("\(coverage)까지 수록")
                        .mumchitTextStyle(.monoTag)
                        .foregroundStyle(Color.white.opacity(0.65))
                }
                if showsCalendar, let verified = calendar?.verifiedAt {
                    Text("\(verified) 확인 · 일정은 변경될 수 있어요")
                        .mumchitTextStyle(.monoTag)
                        .foregroundStyle(Color.white.opacity(0.65))
                }
            }
            .padding(MumchitTheme.Spacing.medium)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("market.calendar")
    }

    @ViewBuilder
    private func rangeContextPanel(_ benchmark: MarketBenchmark?) -> some View {
        if let benchmark, benchmark.available, let context = benchmark.rangeContext,
           let range = context.decimalRange {
            VStack(alignment: .leading, spacing: 8) {
                Text("\(context.date) 고저폭 \(formattedPrice(range * 100))%")
                    .mumchitTextStyle(.body)
                if let average = context.decimalAverage {
                    Text("이전 \(context.sampleCount)거래일 평균 \(formattedPrice(average * 100))%")
                        .mumchitTextStyle(.monoTag)
                        .foregroundStyle(Color.white.opacity(0.7))
                }
                if let position = benchmark.rangePosition {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Color.white.opacity(0.25)).frame(height: 4)
                            Rectangle().fill(MumchitTheme.Palette.yellow)
                                .frame(width: 6, height: 14)
                                .offset(x: max(0, proxy.size.width - 6) * position)
                        }
                        .frame(height: 14)
                    }
                    .frame(height: 14)
                    .accessibilityHidden(true)
                    Text("저가 ← 현재 위치 → 고가")
                        .mumchitTextStyle(.monoTag)
                        .foregroundStyle(Color.white.opacity(0.65))
                        .accessibilityLabel("현재 지수는 고저 범위의 아래에서 \(Int(position * 100))퍼센트 위치")
                }
                Text("고저폭 = (고가 − 저가) ÷ 전일 종가 · 일봉 기준")
                    .mumchitTextStyle(.monoTag)
                    .foregroundStyle(Color.white.opacity(0.6))
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.06))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("market.range.\(benchmark.symbol)")
        }
    }

    private var bondPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("국고채 금리").mumchitTextStyle(.button)
            ForEach(["KR_BOND_3Y", "KR_BOND_10Y"], id: \.self) { symbol in
                let bond = response?.bondYields?.first { $0.symbol == symbol }
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(symbol == "KR_BOND_3Y" ? "3년" : "10년")
                        Spacer()
                        Text(bond?.decimalYield.map { "\(formattedPrice($0))%" } ?? "정보 없음")
                    }
                    .mumchitTextStyle(.body)
                    if let date = MarketServerDate.parse(bond?.timestamp) {
                        Text("\(Self.dayClock.string(from: date)) 기준")
                            .mumchitTextStyle(.monoTag)
                            .foregroundStyle(Color.white.opacity(0.65))
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(MumchitTheme.Spacing.medium)
        .accessibilityIdentifier("market.bonds")
    }

    private var sessionRail: some View {
        Group {
            if usesStackedDataLayout {
                VStack(alignment: .leading, spacing: MumchitTheme.Spacing.small) {
                    sessionStatus
                    Text(hoursLabel)
                        .mumchitTextStyle(.monoTag)
                        .foregroundStyle(Color.white.opacity(0.74))
                }
            } else {
                HStack(spacing: MumchitTheme.Spacing.small) {
                    sessionStatus
                    Rectangle()
                        .fill(Color.white.opacity(0.3))
                        .frame(width: 2, height: 18)
                        .accessibilityHidden(true)
                    Text(hoursLabel)
                        .mumchitTextStyle(.monoTag)
                        .foregroundStyle(Color.white.opacity(0.74))
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, MumchitTheme.Spacing.medium)
        .padding(.vertical, 13)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("market.session")
    }

    private var sessionStatus: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(sessionColor)
                .overlay(Circle().stroke(MumchitTheme.Palette.white, lineWidth: 1.5))
                .frame(width: 11, height: 11)
                .accessibilityHidden(true)
            Text(sessionLabel)
                .mumchitTextStyle(.button)
        }
    }

    @ViewBuilder
    private var overviewBand: some View {
        if usesStackedDataLayout {
            VStack(spacing: 0) {
                overviewMetric(symbol: "KOSPI", label: "KOSPI")
                terminalRule(opacity: 0.22)
                overviewMetric(symbol: "KOSDAQ", label: "KOSDAQ")
                terminalRule(opacity: 0.22)
                exchangeOverview
            }
        } else {
            HStack(alignment: .top, spacing: 0) {
                overviewMetric(symbol: "KOSPI", label: "KOSPI")
                terminalVerticalRule()
                overviewMetric(symbol: "KOSDAQ", label: "KOSDAQ")
                terminalVerticalRule()
                exchangeOverview
            }
        }
    }

    private func overviewMetric(symbol: String, label: String) -> some View {
        let benchmark = benchmark(symbol)
        return VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .mumchitTextStyle(.mono)
                .foregroundStyle(Color.white.opacity(0.78))
            Text(formattedPrice(benchmark?.decimalPrice ?? index(symbol)?.decimalPrice))
                .font(.system(size: overviewPriceSize, weight: .black, design: .monospaced))
                .lineLimit(1)
                .minimumScaleFactor(0.56)
            trendLabel(change: benchmark?.decimalChange, rate: benchmark?.decimalChangeRate)
        }
        .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
        .padding(MumchitTheme.Spacing.medium)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("market.overview.\(symbol)")
    }

    private var exchangeOverview: some View {
        let exchange = response?.exchangeRate
        return VStack(alignment: .leading, spacing: 6) {
            Text("USD/KRW")
                .mumchitTextStyle(.mono)
                .foregroundStyle(Color.white.opacity(0.78))
            Text(formattedPrice(exchange?.decimalRate))
                .font(.system(size: overviewPriceSize, weight: .black, design: .monospaced))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            if let basisPoint = exchange?.decimalBasisPoint {
                Text(signedNumber(basisPoint, suffix: "bp"))
                    .mumchitTextStyle(.mono)
                    .foregroundStyle(trendColor(basisPoint))
                    .lineLimit(1)
            } else {
                Text("정보 없음")
                    .mumchitTextStyle(.monoTag)
                    .foregroundStyle(Color.white.opacity(0.55))
            }
        }
        .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
        .padding(MumchitTheme.Spacing.medium)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("market.exchange-rate")
        .accessibilityLabel("달러 원 환율")
        .accessibilityValue(exchangeAccessibilityValue(exchange))
    }

    private func benchmarkPanel(symbol: String, name: String) -> some View {
        let benchmark = benchmark(symbol)
        let points = chartPoints(benchmark)
        let color = trendColor(benchmark?.decimalChange)

        return VStack(alignment: .leading, spacing: MumchitTheme.Spacing.medium) {
            Group {
                if usesStackedDataLayout {
                    VStack(alignment: .leading, spacing: 8) {
                        benchmarkTitle(symbol: symbol, name: name)
                        benchmarkQuote(symbol: symbol, benchmark: benchmark)
                    }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: MumchitTheme.Spacing.small) {
                        benchmarkTitle(symbol: symbol, name: name)
                        Spacer(minLength: MumchitTheme.Spacing.small)
                        benchmarkQuote(symbol: symbol, benchmark: benchmark)
                    }
                }
            }

            if points.count > 1 {
                Chart(points) { point in
                    LineMark(
                        x: .value("순서", point.position),
                        y: .value("종가", point.value)
                    )
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .square, lineJoin: .miter))
                    .interpolationMethod(.linear)
                }
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .chartLegend(.hidden)
                .frame(height: 72)
                .accessibilityHidden(true)
            } else {
                Text("차트 정보 없음")
                    .mumchitTextStyle(.monoTag)
                    .foregroundStyle(Color.white.opacity(0.55))
                    .frame(maxWidth: .infinity, minHeight: 72, alignment: .center)
            }

            Group {
                if usesStackedDataLayout {
                    VStack(alignment: .leading, spacing: 6) {
                        rangeItem(label: "시", value: benchmark?.decimalOpen)
                        rangeItem(label: "고", value: benchmark?.decimalHigh, color: MumchitTheme.Palette.coral)
                        rangeItem(label: "저", value: benchmark?.decimalLow, color: MumchitTheme.Palette.blue)
                    }
                } else {
                    HStack(spacing: MumchitTheme.Spacing.small) {
                        rangeItem(label: "시", value: benchmark?.decimalOpen)
                        rangeItem(label: "고", value: benchmark?.decimalHigh, color: MumchitTheme.Palette.coral)
                        rangeItem(label: "저", value: benchmark?.decimalLow, color: MumchitTheme.Palette.blue)
                    }
                }
            }
            rangeContextPanel(benchmark)
        }
        .padding(MumchitTheme.Spacing.medium)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("market.benchmark.\(symbol)")
        .accessibilityLabel("\(name) \(symbol), 20일 흐름")
        .accessibilityValue(benchmarkAccessibilityValue(benchmark, fallback: index(symbol)))
    }

    private func benchmarkTitle(symbol: String, name: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(symbol)
                .mumchitTextStyle(.button)
            Text("\(name) · 20일")
                .mumchitTextStyle(.monoTag)
                .foregroundStyle(Color.white.opacity(0.68))
        }
    }

    private func benchmarkQuote(
        symbol: String,
        benchmark: MarketBenchmark?
    ) -> some View {
        VStack(alignment: usesStackedDataLayout ? .leading : .trailing, spacing: 3) {
            Text(formattedPrice(benchmark?.decimalPrice ?? index(symbol)?.decimalPrice))
                .font(.system(size: benchmarkPriceSize, weight: .black, design: .monospaced))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            trendLabel(change: benchmark?.decimalChange, rate: benchmark?.decimalChangeRate)
        }
    }

    private func rangeItem(label: String, value: Decimal?, color: Color = .white) -> some View {
        HStack(spacing: 3) {
            Text(label)
                .foregroundStyle(color)
            Text(formattedPrice(value))
                .foregroundStyle(Color.white.opacity(0.82))
        }
        .mumchitTextStyle(.monoTag)
        .lineLimit(1)
        .minimumScaleFactor(0.68)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var investorFlowPanel: some View {
        let flow = response?.resolvedInvestorFlows.first {
            $0.symbol == selectedFlowSymbol && $0.available
        }
        return VStack(alignment: .leading, spacing: MumchitTheme.Spacing.medium) {
            terminalSectionHeader(title: "투자자 수급") {
                HStack(spacing: 2) {
                    flowSelector(symbol: "KOSPI")
                    flowSelector(symbol: "KOSDAQ")
                }
            }

            if let flow {
                HStack {
                    Text("구분")
                    Spacer()
                    Text("순매수")
                }
                .mumchitTextStyle(.monoTag)
                .foregroundStyle(Color.white.opacity(0.55))

                ForEach(MarketInvestorCategory.allCases, id: \.rawValue) { category in
                    let amount = flow.amounts(for: category)?.decimalNetAmount
                    HStack(spacing: MumchitTheme.Spacing.small) {
                        Text(category.koreanName)
                            .mumchitTextStyle(.body)
                        Spacer(minLength: MumchitTheme.Spacing.small)
                        Text(formattedWonAmount(amount))
                            .mumchitTextStyle(.mono)
                            .foregroundStyle(trendColor(amount))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .padding(.vertical, 7)
                    .overlay(alignment: .bottom) {
                        Rectangle()
                            .fill(Color.white.opacity(0.16))
                            .frame(height: 1)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(category.koreanName) 순매수")
                    .accessibilityValue(formattedWonAmount(amount))
                }

                if let updatedAt = flow.updatedAt.flatMap(MarketServerDate.parse) {
                    Text("수급 기준 \(Self.dayClock.string(from: updatedAt))")
                        .mumchitTextStyle(.monoTag)
                        .foregroundStyle(Color.white.opacity(0.55))
                }
            } else {
                Text("현재 불러올 수 없음")
                    .mumchitTextStyle(.monoTag)
                    .foregroundStyle(Color.white.opacity(0.55))
                    .frame(maxWidth: .infinity, minHeight: 72, alignment: .center)
            }
        }
        .padding(MumchitTheme.Spacing.medium)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("market.investor-flow")
        .accessibilityLabel("\(selectedFlowSymbol) 투자자 수급")
        .accessibilityValue(flow == nil ? "현재 불러올 수 없음" : "개인 외국인 기관 순매수")
    }

    private func flowSelector(symbol: String) -> some View {
        Button(symbol) {
            selectedFlowSymbol = symbol
        }
        .buttonStyle(.plain)
        .mumchitTextStyle(.monoTag)
        .foregroundStyle(
            selectedFlowSymbol == symbol
                ? MumchitTheme.Palette.ink
                : Color.white.opacity(0.68)
        )
        .padding(.horizontal, 9)
        .frame(minHeight: 44)
        .background(
            selectedFlowSymbol == symbol
                ? MumchitTheme.Palette.lime
                : Color.white.opacity(0.1)
        )
        .overlay {
            Rectangle()
                .stroke(Color.white.opacity(0.55), lineWidth: 1.5)
        }
        .accessibilityIdentifier("market.flow.\(symbol)")
        .accessibilityAddTraits(selectedFlowSymbol == symbol ? .isSelected : [])
    }

    private func rankingPanel(
        title: String,
        section: MarketRankingSection?,
        showsTradingAmount: Bool,
        identifier: String
    ) -> some View {
        VStack(alignment: .leading, spacing: MumchitTheme.Spacing.small) {
            terminalSectionHeader(title: title)

            if !usesStackedDataLayout {
                HStack(spacing: 7) {
                    Text("순위").frame(width: 28, alignment: .leading)
                    Text("종목").frame(maxWidth: .infinity, alignment: .leading)
                    Text("현재가 · 등락").frame(width: 92, alignment: .trailing)
                    if showsTradingAmount {
                        Text("거래대금").frame(width: 66, alignment: .trailing)
                    }
                }
                .mumchitTextStyle(.monoTag)
                .foregroundStyle(Color.white.opacity(0.55))
            }

            let rows = section?.available == true ? section?.rows ?? [] : []
            if rows.isEmpty {
                Text(section?.available == false ? "현재 불러올 수 없음" : "집계 정보 없음")
                    .mumchitTextStyle(.monoTag)
                    .foregroundStyle(Color.white.opacity(0.55))
                    .frame(maxWidth: .infinity, minHeight: 52, alignment: .center)
            } else {
                ForEach(rows) { row in
                    rankingRow(row, showsTradingAmount: showsTradingAmount)
                }
            }
        }
        .padding(MumchitTheme.Spacing.medium)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(title)
        .accessibilityValue(rankingAccessibilityValue(section))
    }

    @ViewBuilder
    private func rankingRow(
        _ row: MarketRankingRow,
        showsTradingAmount: Bool
    ) -> some View {
        if usesStackedDataLayout {
            VStack(alignment: .leading, spacing: 7) {
                Text("\(row.rank)위 · \(row.name)")
                    .mumchitTextStyle(.body)
                Text(row.symbol)
                    .mumchitTextStyle(.monoTag)
                    .foregroundStyle(Color.white.opacity(0.55))
                Text(formattedStockPrice(row.decimalPrice, currency: row.currency))
                    .mumchitTextStyle(.mono)
                Text(formattedRate(row.decimalChangeRate))
                    .mumchitTextStyle(.mono)
                    .foregroundStyle(trendColor(row.decimalChangeRate))
                if showsTradingAmount {
                    Text("거래대금 \(formattedWonAmount(row.decimalTradingAmount, showsSign: false))")
                        .mumchitTextStyle(.monoTag)
                        .foregroundStyle(Color.white.opacity(0.7))
                }
            }
            .rankingRule()
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(row.rank)위 \(row.name)")
            .accessibilityValue(
                rankingRowAccessibilityValue(
                    row,
                    showsTradingAmount: showsTradingAmount
                )
            )
            .accessibilityIdentifier("market.ranking-row.\(row.symbol)")
        } else {
            HStack(spacing: 7) {
                Text("\(row.rank)")
                    .mumchitTextStyle(.mono)
                    .frame(width: 28, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name)
                        .mumchitTextStyle(.body)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                    Text(row.symbol)
                        .mumchitTextStyle(.monoTag)
                        .foregroundStyle(Color.white.opacity(0.5))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(formattedStockPrice(row.decimalPrice, currency: row.currency))
                        .foregroundStyle(Color.white)
                    Text(formattedRate(row.decimalChangeRate))
                        .foregroundStyle(trendColor(row.decimalChangeRate))
                }
                .mumchitTextStyle(.monoTag)
                .frame(width: 92, alignment: .trailing)
                if showsTradingAmount {
                    Text(formattedWonAmount(row.decimalTradingAmount, showsSign: false))
                        .mumchitTextStyle(.monoTag)
                        .foregroundStyle(Color.white.opacity(0.78))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(width: 66, alignment: .trailing)
                }
            }
            .rankingRule()
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(row.rank)위 \(row.name)")
            .accessibilityValue(
                rankingRowAccessibilityValue(
                    row,
                    showsTradingAmount: showsTradingAmount
                )
            )
            .accessibilityIdentifier("market.ranking-row.\(row.symbol)")
        }
    }

    private var globalRiskPanel: some View {
        VStack(alignment: .leading, spacing: MumchitTheme.Spacing.medium) {
            terminalSectionHeader(title: "글로벌 자산") {
                Text("환율 · 추종 ETF")
                    .mumchitTextStyle(.monoTag)
                    .foregroundStyle(Color.white.opacity(0.6))
            }

            LazyVGrid(
                columns: Array(
                    repeating: GridItem(.flexible(), spacing: 0),
                    count: dynamicTypeSize.isAccessibilitySize ? 1 : 2
                ),
                spacing: 0
            ) {
                ForEach(globalAssetKeys, id: \.self) { key in
                    globalAssetCell(key: key)
                }
            }
        }
        .padding(MumchitTheme.Spacing.medium)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("market.globals")
    }

    private func globalAssetCell(key: String) -> some View {
        let asset = globalAsset(key)
        let fallback = globalAssetFallback(key)
        let points = asset?.decimalSparkline.enumerated().map { index, value in
            MarketChartPoint(
                position: index,
                value: NSDecimalNumber(decimal: value).doubleValue
            )
        } ?? []

        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(fallback.name)
                    .mumchitTextStyle(.body)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 2)
                Text(asset?.instrumentSymbol ?? fallback.symbol)
                    .mumchitTextStyle(.monoTag)
                    .foregroundStyle(MumchitTheme.Palette.yellow)
                    .lineLimit(1)
            }

            Text(fallback.instrument)
                .mumchitTextStyle(.monoTag)
                .foregroundStyle(Color.white.opacity(0.55))
                .lineLimit(1)
                .minimumScaleFactor(0.65)

            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(formattedStockPrice(asset?.decimalPrice, currency: asset?.currency))
                    .font(.system(size: 17, weight: .black, design: .monospaced))
                    .lineLimit(1)
                    .minimumScaleFactor(0.62)
                Spacer(minLength: 2)
                if asset?.decimalChange != nil || asset?.decimalChangeRate != nil {
                    Text(formattedRate(asset?.decimalChangeRate))
                        .mumchitTextStyle(.monoTag)
                        .foregroundStyle(trendColor(asset?.decimalChangeRate))
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                } else {
                    Text(asset?.representation == "reference_rate" ? "참고" : "—")
                        .mumchitTextStyle(.monoTag)
                        .foregroundStyle(Color.white.opacity(0.5))
                }
            }

            if points.count > 1, !dynamicTypeSize.isAccessibilitySize {
                Chart(points) { point in
                    LineMark(
                        x: .value("일", point.position),
                        y: .value("가격", point.value)
                    )
                    .foregroundStyle(trendColor(asset?.decimalChangeRate))
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .square))
                }
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .chartLegend(.hidden)
                .frame(height: 28)
                .accessibilityHidden(true)
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, minHeight: 108, alignment: .topLeading)
        .overlay {
            Rectangle()
                .stroke(Color.white.opacity(0.2), lineWidth: 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("market.global.\(key)")
        .accessibilityLabel(fallback.name)
        .accessibilityValue(globalAssetAccessibilityValue(asset, fallback: fallback))
    }

    private func terminalSectionHeader<Trailing: View>(
        title: String,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: MumchitTheme.Spacing.small) {
            Text(title)
                .mumchitTextStyle(.button)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: MumchitTheme.Spacing.small)
            trailing()
        }
    }

    private func terminalSectionHeader(title: String) -> some View {
        terminalSectionHeader(title: title) { EmptyView() }
    }

    private func terminalRule(opacity: Double = 0.52) -> some View {
        Rectangle()
            .fill(Color.white.opacity(opacity))
            .frame(height: 1)
            .accessibilityHidden(true)
    }

    private func terminalVerticalRule() -> some View {
        Rectangle()
            .fill(Color.white.opacity(0.28))
            .frame(width: 1)
            .accessibilityHidden(true)
    }

    private var response: MarketMonitorResponse? { marketStore.response }

    private var usesStackedDataLayout: Bool {
        switch dynamicTypeSize {
        case .xxLarge, .xxxLarge,
             .accessibility1, .accessibility2, .accessibility3,
             .accessibility4, .accessibility5:
            return true
        default:
            return false
        }
    }

    private func benchmark(_ symbol: String) -> MarketBenchmark? {
        response?.resolvedBenchmarks.first { $0.symbol == symbol }
    }

    private func index(_ symbol: String) -> MarketIndex? {
        response?.indices.first { $0.symbol == symbol }
    }

    private var sessionLabel: String {
        if marketStore.isLoading, response == nil { return "국내 시장 확인 중" }
        if let response { return "국내 \(response.market.statusLabel)" }
        if marketStore.lastError != nil { return "국내 시장 연결 대기" }
        return "국내 시장 확인 중"
    }

    private var sessionColor: Color {
        if marketStore.lastError != nil, response == nil { return MumchitTheme.Palette.coral }
        guard let response else { return MumchitTheme.Palette.yellow }
        switch response.market.tradingStatus {
        case .preMarket, .regularMarket, .afterMarket:
            return MumchitTheme.Palette.lime
        default:
            return MumchitTheme.Palette.yellow
        }
    }

    private var hoursLabel: String {
        guard let market = response?.market else { return "운영 시간을 불러오는 중" }
        if
            let start = MarketServerDate.parse(market.sessionStart),
            let end = MarketServerDate.parse(market.sessionEnd)
        {
            return "\(Self.clock.string(from: start))–\(Self.clock.string(from: end)) · 서울"
        }
        guard let next = MarketServerDate.parse(market.nextTransitionAt) else {
            return "운영 시간 정보 없음"
        }
        return "다음 운영 \(Self.dayClock.string(from: next))"
    }

    private var updatedLabel: String {
        if marketStore.isLoading, marketStore.response == nil { return "첫 업데이트 중" }
        if let asOf = response?.asOf, let date = MarketServerDate.parse(asOf) {
            return "기준 \(Self.clockWithSeconds.string(from: date))"
        }
        guard let receivedAt = marketStore.receivedAt else { return "자동 갱신 대기" }
        return "확인 \(Self.clockWithSeconds.string(from: receivedAt))"
    }

    private var message: String? {
        guard let response else {
            if marketStore.lastError != nil {
                return "시장 정보 서버에 잠시 연결하지 못했어요. 브레이크 기능에는 영향이 없습니다."
            }
            return nil
        }
        var notices: [String] = []
        if response.stale {
            notices.append("연결이 불안정해 마지막 확인값을 보여줘요.")
        }
        if response.partial {
            notices.append("일부 시장 정보는 불러오지 못했어요. 확인된 값은 계속 표시합니다.")
        }
        guard !notices.isEmpty else { return nil }
        notices.append("브레이크 기능에는 영향이 없습니다.")
        return notices.joined(separator: " ")
    }

    private func monitorMarketWhileVisible() async {
        guard scenePhase == .active else { return }
        await marketStore.refreshAutomaticallyIfNeeded()

        while !Task.isCancelled {
            do {
                try await Task.sleep(
                    nanoseconds: UInt64(MarketPolicy.liveRefreshInterval * 1_000_000_000)
                )
            } catch {
                return
            }
            guard scenePhase == .active, !Task.isCancelled else { return }
            await marketStore.refreshAutomaticallyIfNeeded()
        }
    }

    private func trendLabel(change: Decimal?, rate: Decimal?) -> some View {
        let color = trendColor(change ?? rate)
        return Text("\(signedNumber(change))  \(formattedRate(rate))")
            .mumchitTextStyle(.monoTag)
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.58)
    }

    private func chartPoints(_ benchmark: MarketBenchmark?) -> [MarketChartPoint] {
        (benchmark?.decimalSparkline ?? []).enumerated().map { index, value in
            MarketChartPoint(
                position: index,
                value: NSDecimalNumber(decimal: value).doubleValue
            )
        }
    }

    private func globalAsset(_ key: String) -> MarketGlobalAsset? {
        response?.resolvedGlobalAssets.first { $0.key == key }
    }

    private func globalAssetFallback(
        _ key: String
    ) -> (name: String, symbol: String, instrument: String) {
        switch key {
        case "USD_KRW": return ("달러/원", "USD/KRW", "USD/KRW · 1분 참고 환율")
        case "VIX": return ("VIX 단기선물 ETF", "VIXY", "VIXY · VIX 단기선물 추종")
        case "NASDAQ_FUTURES": return ("나스닥100 ETF", "QQQ", "QQQ · 나스닥100 추종")
        case "NASDAQ": return ("나스닥 종합 ETF", "ONEQ", "ONEQ · 종합지수 추종")
        case "SP500": return ("S&P 500 ETF", "SPY", "SPY · 지수 추종")
        case "SOX": return ("필라델피아 반도체 ETF", "SOXQ", "SOXQ · PHLX 지수 추종")
        case "BITCOIN": return ("비트코인 현물 ETF", "IBIT", "IBIT · 비트코인 현물 추종")
        case "GOLD": return ("금 현물 ETF", "GLD", "GLD · 금 현물 추종")
        default: return (key, key, "대용지표")
        }
    }

    private func globalAssetAccessibilityValue(
        _ asset: MarketGlobalAsset?,
        fallback: (name: String, symbol: String, instrument: String)
    ) -> String {
        guard let asset, let price = asset.decimalPrice else {
            return "\(fallback.instrument), 정보 없음"
        }
        var parts = [
            asset.instrumentName,
            "현재 \(formattedStockPrice(price, currency: asset.currency))"
        ]
        if asset.decimalChangeRate != nil {
            parts.append("전일 대비 \(formattedRate(asset.decimalChangeRate))")
        }
        return parts.joined(separator: ", ")
    }

    private func formattedPrice(_ value: Decimal?) -> String {
        guard let value else { return "—" }
        return Self.number.string(from: value as NSDecimalNumber) ?? "—"
    }

    private func signedNumber(_ value: Decimal?, suffix: String = "") -> String {
        guard let value else { return "—" }
        let number = Self.number.string(from: value as NSDecimalNumber) ?? "—"
        let prefix = value > 0 ? "+" : ""
        return "\(prefix)\(number)\(suffix)"
    }

    private func formattedRate(_ rate: Decimal?) -> String {
        guard let rate else { return "—" }
        let percent = rate * 100
        let number = Self.rate.string(from: percent as NSDecimalNumber) ?? "—"
        return "\(percent > 0 ? "+" : "")\(number)%"
    }

    private func formattedStockPrice(_ value: Decimal?, currency: String?) -> String {
        guard let value else { return "—" }
        let formatted = Self.stockPrice.string(from: value as NSDecimalNumber) ?? "—"
        switch currency {
        case "KRW": return "\(formatted)원"
        case "USD": return "$\(formatted)"
        case let currency? where !currency.isEmpty: return "\(formatted) \(currency)"
        default: return formatted
        }
    }

    private func formattedWonAmount(
        _ value: Decimal?,
        showsSign: Bool = true
    ) -> String {
        guard let value else { return "—" }
        let absolute = value.magnitude
        let sign = showsSign ? (value > 0 ? "+" : value < 0 ? "−" : "") : ""
        if absolute >= 1_000_000_000_000 {
            let scaled = absolute / 1_000_000_000_000
            return "\(sign)\(Self.compactNumber.string(from: scaled as NSDecimalNumber) ?? "—")조"
        }
        if absolute >= 100_000_000 {
            let scaled = absolute / 100_000_000
            return "\(sign)\(Self.compactNumber.string(from: scaled as NSDecimalNumber) ?? "—")억"
        }
        if absolute >= 10_000 {
            let scaled = absolute / 10_000
            return "\(sign)\(Self.compactNumber.string(from: scaled as NSDecimalNumber) ?? "—")만"
        }
        return "\(sign)\(Self.wholeNumber.string(from: absolute as NSDecimalNumber) ?? "—")원"
    }

    private func trendColor(_ value: Decimal?) -> Color {
        guard let value else { return Color.white.opacity(0.58) }
        if value > 0 { return MumchitTheme.Palette.coral }
        if value < 0 { return MumchitTheme.Palette.blue }
        return MumchitTheme.Palette.white
    }

    private func benchmarkAccessibilityValue(
        _ benchmark: MarketBenchmark?,
        fallback: MarketIndex?
    ) -> String {
        let current = formattedPrice(benchmark?.decimalPrice ?? fallback?.decimalPrice)
        guard let benchmark else { return current == "—" ? "정보 없음" : current }
        let sparkline = benchmark.decimalSparkline
        let rangeSummary: String
        if let first = sparkline.first, let last = sparkline.last,
           let high = sparkline.max(), let low = sparkline.min()
        {
            rangeSummary = "20일 시작 \(formattedPrice(first)), 끝 \(formattedPrice(last)), 최고 \(formattedPrice(high)), 최저 \(formattedPrice(low))"
        } else {
            rangeSummary = "20일 흐름 정보 없음"
        }
        return "현재 \(current), 전일 대비 \(signedNumber(benchmark.decimalChange)), \(formattedRate(benchmark.decimalChangeRate)), \(rangeSummary)"
    }

    private func exchangeAccessibilityValue(_ exchange: MarketExchangeRate?) -> String {
        guard let exchange, let rate = exchange.decimalRate else { return "정보 없음" }
        return "현재 \(formattedPrice(rate)), 기준율 대비 \(signedNumber(exchange.decimalBasisPoint, suffix: "bp"))"
    }

    private func rankingAccessibilityValue(_ section: MarketRankingSection?) -> String {
        guard section?.available == true else { return "현재 불러올 수 없음" }
        return "\(section?.rows.count ?? 0)개 종목"
    }

    private func rankingRowAccessibilityValue(
        _ row: MarketRankingRow,
        showsTradingAmount: Bool
    ) -> String {
        var parts = [
            "현재가 \(formattedStockPrice(row.decimalPrice, currency: row.currency))",
            "등락 \(formattedRate(row.decimalChangeRate))"
        ]
        if showsTradingAmount {
            parts.append("거래대금 \(formattedWonAmount(row.decimalTradingAmount, showsSign: false))")
        }
        return parts.joined(separator: ", ")
    }

    private static let number: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter
    }()

    private static let rate: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter
    }()

    private static let stockPrice: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 2
        return formatter
    }()

    private static let compactNumber: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 1
        formatter.maximumFractionDigits = 1
        return formatter
    }()

    private static let wholeNumber: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return formatter
    }()

    private static let eventClock: DateFormatter = dateFormatter("M월 d일 (E) HH:mm")
    private static let clock: DateFormatter = dateFormatter("HH:mm")
    private static let clockWithSeconds: DateFormatter = dateFormatter("HH:mm:ss")
    private static let dayClock: DateFormatter = dateFormatter("M월 d일 HH:mm")

    private static func dateFormatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.timeZone = TimeZone(identifier: "Asia/Seoul")
        formatter.dateFormat = format
        return formatter
    }
}

private struct MarketChartPoint: Identifiable {
    var id: Int { position }
    let position: Int
    let value: Double
}

private extension View {
    func rankingRule() -> some View {
        self
            .padding(.vertical, 8)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(Color.white.opacity(0.15))
                    .frame(height: 1)
                    .accessibilityHidden(true)
            }
    }
}
