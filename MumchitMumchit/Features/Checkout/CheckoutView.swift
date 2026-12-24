import SwiftData
import SwiftUI

struct CheckoutView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private let plans = ["있었음", "없었음", "잘 모르겠음"]

    var body: some View {
        @Bindable var appState = appState

        VStack(spacing: 0) {
            MumchitAppBar(
                title: "체크아웃",
                badge: "타이머 완료",
                backgroundColor: MumchitTheme.Palette.lime
            )
            backToQuestionsButton

            ScrollView {
                VStack(alignment: .leading, spacing: MumchitTheme.Spacing.section) {
                    Text("멈춘 뒤, 지금은\n몇 칸인가요?")
                        .mumchitTextStyle(.formTitle)

                    MumchitIntensityScale(
                        selection: $appState.urgeAfter,
                        accessibilityLabel: "멈춘 뒤 충동 강도"
                    )

                    beforeAfter

                    Text("시작할 때 점수는 그때의 마음을 떠올려 적은 값이에요.")
                        .mumchitTextStyle(.body)

                    VStack(alignment: .leading, spacing: MumchitTheme.Spacing.medium) {
                        Text("장 전에 정한 계획에\n있었나요?")
                            .mumchitTextStyle(.formTitle)

                        ForEach(plans, id: \.self) { plan in
                            planButton(plan)
                        }
                    }

                    if let resultMessage = appState.resultMessage {
                        Text(resultMessage)
                            .mumchitTextStyle(.button)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(MumchitTheme.Palette.white)
                            .frame(maxWidth: .infinity)
                            .padding(MumchitTheme.Spacing.medium)
                            .background(MumchitTheme.Palette.ink)
                            .accessibilityLabel(resultMessage)
                    }

                    decisionButtons

                    VStack(alignment: .leading, spacing: MumchitTheme.Spacing.small) {
                        Text(appState.elapsedSeconds.map { "앱 화면에서 확인한 시간 · \($0)초" } ?? "앱 화면에서 확인한 시간 · 미기록")
                            .mumchitTextStyle(.mono)
                            .accessibilityIdentifier("checkout.observed-time")
                        Text("화면을 꺼두거나 앱을 벗어난 시간은 포함하지 않아요. 타이머 완료 여부와는 별개의 기록이에요.")
                            .mumchitTextStyle(.body)
                    }
                    .padding(MumchitTheme.Spacing.medium)
                    .background(MumchitTheme.Palette.paperDeep)
                }
                .padding(MumchitTheme.Spacing.large)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
        }
        .foregroundStyle(MumchitTheme.Palette.ink)
        .background(MumchitTheme.Palette.paper)
    }

    private var backToQuestionsButton: some View {
        Button {
            appState.returnToQuestions()
        } label: {
            Label("마음 상태 기록으로 돌아가기", systemImage: "chevron.left")
                .mumchitTextStyle(.mono)
                .frame(maxWidth: .infinity, minHeight: MumchitTheme.Size.minimumTapTarget, alignment: .leading)
                .padding(.horizontal, MumchitTheme.Spacing.large)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(MumchitTheme.Palette.paperDeep)
        .overlay(alignment: .bottom) {
            Rectangle().fill(MumchitTheme.Palette.ink).frame(height: 2)
        }
        .accessibilityLabel("마음 상태 기록 화면으로 돌아가기")
    }

    @ViewBuilder
    private var decisionButtons: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: MumchitTheme.Spacing.medium) {
                proceededButton
                deferredButton
            }
        } else {
            HStack(alignment: .top, spacing: MumchitTheme.Spacing.medium) {
                proceededButton
                deferredButton
            }
        }
    }

    private var proceededButton: some View {
        Button("주문을\n진행할게요") {
            appState.finishDecision(.proceeded, modelContext: modelContext)
        }
        .buttonStyle(.mumchitDefault)
        .accessibilityIdentifier("checkout.proceed")
    }

    private var deferredButton: some View {
        Button("오늘은\n보류할게요") {
            appState.finishDecision(.deferred, modelContext: modelContext)
        }
        .buttonStyle(.mumchitDefault)
        .accessibilityIdentifier("checkout.defer")
    }

    private var beforeAfter: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: MumchitTheme.Spacing.small) {
                    intensityBox(value: appState.urgeBefore, label: "시작할 때 · 회상", background: MumchitTheme.Palette.paper)
                    Text("↓")
                        .mumchitTextStyle(.display)
                        .accessibilityHidden(true)
                    intensityBox(value: appState.urgeAfter, label: "지금", background: MumchitTheme.Palette.lime)
                }
            } else {
                HStack(spacing: MumchitTheme.Spacing.small) {
                    intensityBox(value: appState.urgeBefore, label: "시작할 때 · 회상", background: MumchitTheme.Palette.paper)
                    Text("→")
                        .mumchitTextStyle(.display)
                        .accessibilityHidden(true)
                    intensityBox(value: appState.urgeAfter, label: "지금", background: MumchitTheme.Palette.lime)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func intensityBox(value: Int?, label: String, background: Color) -> some View {
        VStack(spacing: 4) {
            Text(value.map(String.init) ?? "—")
                .mumchitTextStyle(.display)
            Text(label)
                .mumchitTextStyle(.monoTag)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(background)
        .overlay(Rectangle().stroke(MumchitTheme.Palette.ink, lineWidth: 3))
    }

    private func planButton(_ plan: String) -> some View {
        let selected = appState.wasInPlan == plan

        return Button {
            appState.wasInPlan = plan
        } label: {
            Text(plan)
                .mumchitTextStyle(.body)
                .frame(maxWidth: .infinity, minHeight: MumchitTheme.Size.fieldHeight, alignment: .leading)
                .padding(.horizontal, 12)
                .foregroundStyle(selected ? MumchitTheme.Palette.white : MumchitTheme.Palette.ink)
                .background(selected ? MumchitTheme.Palette.ink : MumchitTheme.Palette.paper)
                .overlay(Rectangle().stroke(MumchitTheme.Palette.ink, lineWidth: 3))
                .mumchitHardShadow(
                    selected ? MumchitTheme.Shadow.compact : .zero,
                    color: MumchitTheme.Palette.blue
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
