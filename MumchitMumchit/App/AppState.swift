import Foundation
import Observation
import SwiftData

@MainActor
@Observable
final class AppState {
    enum Screen: String, Hashable, Codable {
        case home
        case pause
        case questions
        case checkout
        case history
        case market
    }

    var screen: Screen = .home {
        didSet { persistRuntimeIfNeeded() }
    }
    var breakStartedAt: Date?
    var plannedSeconds = 90
    var now = Date()
    var timerCompleted = false
    var extended = false

    var mood: String? {
        didSet { persistRuntimeIfNeeded() }
    }
    var urgeBefore: Int? {
        didSet { persistRuntimeIfNeeded() }
    }
    var urgeAfter: Int? {
        didSet { persistRuntimeIfNeeded() }
    }
    var wasInPlan: String? {
        didSet { persistRuntimeIfNeeded() }
    }
    var orderMemo = "" {
        didSet { persistRuntimeIfNeeded() }
    }

    var toastMessage: String?

    @ObservationIgnored private let runtimeStore: any BreakRuntimeSnapshotStoring
    @ObservationIgnored private let protectionController: any BreakProtectionControlling
    @ObservationIgnored private let liveActivityController: any BreakLiveActivityControlling
    @ObservationIgnored private var runtimeID: UUID?
    @ObservationIgnored private var protectionRequested = false
    @ObservationIgnored private var interruptionDeadline: Date?
    @ObservationIgnored private var observedBaseSeconds: TimeInterval = 0
    @ObservationIgnored private var observationStartedAt: Date?
    @ObservationIgnored private var lastObservedSec: Int?
    @ObservationIgnored private var lastSeenAt: Date?
    @ObservationIgnored private var lastHeartbeatAt: Date?
    @ObservationIgnored private var tickerTask: Task<Void, Never>?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var isRestoring = false
    @ObservationIgnored private var hasRestoredRuntime = false
    @ObservationIgnored private var isSceneActive = false
    @ObservationIgnored private var didReportRuntimeSaveFailure = false

    init(
        runtimeStore: any BreakRuntimeSnapshotStoring = UserDefaultsBreakRuntimeSnapshotStore(),
        protectionController: (any BreakProtectionControlling)? = nil,
        liveActivityController: (any BreakLiveActivityControlling)? = nil
    ) {
        self.runtimeStore = runtimeStore
        self.protectionController = protectionController ?? NoopBreakProtectionController.shared
        self.liveActivityController = liveActivityController ?? NoopBreakLiveActivityController.shared
    }

    var remainingSeconds: Int {
        guard breakStartedAt != nil else { return max(0, plannedSeconds) }
        return remainingSeconds(at: now)
    }

    var elapsedSeconds: Int? {
        elapsedSeconds(at: now)
    }

    var progress: Double {
        guard plannedSeconds > 0, breakStartedAt != nil else { return 0 }
        let elapsed = plannedSeconds - remainingSeconds
        return min(1, Double(elapsed) / Double(plannedSeconds))
    }

    var resultMessage: String? {
        switch (urgeBefore, urgeAfter) {
        case let (.some(before), .some(after)):
            return "\(before)칸 → \(after)칸으로 기록했어요."
        case let (.some(before), .none):
            return "멈추기 전 \(before)칸으로 기록했어요."
        case let (.none, .some(after)):
            return "지금 \(after)칸으로 기록했어요."
        case (.none, .none):
            return nil
        }
    }

    func startBreak(at date: Date = Date()) {
        protectionController.reconcile(.inactive)
        liveActivityController.endAll()
        runtimeStore.remove()
        runtimeID = nil
        resetAnswers()

        runtimeID = UUID()
        protectionRequested = protectionController.isReadyForProtection
        interruptionDeadline = date.addingTimeInterval(90)
        plannedSeconds = 90
        breakStartedAt = date
        now = date
        timerCompleted = false
        extended = false
        observedBaseSeconds = 0
        observationStartedAt = date
        lastObservedSec = nil
        lastSeenAt = date
        lastHeartbeatAt = date
        isSceneActive = true
        isRestoring = true
        screen = .pause
        isRestoring = false
        let didPersist = persistRuntimeIfNeeded(at: date, updateObservation: false)
        if didPersist {
            reconcileProtectionForCurrentRuntime()
            reconcileLiveActivity(timerStart: date)
        } else {
            protectionController.reconcile(.inactive)
        }
        startTicker()
    }

