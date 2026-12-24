import AppIntents
import SwiftUI
import WidgetKit

private struct AnywhereBreakEntry: TimelineEntry {
    let date: Date
}

private struct AnywhereBreakProvider: TimelineProvider {
    func placeholder(in context: Context) -> AnywhereBreakEntry {
        AnywhereBreakEntry(date: .now)
    }

    func getSnapshot(
        in context: Context,
        completion: @escaping (AnywhereBreakEntry) -> Void
    ) {
        completion(AnywhereBreakEntry(date: .now))
    }

    func getTimeline(
        in context: Context,
        completion: @escaping (Timeline<AnywhereBreakEntry>) -> Void
    ) {
        completion(
            Timeline(
                entries: [AnywhereBreakEntry(date: .now)],
                policy: .never
            )
        )
    }
}

struct AnywhereBreakWidget: Widget {
    private let kind = "com.jaewonkim.mumchit.anywhere-break"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AnywhereBreakProvider()) { entry in
            AnywhereBreakWidgetView(entry: entry)
                .containerBackground(AnywhereBreakPalette.paper, for: .widget)
        }
        .configurationDisplayName("어디서나 멈칫")
        .description("누르면 멈칫멈칫이 열리고 90초 브레이크가 시작돼요.")
        .supportedFamilies([
            .systemSmall,
            .accessoryCircular,
            .accessoryRectangular,
            .accessoryInline
        ])
    }
}

private struct AnywhereBreakWidgetView: View {
    let entry: AnywhereBreakEntry

    @Environment(\.widgetFamily) private var family

    var body: some View {
        Button(intent: StartBreakIntent()) {
            switch family {
            case .systemSmall:
                smallWidget
            case .accessoryCircular:
                circularAccessory
            case .accessoryRectangular:
                rectangularAccessory
            case .accessoryInline:
                Label("멈칫 · 90초 브레이크", systemImage: "pause.circle.fill")
            default:
                smallWidget
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("멈칫 시작")
        .accessibilityHint("멈칫멈칫을 열고 90초 브레이크를 시작합니다")
    }

    private var smallWidget: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("어디서나")
                .font(.caption.weight(.black))
                .foregroundStyle(AnywhereBreakPalette.ink.opacity(0.7))

            Spacer(minLength: 0)

            HStack(alignment: .bottom, spacing: 8) {
                ZStack {
                    Ellipse()
                        .fill(AnywhereBreakPalette.ink)
                        .frame(width: 66, height: 22)
                        .offset(y: 22)

                    Circle()
                        .fill(AnywhereBreakPalette.ink)
                        .frame(width: 70, height: 70)

                    Circle()
                        .fill(AnywhereBreakPalette.coral)
                        .overlay {
                            Circle()
                                .stroke(AnywhereBreakPalette.paper, lineWidth: 3)
                                .padding(5)
                        }
                        .frame(width: 62, height: 62)

                    Image(systemName: "pause.fill")
                        .font(.system(size: 22, weight: .black))
                        .foregroundStyle(AnywhereBreakPalette.ink)
                }
                .frame(width: 72, height: 82)

                VStack(alignment: .leading, spacing: 1) {
                    Text("멈칫!")
                        .font(.title2.weight(.black))
                    Text("90초")
                        .font(.caption.monospacedDigit().weight(.bold))
                }
                .foregroundStyle(AnywhereBreakPalette.ink)
                .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var circularAccessory: some View {
        ZStack {
            AccessoryWidgetBackground()
            Circle()
                .strokeBorder(lineWidth: 3)
            Image(systemName: "pause.fill")
                .font(.title2.weight(.black))
        }
        .widgetAccentable()
    }

    private var rectangularAccessory: some View {
        HStack(spacing: 8) {
            Image(systemName: "pause.circle.fill")
                .font(.title2.weight(.black))

            VStack(alignment: .leading, spacing: 1) {
                Text("멈칫!")
                    .font(.headline.weight(.black))
                Text("90초 브레이크 시작")
                    .font(.caption2.weight(.semibold))
            }

            Spacer(minLength: 0)
        }
        .widgetAccentable()
    }
}

private enum AnywhereBreakPalette {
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
    static let coral = Color(
        .sRGB,
        red: 1,
        green: 90.0 / 255.0,
        blue: 82.0 / 255.0,
        opacity: 1
    )
}
