import AppIntents
import Foundation

enum BreakDestination: String, AppEnum {
    case pause

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "멈칫 화면"
    static let caseDisplayRepresentations: [BreakDestination: DisplayRepresentation] = [
        .pause: "90초 브레이크"
    ]
}

/// 홈·잠금 화면 위젯, 제어센터, 액션 버튼과 Siri가 공유하는 앱 진입점이다.
///
/// `OpenIntent`가 앱을 foreground로 가져온 뒤 요청을 남긴다. 실제 런타임
/// 복원과 브레이크 시작은 AppRootView가 bootstrap을 끝낸 다음 처리한다.
struct StartBreakIntent: OpenIntent {
    static let title: LocalizedStringResource = "멈칫 시작"
    static let description = IntentDescription("멈칫멈칫을 열고 90초 브레이크를 시작합니다.")

    @Parameter(title: "화면")
    var target: BreakDestination

    init() {
        target = .pause
    }

    init(target: BreakDestination) {
        self.target = target
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        AnywhereBreakRequestCenter.shared.requestStartBreak()
        return .result()
    }
}

/// Intent가 앱의 bootstrap보다 먼저 도착해도 요청을 잃지 않도록 하는
/// process-local 단일 요청함이다. 연속 탭은 하나의 시작 요청으로 합친다.
@MainActor
final class AnywhereBreakRequestCenter {
    static let shared = AnywhereBreakRequestCenter()
    static let didRequestStartBreak = Notification.Name(
        "com.jaewonkim.mumchit.didRequestStartBreak"
    )

    private(set) var hasPendingStartBreak = false

    init() {}

    func requestStartBreak() {
        hasPendingStartBreak = true
        NotificationCenter.default.post(
            name: Self.didRequestStartBreak,
            object: self
        )
    }

    @discardableResult
    func consumeStartBreak() -> Bool {
        guard hasPendingStartBreak else { return false }
        hasPendingStartBreak = false
        return true
    }
}