    /// 위젯·제어센터·액션 버튼·Siri에서 들어온 요청을 현재 런타임과 합친다.
    /// 진행 중인 브레이크를 새로 만들거나 초기화하지 않는 것이 핵심이다.
    func startOrResumeBreakFromExternalTrigger(at date: Date = Date()) {
        guard breakStartedAt != nil, runtimeID != nil else {
            startBreak(at: date)
            return
        }

        refreshTimer(at: date)
        if timerCompleted {
            if screen != .checkout {
                screen = .questions
            }
            showToast("끝난 브레이크를 이어서 확인해요.")
            return
        }

        screen = .pause
        showToast("진행 중인 브레이크를 이어갑니다.")
    }

    func showQuestions() {
        guard breakStartedAt != nil else {
            showToast("먼저 브레이크를 시작해 주세요.")
            return
        }
        refreshTimer()
        screen = .questions
    }

    func returnToPause() {
        guard breakStartedAt != nil, !timerCompleted else { return }
        screen = .pause
    }

    func returnToQuestions() {
        guard breakStartedAt != nil else { return }
        screen = .questions
    }

    func openCheckout() {
        refreshTimer()
        guard breakStartedAt != nil else {
            showToast("먼저 브레이크를 시작해 주세요.")
            return
        }
        guard timerCompleted else {
            showToast("브레이크가 끝나면 체크아웃할 수 있어요.")
            return
        }
        screen = .checkout
    }

    func extendBreak(at date: Date = Date()) {
        guard !extended, breakStartedAt != nil else { return }
        let previousDeadline = interruptionDeadline ?? date
        settleObservation(at: min(date, previousDeadline))
        plannedSeconds += 90
        interruptionDeadline = max(previousDeadline, date).addingTimeInterval(90)
        extended = true
        timerCompleted = false
        now = date
        observationStartedAt = date
        lastHeartbeatAt = date
        if persistRuntimeIfNeeded(at: date), interruptionDeadline != nil {
            reconcileProtectionForCurrentRuntime()
            reconcileLiveActivity(timerStart: date)
        }
        startTicker()
        showToast("원해서 90초를 더 이어갑니다.")
    }

    func addBreathingTime(at date: Date = Date()) {
        refreshTimer(at: date)
        guard breakStartedAt != nil, !timerCompleted else { return }
        let previousDeadline = interruptionDeadline ?? date
        settleObservation(at: min(date, previousDeadline))
        plannedSeconds += 30
        interruptionDeadline = max(previousDeadline, date).addingTimeInterval(30)
        timerCompleted = false
        now = date
        observationStartedAt = date
        lastHeartbeatAt = date
        if persistRuntimeIfNeeded(at: date), interruptionDeadline != nil {
            reconcileProtectionForCurrentRuntime()
            reconcileLiveActivity(timerStart: date)
        }
        startTicker()
    }

    func refreshTimer(at date: Date = Date()) {
        now = date
        guard breakStartedAt != nil, !timerCompleted, let interruptionDeadline else { return }

        if date >= interruptionDeadline {
            completeTimer(at: date)
            return
        }

        if lastHeartbeatAt.map({ date.timeIntervalSince($0) >= 5 }) ?? true {
            lastHeartbeatAt = date
            persistRuntimeIfNeeded(at: date)
        }
    }

    func suspendRuntime(at date: Date = Date()) {
        isSceneActive = false
        guard runtimeID != nil, !timerCompleted else {
            stopTicker()
            return
        }
        if let interruptionDeadline, date >= interruptionDeadline {
            completeTimer(at: date)
            return
        }
        settleObservation(at: date)
        persistRuntimeIfNeeded(at: date)
        stopTicker()
    }

