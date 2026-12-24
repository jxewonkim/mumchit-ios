import Foundation

@MainActor
protocol BreakLiveActivityControlling: AnyObject {
    func upsert(
        runtimeID: UUID,
        timerStart: Date,
        endDate: Date,
        plannedSeconds: Int,
        extended: Bool
    )
    func end(runtimeID: UUID)
    func endAll()
}

@MainActor
final class NoopBreakLiveActivityController: BreakLiveActivityControlling {
    static let shared = NoopBreakLiveActivityController()

    private init() {}

    func upsert(
        runtimeID: UUID,
        timerStart: Date,
        endDate: Date,
        plannedSeconds: Int,
        extended: Bool
    ) {}

    func end(runtimeID: UUID) {}

    func endAll() {}
}
