import SwiftUI
import WidgetKit

@main
struct BreakLiveActivityBundle: WidgetBundle {
    var body: some Widget {
        BreakLiveActivityWidget()
        AnywhereBreakWidget()

        if #available(iOS 18.0, *) {
            AnywhereBreakControl()
        }
    }
}
