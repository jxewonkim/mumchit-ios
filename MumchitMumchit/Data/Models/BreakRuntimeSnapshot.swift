import Foundation

enum BreakRuntimePhase: String, Codable, CaseIterable, Sendable {
    case pause
    case questions
    case checkout
}

/// 아직 확정되지 않은 브레이크의 온디바이스 스냅샷이다.
///
/// `lastObservedSec`은 앱이 실제로 확인한 마지막 경과 시간이다. 화면의
/// 카운트다운은 `interruptionDeadline`을 기준으로 계속 흐르지만, 기록에는
/// 관측하지 않은 시간을 이 값에 덧붙이지 않는다.
struct BreakRuntimeSnapshot: Codable, Equatable, Sendable {
    let runtimeID: UUID
    let startedAt: Date
    let plannedSeconds: Int
    let extended: Bool
    let timerCompleted: Bool
    let phase: BreakRuntimePhase
    let lastObservedSec: Int?
    let lastSeenAt: Date
    let mood: String?
    let urgeBefore: Int?
    let urgeAfter: Int?
    let wasInPlan: String?
    let orderMemo: String
    let protectionRequested: Bool
    let interruptionDeadline: Date

    init(
        runtimeID: UUID,
        startedAt: Date,
        plannedSeconds: Int,
        extended: Bool,
        timerCompleted: Bool,
        phase: BreakRuntimePhase,
        lastObservedSec: Int?,
        lastSeenAt: Date,
        mood: String?,
        urgeBefore: Int?,
        urgeAfter: Int?,
        wasInPlan: String?,
        orderMemo: String,
        protectionRequested: Bool = false,
        interruptionDeadline: Date? = nil
    ) {
        self.runtimeID = runtimeID
        self.startedAt = startedAt
        self.plannedSeconds = plannedSeconds
        self.extended = extended
        self.timerCompleted = timerCompleted
        self.phase = phase
        self.lastObservedSec = lastObservedSec
        self.lastSeenAt = lastSeenAt
        self.mood = mood
        self.urgeBefore = urgeBefore
        self.urgeAfter = urgeAfter
        self.wasInPlan = wasInPlan
        self.orderMemo = orderMemo
        self.protectionRequested = protectionRequested
        self.interruptionDeadline = interruptionDeadline
            ?? startedAt.addingTimeInterval(Double(plannedSeconds))
    }

    private enum CodingKeys: String, CodingKey {
        case runtimeID
        case startedAt
        case plannedSeconds
        case extended
        case timerCompleted
        case phase
        case lastObservedSec
        case lastSeenAt
        case mood
        case urgeBefore
        case urgeAfter
        case wasInPlan
        case orderMemo
        case protectionRequested
        case interruptionDeadline
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        runtimeID = try container.decode(UUID.self, forKey: .runtimeID)
        startedAt = try container.decode(Date.self, forKey: .startedAt)
        plannedSeconds = try container.decode(Int.self, forKey: .plannedSeconds)
        extended = try container.decode(Bool.self, forKey: .extended)
        timerCompleted = try container.decode(Bool.self, forKey: .timerCompleted)
        phase = try container.decode(BreakRuntimePhase.self, forKey: .phase)
        lastObservedSec = try container.decodeIfPresent(Int.self, forKey: .lastObservedSec)
        lastSeenAt = try container.decode(Date.self, forKey: .lastSeenAt)
        mood = try container.decodeIfPresent(String.self, forKey: .mood)
        urgeBefore = try container.decodeIfPresent(Int.self, forKey: .urgeBefore)
        urgeAfter = try container.decodeIfPresent(Int.self, forKey: .urgeAfter)
        wasInPlan = try container.decodeIfPresent(String.self, forKey: .wasInPlan)
        orderMemo = try container.decode(String.self, forKey: .orderMemo)
        protectionRequested = try container.decodeIfPresent(
            Bool.self,
            forKey: .protectionRequested
        ) ?? false
        interruptionDeadline = try container.decodeIfPresent(
            Date.self,
            forKey: .interruptionDeadline
        ) ?? startedAt.addingTimeInterval(Double(plannedSeconds))
    }
}

enum BreakRuntimeSnapshotLoadResult: Equatable, Sendable {
    case empty
    case snapshot(BreakRuntimeSnapshot)
    case corrupted
}

protocol BreakRuntimeSnapshotStoring {
    func save(_ snapshot: BreakRuntimeSnapshot) throws
    func load() -> BreakRuntimeSnapshotLoadResult
    func remove()
}

