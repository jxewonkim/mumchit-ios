import XCTest

final class ProtectionSetupUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testProtectionSetupOpensFromHome() {
        let app = makeApp()
        app.launch()

        let settingsControl = app.buttons["home.protection-settings"]
        XCTAssertTrue(settingsControl.waitForExistence(timeout: 5))
        XCTAssertTrue(settingsControl.isHittable)
        settingsControl.tap()

        // SwiftUI의 접근성 element type은 iOS 버전에 따라 달라질 수 있으므로
        // 고유 identifier를 기준으로 타입에 의존하지 않고 찾는다.
        let title = app.descendants(matching: .any)["protection.setup.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.staticTexts["증권 앱 실행 차단"].exists)
        XCTAssertTrue(app.staticTexts["증권 앱으로 바로 돌아가지 않도록"].exists)
        XCTAssertTrue(app.buttons["Screen Time 연결하기"].exists)
        XCTAssertTrue(app.staticTexts["protection.return-to-release"].exists)
        XCTAssertFalse(app.staticTexts["언제까지 보호하나요?"].exists)

        attachScreenshot(named: "Revision 1 - Protection setup", app: app)
    }

    func testRevisionHomePauseAndQuestions() {
        let app = makeApp()
        app.launch()

        let startButton = app.buttons["home.start-break"]
        XCTAssertTrue(startButton.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(startButton.label, "멈칫. 90초 브레이크 시작")
        XCTAssertTrue(startButton.isHittable)
        XCTAssertLessThanOrEqual(
            abs(startButton.frame.width - startButton.frame.height),
            2,
            "홈의 주 버튼은 원형 기계식 버튼 프레임이어야 합니다."
        )
        XCTAssertGreaterThanOrEqual(startButton.frame.width, 240)
        assertContained(startButton, in: app.windows.firstMatch, horizontalInset: 12)
        XCTAssertTrue(app.buttons["home.open-history"].exists)
        attachScreenshot(named: "Revision 4 - Original pause button", app: app)

        startButton.tap()
        let breathingButton = app.buttons["pause.breathe"]
        XCTAssertTrue(breathingButton.waitForExistence(timeout: 5), app.debugDescription)
        let timer = app.staticTexts["pause.timer"]
        XCTAssertTrue(timer.waitForExistence(timeout: 5), app.debugDescription)
        assertContained(timer, in: app.windows.firstMatch, horizontalInset: 12)
        guard let timerBefore = timerSeconds(from: timer.label) else {
            XCTFail("타이머 값을 읽지 못했습니다: \(timer.label)")
            return
        }
        XCTAssertTrue(app.buttons["pause.force-exit"].exists)
        XCTAssertFalse(app.staticTexts["3초 누르면 브레이크 종료"].exists)
        attachScreenshot(named: "Revision 2 - Active break controls", app: app)

        for _ in 0..<7 {
            breathingButton.tap()
        }
        XCTAssertEqual(breathingButton.value as? String, "브레이크 30초 추가")
        XCTAssertTrue(timer.label.hasPrefix("남은 시간"), timer.label)
        guard let timerAfter = timerSeconds(from: timer.label) else {
            XCTFail("타이머 값을 읽지 못했습니다: \(timer.label)")
            return
        }
        XCTAssertTrue(
            (206...210).contains(timerAfter - timerBefore),
            "7회 입력은 경과 시간을 제외하고 210초를 더해야 합니다: \(timerBefore) → \(timerAfter)"
        )
        assertContained(timer, in: app.windows.firstMatch, horizontalInset: 12)
        attachScreenshot(named: "Revision 2 - Active break plus 210", app: app)

        app.buttons["pause.open-questions"].tap()
        let backButton = app.buttons["questions.back"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.staticTexts["충동적인 마음이\n드는 이유는?"].exists)
        XCTAssertTrue(app.staticTexts["시작할 때를 떠올리면,\n충동은 몇 칸이었나요?"].exists)
        XCTAssertTrue(app.buttons["급등 해서"].exists)
        XCTAssertTrue(app.buttons["급락 해서"].exists)
        XCTAssertTrue(app.buttons["빨리 사고 싶어서"].exists)
        XCTAssertTrue(app.buttons["빨리 팔고 싶어서"].exists)
        XCTAssertFalse(app.staticTexts["선택해서 기록 · 모두 생략 가능"].exists)
        attachScreenshot(named: "Revision 2 - Questions", app: app)

        backButton.tap()
        XCTAssertTrue(breathingButton.waitForExistence(timeout: 5))
        app.buttons["pause.force-exit"].tap()

        let confirmation = app.buttons
            .matching(identifier: "pause.force-exit.confirm")
            .firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 2), app.debugDescription)
        confirmation.tap()
    }

    func testRevisionMarketDashboard() {
        let app = makeApp()
        app.launch()

        let marketButton = app.buttons["home.open-market"]
        XCTAssertTrue(marketButton.waitForExistence(timeout: 5), app.debugDescription)
        marketButton.tap()

        let dashboard = app.descendants(matching: .any)["market.dashboard"]
        XCTAssertTrue(dashboard.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.buttons["다시 확인"].exists)
        XCTAssertFalse(app.staticTexts["15초마다 확인"].exists)
        XCTAssertFalse(app.staticTexts["종목·추천·차트는 보여주지 않아요. 시장이 열렸는지만 가볍게 확인하세요."].exists)
        XCTAssertFalse(app.staticTexts["달러/원은 1분 참고 환율, 나머지는 토스증권에서 조회한 미국 상장 추종 ETF 또는 방향 대용지표예요."].exists)
        XCTAssertFalse(app.staticTexts["토스증권 Open API · ETF 대용지표"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["market.session"].exists)
        let kospiBenchmark = app.descendants(matching: .any)["market.benchmark.KOSPI"]
        let kosdaqBenchmark = app.descendants(matching: .any)["market.benchmark.KOSDAQ"]
        let exchangeRate = app.descendants(matching: .any)["market.exchange-rate"]
        XCTAssertTrue(kospiBenchmark.exists)
        XCTAssertTrue(kosdaqBenchmark.exists)
        XCTAssertTrue(exchangeRate.exists)
        XCTAssertTrue(
            waitForValue(kospiBenchmark, containing: "20일 시작", timeout: 20),
            kospiBenchmark.debugDescription
        )
        XCTAssertTrue(
            waitForValue(kosdaqBenchmark, containing: "20일 시작", timeout: 20),
            kosdaqBenchmark.debugDescription
        )
        XCTAssertTrue(
            waitForValue(exchangeRate, containing: "현재", timeout: 20),
            exchangeRate.debugDescription
        )
        XCTAssertTrue(app.descendants(matching: .any)["market.calendar"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["market.us-session"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["market.range.KOSPI"].exists)
        let calendarToggle = app.buttons["market.toggle-calendar"]
        XCTAssertTrue(calendarToggle.waitForExistence(timeout: 10), app.debugDescription)
        calendarToggle.tap()
        XCTAssertEqual(calendarToggle.value as? String, "펼쳐짐")
        attachScreenshot(named: "Market - Official calendar", app: app)
        calendarToggle.tap()
        attachScreenshot(named: "Market - Context overview", app: app)
        scroll(in: app.scrollViews.firstMatch, untilHittable: app.descendants(matching: .any)["market.range.KOSPI"])
        attachScreenshot(named: "Market - Daily range", app: app)

        let marketScrollView = app.scrollViews.firstMatch
        XCTAssertTrue(marketScrollView.exists, app.debugDescription)

        let investorFlow = app.descendants(matching: .any)["market.investor-flow"]
        scroll(in: marketScrollView, untilHittable: investorFlow)
        XCTAssertTrue(investorFlow.isHittable, app.debugDescription)
        XCTAssertTrue(app.buttons["market.flow.KOSPI"].exists)
        XCTAssertTrue(app.buttons["market.flow.KOSDAQ"].exists)
        XCTAssertEqual(investorFlow.value as? String, "개인 외국인 기관 순매수")
        app.buttons["market.flow.KOSDAQ"].tap()
        XCTAssertTrue(app.buttons["market.flow.KOSDAQ"].isSelected)
        attachScreenshot(named: "Revision 2 - Market investor flow", app: app)

        let globalPanel = app.descendants(matching: .any)["market.globals"]
        scroll(in: marketScrollView, untilHittable: globalPanel)
        XCTAssertTrue(globalPanel.exists, app.debugDescription)
        let globalKeys = [
            "USD_KRW", "VIX", "NASDAQ_FUTURES", "NASDAQ",
            "SP500", "SOX", "BITCOIN", "GOLD"
        ]
        for key in globalKeys {
            let cell = app.descendants(matching: .any)["market.global.\(key)"]
            scroll(in: marketScrollView, untilHittable: cell)
            XCTAssertTrue(cell.exists, "Missing global market item \(key)")
        }
        let gold = app.descendants(matching: .any)["market.global.GOLD"]
        scroll(in: marketScrollView, untilHittable: gold)
        XCTAssertTrue(gold.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertTrue(gold.isHittable, app.debugDescription)
        XCTAssertFalse((gold.value as? String ?? "").contains("정보 없음"))
        attachScreenshot(named: "Revision 3 - Global risk board", app: app)

        XCTAssertTrue(app.descendants(matching: .any)["market.bonds"].exists)
        let disclosure = app.buttons["market.toggle-rankings"]
        scroll(in: marketScrollView, untilHittable: disclosure)
        XCTAssertTrue(disclosure.isHittable)
        XCTAssertFalse(app.descendants(matching: .any)["market.rankings.trading"].exists)
        disclosure.tap()
        let tradingRanking = app.descendants(matching: .any)["market.rankings.trading"]
        scroll(in: marketScrollView, untilHittable: tradingRanking)
        XCTAssertTrue(tradingRanking.isHittable, app.debugDescription)
        XCTAssertEqual(tradingRanking.value as? String, "5개 종목")
        attachScreenshot(named: "Market - Optional rankings", app: app)

        let losers = app.descendants(matching: .any)["market.rankings.losers"]
        scroll(in: marketScrollView, untilHittable: losers)
        XCTAssertTrue(losers.isHittable, app.debugDescription)
        XCTAssertEqual(losers.value as? String, "3개 종목")
        XCTAssertTrue(app.buttons["market.start-break"].isHittable)
        app.buttons["market.start-break"].tap()
        XCTAssertTrue(app.staticTexts["pause.timer"].waitForExistence(timeout: 5))
    }

    func testMarketActionsRemainReachableWithLargeTextAndCollapsedRankings() {
        let app = makeApp()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        let marketButton = app.buttons["home.open-market"]
        XCTAssertTrue(marketButton.waitForExistence(timeout: 5))
        scroll(in: app.scrollViews.firstMatch, untilHittable: marketButton)
        marketButton.tap()

        let startButton = app.buttons["market.start-break"]
        XCTAssertTrue(startButton.waitForExistence(timeout: 5))
        XCTAssertTrue(startButton.isHittable)
        XCTAssertTrue(app.buttons["market.back-home"].isHittable)
        assertContained(startButton, in: app.windows.firstMatch, horizontalInset: 12)
        app.scrollViews.firstMatch.swipeUp()
        XCTAssertTrue(startButton.isHittable)
        XCTAssertFalse(app.descendants(matching: .any)["market.rankings.trading"].exists)
        attachScreenshot(named: "Market - Accessible fixed actions", app: app)

        startButton.tap()
        XCTAssertTrue(app.staticTexts["pause.timer"].waitForExistence(timeout: 5))
    }

    func testCompletedBreakCheckoutAndHistoryDeletion() {
        let app = makeApp()
        app.launch()
        XCTAssertTrue(app.buttons["home.open-history"].waitForExistence(timeout: 5))
        app.buttons["home.open-history"].tap()
        XCTAssertTrue(app.staticTexts["history.empty"].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["history.back-home"].tap()
        let startButton = app.buttons["home.start-break"]
        XCTAssertTrue(startButton.waitForExistence(timeout: 5))
        startButton.tap()
        XCTAssertTrue(app.buttons["pause.open-questions"].waitForExistence(timeout: 5))
        app.buttons["pause.open-questions"].tap()

        let beforeScore = app.buttons["시작할 때를 떠올린 충동 강도 4"]
        scroll(in: app.scrollViews.firstMatch, untilHittable: beforeScore)
        beforeScore.tap()
        let checkoutButton = app.buttons["questions.checkout"]
        scroll(in: app.scrollViews.firstMatch, untilHittable: checkoutButton)
        checkoutButton.tap()
        XCTAssertFalse(app.buttons["checkout.defer"].exists, "90초가 지나기 전에는 체크아웃할 수 없습니다.")

        // 실제 타이머를 기다려 완료 표시와 기록 흐름을 함께 확인한다.
        let completed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "체크아웃으로 →"),
            object: checkoutButton
        )
        XCTAssertEqual(XCTWaiter.wait(for: [completed], timeout: 95), .completed)
        checkoutButton.tap()
        XCTAssertTrue(app.staticTexts["타이머 완료"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["시작할 때 · 회상"].exists)
        attachScreenshot(named: "Checkout - Recalled and current urge", app: app)

        let observedTime = app.staticTexts["checkout.observed-time"]
        scroll(in: app.scrollViews.firstMatch, untilHittable: observedTime)
        XCTAssertTrue(observedTime.isHittable)
        XCTAssertTrue(observedTime.label.hasPrefix("앱 화면에서 확인한 시간"))
        attachScreenshot(named: "Checkout - Observation explanation", app: app)
        app.buttons["checkout.defer"].tap()

        let deleteButton = app.buttons["history.delete-record"].firstMatch
        XCTAssertTrue(deleteButton.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["시작할 때 충동 · 4칸"].exists)
        attachScreenshot(named: "History - Record controls", app: app)
        deleteButton.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 3))
        app.alerts.buttons["취소"].tap()
        XCTAssertTrue(deleteButton.exists, "취소하면 기록이 남아 있어야 합니다.")
        deleteButton.tap()
        let confirmDelete = app.buttons.matching(identifier: "history.confirm-delete").firstMatch
        XCTAssertTrue(confirmDelete.waitForExistence(timeout: 3))
        confirmDelete.tap()
        XCTAssertTrue(app.staticTexts["history.empty"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(deleteButton.exists)
        attachScreenshot(named: "History - Deleted record empty state", app: app)

    }

    func testRevisionHistory() {
        let app = makeApp()
        app.launch()

        let historyButton = app.buttons["home.open-history"]
        XCTAssertTrue(historyButton.waitForExistence(timeout: 5), app.debugDescription)
        historyButton.tap()

        let historyTitle = app.staticTexts["나의 브레이크"]
        XCTAssertTrue(historyTitle.waitForExistence(timeout: 5), app.debugDescription)
        let homeButton = app.descendants(matching: .any)["history.back-home"]
        XCTAssertTrue(homeButton.exists)
        XCTAssertTrue(homeButton.isHittable)
        XCTAssertLessThan(
            abs(homeButton.frame.midY - historyTitle.frame.midY),
            24,
            "홈 버튼은 나의 브레이크 헤더 우측에 있어야 합니다."
        )
        XCTAssertFalse(app.staticTexts["가격 없음"].exists)
        XCTAssertFalse(app.staticTexts["결과가 아니라\n그때의 과정을 봅니다."].exists)
        attachScreenshot(named: "Revision 7 - My breaks home action", app: app)

        homeButton.tap()
        XCTAssertTrue(app.buttons["home.start-break"].waitForExistence(timeout: 5))
    }

    func testRevisionPauseInstructionIsRemoved() {
        let app = makeApp()
        app.launch()

        let startButton = app.buttons["home.start-break"]
        XCTAssertTrue(startButton.waitForExistence(timeout: 5), app.debugDescription)
        startButton.tap()

        XCTAssertTrue(app.staticTexts["pause.timer"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.staticTexts["이 시간에는 어떤 결정도 내리지 않아요"].exists)
        attachScreenshot(named: "Revision 7 - Pause copy removed", app: app)
    }

    func testBackgroundCountdownContinuesAndReturnsToRunningBreak() {
        let app = makeApp()
        app.launch()

        let startButton = app.buttons["home.start-break"]
        XCTAssertTrue(startButton.waitForExistence(timeout: 5), app.debugDescription)
        startButton.tap()

        let timer = app.staticTexts["pause.timer"]
        XCTAssertTrue(timer.waitForExistence(timeout: 5), app.debugDescription)
        guard let before = timerSeconds(from: timer.label) else {
            XCTFail("백그라운드 전 타이머 값을 읽지 못했습니다: \(timer.label)")
            return
        }

        let backgroundStartedAt = Date()
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(
            waitForBackground(app, timeout: 5),
            "홈 화면 진입 뒤 앱이 백그라운드 상태가 되지 않았습니다."
        )
        attachSystemScreenshot(named: "Live Activity - Dynamic Island countdown T0")
        waitForSeconds(6)
        attachSystemScreenshot(named: "Live Activity - Dynamic Island countdown T+6")

        app.activate()
        XCTAssertTrue(timer.waitForExistence(timeout: 5), app.debugDescription)
        guard let after = timerSeconds(from: timer.label) else {
            XCTFail("복귀 후 타이머 값을 읽지 못했습니다: \(timer.label)")
            return
        }

        let elapsed = before - after
        let wallClockElapsed = Int(
            Date().timeIntervalSince(backgroundStartedAt).rounded()
        )
        XCTAssertGreaterThanOrEqual(elapsed, 5)
        XCTAssertLessThanOrEqual(
            abs(elapsed - wallClockElapsed),
            3,
            "카운트다운과 실제 백그라운드 경과 시간이 일치해야 합니다: "
                + "타이머 \(elapsed)초 / 실제 \(wallClockElapsed)초"
        )
        XCTAssertTrue(app.buttons["pause.force-exit"].exists)
        attachScreenshot(named: "Background countdown - resumed", app: app)

        XCUIDevice.shared.press(.home)
        XCTAssertTrue(waitForBackground(app, timeout: 5))
        revealNotificationCenter()
        attachSystemScreenshot(named: "Live Activity - Notification Center glass card")
        app.activate()
        XCTAssertTrue(app.buttons["pause.force-exit"].waitForExistence(timeout: 5))

        app.buttons["pause.force-exit"].tap()
        let confirmation = app.buttons
            .matching(identifier: "pause.force-exit.confirm")
            .firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 2), app.debugDescription)
        confirmation.tap()
    }

    private func makeApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments.append("--uitest-isolated-store")
        return app
    }

    private func attachScreenshot(named name: String, app: XCUIApplication) {
        XCTAssertEqual(app.state, .runningForeground)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    private func attachSystemScreenshot(named name: String) {
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    private func waitForSeconds(_ seconds: TimeInterval) {
        let expectation = expectation(description: "Wait \(seconds) seconds")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: seconds + 1)
    }

    private func revealNotificationCenter() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let window = springboard.windows.firstMatch
        let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.01))
        let end = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
        start.press(forDuration: 0.05, thenDragTo: end)
        waitForSeconds(1)

        let allowButton = springboard.buttons["허용"]
        if allowButton.waitForExistence(timeout: 2) {
            allowButton.tap()
            waitForSeconds(1)
        }
    }

    private func waitForBackground(
        _ app: XCUIApplication,
        timeout: TimeInterval
    ) -> Bool {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(
                format: "state == %d OR state == %d",
                XCUIApplication.State.runningBackground.rawValue,
                XCUIApplication.State.runningBackgroundSuspended.rawValue
            ),
            object: app
        )
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }

    private func assertContained(
        _ element: XCUIElement,
        in window: XCUIElement,
        horizontalInset: CGFloat,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(window.exists, file: file, line: line)
        XCTAssertGreaterThanOrEqual(
            element.frame.minX,
            window.frame.minX + horizontalInset,
            file: file,
            line: line
        )
        XCTAssertLessThanOrEqual(
            element.frame.maxX,
            window.frame.maxX - horizontalInset,
            file: file,
            line: line
        )
    }

    private func scroll(
        in scrollView: XCUIElement,
        untilHittable element: XCUIElement,
        attempts: Int = 12
    ) {
        for _ in 0..<attempts where !element.exists || !element.isHittable {
            scrollView.swipeUp()
        }
    }

    private func timerSeconds(from label: String) -> Int? {
        guard let clock = label.split(separator: " ").last else { return nil }
        let components = clock.split(separator: ":")
        guard
            components.count == 2,
            let minutes = Int(components[0]),
            let seconds = Int(components[1])
        else { return nil }
        return minutes * 60 + seconds
    }

    private func waitForValue(
        _ element: XCUIElement,
        containing fragment: String,
        timeout: TimeInterval
    ) -> Bool {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS %@", fragment),
            object: element
        )
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }
}
