import SwiftData
import XCTest
@testable import MumchitMumchit

@MainActor
final class AppStateRuntimeTests: XCTestCase {
    func testFinishEarlyRecordsOnlySevenObservedSeconds() throws {
        let store = FakeBreakRuntimeSnapshotStore()
        let container = try makeContainer()
        let context = container.mainContext
        let state = AppState(runtimeStore: store)
        let startedAt = Date()

        state.startBreak(at: startedAt)
        state.refreshTimer(at: startedAt.addingTimeInterval(7))
        state.finishEarly(
            modelContext: context,
            at: startedAt.addingTimeInterval(7)
        )

        let record = try XCTUnwrap(fetchRecords(in: context).only)
        XCTAssertEqual(record.heldSeconds, 7)
        XCTAssertFalse(record.heldSecondsIsPartial)
        XCTAssertEqual(record.outcome, .skipped)
        XCTAssertEqual(state.screen, .home)
        XCTAssertEqual(store.load(), .empty)
    }

    func testBackgroundCountdownAdvancesWhileObservedTimeStaysPartial() throws {
        let store = FakeBreakRuntimeSnapshotStore()
        let container = try makeContainer()
        let context = container.mainContext
        let state = AppState(runtimeStore: store)
        let startedAt = Date()
        let suspendedAt = startedAt.addingTimeInterval(42)

        state.startBreak(at: startedAt)
        state.refreshTimer(at: suspendedAt)
        state.suspendRuntime(at: suspendedAt)

        let suspendedSnapshot = try XCTUnwrap(store.snapshot)
        XCTAssertEqual(suspendedSnapshot.lastObservedSec, 42)

        // 20초의 백그라운드 시간은 카운트다운에는 반영하지만 관측치로 위조하지 않는다.
        state.resumeRuntime(
            modelContext: context,
            at: suspendedAt.addingTimeInterval(20)
        )

        XCTAssertEqual(state.remainingSeconds, 28)
        XCTAssertEqual(state.elapsedSeconds, 42)
        XCTAssertEqual(state.screen, .pause)
        XCTAssertTrue(try fetchRecords(in: context).isEmpty)

        state.suspendRuntime(at: suspendedAt.addingTimeInterval(20))
    }

    func testExpiredBackgroundCountdownRestoresCompletedWithoutAutomaticRecord() throws {
        let store = FakeBreakRuntimeSnapshotStore()
        let container = try makeContainer()
        let context = container.mainContext
        let state = AppState(runtimeStore: store)
        let startedAt = Date()
        let suspendedAt = startedAt.addingTimeInterval(42)

        state.startBreak(at: startedAt)
        state.suspendRuntime(at: suspendedAt)
        state.resumeRuntime(
            modelContext: context,
            at: startedAt.addingTimeInterval(102)
        )

        XCTAssertTrue(state.timerCompleted)
        XCTAssertEqual(state.remainingSeconds, 0)
        XCTAssertEqual(state.elapsedSeconds, 42)
        XCTAssertEqual(state.screen, .questions)
        XCTAssertEqual(store.snapshot?.lastObservedSec, 42)
        XCTAssertTrue(store.snapshot?.timerCompleted == true)
        XCTAssertTrue(try fetchRecords(in: context).isEmpty)
    }

    func testCompletedBackgroundBreakRecordsOnlyObservedTimeAsPartial() throws {
        let store = FakeBreakRuntimeSnapshotStore()
        let container = try makeContainer()
        let context = container.mainContext
        let state = AppState(runtimeStore: store)
        let startedAt = Date()

        state.startBreak(at: startedAt)
        state.suspendRuntime(at: startedAt.addingTimeInterval(42))
        state.resumeRuntime(
            modelContext: context,
            at: startedAt.addingTimeInterval(102)
        )
        state.finishDecision(
            .deferred,
            modelContext: context,
            at: startedAt.addingTimeInterval(103)
        )

        let record = try XCTUnwrap(fetchRecords(in: context).only)
        XCTAssertEqual(record.heldSeconds, 42)
        XCTAssertTrue(record.heldSecondsIsPartial)
        XCTAssertEqual(record.outcome, .deferred)
    }

