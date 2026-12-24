import SwiftData
import XCTest
@testable import MumchitMumchit

@MainActor
final class BreakLiveActivityLifecycleTests: XCTestCase {
    func testStartCreatesLiveActivityOnlyAfterRuntimeSaveSucceeds() {
        let events = LiveActivityEventRecorder()
        let liveActivity = RecordingLiveActivityController(events: events)
        let start = Date(timeIntervalSince1970: 1_000)
        let state = AppState(
            runtimeStore: LiveActivityRuntimeStore(events: events),
            liveActivityController: liveActivity
        )

        state.startBreak(at: start)

        XCTAssertEqual(liveActivity.endAllCount, 1)
        XCTAssertEqual(liveActivity.upserts.count, 1)
        XCTAssertEqual(liveActivity.upserts.first?.timerStart, start)
        XCTAssertEqual(liveActivity.upserts.first?.endDate, start.addingTimeInterval(90))
        XCTAssertEqual(liveActivity.upserts.first?.plannedSeconds, 90)
        XCTAssertFalse(liveActivity.upserts.first?.extended ?? true)
        XCTAssertEqual(Array(events.values.prefix(2)), ["runtime.save", "activity.upsert"])
        state.suspendRuntime(at: start)
    }

    func testFailedInitialRuntimeSaveDoesNotCreateLiveActivity() {
        let liveActivity = RecordingLiveActivityController()
        let state = AppState(
            runtimeStore: LiveActivityRuntimeStore(shouldFailSave: true),
            liveActivityController: liveActivity
        )

        state.startBreak(at: Date(timeIntervalSince1970: 1_000))

        XCTAssertTrue(liveActivity.upserts.isEmpty)
        state.suspendRuntime(at: Date(timeIntervalSince1970: 1_000))
    }

    func testAddedTimeUpdatesLiveActivityWithDriftFreeDeadline() {
        let liveActivity = RecordingLiveActivityController()
        let start = Date(timeIntervalSince1970: 1_000)
        let state = AppState(
            runtimeStore: LiveActivityRuntimeStore(),
            liveActivityController: liveActivity
        )
        state.startBreak(at: start)

        state.addBreathingTime(at: start.addingTimeInterval(12.4))
        state.extendBreak(at: start.addingTimeInterval(20.8))

        XCTAssertEqual(liveActivity.upserts.count, 3)
        XCTAssertEqual(liveActivity.upserts[1].endDate, start.addingTimeInterval(120))
        XCTAssertEqual(liveActivity.upserts[1].plannedSeconds, 120)
        XCTAssertEqual(liveActivity.upserts[2].endDate, start.addingTimeInterval(210))
        XCTAssertEqual(liveActivity.upserts[2].plannedSeconds, 210)
        XCTAssertTrue(liveActivity.upserts[2].extended)
        state.suspendRuntime(at: start.addingTimeInterval(21))
    }

    func testCompletionKeepsStatusUntilDecisionThenEndsLiveActivity() throws {
        let liveActivity = RecordingLiveActivityController()
        let start = Date(timeIntervalSince1970: 1_000)
        let state = AppState(
            runtimeStore: LiveActivityRuntimeStore(),
            liveActivityController: liveActivity
        )
        state.startBreak(at: start)
        let runtimeID = try XCTUnwrap(liveActivity.upserts.first?.runtimeID)
        let container = try ModelContainer(
            for: BreakSessionRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )

        state.refreshTimer(at: start.addingTimeInterval(90))

        XCTAssertTrue(liveActivity.endedRuntimeIDs.isEmpty)
        XCTAssertTrue(state.timerCompleted)
        XCTAssertEqual(state.screen, .questions)

        state.finishDecision(
            .deferred,
            modelContext: container.mainContext,
            at: start.addingTimeInterval(91)
        )

        XCTAssertEqual(liveActivity.endedRuntimeIDs, [runtimeID])
    }

