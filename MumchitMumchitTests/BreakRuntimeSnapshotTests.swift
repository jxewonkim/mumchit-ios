import XCTest
@testable import MumchitMumchit

final class BreakRuntimeSnapshotTests: XCTestCase {
    func testCodableRoundTripPreservesEveryField() throws {
        let snapshot = makeSnapshot(
            timerCompleted: true,
            phase: .checkout,
            lastObservedSec: 90,
            protectionRequested: true
        )

        let data = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(BreakRuntimeSnapshot.self, from: data)

        XCTAssertEqual(decoded, snapshot)
    }

    func testLegacySnapshotDefaultsNewProtectionFields() throws {
        let snapshot = makeSnapshot(protectionRequested: true)
        let encoded = try JSONEncoder().encode(snapshot)
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        object.removeValue(forKey: "protectionRequested")
        object.removeValue(forKey: "interruptionDeadline")
        let legacyData = try JSONSerialization.data(withJSONObject: object)

        let decoded = try JSONDecoder().decode(
            BreakRuntimeSnapshot.self,
            from: legacyData
        )

        XCTAssertFalse(decoded.protectionRequested)
        XCTAssertEqual(
            decoded.interruptionDeadline,
            decoded.startedAt.addingTimeInterval(Double(decoded.plannedSeconds))
        )
    }

    func testUserDefaultsStoreSavesLoadsAndRemovesSnapshot() throws {
        let fixture = makeStore()
        defer { fixture.defaults.removePersistentDomain(forName: fixture.suiteName) }
        let snapshot = makeSnapshot()

        XCTAssertEqual(fixture.store.load(), .empty)
        try fixture.store.save(snapshot)
        XCTAssertEqual(fixture.store.load(), .snapshot(snapshot))

        fixture.store.remove()
        XCTAssertEqual(fixture.store.load(), .empty)
    }

    func testUserDefaultsStoreReturnsCorruptedWithoutThrowingAndCanDeleteIt() {
        let fixture = makeStore()
        defer { fixture.defaults.removePersistentDomain(forName: fixture.suiteName) }
        fixture.defaults.set(Data("not-json".utf8), forKey: UserDefaultsBreakRuntimeSnapshotStore.defaultKey)

        XCTAssertEqual(fixture.store.load(), .corrupted)

        fixture.store.remove()
        XCTAssertEqual(fixture.store.load(), .empty)
    }

    func testCompletedTimerRestoresInsteadOfCreatingInterruptedRecord() {
        let snapshot = makeSnapshot(
            timerCompleted: true,
            phase: .checkout,
            lastObservedSec: 90
        )

        XCTAssertEqual(
            BreakRuntimeRestorationPolicy.decide(
                snapshot: snapshot,
                now: snapshot.startedAt.addingTimeInterval(600)
            ),
            .restoreCompleted(snapshot)
        )
    }

    func testIncompleteTimerWithWallTimeRemainingRestoresWithRemainingSeconds() {
        let snapshot = makeSnapshot(
            plannedSeconds: 90,
            timerCompleted: false,
            phase: .questions,
            lastObservedSec: 20
        )

        XCTAssertEqual(
            BreakRuntimeRestorationPolicy.decide(
                snapshot: snapshot,
                now: snapshot.startedAt.addingTimeInterval(30.9)
            ),
            .restoreInProgress(snapshot, remainingSeconds: 60)
        )
    }

    func testIncompleteExpiredTimerRestoresCompletedAndPreservesObservation() {
        let snapshot = makeSnapshot(
            plannedSeconds: 90,
            timerCompleted: false,
            phase: .pause,
            lastObservedSec: 22
        )

        guard case let .restoreCompleted(restored) = BreakRuntimeRestorationPolicy.decide(
            snapshot: snapshot,
            now: snapshot.startedAt.addingTimeInterval(300)
        ) else {
            return XCTFail("만료된 절대시각 타이머는 완료 상태로 복원해야 합니다.")
        }
        XCTAssertTrue(restored.timerCompleted)
        XCTAssertEqual(restored.phase, .questions)
        XCTAssertEqual(restored.lastObservedSec, 22)
    }

    func testIncompleteExpiredTimerKeepsMissingObservationAsNilWhenCompleted() {
        let snapshot = makeSnapshot(
            timerCompleted: false,
            phase: .pause,
            lastObservedSec: nil
        )

        guard case let .restoreCompleted(restored) = BreakRuntimeRestorationPolicy.decide(
            snapshot: snapshot,
            now: snapshot.startedAt.addingTimeInterval(91)
        ) else {
            return XCTFail("만료된 절대시각 타이머는 완료 상태로 복원해야 합니다.")
        }
        XCTAssertTrue(restored.timerCompleted)
        XCTAssertNil(restored.lastObservedSec)
    }

    func testIncompleteCheckoutIsDiscardedAsImpossibleState() {
        let snapshot = makeSnapshot(
            timerCompleted: false,
            phase: .checkout,
            lastObservedSec: 40
        )

        XCTAssertEqual(
            BreakRuntimeRestorationPolicy.decide(
                snapshot: snapshot,
                now: snapshot.startedAt.addingTimeInterval(40)
            ),
            .discardCorrupted
        )
    }

    func testInvalidObservedSecondsAreDiscarded() {
        let snapshot = makeSnapshot(
            plannedSeconds: 90,
            timerCompleted: false,
            phase: .pause,
            lastObservedSec: 91
        )

        XCTAssertEqual(
            BreakRuntimeRestorationPolicy.decide(
                snapshot: snapshot,
                now: snapshot.startedAt.addingTimeInterval(40)
            ),
            .discardCorrupted
        )
    }

    private func makeSnapshot(
        plannedSeconds: Int = 90,
        timerCompleted: Bool = false,
        phase: BreakRuntimePhase = .pause,
        lastObservedSec: Int? = 15,
        protectionRequested: Bool = false
    ) -> BreakRuntimeSnapshot {
        let startedAt = Date(timeIntervalSince1970: 1_000)
        return BreakRuntimeSnapshot(
            runtimeID: UUID(uuidString: "89C55C1E-6FD2-4B1A-B890-CBC60A49C2E2")!,
            startedAt: startedAt,
            plannedSeconds: plannedSeconds,
            extended: true,
            timerCompleted: timerCompleted,
            phase: phase,
            lastObservedSec: lastObservedSec,
            lastSeenAt: startedAt.addingTimeInterval(15),
            mood: "불안",
            urgeBefore: 8,
            urgeAfter: 4,
            wasInPlan: "아니요",
            orderMemo: "급등 직후 추격 주문",
            protectionRequested: protectionRequested
        )
    }

    private func makeStore() -> (
        store: UserDefaultsBreakRuntimeSnapshotStore,
        defaults: UserDefaults,
        suiteName: String
    ) {
        let suiteName = "BreakRuntimeSnapshotTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let store = UserDefaultsBreakRuntimeSnapshotStore(defaults: defaults)
        return (store, defaults, suiteName)
    }
}