    func testCompletedRestoredBreakKeepsMissingObservationAsNil() throws {
        let startedAt = Date().addingTimeInterval(-180)
        let snapshot = makeSnapshot(
            startedAt: startedAt,
            timerCompleted: false,
            phase: .pause,
            lastObservedSec: nil
        )
        let store = FakeBreakRuntimeSnapshotStore(snapshot: snapshot)
        let container = try makeContainer()
        let context = container.mainContext
        let state = AppState(runtimeStore: store)

        state.restoreRuntime(modelContext: context, at: Date())
        state.mood = "불안"
        XCTAssertNil(store.snapshot?.lastObservedSec)
        state.finishDecision(.deferred, modelContext: context, at: Date())

        let record = try XCTUnwrap(fetchRecords(in: context).only)
        XCTAssertNil(record.heldSeconds)
        XCTAssertTrue(record.heldSecondsIsPartial)
    }

    func testEarlyFinishAfterCompletedRestoreKeepsMissingObservationAsNil() throws {
        let startedAt = Date().addingTimeInterval(-180)
        let snapshot = makeSnapshot(
            startedAt: startedAt,
            timerCompleted: false,
            phase: .pause,
            lastObservedSec: nil
        )
        let store = FakeBreakRuntimeSnapshotStore(snapshot: snapshot)
        let container = try makeContainer()
        let context = container.mainContext
        let state = AppState(runtimeStore: store)

        state.restoreRuntime(modelContext: context, at: Date())
        state.finishEarly(modelContext: context, at: Date())

        let record = try XCTUnwrap(fetchRecords(in: context).only)
        XCTAssertNil(record.heldSeconds)
        XCTAssertTrue(record.heldSecondsIsPartial)
        XCTAssertEqual(record.outcome, .skipped)
    }

    func testQuestionPhaseAndAnswersAreRestoredFromSnapshot() throws {
        let store = FakeBreakRuntimeSnapshotStore()
        let container = try makeContainer()
        let context = container.mainContext
        let startedAt = Date()
        let firstState = AppState(runtimeStore: store)

        firstState.startBreak(at: startedAt)
        firstState.showQuestions()
        firstState.mood = "불안"
        firstState.urgeBefore = 8
        firstState.urgeAfter = 4
        firstState.wasInPlan = "아니요"
        firstState.orderMemo = "급등 직후 추격 주문"
        firstState.suspendRuntime(at: startedAt.addingTimeInterval(12))

        let savedSnapshot = try XCTUnwrap(store.snapshot)
        XCTAssertEqual(savedSnapshot.phase, .questions)
        XCTAssertEqual(savedSnapshot.lastObservedSec, 12)

        let restoredState = AppState(runtimeStore: store)
        restoredState.restoreRuntime(
            modelContext: context,
            at: startedAt.addingTimeInterval(20)
        )

        XCTAssertEqual(restoredState.screen, .questions)
        XCTAssertEqual(restoredState.mood, "불안")
        XCTAssertEqual(restoredState.urgeBefore, 8)
        XCTAssertEqual(restoredState.urgeAfter, 4)
        XCTAssertEqual(restoredState.wasInPlan, "아니요")
        XCTAssertEqual(restoredState.orderMemo, "급등 직후 추격 주문")
        XCTAssertEqual(restoredState.elapsedSeconds, 12)
        XCTAssertTrue(try fetchRecords(in: context).isEmpty)

        restoredState.suspendRuntime(at: startedAt.addingTimeInterval(20))
    }

    func testIncompleteCheckoutSnapshotIsDiscardedWithoutRecord() throws {
        let startedAt = Date()
        let store = FakeBreakRuntimeSnapshotStore(
            snapshot: makeSnapshot(
                startedAt: startedAt,
                timerCompleted: false,
                phase: .checkout,
                lastObservedSec: 40
            )
        )
        let container = try makeContainer()
        let context = container.mainContext
        let state = AppState(runtimeStore: store)

        state.restoreRuntime(
            modelContext: context,
            at: startedAt.addingTimeInterval(40)
        )

        XCTAssertEqual(state.screen, .home)
        XCTAssertEqual(store.removeCount, 1)
        XCTAssertEqual(store.load(), .empty)
        XCTAssertTrue(try fetchRecords(in: context).isEmpty)
    }