    func testCompletedBreakCanRestartTheSameLiveActivityForExtension() {
        let liveActivity = RecordingLiveActivityController()
        let start = Date(timeIntervalSince1970: 1_000)
        let state = AppState(
            runtimeStore: LiveActivityRuntimeStore(),
            liveActivityController: liveActivity
        )

        state.startBreak(at: start)
        state.refreshTimer(at: start.addingTimeInterval(90))
        state.extendBreak(at: start.addingTimeInterval(240))

        XCTAssertTrue(liveActivity.endedRuntimeIDs.isEmpty)
        XCTAssertEqual(liveActivity.upserts.count, 2)
        XCTAssertEqual(liveActivity.upserts.last?.timerStart, start.addingTimeInterval(240))
        XCTAssertEqual(liveActivity.upserts.last?.endDate, start.addingTimeInterval(330))
        XCTAssertEqual(liveActivity.upserts.last?.plannedSeconds, 180)
        XCTAssertTrue(liveActivity.upserts.last?.extended ?? false)
        state.suspendRuntime(at: start.addingTimeInterval(240))
    }

    func testActiveRestoreReconcilesExistingLiveActivity() throws {
        let liveActivity = RecordingLiveActivityController()
        let start = Date(timeIntervalSince1970: 1_000)
        let runtimeID = UUID(uuidString: "53177D10-78D8-4E88-89D0-9EE8094DC633")!
        let snapshot = BreakRuntimeSnapshot(
            runtimeID: runtimeID,
            startedAt: start,
            plannedSeconds: 90,
            extended: false,
            timerCompleted: false,
            phase: .pause,
            lastObservedSec: 12,
            lastSeenAt: start.addingTimeInterval(12),
            mood: nil,
            urgeBefore: nil,
            urgeAfter: nil,
            wasInPlan: nil,
            orderMemo: ""
        )
        let state = AppState(
            runtimeStore: LiveActivityRuntimeStore(snapshot: snapshot),
            liveActivityController: liveActivity
        )
        let container = try ModelContainer(
            for: BreakSessionRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )

        state.restoreRuntime(
            modelContext: container.mainContext,
            at: start.addingTimeInterval(30),
            isActive: true
        )

        XCTAssertEqual(liveActivity.upserts.count, 1)
        XCTAssertEqual(liveActivity.upserts.first?.runtimeID, runtimeID)
        XCTAssertEqual(liveActivity.upserts.first?.endDate, start.addingTimeInterval(90))
        XCTAssertEqual(state.remainingSeconds, 60)
        state.suspendRuntime(at: start.addingTimeInterval(30))
    }

    func testInactiveRestoreWaitsUntilResumeBeforeReconcilingLiveActivity() throws {
        let liveActivity = RecordingLiveActivityController()
        let start = Date(timeIntervalSince1970: 1_000)
        let runtimeID = UUID(uuidString: "E8EB7319-EF5A-4D5C-96CD-C9F67EF10218")!
        let snapshot = BreakRuntimeSnapshot(
            runtimeID: runtimeID,
            startedAt: start,
            plannedSeconds: 90,
            extended: false,
            timerCompleted: false,
            phase: .pause,
            lastObservedSec: 10,
            lastSeenAt: start.addingTimeInterval(10),
            mood: nil,
            urgeBefore: nil,
            urgeAfter: nil,
            wasInPlan: nil,
            orderMemo: ""
        )
        let state = AppState(
            runtimeStore: LiveActivityRuntimeStore(snapshot: snapshot),
            liveActivityController: liveActivity
        )
        let container = try ModelContainer(
            for: BreakSessionRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )

        state.restoreRuntime(
            modelContext: container.mainContext,
            at: start.addingTimeInterval(20),
            isActive: false
        )

        XCTAssertTrue(liveActivity.upserts.isEmpty)

        state.resumeRuntime(
            modelContext: container.mainContext,
            at: start.addingTimeInterval(25)
        )

        XCTAssertEqual(liveActivity.upserts.count, 1)
        XCTAssertEqual(liveActivity.upserts.first?.runtimeID, runtimeID)
        XCTAssertEqual(liveActivity.upserts.first?.endDate, start.addingTimeInterval(90))
        state.suspendRuntime(at: start.addingTimeInterval(25))
    }

