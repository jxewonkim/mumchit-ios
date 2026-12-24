import Foundation

enum BreakProtectionDemand: Equatable, Sendable {
    case inactive
    case active(runtimeID: UUID)
}

enum BreakProtectionReconciliation: Equatable, Sendable {
    case inactive
    case applied
    case unavailable
    case authorizationRequired
    case selectionRequired
}

@MainActor
protocol BreakProtectionControlling: AnyObject {
    var isReadyForProtection: Bool { get }

    /// Reconciles the system shield with the break runtime's desired state.
    /// Implementations must be idempotent because lifecycle restoration may
    /// request the same state more than once.
    @discardableResult
    func reconcile(
        _ demand: BreakProtectionDemand
    ) -> BreakProtectionReconciliation
}

@MainActor
final class NoopBreakProtectionController: BreakProtectionControlling {
    static let shared = NoopBreakProtectionController()

    private init() {}

    var isReadyForProtection: Bool { false }

    func reconcile(
        _ demand: BreakProtectionDemand
    ) -> BreakProtectionReconciliation {
        demand == .inactive ? .inactive : .unavailable
    }
}
