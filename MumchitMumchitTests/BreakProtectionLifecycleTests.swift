import SwiftData
import XCTest
@testable import MumchitMumchit

@MainActor
final class BreakProtectionLifecycleTests: XCTestCase {
    func testStartPersistsRuntimeBeforeRequestingProtection() {
        let events = ProtectionEventRecorder()
        let runtimeStore = RecordingRuntimeStore(events: events)
        let protection = RecordingProtectionController(isReady: true, events: events)
        let state = AppState(
            runtimeStore: runtimeStore,
            protectionController: protection
        )

        state.startBreak(at: Date(timeIntervalSince1970: 1_000))

        XCTAssertEqual(events.values.count, 3)
        XCTAssertEqual(events.values[0], "protection.inactive")
        XCTAssertEqual(events.values[1], "runtime.save")
        XCTAssertTrue(events.values[2].hasPrefix("protection.active."))
    }

    func testFailedInitialSnapshotNeverRequestsProtection() {
        let events = ProtectionEventRecorder()
        let runtimeStore = RecordingRuntimeStore(events: events, shouldFailSave: true)
        let protection = RecordingProtectionController(isReady: true, events: events)
        let state = AppState(
            runtimeStore: runtimeStore,
            protectionController: protection
        )

        state.startBreak(at: Date(timeIntervalSince1970: 1_000))

        XCTAssertFalse(events.values.contains { $0.hasPrefix("protection.active.") })
        XCTAssertEqual(protection.demands.last, .inactive)
    }

    func testSuspendingIncompleteBreakKeepsProtectionApplied() {
        let events = ProtectionEventRecorder()
        let runtimeStore = RecordingRuntimeStore(events: events)
        let protection = RecordingProtectionController(isReady: true, events: events)
        let state = AppState(
            runtimeStore: runtimeStore,
            protectionController: protection
        )
        let startedAt = Date(timeIntervalSince1970: 1_000)

        state.startBreak(at: startedAt)
        let demandsBeforeSuspend = protection.demands
        state.suspendRuntime(at: startedAt.addingTimeInterval(42))

        XCTAssertEqual(protection.demands, demandsBeforeSuspend)
        XCTAssertEqual(runtimeStore.snapshot?.lastObservedSec, 42)
    }

    func testCompletingBreakPersistsCompletionThenClearsProtection() {
        let events = ProtectionEventRecorder()
        let runtimeStore = RecordingRuntimeStore(events: events)
        let protection = RecordingProtectionController(isReady: true, events: events)
        let state = AppState(
            runtimeStore: runtimeStore,
            protectionController: protection
        )
        let startedAt = Date(timeIntervalSince1970: 1_000)

        state.startBreak(at: startedAt)
        events.values.removeAll()
        state.refreshTimer(at: startedAt.addingTimeInterval(90))

        let completionSave = try? XCTUnwrap(
            events.values.firstIndex(of: "runtime.save")
        )
        let protectionClear = try? XCTUnwrap(
            events.values.firstIndex(of: "protection.inactive")
        )
        XCTAssertNotNil(completionSave)
        XCTAssertNotNil(protectionClear)
        if let completionSave, let protectionClear {
            XCTAssertLessThan(completionSave, protectionClear)
        }
        XCTAssertTrue(runtimeStore.snapshot?.timerCompleted == true)
        XCTAssertEqual(protection.demands.last, .inactive)
    }

    func testInactiveColdRestoreReappliesRequestedProtectionWithoutStartingClock() throws {
        let startedAt = Date(timeIntervalSince1970: 1_000)
        let snapshot = makeSnapshot(
            startedAt: startedAt,
            protectionRequested: true
        )
        let runtimeStore = RecordingRuntimeStore(snapshot: snapshot)
        let protection = RecordingProtectionController(isReady: true)
        let state = AppState(
            runtimeStore: runtimeStore,
            protectionController: protection
        )
        let container = try makeContainer()

        state.restoreRuntime(
            modelContext: container.mainContext,
            at: startedAt.addingTimeInterval(10),
            isActive: false
        )

        XCTAssertEqual(
            protection.demands.last,
            .active(runtimeID: snapshot.runtimeID)
        )
        XCTAssertEqual(state.elapsedSeconds, snapshot.lastObservedSec)
    }

