import SwiftData
import SwiftUI

struct HomeView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarketStore.self) private var marketStore
    @Environment(ScreenTimeProtectionStore.self) private var protectionStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Query(sort: \BreakSessionRecord.createdAt, order: .reverse) private var sessions: [BreakSessionRecord]

    @State private var showsProtectionSetup = false

    private var todayCount: Int {
        sessions.lazy.filter { Calendar.current.isDateInToday($0.createdAt) }.count
    }

    var body: some View {
        VStack(spacing: 0) {
            MumchitAppBar(title: "멈칫멈칫", badge: "오늘 \(todayCount)회")

            protectionStatus

            ScrollView {
                VStack(spacing: MumchitTheme.Spacing.large) {
                    Text("주문하기 전,\n이것부터.")
                        .mumchitTextStyle(.display)
                        .multilineTextAlignment(.center)
                        .padding(.top, MumchitTheme.Spacing.section)

                    pauseButton

                    Text("아무것도 묻지 않아요.\n누르면 바로 브레이크가 시작돼요.")
                        .mumchitTextStyle(.body)
                        .multilineTextAlignment(.center)

                    marketButton
                        .padding(.top, MumchitTheme.Spacing.large)

                    Button("나의 브레이크 →") {
                        appState.screen = .history
                    }
                    .buttonStyle(.mumchitDefault)
                    .accessibilityIdentifier("home.open-history")
                }
                .padding(.horizontal, MumchitTheme.Spacing.large)
                .padding(.bottom, 30)
            }
            .scrollIndicators(.hidden)
        }
        .foregroundStyle(MumchitTheme.Palette.ink)
        .background(MumchitTheme.Palette.paper)
        .sheet(isPresented: $showsProtectionSetup) {
            ProtectionSetupView()
                .environment(protectionStore)
        }
    }

    private var protectionStatus: some View {
        Button {
            showsProtectionSetup = true
        } label: {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: MumchitTheme.Spacing.xSmall) {
                        protectionStatusTitle
                        HStack {
                            Text(protectionStatusDetail)
                                .mumchitTextStyle(.body)
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.right")
                                .fontWeight(.black)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack(spacing: MumchitTheme.Spacing.small) {
                        protectionStatusTitle
                        Text(protectionStatusDetail)
                            .mumchitTextStyle(.body)
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.right")
                            .fontWeight(.black)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .background(MumchitTheme.Palette.paperDeep)
            .overlay(alignment: .bottom) {
                Rectangle().fill(MumchitTheme.Palette.ink).frame(height: 3)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("home.protection-settings")
        .accessibilityLabel("\(protectionStatusText). \(protectionStatusDetail)")
        .accessibilityHint("보호 설정을 엽니다")
    }

    private var protectionStatusTitle: some View {
        HStack(spacing: MumchitTheme.Spacing.small) {
            Circle()
                .fill(protectionStatusColor)
                .overlay(Circle().stroke(MumchitTheme.Palette.ink, lineWidth: 2))
                .frame(width: 12, height: 12)
                .accessibilityHidden(true)
            Text(protectionStatusText)
                .mumchitTextStyle(.button)
        }
    }

    private var protectionStatusText: String {
        if protectionStore.isRequestingAuthorization {
            return "Screen Time 확인 중"
        }
        switch protectionStore.authorizationState {
        case .notDetermined:
            return "보호 기능 연결 전"
        case .denied:
            return "보호 권한 필요"
        case .approved:
            return protectionStore.selectedTargetCount > 0
                ? "보호 준비됨"
                : "보호할 항목 미선택"
        }
    }

    private var protectionStatusDetail: String {
        switch protectionStore.authorizationState {
        case .notDetermined:
            return "선택 기능 · 설정하기"
        case .denied:
            return "브레이크는 사용 가능"
        case .approved:
            return protectionStore.selectedTargetCount > 0
                ? "\(protectionStore.selectedTargetCount)개 항목 · 변경"
                : "보호할 항목 고르기"
        }
    }

    private var protectionStatusColor: Color {
        if protectionStore.isConfigured {
            return MumchitTheme.Palette.lime
        }
        return protectionStore.authorizationState == .denied
            ? MumchitTheme.Palette.coral
            : MumchitTheme.Palette.yellow
    }

    private var pauseButton: some View {
        Button {
            appState.startBreak()
        } label: {
            Text("멈칫!")
                .mumchitTextStyle(.hero)
                .lineLimit(1)
                .minimumScaleFactor(dynamicTypeSize.isAccessibilitySize ? 0.46 : 0.72)
                .multilineTextAlignment(.center)
        }
        .buttonStyle(.mumchitEmergency)
        .accessibilityIdentifier("home.start-break")
        .accessibilityLabel("멈칫. 90초 브레이크 시작")
    }

    private var marketButton: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Button {
                appState.screen = .market
            } label: {
                HStack(spacing: MumchitTheme.Spacing.small) {
                    Circle()
                        .fill(marketStore.hasFreshData(at: context.date) ? MumchitTheme.Palette.lime : MumchitTheme.Palette.yellow)
                        .overlay(Circle().stroke(MumchitTheme.Palette.white, lineWidth: 2))
                        .frame(width: 12, height: 12)
                    Text(marketStore.homeStatus(at: context.date))
                        .mumchitTextStyle(.mono)
                        .multilineTextAlignment(.leading)
                    Spacer()
                    Image(systemName: "arrow.right")
                        .fontWeight(.black)
                }
                .foregroundStyle(MumchitTheme.Palette.white)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(MumchitTheme.Palette.ink)
                .overlay {
                    Rectangle().stroke(MumchitTheme.Palette.ink, lineWidth: 3)
                }
                .mumchitHardShadow(MumchitTheme.Shadow.compact, color: MumchitTheme.Palette.blue)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.open-market")
            .accessibilityLabel("\(marketStore.homeStatus(at: context.date)). 시장판 열기")
        }
    }
}
