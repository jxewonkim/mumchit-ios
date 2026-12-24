import SwiftData
import SwiftUI

struct PauseView: View {
    @Environment(AppState.self) private var appState
    @Environment(ScreenTimeProtectionStore.self) private var protectionStore
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var isBreathing = false
    @State private var showsExitConfirmation = false
    @State private var breathingPulseTask: Task<Void, Never>?

    private let blockColumns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 12)

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: MumchitTheme.Spacing.small) {
                Circle()
                    .fill(MumchitTheme.Palette.lime)
                    .overlay(Circle().stroke(MumchitTheme.Palette.white, lineWidth: 2))
                    .frame(width: 12, height: 12)
                    .accessibilityHidden(true)
                Text("브레이크 진행 중")
                    .mumchitTextStyle(.button)
                Spacer()
            }
            .foregroundStyle(MumchitTheme.Palette.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(MumchitTheme.Palette.ink)
            .accessibilityElement(children: .combine)

            ScrollView {
                VStack(spacing: MumchitTheme.Spacing.medium) {
                    Text(BreakClock.formatted(seconds: appState.remainingSeconds))
                        .mumchitTextStyle(.timer)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.44)
                        .allowsTightening(true)
                        .padding(.horizontal, MumchitTheme.Spacing.medium)
                        .frame(
                            maxWidth: .infinity,
                            minHeight: 84,
                            alignment: .center
                        )
                        .layoutPriority(1)
                        .accessibilityIdentifier("pause.timer")
                        .accessibilityLabel("남은 시간 \(BreakClock.formatted(seconds: appState.remainingSeconds))")

                    if appState.extended {
                        Text("90초를 더 이어가고 있어요")
                            .mumchitTextStyle(.monoTag)
                            .multilineTextAlignment(.center)
                    }

                    progressBlocks
                    breathControl

                    Button("마음 상태 기록하기 →") {
                        appState.showQuestions()
                    }
                    .buttonStyle(
                        MumchitTactileRoundedButtonStyle(
                            backgroundColor: MumchitTheme.Palette.paper,
                            minimumHeight: 58,
                            cornerRadius: 14,
                            shadowOffset: MumchitTheme.Shadow.compact
                        )
                    )
                    .accessibilityIdentifier("pause.open-questions")

                    if protectionStore.isShieldConfigured {
                        Text("화면을 꺼도 타이머는 계속돼요.\n끝나면 이 앱을 다시 열어 보호를 해제해 주세요.")
                            .mumchitTextStyle(.body)
                            .multilineTextAlignment(.center)
                            .accessibilityIdentifier("pause.return-to-release")
                    }

                    Spacer(minLength: MumchitTheme.Spacing.medium)

                    Button("직접 종료") {
                        showsExitConfirmation = true
                    }
                    .buttonStyle(
                        MumchitTactileRoundedButtonStyle(
                            backgroundColor: MumchitTheme.Palette.paper,
                            minimumHeight: 58,
                            cornerRadius: 14,
                            shadowOffset: MumchitTheme.Shadow.control
                        )
                    )
                    .accessibilityIdentifier("pause.force-exit")
                }
                .padding(MumchitTheme.Spacing.large)
                .padding(.bottom, 20)
            }
            .scrollIndicators(.hidden)
        }
        .foregroundStyle(MumchitTheme.Palette.ink)
        .background(MumchitTheme.Palette.paper)
        .confirmationDialog(
            "브레이크를 직접 종료할까요?",
            isPresented: $showsExitConfirmation,
            titleVisibility: .visible
        ) {
            Button("직접 종료") {
                appState.finishEarly(modelContext: modelContext)
            }
            .accessibilityIdentifier("pause.force-exit.confirm")
            Button("계속 멈추기", role: .cancel) {}
        }
        .onDisappear {
            breathingPulseTask?.cancel()
        }
    }

    private var progressBlocks: some View {
        LazyVGrid(columns: blockColumns, spacing: 4) {
            ForEach(0..<24, id: \.self) { index in
                Rectangle()
                    .fill(Double(index) < appState.progress * 24 ? MumchitTheme.Palette.ink : MumchitTheme.Palette.paper)
                    .aspectRatio(1, contentMode: .fit)
                    .overlay(Rectangle().stroke(MumchitTheme.Palette.ink, lineWidth: 2))
            }
        }
        .padding(6)
        .overlay(Rectangle().stroke(MumchitTheme.Palette.ink, lineWidth: 3))
        .accessibilityHidden(true)
    }

    private var breathControl: some View {
        Button {
            appState.addBreathingTime()
            breathingPulseTask?.cancel()
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                isBreathing = true
            }
            breathingPulseTask = Task {
                try? await Task.sleep(nanoseconds: 900_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.28)) {
                    isBreathing = false
                }
            }
        } label: {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(
                        alignment: .leading,
                        spacing: MumchitTheme.Spacing.medium
                    ) {
                        breathTitle
                        addTimeLabel
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack(spacing: MumchitTheme.Spacing.medium) {
                        breathTitle
                        Spacer(minLength: MumchitTheme.Spacing.small)
                        addTimeLabel
                    }
                }
            }
        }
        .buttonStyle(
            MumchitTactileRoundedButtonStyle(
                backgroundColor: MumchitTheme.Palette.lime,
                minimumHeight: dynamicTypeSize.isAccessibilitySize
                    ? 138
                    : 98,
                cornerRadius: 20,
                borderWidth: MumchitTheme.Border.emphasized,
                shadowOffset: CGSize(width: 7, height: 8)
            )
        )
        .accessibilityIdentifier("pause.breathe")
        .accessibilityLabel("숨 들이마시기")
        .accessibilityValue("브레이크 30초 추가")
        .accessibilityHint("누를 때마다 브레이크 시간이 30초 늘어납니다")
    }

    private var breathTitle: some View {
        HStack(spacing: MumchitTheme.Spacing.medium) {
            ZStack {
                Circle()
                    .fill(MumchitTheme.Palette.ink)
                Image(systemName: "lungs.fill")
                    .font(.system(size: 27, weight: .black))
                    .foregroundStyle(MumchitTheme.Palette.lime)
                    .scaleEffect(
                        reduceMotion ? 1 : (isBreathing ? 1.18 : 1)
                    )
            }
            .frame(width: 52, height: 52)
            .accessibilityHidden(true)

            Text("숨 들이마시기")
                .mumchitTextStyle(.button)
                .lineLimit(1)
                .minimumScaleFactor(0.62)
        }
    }

    private var addTimeLabel: some View {
        Text("+30초")
            .mumchitTextStyle(.mono)
            .lineLimit(1)
            .padding(.horizontal, MumchitTheme.Spacing.medium)
            .padding(.vertical, 9)
            .background {
                Capsule()
                    .fill(MumchitTheme.Palette.paper)
            }
            .overlay {
                Capsule()
                    .stroke(
                        MumchitTheme.Palette.ink,
                        lineWidth: MumchitTheme.Border.standard
                    )
            }
    }
}