    func testLegacyRuntimeWithoutProtectionRequestClearsOrphanShield() throws {
        let startedAt = Date(timeIntervalSince1970: 1_000)
        let snapshot = makeSnapshot(
            startedAt: startedAt,
            protectionRequested: false
        )
        let runtimeStore = RecordingRuntimeStore(snapshot: snapshot)
        let protection = RecordingProtectionController(isReady: true)
        let state = AppState(
            runtimeStore: runtimeStore,
            protectionController: protection
        )
        let container = try makeContainer()

        state.restoreRuntime(
            modelContext: container.mainContext,
            at: startedAt.addingTimeInterval(10),
            isActive: false
        )

        XCTAssertEqual(protection.demands.last, .inactive)
        XCTAssertFalse(protection.demands.contains { demand in
            if case .active = demand { return true }
            return false
        })
    }

    func testSuccessfulEarlyExitClearsProtection() throws {
        let runtimeStore = RecordingRuntimeStore()
        let protection = RecordingProtectionController(isReady: true)
        let state = AppState(
            runtimeStore: runtimeStore,
            protectionController: protection
        )
        let container = try makeContainer()
        let startedAt = Date(timeIntervalSince1970: 1_000)

        state.startBreak(at: startedAt)
        state.finishEarly(
            modelContext: container.mainContext,
            at: startedAt.addingTimeInterval(7)
        )

        XCTAssertEqual(protection.demands.last, .inactive)
        XCTAssertEqual(state.screen, .home)
    }

    private func makeSnapshot(
        startedAt: Date,
        protectionRequested: Bool
    ) -> BreakRuntimeSnapshot {
        BreakRuntimeSnapshot(
            runtimeID: UUID(uuidString: "092A7BA4-A35B-4E20-96F4-0EF626EABEA5")!,
            startedAt: startedAt,
            plannedSeconds: 90,
            extended: false,
            timerCompleted: false,
            phase: .pause,
            lastObservedSec: 17,
            lastSeenAt: startedAt.addingTimeInterval(17),
            mood: nil,
            urgeBefore: nil,
            urgeAfter: nil,
            wasInPlan: nil,
            orderMemo: "",
            protectionRequested: protectionRequested
        )
    }

    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: BreakSessionRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }
}

private final class ProtectionEventRecorder {
    var values: [String] = []
}

private enum RecordingRuntimeError: Error {
    case expectedFailure
}

private final class RecordingRuntimeStore: BreakRuntimeSnapshotStoring {
    var snapshot: BreakRuntimeSnapshot?
    let events: ProtectionEventRecorder?
    let shouldFailSave: Bool

    init(
        snapshot: BreakRuntimeSnapshot? = nil,
        events: ProtectionEventRecorder? = nil,
        shouldFailSave: Bool = false
    ) {
        self.snapshot = snapshot
        self.events = events
        self.shouldFailSave = shouldFailSave
    }

    func save(_ snapshot: BreakRuntimeSnapshot) throws {
        events?.values.append("runtime.save")
        if shouldFailSave {
            throw RecordingRuntimeError.expectedFailure
        }
        self.snapshot = snapshot
    }

    func load() -> BreakRuntimeSnapshotLoadResult {
        snapshot.map(BreakRuntimeSnapshotLoadResult.snapshot) ?? .empty
    }

    func remove() {
        snapshot = nil
    }
}

@MainActor
private final class RecordingProtectionController: BreakProtectionControlling {
    let isReadyForProtection: Bool
    let events: ProtectionEventRecorder?
    private(set) var demands: [BreakProtectionDemand] = []

    init(
        isReady: Bool,
        events: ProtectionEventRecorder? = nil
    ) {
        isReadyForProtection = isReady
        self.events = events
    }

    func reconcile(
        _ demand: BreakProtectionDemand
    ) -> BreakProtectionReconciliation {
        demands.append(demand)
        switch demand {
        case .inactive:
            events?.values.append("protection.inactive")
            return .inactive
        case let .active(runtimeID):
            events?.values.append("protection.active.\(runtimeID.uuidString)")
            return .applied
        }
    }
}
