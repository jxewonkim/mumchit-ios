import ActivityKit
import Foundation
import OSLog

@MainActor
final class SystemBreakLiveActivityController: BreakLiveActivityControlling {
    static let shared = SystemBreakLiveActivityController()

    private let logger = Logger(
        subsystem: "com.jaewonkim.mumchit",
        category: "BreakLiveActivity"
    )
    private var operationTail: Task<Void, Never>?

    private init() {}

    func upsert(
        runtimeID: UUID,
        timerStart: Date,
        endDate: Date,
        plannedSeconds: Int,
        extended: Bool
    ) {
        guard endDate > timerStart else {
            end(runtimeID: runtimeID)
            return
        }

        let state = BreakActivityAttributes.ContentState(
            timerStart: timerStart,
            endDate: endDate,
            plannedSeconds: plannedSeconds,
            extended: extended
        )
        let content = ActivityContent(
            state: state,
            staleDate: endDate,
            relevanceScore: 1
        )

        enqueue { [logger] in
            let activities = Activity<BreakActivityAttributes>.activities
            let matching = activities.filter {
                $0.attributes.runtimeID == runtimeID
            }

            if let activity = matching.first {
                await activity.update(content)
                for duplicate in matching.dropFirst() {
                    await duplicate.end(nil, dismissalPolicy: .immediate)
                }
            } else if ActivityAuthorizationInfo().areActivitiesEnabled {
                do {
                    _ = try Activity.request(
                        attributes: BreakActivityAttributes(runtimeID: runtimeID),
                        content: content,
                        pushType: nil
                    )
                } catch {
                    logger.error(
                        "Live Activity request failed: \(error.localizedDescription, privacy: .public)"
                    )
                }
            }

            for activity in activities where activity.attributes.runtimeID != runtimeID {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    func end(runtimeID: UUID) {
        enqueue {
            for activity in Activity<BreakActivityAttributes>.activities
            where activity.attributes.runtimeID == runtimeID {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    func endAll() {
        enqueue {
            for activity in Activity<BreakActivityAttributes>.activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    /// ActivityKit mutations are asynchronous. Keeping a FIFO tail prevents a
    /// fast add-time/update/end sequence from completing out of order and
    /// putting an older deadline back on the Dynamic Island.
    private func enqueue(
        _ operation: @escaping @MainActor () async -> Void
    ) {
        let previous = operationTail
        operationTail = Task { @MainActor in
            await previous?.value
            await operation()
        }
    }
}