    func testSameExpiredRuntimeRestoredTwiceCreatesNoAutomaticRecord() throws {
        let startedAt = Date().addingTimeInterval(-180)
        let snapshot = makeSnapshot(
            startedAt: startedAt,
            timerCompleted: false,
            phase: .questions,
            lastObservedSec: 33
        )
        let store = FakeBreakRuntimeSnapshotStore(snapshot: snapshot)
        let container = try makeContainer()
        let context = container.mainContext

        let firstState = AppState(runtimeStore: store)
        firstState.restoreRuntime(modelContext: context, at: Date())
        XCTAssertTrue(firstState.timerCompleted)
        XCTAssertEqual(firstState.screen, .questions)
        XCTAssertTrue(try fetchRecords(in: context).isEmpty)

        // 완료 상태 저장 직전 전원을 잃어 같은 미완료 스냅샷이 다시 로드된 경우다.
        store.snapshot = snapshot
        let secondState = AppState(runtimeStore: store)
        secondState.restoreRuntime(modelContext: context, at: Date())

        XCTAssertTrue(secondState.timerCompleted)
        XCTAssertEqual(secondState.screen, .questions)
        XCTAssertTrue(try fetchRecords(in: context).isEmpty)
    }

    func testPersistedRecordWinsOverLeftoverRuntimeSnapshot() throws {
        let startedAt = Date(timeIntervalSince1970: 1_000)
        let snapshot = makeSnapshot(
            startedAt: startedAt,
            timerCompleted: true,
            phase: .checkout,
            lastObservedSec: 90
        )
        let store = FakeBreakRuntimeSnapshotStore(snapshot: snapshot)
        let container = try makeContainer()
        let context = container.mainContext
        context.insert(
            BreakSessionRecord(
                id: snapshot.runtimeID,
                startedAt: snapshot.startedAt,
                plannedSeconds: snapshot.plannedSeconds,
                heldSeconds: 90,
                outcome: .deferred
            )
        )
        try context.save()

        let state = AppState(runtimeStore: store)
        state.restoreRuntime(modelContext: context, at: startedAt.addingTimeInterval(91))

        XCTAssertEqual(state.screen, .home)
        XCTAssertEqual(store.load(), .empty)
        XCTAssertEqual(try fetchRecords(in: context).count, 1)
    }

    func testCheckoutGateDistinguishesNotStartedInProgressAndCompleted() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let startedAt = Date()

        let notStarted = AppState(runtimeStore: FakeBreakRuntimeSnapshotStore())
        notStarted.openCheckout()
        XCTAssertEqual(notStarted.screen, .home)
        XCTAssertFalse(notStarted.timerCompleted)

        let inProgress = AppState(runtimeStore: FakeBreakRuntimeSnapshotStore())
        inProgress.startBreak(at: startedAt)
        inProgress.openCheckout()
        XCTAssertEqual(inProgress.screen, .pause)
        XCTAssertFalse(inProgress.timerCompleted)
        inProgress.suspendRuntime(at: startedAt)

        let completed = AppState(runtimeStore: FakeBreakRuntimeSnapshotStore())
        completed.startBreak(at: startedAt)
        completed.refreshTimer(at: startedAt.addingTimeInterval(90))
        XCTAssertTrue(completed.timerCompleted)
        XCTAssertEqual(completed.screen, .questions)