    func testFinishingEarlyEndsLiveActivity() throws {
        let liveActivity = RecordingLiveActivityController()
        let start = Date(timeIntervalSince1970: 1_000)
        let state = AppState(
            runtimeStore: LiveActivityRuntimeStore(),
            liveActivityController: liveActivity
        )
        let container = try ModelContainer(
            for: BreakSessionRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )

        state.startBreak(at: start)
        let runtimeID = try XCTUnwrap(liveActivity.upserts.first?.runtimeID)
        state.finishEarly(
            modelContext: container.mainContext,
            at: start.addingTimeInterval(12)
        )

        XCTAssertEqual(liveActivity.endedRuntimeIDs, [runtimeID])
        XCTAssertEqual(state.screen, .home)
    }

    func testEmptyRestoreCleansUpOrphanedLiveActivities() throws {
        let liveActivity = RecordingLiveActivityController()
        let state = AppState(
            runtimeStore: LiveActivityRuntimeStore(),
            liveActivityController: liveActivity
        )
        let container = try ModelContainer(
            for: BreakSessionRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )

        state.restoreRuntime(modelContext: container.mainContext)

        XCTAssertEqual(liveActivity.endAllCount, 1)
        XCTAssertTrue(liveActivity.upserts.isEmpty)
    }
}

@MainActor
private final class RecordingLiveActivityController: BreakLiveActivityControlling {
    struct Upsert: Equatable {
        let runtimeID: UUID
        let timerStart: Date
        let endDate: Date
        let plannedSeconds: Int
        let extended: Bool
    }

    private(set) var upserts: [Upsert] = []
    private(set) var endedRuntimeIDs: [UUID] = []
    private(set) var endAllCount = 0
    private let events: LiveActivityEventRecorder?

    init(events: LiveActivityEventRecorder? = nil) {
        self.events = events
    }

    func upsert(
        runtimeID: UUID,
        timerStart: Date,
        endDate: Date,
        plannedSeconds: Int,
        extended: Bool
    ) {
        events?.values.append("activity.upsert")
        upserts.append(
            Upsert(
                runtimeID: runtimeID,
                timerStart: timerStart,
                endDate: endDate,
                plannedSeconds: plannedSeconds,
                extended: extended
            )
        )
    }

    func end(runtimeID: UUID) {
        endedRuntimeIDs.append(runtimeID)
    }

    func endAll() {
        endAllCount += 1
    }
}

private enum LiveActivityRuntimeStoreError: Error {
    case expectedFailure
}

private final class LiveActivityRuntimeStore: BreakRuntimeSnapshotStoring {
    var snapshot: BreakRuntimeSnapshot?
    let shouldFailSave: Bool
    private let events: LiveActivityEventRecorder?

    init(
        snapshot: BreakRuntimeSnapshot? = nil,
        shouldFailSave: Bool = false,
        events: LiveActivityEventRecorder? = nil
    ) {
        self.snapshot = snapshot
        self.shouldFailSave = shouldFailSave
        self.events = events
    }

    func save(_ snapshot: BreakRuntimeSnapshot) throws {
        if shouldFailSave {
            throw LiveActivityRuntimeStoreError.expectedFailure
        }
        events?.values.append("runtime.save")
        self.snapshot = snapshot
    }

    func load() -> BreakRuntimeSnapshotLoadResult {
        snapshot.map(BreakRuntimeSnapshotLoadResult.snapshot) ?? .empty
    }

    func remove() {
        snapshot = nil
    }
}

private final class LiveActivityEventRecorder {
    var values: [String] = []
}