    func resumeRuntime(modelContext: ModelContext, at date: Date = Date()) {
        isSceneActive = true
        if !hasRestoredRuntime {
            restoreRuntime(modelContext: modelContext, at: date)
            return
        }

        guard breakStartedAt != nil, runtimeID != nil else {
            protectionController.reconcile(.inactive)
            return
        }
        guard !timerCompleted else {
            protectionController.reconcile(.inactive)
            observationStartedAt = nil
            stopTicker()
            return
        }

        if interruptionDeadline.map({ date >= $0 }) ?? true {
            now = date
            completeTimer(at: date)
            return
        }

        now = date
        observationStartedAt = date
        lastHeartbeatAt = date
        reconcileProtectionForCurrentRuntime()
        reconcileLiveActivity(timerStart: date)
        startTicker()
    }

    func restoreRuntime(
        modelContext: ModelContext,
        at date: Date = Date(),
        isActive: Bool = true
    ) {
        guard !hasRestoredRuntime else { return }
        hasRestoredRuntime = true
        isSceneActive = isActive

        switch runtimeStore.load() {
        case .empty:
            protectionController.reconcile(.inactive)
            liveActivityController.endAll()
            return

        case .corrupted:
            protectionController.reconcile(.inactive)
            liveActivityController.endAll()
            runtimeStore.remove()
            showToast("복원할 수 없는 진행 상태를 안전하게 정리했어요.")

        case let .snapshot(snapshot):
            if (try? persistedRecordExists(id: snapshot.runtimeID, in: modelContext)) == true {
                protectionController.reconcile(.inactive)
                liveActivityController.endAll()
                runtimeStore.remove()
                return
            }

            switch BreakRuntimeRestorationPolicy.decide(snapshot: snapshot, now: date) {
            case let .restoreCompleted(restored):
                apply(restored, at: date)
                persistRuntimeIfNeeded(at: date, updateObservation: false)
                protectionController.reconcile(.inactive)

            case let .restoreInProgress(restored, _):
                apply(restored, at: date)
                reconcileProtectionForCurrentRuntime()
                if isSceneActive {
                    reconcileLiveActivity(timerStart: date)
                    observationStartedAt = date
                    lastHeartbeatAt = date
                    startTicker()
                }

            case .discardCorrupted:
                protectionController.reconcile(.inactive)
                liveActivityController.endAll()
                runtimeStore.remove()
                showToast("복원할 수 없는 진행 상태를 안전하게 정리했어요.")
            }
        }
    }

    func finishEarly(modelContext: ModelContext, at date: Date = Date()) {
        guard breakStartedAt != nil else {
            showToast("시작한 브레이크가 없어요.")
            return
        }

        settleObservation(at: date)
        let record = makeRecord(outcome: .skipped, at: date)
        guard save(record, modelContext: modelContext) else {
            // 사용자가 명시적으로 종료를 택했으므로 기록 실패와 무관하게 해제한다.
            runtimeStore.remove()
            resetRuntimeMemory()
            screen = .home
            return
        }
        runtimeStore.remove()
        resetRuntimeMemory()
        screen = .home
        showToast("직접 종료로 기록했어요.")
    }

    func finishDecision(
        _ outcome: BreakOutcome,
        modelContext: ModelContext,
        at date: Date = Date()
    ) {
        refreshTimer(at: date)
        guard timerCompleted else {
            showToast("브레이크가 끝나면 결정을 기록할 수 있어요.")
            return
        }

        let record = makeRecord(outcome: outcome, at: date)
        guard save(record, modelContext: modelContext) else { return }
        let decisionLabel = outcome == .proceeded ? "주문 진행으로" : "오늘은 보류로"
        runtimeStore.remove()
        resetRuntimeMemory()
        screen = .history
        showToast("\(decisionLabel) 기록했어요.")
    }

    func showToast(_ message: String) {
        toastTask?.cancel()
        toastMessage = message
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }

    private func startTicker() {
        guard isSceneActive, !timerCompleted, observationStartedAt != nil else { return }
        tickerTask?.cancel()
        tickerTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.refreshTimer()
                if self.timerCompleted { return }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
    }

    private func stopTicker() {
        tickerTask?.cancel()
        tickerTask = nil
    }

    private func completeTimer(at date: Date) {
        if let observationStartedAt {
            let observedThrough = min(date, interruptionDeadline ?? date)
            settleObservation(at: max(observationStartedAt, observedThrough))
        } else {
            now = date
        }
        now = date
        timerCompleted = true
        stopTicker()
        persistRuntimeIfNeeded(at: date)
        protectionController.reconcile(.inactive)
        if screen == .pause {
            screen = .questions
        }
        showToast("브레이크가 끝났어요. 원하면 마음 상태를 기록해 보세요.")
    }

    private func settleObservation(at date: Date) {
        if let observationStartedAt {
            observedBaseSeconds += max(0, date.timeIntervalSince(observationStartedAt))
            observedBaseSeconds = min(Double(plannedSeconds), observedBaseSeconds)
            lastObservedSec = Int(observedBaseSeconds.rounded(.down))
            lastSeenAt = date
        }
        self.observationStartedAt = nil
        now = date
    }

    private func observedSeconds(at date: Date) -> TimeInterval {
        let liveSeconds = observationStartedAt.map {
            max(0, date.timeIntervalSince($0))
        } ?? 0
        return min(Double(plannedSeconds), observedBaseSeconds + liveSeconds)
    }

    private var runtimePhase: BreakRuntimePhase? {
        switch screen {
        case .pause: .pause
        case .questions: .questions
        case .checkout: .checkout
        case .home, .history, .market: nil
        }
    }

    @discardableResult
    private func persistRuntimeIfNeeded(
        at date: Date = Date(),
        updateObservation: Bool = true
    ) -> Bool {
        guard
            !isRestoring,
            let runtimeID,
            let breakStartedAt,
            let runtimePhase
        else { return false }

        if updateObservation, observationStartedAt != nil {
            lastObservedSec = Int(observedSeconds(at: date).rounded(.down))
            lastSeenAt = date
        }

        let snapshot = BreakRuntimeSnapshot(
            runtimeID: runtimeID,
            startedAt: breakStartedAt,
            plannedSeconds: plannedSeconds,
            extended: extended,
            timerCompleted: timerCompleted,
            phase: runtimePhase,
            lastObservedSec: lastObservedSec,
            lastSeenAt: lastSeenAt ?? date,
            mood: mood,
            urgeBefore: urgeBefore,
            urgeAfter: urgeAfter,
            wasInPlan: wasInPlan,
            orderMemo: orderMemo,
            protectionRequested: protectionRequested,
            interruptionDeadline: interruptionDeadline
        )

        do {
            try runtimeStore.save(snapshot)
            didReportRuntimeSaveFailure = false
            return true
        } catch {
            if !didReportRuntimeSaveFailure {
                didReportRuntimeSaveFailure = true
                showToast("진행 상태를 이 기기에 저장하지 못했어요.")
            }
            return false
        }
    }

    private func apply(_ snapshot: BreakRuntimeSnapshot, at date: Date) {
        isRestoring = true
        defer { isRestoring = false }

        runtimeID = snapshot.runtimeID
        breakStartedAt = snapshot.startedAt
        plannedSeconds = snapshot.plannedSeconds
        timerCompleted = snapshot.timerCompleted
        extended = snapshot.extended
        mood = snapshot.mood
        urgeBefore = snapshot.urgeBefore
        urgeAfter = snapshot.urgeAfter
        wasInPlan = snapshot.wasInPlan
        orderMemo = snapshot.orderMemo
        protectionRequested = snapshot.protectionRequested
        interruptionDeadline = snapshot.interruptionDeadline
        observedBaseSeconds = Double(snapshot.lastObservedSec ?? 0)
        observationStartedAt = nil
        lastObservedSec = snapshot.lastObservedSec
        lastSeenAt = snapshot.lastSeenAt
        lastHeartbeatAt = date
        now = date

        switch snapshot.phase {
        case .pause:
            screen = snapshot.timerCompleted ? .questions : .pause
        case .questions:
            screen = .questions
        case .checkout:
            screen = .checkout
        }
    }