        completed.openCheckout()
        XCTAssertEqual(completed.screen, .checkout)
        XCTAssertTrue(try fetchRecords(in: context).isEmpty)
    }

    func testSuspendAtDeadlineWithoutRefreshPersistsCompletedQuestionsWithoutInterruptedRecord() throws {
        let store = FakeBreakRuntimeSnapshotStore()
        let container = try makeContainer()
        let context = container.mainContext
        let state = AppState(runtimeStore: store)
        let startedAt = Date()

        state.startBreak(at: startedAt)
        state.suspendRuntime(at: startedAt.addingTimeInterval(90))

        let completedSnapshot = try XCTUnwrap(store.snapshot)
        XCTAssertTrue(completedSnapshot.timerCompleted)
        XCTAssertEqual(completedSnapshot.phase, .questions)
        XCTAssertEqual(completedSnapshot.lastObservedSec, 90)
        XCTAssertEqual(state.screen, .questions)
        XCTAssertTrue(state.timerCompleted)
        XCTAssertTrue(try fetchRecords(in: context).isEmpty)

        // 이후 벽시계가 더 지나도 완주 스냅샷을 interrupted로 오분류하지 않는다.
        let restoredState = AppState(runtimeStore: store)
        restoredState.restoreRuntime(
            modelContext: context,
            at: startedAt.addingTimeInterval(180),
            isActive: false
        )

        XCTAssertEqual(restoredState.screen, .questions)
        XCTAssertTrue(restoredState.timerCompleted)
        XCTAssertTrue(try fetchRecords(in: context).isEmpty)
    }

    func testInactiveRestoreDoesNotObserveTimeUntilResume() throws {
        let startedAt = Date()
        let initialSnapshot = makeSnapshot(
            startedAt: startedAt,
            timerCompleted: false,
            phase: .questions,
            lastObservedSec: 17
        )
        let store = FakeBreakRuntimeSnapshotStore(snapshot: initialSnapshot)
        let container = try makeContainer()
        let context = container.mainContext
        let state = AppState(runtimeStore: store)
        let restoredAt = startedAt.addingTimeInterval(10)

        state.restoreRuntime(
            modelContext: context,
            at: restoredAt,
            isActive: false
        )

        XCTAssertEqual(state.elapsedSeconds, 17)
        XCTAssertEqual(state.remainingSeconds, 80)
        XCTAssertEqual(store.snapshot?.lastObservedSec, 17)

        // 벽시계 카운트다운은 흐르지만 비활성 구간은 관측으로 기록하지 않는다.
        let resumedAt = restoredAt.addingTimeInterval(20)
        state.refreshTimer(at: resumedAt)
        XCTAssertEqual(state.elapsedSeconds, 17)
        XCTAssertEqual(state.remainingSeconds, 60)
        XCTAssertEqual(store.snapshot?.lastObservedSec, 17)

        state.resumeRuntime(modelContext: context, at: resumedAt)
        state.refreshTimer(at: resumedAt.addingTimeInterval(6))

        XCTAssertEqual(state.elapsedSeconds, 23)
        XCTAssertEqual(state.remainingSeconds, 54)
        XCTAssertEqual(store.snapshot?.lastObservedSec, 23)
        XCTAssertTrue(try fetchRecords(in: context).isEmpty)

        state.suspendRuntime(at: resumedAt.addingTimeInterval(6))
    }

    func testLateExtensionGetsANewNinetySecondInterruptionDeadline() throws {
        let store = FakeBreakRuntimeSnapshotStore()
        let container = try makeContainer()
        let context = container.mainContext
        let state = AppState(runtimeStore: store)
        let startedAt = Date(timeIntervalSince1970: 1_000)

        state.startBreak(at: startedAt)
        state.refreshTimer(at: startedAt.addingTimeInterval(90))
        XCTAssertTrue(state.timerCompleted)

        let extendedAt = startedAt.addingTimeInterval(240)
        state.extendBreak(at: extendedAt)
        state.suspendRuntime(at: extendedAt.addingTimeInterval(10))
        let extendedSnapshot = try XCTUnwrap(store.snapshot)

        XCTAssertEqual(
            extendedSnapshot.interruptionDeadline,
            extendedAt.addingTimeInterval(90)
        )

        state.resumeRuntime(
            modelContext: context,
            at: extendedAt.addingTimeInterval(20)
        )

        XCTAssertFalse(state.timerCompleted)
        XCTAssertEqual(state.screen, .questions)
        XCTAssertTrue(try fetchRecords(in: context).isEmpty)
        state.suspendRuntime(at: extendedAt.addingTimeInterval(20))
    }

    func testAddingBreathingTimeRepeatedlyAccumulatesAndPersistsRemainingDeadline() throws {
        let store = FakeBreakRuntimeSnapshotStore()
        let state = AppState(runtimeStore: store)
        let startedAt = Date(timeIntervalSince1970: 1_000)

        state.startBreak(at: startedAt)

        let firstAddedAt = startedAt.addingTimeInterval(12)
        state.addBreathingTime(at: firstAddedAt)

        XCTAssertEqual(state.plannedSeconds, 120)
        XCTAssertEqual(state.elapsedSeconds, 12)
        XCTAssertEqual(state.remainingSeconds, 108)

        let firstSnapshot = try XCTUnwrap(store.snapshot)
        XCTAssertEqual(firstSnapshot.plannedSeconds, 120)
        XCTAssertEqual(firstSnapshot.lastObservedSec, 12)
        XCTAssertEqual(
            firstSnapshot.interruptionDeadline,
            firstAddedAt.addingTimeInterval(108)
        )
        XCTAssertFalse(firstSnapshot.timerCompleted)
        XCTAssertFalse(firstSnapshot.extended)

        let secondAddedAt = startedAt.addingTimeInterval(20)
        state.addBreathingTime(at: secondAddedAt)

        XCTAssertEqual(state.plannedSeconds, 150)
        XCTAssertEqual(state.elapsedSeconds, 20)
        XCTAssertEqual(state.remainingSeconds, 130)

        let secondSnapshot = try XCTUnwrap(store.snapshot)
        XCTAssertEqual(secondSnapshot.plannedSeconds, 150)
        XCTAssertEqual(secondSnapshot.lastObservedSec, 20)
        XCTAssertEqual(
            secondSnapshot.interruptionDeadline,
            secondAddedAt.addingTimeInterval(130)
        )
        XCTAssertFalse(secondSnapshot.timerCompleted)
        XCTAssertFalse(secondSnapshot.extended)

        // 새 구간도 계속 관측되어야 하며 90초 1회 연장 플래그는 소비하지 않는다.
        let refreshedAt = secondAddedAt.addingTimeInterval(5)
        state.refreshTimer(at: refreshedAt)
        XCTAssertEqual(state.elapsedSeconds, 25)
        XCTAssertEqual(state.remainingSeconds, 125)
        XCTAssertEqual(store.snapshot?.lastObservedSec, 25)
        XCTAssertFalse(state.extended)

        state.suspendRuntime(at: refreshedAt)
    }

    func testBreathingTimeCannotRestartACompletedBreak() {
        let state = AppState(runtimeStore: FakeBreakRuntimeSnapshotStore())
        let startedAt = Date(timeIntervalSince1970: 1_000)

        state.startBreak(at: startedAt)
        state.refreshTimer(at: startedAt.addingTimeInterval(90))
        state.addBreathingTime(at: startedAt.addingTimeInterval(91))

        XCTAssertTrue(state.timerCompleted)
        XCTAssertEqual(state.plannedSeconds, 90)
        XCTAssertEqual(state.remainingSeconds, 0)
        XCTAssertEqual(state.screen, .questions)
    }

    private func makeContainer() throws -> ModelContainer {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        return try ModelContainer(
            for: BreakSessionRecord.self,
            configurations: configuration
        )
    }

    private func fetchRecords(in context: ModelContext) throws -> [BreakSessionRecord] {
        try context.fetch(FetchDescriptor<BreakSessionRecord>())
    }

    private func makeSnapshot(
        startedAt: Date,
        timerCompleted: Bool,
        phase: BreakRuntimePhase,
        lastObservedSec: Int?
    ) -> BreakRuntimeSnapshot {
        BreakRuntimeSnapshot(
            runtimeID: UUID(uuidString: "C5E24325-043E-4AB4-9F92-1C326A9F258B")!,
            startedAt: startedAt,
            plannedSeconds: 90,
            extended: false,
            timerCompleted: timerCompleted,
            phase: phase,
            lastObservedSec: lastObservedSec,
            lastSeenAt: startedAt.addingTimeInterval(Double(lastObservedSec ?? 0)),
            mood: "불안",
            urgeBefore: 8,
            urgeAfter: 4,
            wasInPlan: "아니요",
            orderMemo: "급등 직후 추격 주문"
        )
    }
}

private final class FakeBreakRuntimeSnapshotStore: BreakRuntimeSnapshotStoring {
    var snapshot: BreakRuntimeSnapshot?
    private(set) var saveCount = 0
    private(set) var removeCount = 0

    init(snapshot: BreakRuntimeSnapshot? = nil) {
        self.snapshot = snapshot
    }

    func save(_ snapshot: BreakRuntimeSnapshot) throws {
        self.snapshot = snapshot
        saveCount += 1
    }

    func load() -> BreakRuntimeSnapshotLoadResult {
        snapshot.map(BreakRuntimeSnapshotLoadResult.snapshot) ?? .empty
    }

    func remove() {
        snapshot = nil
        removeCount += 1
    }
}

private extension Array {
    var only: Element? {
        count == 1 ? first : nil
    }
}