final class UserDefaultsBreakRuntimeSnapshotStore: BreakRuntimeSnapshotStoring {
    static let defaultKey = "mumchit.runtime.v1"

    private let defaults: UserDefaults
    private let key: String
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(
        defaults: UserDefaults = .standard,
        key: String = UserDefaultsBreakRuntimeSnapshotStore.defaultKey,
        encoder: JSONEncoder = JSONEncoder(),
        decoder: JSONDecoder = JSONDecoder()
    ) {
        self.defaults = defaults
        self.key = key
        self.encoder = encoder
        self.decoder = decoder
    }

    func save(_ snapshot: BreakRuntimeSnapshot) throws {
        let data = try encoder.encode(snapshot)
        defaults.set(data, forKey: key)
    }

    func load() -> BreakRuntimeSnapshotLoadResult {
        guard defaults.object(forKey: key) != nil else {
            return .empty
        }
        guard let data = defaults.data(forKey: key) else {
            return .corrupted
        }

        do {
            return .snapshot(try decoder.decode(BreakRuntimeSnapshot.self, from: data))
        } catch {
            return .corrupted
        }
    }

    func remove() {
        defaults.removeObject(forKey: key)
    }
}

enum BreakRuntimeRestorationDecision: Equatable, Sendable {
    /// 타이머를 완주했으므로 응답과 화면만 되살린다. 기록은 만들지 않는다.
    case restoreCompleted(BreakRuntimeSnapshot)

    /// 절대 종료시각까지 시간이 남아 있으므로 저장된 화면에서 타이머를 이어 간다.
    case restoreInProgress(BreakRuntimeSnapshot, remainingSeconds: Int)

    /// 불가능하거나 유효하지 않은 조합이다. 기록 없이 런타임만 폐기한다.
    case discardCorrupted
}

enum BreakRuntimeRestorationPolicy {
    static func decide(
        snapshot: BreakRuntimeSnapshot,
        now: Date
    ) -> BreakRuntimeRestorationDecision {
        guard isStructurallyValid(snapshot) else {
            return .discardCorrupted
        }

        // 체크아웃은 타이머 완주 뒤에만 진입할 수 있다.
        guard snapshot.phase != .checkout || snapshot.timerCompleted else {
            return .discardCorrupted
        }

        if snapshot.timerCompleted {
            return .restoreCompleted(snapshot)
        }

        // A foreground checkpoint may observe the final second immediately
        // before the timer-completion state is persisted. Treat the observed
        // full duration as a completion instead of blaming it on interruption.
        if snapshot.lastObservedSec == snapshot.plannedSeconds {
            return .restoreCompleted(completedSnapshot(from: snapshot))
        }

        let remainingSeconds = max(
            0,
            Int(snapshot.interruptionDeadline.timeIntervalSince(now).rounded(.up))
        )

        if remainingSeconds > 0 {
            return .restoreInProgress(snapshot, remainingSeconds: remainingSeconds)
        }

        // The countdown is deadline-based and keeps running in the system Live
        // Activity while the app is suspended. Restore the completed state, but
        // preserve lastObservedSec so a later record can disclose partial
        // observation rather than inventing foreground time.
        return .restoreCompleted(completedSnapshot(from: snapshot))
    }

    private static func isStructurallyValid(_ snapshot: BreakRuntimeSnapshot) -> Bool {
        guard snapshot.plannedSeconds > 0 else { return false }
        guard snapshot.interruptionDeadline >= snapshot.startedAt else { return false }
        guard let observedSeconds = snapshot.lastObservedSec else { return true }
        return (0 ... snapshot.plannedSeconds).contains(observedSeconds)
    }

    private static func completedSnapshot(
        from snapshot: BreakRuntimeSnapshot
    ) -> BreakRuntimeSnapshot {
        BreakRuntimeSnapshot(
            runtimeID: snapshot.runtimeID,
            startedAt: snapshot.startedAt,
            plannedSeconds: snapshot.plannedSeconds,
            extended: snapshot.extended,
            timerCompleted: true,
            phase: snapshot.phase == .pause ? .questions : snapshot.phase,
            lastObservedSec: snapshot.lastObservedSec,
            lastSeenAt: snapshot.lastSeenAt,
            mood: snapshot.mood,
            urgeBefore: snapshot.urgeBefore,
            urgeAfter: snapshot.urgeAfter,
            wasInPlan: snapshot.wasInPlan,
            orderMemo: snapshot.orderMemo,
            protectionRequested: snapshot.protectionRequested,
            interruptionDeadline: snapshot.interruptionDeadline
        )
    }
}
