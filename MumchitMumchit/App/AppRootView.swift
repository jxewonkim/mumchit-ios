import Combine
import SwiftData
import SwiftUI

struct AppRootView: View {
    @Environment(AppState.self) private var appState
    @Environment(ScreenTimeProtectionStore.self) private var protectionStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var didFinishBootstrap = false

    var body: some View {
        ZStack(alignment: .top) {
            MumchitTheme.Palette.paperDeep
                .ignoresSafeArea()

            Group {
                if didFinishBootstrap {
                    switch appState.screen {
                    case .home:
                        HomeView()
                    case .pause:
                        PauseView()
                    case .questions:
                        QuestionsView()
                    case .checkout:
                        CheckoutView()
                    case .history:
                        HistoryView()
                    case .market:
                        MarketView()
                    }
                } else {
                    VStack(spacing: MumchitTheme.Spacing.medium) {
                        Text("멈칫멈칫")
                            .mumchitTextStyle(.display)
                        ProgressView()
                            .tint(MumchitTheme.Palette.ink)
                        Text("보호 상태 확인 중")
                            .mumchitTextStyle(.mono)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .id(appState.screen)

            if let toast = appState.toastMessage {
                Text(toast)
                    .mumchitTextStyle(.body)
                    .foregroundStyle(MumchitTheme.Palette.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, MumchitTheme.Spacing.large)
                    .padding(.vertical, MumchitTheme.Spacing.medium)
                    .background(MumchitTheme.Palette.ink)
                    .overlay {
                        Rectangle()
                            .stroke(MumchitTheme.Palette.white, lineWidth: 2)
                    }
                    .padding(.horizontal, MumchitTheme.Spacing.large)
                    .padding(.top, MumchitTheme.Spacing.small)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .move(edge: .top).combined(with: .opacity)
                    )
                    .zIndex(10)
                    .accessibilityAddTraits(.isStaticText)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: appState.toastMessage)
        .task {
            resetRecordsForUITestingIfNeeded()
            await protectionStore.restoreAuthorizationIfNeeded()
            appState.restoreRuntime(
                modelContext: modelContext,
                isActive: scenePhase == .active
            )
            didFinishBootstrap = true
            handlePendingExternalBreakRequest()
        }
        .onChange(of: scenePhase) { _, phase in
            guard didFinishBootstrap else { return }
            switch phase {
            case .active:
                protectionStore.refreshAuthorizationStatus()
                appState.resumeRuntime(modelContext: modelContext)
                handlePendingExternalBreakRequest()
            case .inactive, .background:
                appState.suspendRuntime()
            @unknown default:
                appState.suspendRuntime()
            }
        }
        .onChange(of: appState.toastMessage) { _, message in
            guard let message else { return }
            AccessibilityNotification.Announcement(message).post()
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: AnywhereBreakRequestCenter.didRequestStartBreak
            )
        ) { _ in
            handlePendingExternalBreakRequest()
        }
    }

    private func handlePendingExternalBreakRequest() {
        guard didFinishBootstrap, scenePhase == .active else { return }
        guard AnywhereBreakRequestCenter.shared.consumeStartBreak() else { return }
        appState.startOrResumeBreakFromExternalTrigger()
    }

    private func resetRecordsForUITestingIfNeeded() {
        #if DEBUG
        guard ProcessInfo.processInfo.arguments.contains("--uitest-isolated-store") else {
            return
        }

        do {
            let records = try modelContext.fetch(FetchDescriptor<BreakSessionRecord>())
            for record in records {
                modelContext.delete(record)
            }
            try modelContext.save()
        } catch {
            assertionFailure("UI test record reset failed: \(error.localizedDescription)")
        }
        #endif
    }
}
