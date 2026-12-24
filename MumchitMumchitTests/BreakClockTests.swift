import XCTest
@testable import MumchitMumchit

final class BreakClockTests: XCTestCase {
    func testRemainingTimeUsesAbsoluteDates() {
        let startedAt = Date(timeIntervalSince1970: 1_000)

        XCTAssertEqual(
            BreakClock.remainingSeconds(
                startedAt: startedAt,
                plannedSeconds: 90,
                now: Date(timeIntervalSince1970: 1_007.9)
            ),
            83
        )
        XCTAssertEqual(
            BreakClock.remainingSeconds(
                startedAt: startedAt,
                plannedSeconds: 90,
                now: Date(timeIntervalSince1970: 1_120)
            ),
            0
        )
    }

    func testRecordedTimeDoesNotInventAnUnstartedBreak() {
        XCTAssertNil(
            BreakClock.recordedHeldSeconds(
                startedAt: nil,
                plannedSeconds: 90,
                now: Date(timeIntervalSince1970: 1_000)
            )
        )
    }

    func testRecordedTimeIsCappedAtPlannedDuration() {
        let startedAt = Date(timeIntervalSince1970: 1_000)

        XCTAssertEqual(
            BreakClock.recordedHeldSeconds(
                startedAt: startedAt,
                plannedSeconds: 90,
                now: Date(timeIntervalSince1970: 1_007)
            ),
            7
        )
        XCTAssertEqual(
            BreakClock.recordedHeldSeconds(
                startedAt: startedAt,
                plannedSeconds: 90,
                now: Date(timeIntervalSince1970: 1_120)
            ),
            90
        )
    }

    func testTimerFormatting() {
        XCTAssertEqual(BreakClock.formatted(seconds: 90), "01:30")
        XCTAssertEqual(BreakClock.formatted(seconds: 0), "00:00")
        XCTAssertEqual(BreakClock.formatted(seconds: -3), "00:00")
    }
}
