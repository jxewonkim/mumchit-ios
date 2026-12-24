import Foundation
import SwiftData

enum BreakOutcome: String, Codable, CaseIterable, Sendable {
    case proceeded
    case deferred
    case skipped
    case interrupted

    var label: String {
        switch self {
        case .proceeded: "주문 진행"
        case .deferred: "오늘은 보류"
        case .skipped: "직접 종료"
        case .interrupted: "중단됨"
        }
    }
}

enum BreakEntry: String, Codable, CaseIterable, Sendable {
    case manual
    case widget
    case shield
    case notification
}

@Model
final class BreakSessionRecord {
    @Attribute(.unique) var id: UUID
    var startedAt: Date?
    var createdAt: Date
    var plannedSeconds: Int
    var heldSeconds: Int?
    var heldSecondsIsPartial: Bool = false
    var entryRawValue: String
    var mood: String?
    var urgeBefore: Int?
    var urgeAfter: Int?
    var wasInPlan: String?
    var orderMemo: String?
    var outcomeRawValue: String

    init(
        id: UUID = UUID(),
        startedAt: Date?,
        createdAt: Date = Date(),
        plannedSeconds: Int,
        heldSeconds: Int?,
        heldSecondsIsPartial: Bool = false,
        entry: BreakEntry = .manual,
        mood: String? = nil,
        urgeBefore: Int? = nil,
        urgeAfter: Int? = nil,
        wasInPlan: String? = nil,
        orderMemo: String? = nil,
        outcome: BreakOutcome
    ) {
        self.id = id
        self.startedAt = startedAt
        self.createdAt = createdAt
        self.plannedSeconds = plannedSeconds
        self.heldSeconds = heldSeconds
        self.heldSecondsIsPartial = heldSecondsIsPartial
        self.entryRawValue = entry.rawValue
        self.mood = mood
        self.urgeBefore = urgeBefore
        self.urgeAfter = urgeAfter
        self.wasInPlan = wasInPlan
        self.orderMemo = orderMemo
        self.outcomeRawValue = outcome.rawValue
    }

    var outcome: BreakOutcome? {
        BreakOutcome(rawValue: outcomeRawValue)
    }
}

enum BreakClock {
    static func elapsedSeconds(startedAt: Date?, now: Date) -> Int? {
        guard let startedAt else { return nil }
        return max(0, Int(now.timeIntervalSince(startedAt).rounded(.down)))
    }

    static func remainingSeconds(startedAt: Date?, plannedSeconds: Int, now: Date) -> Int {
        guard let elapsed = elapsedSeconds(startedAt: startedAt, now: now) else {
            return max(0, plannedSeconds)
        }
        return max(0, plannedSeconds - elapsed)
    }

    static func recordedHeldSeconds(startedAt: Date?, plannedSeconds: Int, now: Date) -> Int? {
        guard let elapsed = elapsedSeconds(startedAt: startedAt, now: now) else { return nil }
        return min(max(0, plannedSeconds), elapsed)
    }

    static func formatted(seconds: Int) -> String {
        let safeSeconds = max(0, seconds)
        return String(format: "%02d:%02d", safeSeconds / 60, safeSeconds % 60)
    }
}
