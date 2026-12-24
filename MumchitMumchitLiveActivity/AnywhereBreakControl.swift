import AppIntents
import SwiftUI
import WidgetKit

@available(iOSApplicationExtension 18.0, *)
struct AnywhereBreakControl: ControlWidget {
    private let kind = "com.jaewonkim.mumchit.anywhere-break-control"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: kind) {
            ControlWidgetButton(action: StartBreakIntent()) {
                Label("멈칫", systemImage: "pause.circle.fill")
                    .controlWidgetActionHint("90초 브레이크 시작")
            }
        }
        .displayName("멈칫")
        .description("어디서든 멈칫멈칫을 열고 90초 브레이크를 시작해요.")
    }
}
