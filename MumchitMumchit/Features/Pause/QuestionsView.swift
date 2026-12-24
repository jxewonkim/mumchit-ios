import SwiftData
import SwiftUI

struct QuestionsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showsExitConfirmation = false

    private let moodOptions = [
        "급등 해서",
        "급락 해서",
        "빨리 사고 싶어서",
        "빨리 팔고 싶어서"
    ]
    var body: some View {
        @Bindable var appState = appState

        VStack(spacing: 0) {
            statusHeader

            ScrollView {
                VStack(alignment: .leading, spacing: MumchitTheme.Spacing.section) {
                    VStack(alignment: .leading, spacing: MumchitTheme.Spacing.medium) {
                        Text("충동적인 마음이\n드는 이유는?")
                            .mumchitTextStyle(.formTitle)

                        LazyVGrid(columns: moodColumns, spacing: MumchitTheme.Spacing.small) {
                            ForEach(moodOptions, id: \.self) { mood in
                                moodButton(mood)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: MumchitTheme.Spacing.medium) {
                        Text("시작할 때를 떠올리면,\n충동은 몇 칸이었나요?")
                            .mumchitTextStyle(.formTitle)
                        Text("지금의 마음은 다음 화면에서 기록해요. 기억나지 않으면 비워 두어도 괜찮아요.")
                            .mumchitTextStyle(.body)
                        MumchitIntensityScale(
                            selection: $appState.urgeBefore,
                            accessibilityLabel: "시작할 때를 떠올린 충동 강도"
                        )
                    }

                    if let urge = appState.urgeBefore, urge >= 7, !appState.extended {
                        MumchitCard(backgroundColor: MumchitTheme.Palette.yellow) {
                            VStack(alignment: .leading, spacing: MumchitTheme.Spacing.medium) {
                                Text("충동이 강하게 느껴지네요. 원한다면 90초를 더 이어갈 수 있어요.")
                                    .mumchitTextStyle(.body)
                                Button("90초 더 이어가기") {
                                    appState.extendBreak()
                                }
                                .buttonStyle(.mumchitDefault)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: MumchitTheme.Spacing.small) {
                        Text("어떤 주문을\n하려 했나요?")
                            .mumchitTextStyle(.formTitle)

                        TextField(
                            "예: 삼성전자 매수 / 보유 종목 전량 매도",
                            text: $appState.orderMemo,
                            axis: .vertical
                        )
                        .mumchitTextStyle(.body)
                        .lineLimit(2...4)
                        .padding(.horizontal, 12)
                        .frame(minHeight: MumchitTheme.Size.fieldHeight)
                        .background(MumchitTheme.Palette.paperDeep)
                        .overlay(Rectangle().stroke(MumchitTheme.Palette.ink, lineWidth: 3))
                        .accessibilityLabel("하려던 주문 메모")
                    }

                    Button(
                        appState.timerCompleted
                            ? "체크아웃으로 →"
                            : "브레이크 진행 중 · \(BreakClock.formatted(seconds: appState.remainingSeconds))"
                    ) {
                        appState.openCheckout()
                    }
                    .buttonStyle(MumchitButtonStyle(appState.timerCompleted ? .primary : .standard))
                    .accessibilityIdentifier("questions.checkout")
                    .accessibilityHint(
                        appState.timerCompleted
                            ? "체크아웃 화면을 엽니다"
                            : "브레이크가 끝난 뒤 체크아웃할 수 있습니다"
                    )
                }
                .padding(MumchitTheme.Spacing.large)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
        }
        .foregroundStyle(MumchitTheme.Palette.ink)
        .background(MumchitTheme.Palette.paper)
        .confirmationDialog(
            "체크아웃 없이 브레이크를 종료할까요?",
            isPresented: $showsExitConfirmation,
            titleVisibility: .visible
        ) {
            Button("결정 없이 종료", role: .destructive) {
                appState.finishEarly(modelContext: modelContext)
            }
            Button("계속 기록하기", role: .cancel) {}
        }
    }

    private var statusHeader: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: MumchitTheme.Spacing.small) {
                    backButton
                    HStack(alignment: .firstTextBaseline) {
                        if appState.timerCompleted {
                            statusText
                        }
                        Spacer(minLength: MumchitTheme.Spacing.small)
                        remainingTimeText
                    }
                }
            } else {
                HStack(spacing: MumchitTheme.Spacing.small) {
                    backButton
                    if appState.timerCompleted {
                        statusText
                    }
                    Spacer(minLength: 0)
                    remainingTimeText
                }
            }
        }
        .foregroundStyle(MumchitTheme.Palette.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(MumchitTheme.Palette.ink)
    }

    private var backButton: some View {
        Button {
            if appState.timerCompleted {
                showsExitConfirmation = true
            } else {
                appState.returnToPause()
            }
        } label: {
            Label(
                appState.timerCompleted ? "결정 없이 종료" : "돌아가기",
                systemImage: appState.timerCompleted ? "xmark" : "chevron.left"
            )
                .mumchitTextStyle(.mono)
                .frame(minHeight: MumchitTheme.Size.minimumTapTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("questions.back")
        .accessibilityLabel(
            appState.timerCompleted
                ? "체크아웃 없이 종료 선택 열기"
                : "브레이크 화면으로 돌아가기"
        )
    }

    private var statusText: some View {
        Text("✓ 브레이크 완료")
            .mumchitTextStyle(.mono)
    }

    private var remainingTimeText: some View {
        Text(BreakClock.formatted(seconds: appState.remainingSeconds))
            .mumchitTextStyle(.mono)
            .foregroundStyle(MumchitTheme.Palette.yellow)
            .monospacedDigit()
            .accessibilityLabel("남은 시간 \(BreakClock.formatted(seconds: appState.remainingSeconds))")
    }

    private var moodColumns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: MumchitTheme.Spacing.small),
            count: dynamicTypeSize.isAccessibilitySize ? 1 : 2
        )
    }

    private func moodButton(_ mood: String) -> some View {
        let selected = appState.mood == mood

        return Button {
            appState.mood = mood
        } label: {
            Text(mood)
                .mumchitTextStyle(.button)
                .multilineTextAlignment(.center)
                .foregroundStyle(selected ? MumchitTheme.Palette.white : MumchitTheme.Palette.red)
                .frame(maxWidth: .infinity, minHeight: 64)
                .padding(.horizontal, 8)
                .background(selected ? MumchitTheme.Palette.ink : Color.clear)
                .overlay {
                    Rectangle()
                        .stroke(
                            selected ? MumchitTheme.Palette.ink : MumchitTheme.Palette.red,
                            lineWidth: 3
                        )
                }
                .mumchitHardShadow(
                    selected ? MumchitTheme.Shadow.control : .zero,
                    color: selected ? MumchitTheme.Palette.lime : .clear
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
