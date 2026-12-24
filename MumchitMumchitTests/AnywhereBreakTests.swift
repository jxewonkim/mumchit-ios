import XCTest
@testable import MumchitMumchit

@MainActor
final class AnywhereBreakTests: XCTestCase {
    func testRequestCenterCoalescesRepeatedRequestsAndConsumesOnce() {
        let center = AnywhereBreakRequestCenter()

        XCTAssertFalse(center.hasPendingStartBreak)
        XCTAssertFalse(center.consumeStartBreak())

        center.requestStartBreak()
        center.requestStartBreak()

        XCTAssertTrue(center.hasPendingStartBreak)
        XCTAssertTrue(center.consumeStartBreak())
        XCTAssertFalse(center.hasPendingStartBreak)
        XCTAssertFalse(center.consumeStartBreak())
    }

    func testExternalTriggerStartsANewNinetySecondBreakWhenNoRuntimeExists() throws {
        let store = AnywhereRuntimeStore()
        let state = AppState(runtimeStore: store)
        let startedAt = Date()

        state.startOrResumeBreakFromExternalTrigger(at: startedAt)

        let snapshot = try XCTUnwrap(store.snapshot)
        XCTAssertEqual(state.screen, .pause)
        XCTAssertEqual(state.plannedSeconds, 90)
        XCTAssertEqual(state.remainingSeconds, 90)
        XCTAssertEqual(snapshot.startedAt, startedAt)
        XCTAssertEqual(
            snapshot.interruptionDeadline,
            startedAt.addingTimeInterval(90)
        )

        state.suspendRuntime(at: startedAt)
    }

    func testRepeatedExternalTriggerDoesNotResetRunningBreakOrAnswers() throws {
        let store = AnywhereRuntimeStore()
        let state = AppState(runtimeStore: store)
        let startedAt = Date()

        state.startBreak(at: startedAt)
        state.showQuestions()
        state.mood = "불안"
        state.urgeBefore = 8
        state.orderMemo = "급등 직후 추격 주문"
        let original = try XCTUnwrap(store.snapshot)

        state.startOrResumeBreakFromExternalTrigger(
            at: startedAt.addingTimeInterval(10)
        )
        state.startOrResumeBreakFromExternalTrigger(
            at: startedAt.addingTimeInterval(15)
        )

        let resumed = try XCTUnwrap(store.snapshot)
        XCTAssertEqual(state.screen, .pause)
        XCTAssertEqual(state.remainingSeconds, 75)
        XCTAssertEqual(resumed.runtimeID, original.runtimeID)
        XCTAssertEqual(resumed.startedAt, original.startedAt)
        XCTAssertEqual(
            resumed.interruptionDeadline,
            original.interruptionDeadline
        )
        XCTAssertEqual(state.mood, "불안")
        XCTAssertEqual(state.urgeBefore, 8)
        XCTAssertEqual(state.orderMemo, "급등 직후 추격 주문")

        state.suspendRuntime(at: startedAt.addingTimeInterval(15))
    }

    func testExternalTriggerPreservesCompletedCheckoutAndAnswers() throws {
        let store = AnywhereRuntimeStore()
        let state = AppState(runtimeStore: store)
        let startedAt = Date()

        state.startBreak(at: startedAt)
        state.mood = "차분"
        state.urgeBefore = 9
        state.urgeAfter = 3
        state.refreshTimer(at: startedAt.addingTimeInterval(90))
        state.openCheckout()
        let completed = try XCTUnwrap(store.snapshot)

        state.startOrResumeBreakFromExternalTrigger(
            at: startedAt.addingTimeInterval(120)
        )

        let reopened = try XCTUnwrap(store.snapshot)
        XCTAssertTrue(state.timerCompleted)
        XCTAssertEqual(state.screen, .checkout)
        XCTAssertEqual(reopened.runtimeID, completed.runtimeID)
        XCTAssertEqual(
            reopened.interruptionDeadline,
            completed.interruptionDeadline
        )
        XCTAssertEqual(state.mood, "차분")
        XCTAssertEqual(state.urgeBefore, 9)
        XCTAssertEqual(state.urgeAfter, 3)
    }
}

private final class AnywhereRuntimeStore: BreakRuntimeSnapshotStoring {
    var snapshot: BreakRuntimeSnapshot?

    func save(_ snapshot: BreakRuntimeSnapshot) throws {
        self.snapshot = snapshot
    }

    func load() -> BreakRuntimeSnapshotLoadResult {
        snapshot.map(BreakRuntimeSnapshotLoadResult.snapshot) ?? .empty
    }

    func remove() {
        snapshot = nil
    }
}