    private func makeRecord(outcome: BreakOutcome, at date: Date) -> BreakSessionRecord {
        let observed = elapsedSeconds(at: date)
        let wallClockElapsed = wallClockElapsedSeconds(at: date)
        return BreakSessionRecord(
            id: runtimeID ?? UUID(),
            startedAt: breakStartedAt,
            createdAt: date,
            plannedSeconds: plannedSeconds,
            heldSeconds: observed,
            heldSecondsIsPartial: (
                observed.map { $0 < wallClockElapsed } ?? (wallClockElapsed > 0)
            ),
            mood: mood,
            urgeBefore: urgeBefore,
            urgeAfter: urgeAfter,
            wasInPlan: wasInPlan,
            orderMemo: orderMemo.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            outcome: outcome
        )
    }

    private func save(_ record: BreakSessionRecord, modelContext: ModelContext) -> Bool {
        do {
            if try persistedRecordExists(id: record.id, in: modelContext) {
                return true
            }

            modelContext.insert(record)
            try modelContext.save()
            return true
        } catch {
            modelContext.rollback()
            showToast("이 기기에는 기록을 저장하지 못했어요.")
            return false
        }
    }

    private func persistedRecordExists(
        id: UUID,
        in modelContext: ModelContext
    ) throws -> Bool {
        let recordID = id
        var descriptor = FetchDescriptor<BreakSessionRecord>(
            predicate: #Predicate { $0.id == recordID }
        )
        descriptor.fetchLimit = 1
        return try !modelContext.fetch(descriptor).isEmpty
    }

    private func resetRuntimeMemory() {
        stopTicker()
        protectionController.reconcile(.inactive)
        if let runtimeID {
            liveActivityController.end(runtimeID: runtimeID)
        }
        runtimeID = nil
        protectionRequested = false
        interruptionDeadline = nil
        breakStartedAt = nil
        plannedSeconds = 90
        timerCompleted = false
        extended = false
        observedBaseSeconds = 0
        observationStartedAt = nil
        lastObservedSec = nil
        lastSeenAt = nil
        lastHeartbeatAt = nil
        resetAnswers()
    }

    private func resetAnswers() {
        mood = nil
        urgeBefore = nil
        urgeAfter = nil
        wasInPlan = nil
        orderMemo = ""
    }

    private func reconcileProtectionForCurrentRuntime() {
        guard protectionRequested, let runtimeID, !timerCompleted else {
            protectionController.reconcile(.inactive)
            return
        }
        protectionController.reconcile(.active(runtimeID: runtimeID))
    }

    private func remainingSeconds(at date: Date) -> Int {
        guard let interruptionDeadline else { return max(0, plannedSeconds) }
        let remaining = Int(interruptionDeadline.timeIntervalSince(date).rounded(.up))
        return min(plannedSeconds, max(0, remaining))
    }

    private func wallClockElapsedSeconds(at date: Date) -> Int {
        guard breakStartedAt != nil else { return 0 }
        return max(0, plannedSeconds - remainingSeconds(at: date))
    }

    private func elapsedSeconds(at date: Date) -> Int? {
        guard breakStartedAt != nil else { return nil }
        guard lastObservedSec != nil || observationStartedAt != nil else { return nil }
        return min(
            max(0, plannedSeconds),
            Int(observedSeconds(at: date).rounded(.down))
        )
    }

    private func reconcileLiveActivity(timerStart: Date) {
        guard
            let runtimeID,
            let interruptionDeadline,
            !timerCompleted
        else { return }
        liveActivityController.upsert(
            runtimeID: runtimeID,
            timerStart: min(timerStart, interruptionDeadline),
            endDate: interruptionDeadline,
            plannedSeconds: plannedSeconds,
            extended: extended
        )
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
