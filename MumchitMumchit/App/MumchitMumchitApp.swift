import AppIntents
import Foundation
import SwiftData
import SwiftUI

@main
struct MumchitMumchitApp: App {
    @State private var appState: AppState
    @State private var marketStore = MarketStore()
    @State private var protectionStore: ScreenTimeProtectionStore
    private let modelContainer: ModelContainer

    init() {
        MumchitShortcutsProvider.updateAppShortcutParameters()

        let arguments = ProcessInfo.processInfo.arguments

        #if DEBUG
        let usesInMemoryStore = arguments.contains("--uitest-isolated-store")
        #else
        let usesInMemoryStore = false
        #endif
        do {
            if usesInMemoryStore {
                // 기본 저장소와 이름까지 분리해 기존 시뮬레이터 기록을 건드리지 않는다.
                let configuration = ModelConfiguration(
                    "MumchitUITests",
                    isStoredInMemoryOnly: true,
                    cloudKitDatabase: .none
                )
                modelContainer = try ModelContainer(
                    for: BreakSessionRecord.self,
                    configurations: configuration
                )
            } else {
                modelContainer = try ModelContainer(for: BreakSessionRecord.self)
            }
        } catch {
            fatalError("Could not initialize the break record store: \(error.localizedDescription)")
        }

        let runtimeStore: any BreakRuntimeSnapshotStoring
        if usesInMemoryStore {
            let suiteName = "com.jaewonkim.mumchit.uitests"
            guard let defaults = UserDefaults(suiteName: suiteName) else {
                fatalError("Could not create isolated UI-test defaults.")
            }
            defaults.removePersistentDomain(forName: suiteName)
            runtimeStore = UserDefaultsBreakRuntimeSnapshotStore(defaults: defaults)
        } else {
            runtimeStore = UserDefaultsBreakRuntimeSnapshotStore()
        }

        let protectionStore = ScreenTimeProtectionStore()
        _protectionStore = State(initialValue: protectionStore)
        _appState = State(
            initialValue: AppState(
                runtimeStore: runtimeStore,
                protectionController: protectionStore,
                liveActivityController: SystemBreakLiveActivityController.shared
            )
        )
    }

    var body: some Scene {
        WindowGroup {
            AppRootView()
                .environment(appState)
                .environment(marketStore)
                .environment(protectionStore)
                .preferredColorScheme(.light)
        }
        .modelContainer(modelContainer)
    }
}
