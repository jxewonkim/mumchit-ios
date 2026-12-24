import FamilyControls
import Foundation
import ManagedSettings
import Observation

enum ScreenTimeAuthorizationState: Equatable, Sendable {
    case notDetermined
    case approved
    case denied
}

@MainActor
@Observable
final class ScreenTimeProtectionStore: BreakProtectionControlling {
    static let selectionStorageKey = "mumchit.protection.selection.v1"
    static let authorizationGrantedStorageKey = "mumchit.protection.authorization-granted.v1"

    private(set) var authorizationState: ScreenTimeAuthorizationState
    private(set) var selection: FamilyActivitySelection
    private(set) var isShieldConfigured = false
    private(set) var isRequestingAuthorization = false
    private(set) var errorMessage: String?

    @ObservationIgnored private let authorizationCenter: AuthorizationCenter
    @ObservationIgnored private let managedSettingsStore: ManagedSettingsStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var demandedRuntimeID: UUID?

    init(
        authorizationCenter: AuthorizationCenter = .shared,
        managedSettingsStore: ManagedSettingsStore = ManagedSettingsStore(
            named: ManagedSettingsStore.Name("mumchit.break")
        ),
        defaults: UserDefaults = .standard
    ) {
        self.authorizationCenter = authorizationCenter
        self.managedSettingsStore = managedSettingsStore
        self.defaults = defaults
        authorizationState = Self.mapAuthorization(authorizationCenter.authorizationStatus)

        let storedData = defaults.data(forKey: Self.selectionStorageKey)
        if
            let storedData,
            let storedSelection = try? JSONDecoder().decode(
                FamilyActivitySelection.self,
                from: storedData
            )
        {
            selection = storedSelection
        } else {
            selection = FamilyActivitySelection()
            if storedData != nil {
                defaults.removeObject(forKey: Self.selectionStorageKey)
            }
        }
    }

    var isAuthorized: Bool {
        authorizationState == .approved
    }

    var selectedTargetCount: Int {
        selection.applicationTokens.count
            + selection.categoryTokens.count
            + selection.webDomainTokens.count
    }

    var isConfigured: Bool {
        isAuthorized && selectedTargetCount > 0
    }

    var isReadyForProtection: Bool {
        isConfigured
    }

    func requestAuthorization() async -> Bool {
        guard !isRequestingAuthorization else { return false }
        isRequestingAuthorization = true
        errorMessage = nil
        defer { isRequestingAuthorization = false }

        do {
            try await authorizationCenter.requestAuthorization(for: .individual)
            refreshAuthorizationStatus()
            if isAuthorized {
                defaults.set(true, forKey: Self.authorizationGrantedStorageKey)
                applyDemandIfPossible()
                return true
            }
            errorMessage = "Screen Time 권한이 승인되지 않았어요. iPhone 설정에서 다시 확인해 주세요."
            return false
        } catch {
            refreshAuthorizationStatus()
            errorMessage = "Screen Time 권한을 켜지 못했어요. 취소했다면 언제든 다시 시도할 수 있어요."
            return false
        }
    }

    /// `AuthorizationCenter.authorizationStatus` always starts as
    /// `.notDetermined` in a new process. Only users who previously opted in
    /// are re-authorized here, which restores the real status without showing
    /// another sheet when the authorization is still valid.
    func restoreAuthorizationIfNeeded() async {
        let previouslyGranted = defaults.bool(
            forKey: Self.authorizationGrantedStorageKey
        ) || defaults.data(forKey: Self.selectionStorageKey) != nil

        guard previouslyGranted else {
            authorizationState = .notDetermined
            return
        }
        guard authorizationCenter.authorizationStatus == .notDetermined else {
            refreshAuthorizationStatus()
            return
        }
        guard !isRequestingAuthorization else { return }

        isRequestingAuthorization = true
        defer { isRequestingAuthorization = false }
        do {
            try await authorizationCenter.requestAuthorization(for: .individual)
            refreshAuthorizationStatus()
            if isAuthorized {
                defaults.set(true, forKey: Self.authorizationGrantedStorageKey)
            }
        } catch {
            refreshAuthorizationStatus()
            errorMessage = "Screen Time 권한 상태를 확인하지 못했어요. 보호 설정을 다시 확인해 주세요."
        }
    }

    func refreshAuthorizationStatus() {
        authorizationState = Self.mapAuthorization(authorizationCenter.authorizationStatus)
        if isAuthorized {
            applyDemandIfPossible()
        } else if authorizationState == .denied {
            discardSelectionAfterAuthorizationLoss()
        } else {
            removeShield()
        }
    }

    func updateSelection(_ newSelection: FamilyActivitySelection) {
        errorMessage = nil

        do {
            let data = try JSONEncoder().encode(newSelection)
            defaults.set(data, forKey: Self.selectionStorageKey)
            selection = newSelection
        } catch {
            errorMessage = "선택한 보호 대상을 이 기기에 저장하지 못했어요."
            return
        }

        applyDemandIfPossible()
    }

    func clearSelection() {
        selection = FamilyActivitySelection()
        defaults.removeObject(forKey: Self.selectionStorageKey)
        errorMessage = nil
        removeShield()
    }

    func clearError() {
        errorMessage = nil
    }

    func reconcile(
        _ demand: BreakProtectionDemand
    ) -> BreakProtectionReconciliation {
        switch demand {
        case .inactive:
            demandedRuntimeID = nil
            removeShield()
            return .inactive

        case let .active(runtimeID):
            demandedRuntimeID = runtimeID
            authorizationState = Self.mapAuthorization(
                authorizationCenter.authorizationStatus
            )
            guard isAuthorized else {
                removeShield()
                return .authorizationRequired
            }
            guard selectedTargetCount > 0 else {
                removeShield()
                return .selectionRequired
            }
            applyDemandIfPossible()
            return isShieldConfigured ? .applied : .unavailable
        }
    }

    private func applyDemandIfPossible() {
        guard demandedRuntimeID != nil, isConfigured else {
            removeShield()
            return
        }

        let applications = selection.applicationTokens
        let categories = selection.categoryTokens
        let webDomains = selection.webDomainTokens

        managedSettingsStore.shield.applications = applications.isEmpty ? nil : applications
        managedSettingsStore.shield.applicationCategories = categories.isEmpty
            ? nil
            : .specific(categories)
        managedSettingsStore.shield.webDomains = webDomains.isEmpty ? nil : webDomains
        managedSettingsStore.shield.webDomainCategories = categories.isEmpty
            ? nil
            : .specific(categories)
        isShieldConfigured = true
    }

    private func removeShield() {
        managedSettingsStore.clearAllSettings()
        isShieldConfigured = false
    }

    private func discardSelectionAfterAuthorizationLoss() {
        selection = FamilyActivitySelection()
        defaults.removeObject(forKey: Self.selectionStorageKey)
        defaults.removeObject(forKey: Self.authorizationGrantedStorageKey)
        removeShield()
    }

    private static func mapAuthorization(
        _ status: AuthorizationStatus
    ) -> ScreenTimeAuthorizationState {
        if status == .approved {
            return .approved
        }
        if #available(iOS 26.4, *), status == .approvedWithDataAccess {
            return .approved
        }
        return status == .denied ? .denied : .notDetermined
    }
}
