import ActivityKit
import SwiftUI
import WidgetKit

struct BreakLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: BreakActivityAttributes.self) { context in
            lockScreenView(context: context)
                // iOS가 제공하는 Live Activity 표면은 그대로 사용하고,
                // 브랜드 색은 반투명 틴트로만 얹어 Liquid Glass 깊이를 보존한다.
                .activityBackgroundTint(BreakLivePalette.paper.opacity(0.82))
                .activitySystemActionForegroundColor(BreakLivePalette.ink)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    statusMark(size: 36)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    countdown(
                        context: context,
                        font: .title2,
                        foregroundColor: BreakLivePalette.white
                    )
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.isStale ? "앱을 열어 브레이크를 마무리하세요" : "브레이크 진행 중")
                        .font(.headline.weight(.black))
                        .foregroundStyle(BreakLivePalette.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                statusMark(size: 18)
                    .padding(2)
            } compactTrailing: {
                countdown(
                    context: context,
                    font: .caption,
                    foregroundColor: BreakLivePalette.white
                )
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: 48, alignment: .trailing)
            } minimal: {
                statusMark(size: 18)
                    .padding(2)
            }
            .keylineTint(BreakLivePalette.coral)
        }
    }

    private func lockScreenView(
        context: ActivityViewContext<BreakActivityAttributes>
    ) -> some View {
        HStack(spacing: 14) {
            statusMark(size: 44)

            VStack(alignment: .leading, spacing: 3) {
                Text("멈칫멈칫")
                    .font(.headline.weight(.black))
                    .foregroundStyle(BreakLivePalette.ink)
                Text(context.isStale ? "앱을 열어 마무리하세요" : (context.state.extended ? "브레이크를 더 이어가는 중" : "브레이크 진행 중"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BreakLivePalette.ink.opacity(0.68))
            }

            Spacer(minLength: 8)

            countdown(
                context: context,
                font: .title,
                foregroundColor: BreakLivePalette.ink
            )
        }
        .padding(.horizontal, 4)
        .foregroundStyle(BreakLivePalette.ink)
    }

    @ViewBuilder
    private func countdown(
        context: ActivityViewContext<BreakActivityAttributes>,
        font: Font,
        foregroundColor: Color
    ) -> some View {
        if context.isStale {
            Text("완료")
                .font(font.weight(.black))
                .foregroundStyle(foregroundColor)
        } else {
            Text(
                timerInterval: context.state.timerInterval,
                countsDown: true,
                showsHours: false
            )
            .font(font.monospacedDigit().weight(.black))
            .foregroundStyle(foregroundColor)
            .contentTransition(.numericText(countsDown: true))
        }
    }

    private func statusMark(size: CGFloat) -> some View {
        ZStack {
            Circle()
                .fill(BreakLivePalette.coral)
            Circle()
                .strokeBorder(BreakLivePalette.paper, lineWidth: max(2, size * 0.08))
            Image(systemName: "pause.fill")
                .font(.system(size: size * 0.38, weight: .black))
                .foregroundStyle(BreakLivePalette.ink)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private enum BreakLivePalette {
    static let paper = Color(
        .sRGB,
        red: 244.0 / 255.0,
        green: 240.0 / 255.0,
        blue: 230.0 / 255.0,
        opacity: 1
    )
    static let ink = Color(
        .sRGB,
        red: 17.0 / 255.0,
        green: 17.0 / 255.0,
        blue: 17.0 / 255.0,
        opacity: 1
    )
    static let white = Color.white
    static let coral = Color(
        .sRGB,
        red: 1,
        green: 90.0 / 255.0,
        blue: 82.0 / 255.0,
        opacity: 1
    )
}
