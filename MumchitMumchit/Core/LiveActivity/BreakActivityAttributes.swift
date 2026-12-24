import ActivityKit
import Foundation

struct BreakActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let timerStart: Date
        let endDate: Date
        let plannedSeconds: Int
        let extended: Bool

        var timerInterval: ClosedRange<Date> {
            min(timerStart, endDate) ... endDate
        }
    }

    let runtimeID: UUID
}
