import SwiftUI

enum MumchitTheme {
    enum Palette {
        static let paper = Color(
            .sRGB,
            red: 244.0 / 255.0,
            green: 240.0 / 255.0,
            blue: 230.0 / 255.0,
            opacity: 1
        )
        static let paperDeep = Color(
            .sRGB,
            red: 233.0 / 255.0,
            green: 223.0 / 255.0,
            blue: 201.0 / 255.0,
            opacity: 1
        )
        static let ink = Color(
            .sRGB,
            red: 17.0 / 255.0,
            green: 17.0 / 255.0,
            blue: 17.0 / 255.0,
            opacity: 1
        )
        static let yellow = Color(
            .sRGB,
            red: 1,
            green: 230.0 / 255.0,
            blue: 0,
            opacity: 1
        )
        static let lime = Color(
            .sRGB,
            red: 183.0 / 255.0,
            green: 1,
            blue: 74.0 / 255.0,
            opacity: 1
        )
        static let coral = Color(
            .sRGB,
            red: 1,
            green: 90.0 / 255.0,
            blue: 82.0 / 255.0,
            opacity: 1
        )
        static let blue = Color(
            .sRGB,
            red: 36.0 / 255.0,
            green: 71.0 / 255.0,
            blue: 1,
            opacity: 1
        )
        static let red = Color(
            .sRGB,
            red: 192.0 / 255.0,
            green: 16.0 / 255.0,
            blue: 8.0 / 255.0,
            opacity: 1
        )
        static let white = Color.white
    }

    enum Border {
        static let standard: CGFloat = 3
        static let emphasized: CGFloat = 4
        static let hero: CGFloat = 5
    }

    enum Shadow {
        static let standard = CGSize(width: 6, height: 6)
        static let control = CGSize(width: 5, height: 5)
        static let compact = CGSize(width: 4, height: 4)
        static let pressed = CGSize(width: 1, height: 1)
    }

    enum Spacing {
        static let xSmall: CGFloat = 4
        static let small: CGFloat = 8
        static let medium: CGFloat = 12
        static let large: CGFloat = 16
        static let xLarge: CGFloat = 18
        static let section: CGFloat = 22
    }

    enum Size {
        static let minimumTapTarget: CGFloat = 44
        static let buttonHeight: CGFloat = 54
        static let fieldHeight: CGFloat = 48
        static let holdButtonHeight: CGFloat = 52
        static let heroButtonHeight: CGFloat = 120
        static let breathingButtonHeight: CGFloat = 88
    }

    enum Motion {
        static let quick: TimeInterval = 0.12
    }
}

enum MumchitTextRole {
    case appBar
    case display
    case formTitle
    case timer
    case hero
    case button
    case body
    case mono
    case monoTag
    case hand

    fileprivate var baseSize: CGFloat {
        switch self {
        case .appBar: 24
        case .display: 31
        case .formTitle: 25
        case .timer: 62
        case .hero: 52
        case .button: 18
        case .body: 14
        case .mono: 13
        case .monoTag: 11
        case .hand: 22
        }
    }

    fileprivate var relativeTextStyle: Font.TextStyle {
        switch self {
        case .timer, .hero, .display: .largeTitle
        case .formTitle, .appBar: .title2
        case .hand: .title3
        case .button: .headline
        case .body: .body
        case .mono: .callout
        case .monoTag: .caption
        }
    }

    fileprivate var weight: Font.Weight {
        switch self {
        case .body: .semibold
        case .hand: .regular
        default: .black
        }
    }

    fileprivate var design: Font.Design {
        switch self {
        case .mono, .monoTag, .timer: .monospaced
        case .appBar, .display, .formTitle, .hero, .button, .hand: .rounded
        case .body: .default
        }
    }

    fileprivate var trackingEm: CGFloat {
        switch self {
        case .appBar: -0.09
        case .display: -0.06
        case .timer: 0
        case .formTitle: -0.05
        case .hero: -0.08
        case .button: -0.03
        case .monoTag: 0.04
        case .body, .mono, .hand: 0
        }
    }
}

private struct MumchitTextStyleModifier: ViewModifier {
    let role: MumchitTextRole
    @ScaledMetric private var scaledSize: CGFloat

    init(role: MumchitTextRole) {
        self.role = role
        _scaledSize = ScaledMetric(
            wrappedValue: role.baseSize,
            relativeTo: role.relativeTextStyle
        )
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        let styled = content
            .font(.system(size: scaledSize, weight: role.weight, design: role.design))
            .tracking(scaledSize * role.trackingEm)

        switch role {
        case .appBar, .display, .formTitle:
            styled.accessibilityAddTraits(.isHeader)
        default:
            styled
        }
    }
}

extension View {
    func mumchitTextStyle(_ role: MumchitTextRole) -> some View {
        modifier(MumchitTextStyleModifier(role: role))
    }

    func mumchitHardShadow(
        _ offset: CGSize = MumchitTheme.Shadow.standard,
        color: Color = MumchitTheme.Palette.ink
    ) -> some View {
        background {
            Rectangle()
                .fill(color)
                .offset(x: offset.width, y: offset.height)
                .accessibilityHidden(true)
        }
    }
}

struct MumchitAppBar: View {
    let title: String
    var badge: String?
    var backgroundColor: Color = MumchitTheme.Palette.yellow

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(
        title: String,
        badge: String? = nil,
        backgroundColor: Color = MumchitTheme.Palette.yellow
    ) {
        self.title = title
        self.badge = badge
        self.backgroundColor = backgroundColor
    }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: MumchitTheme.Spacing.small) {
                    appBarTitle
                    if let badge {
                        appBarBadge(badge)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: MumchitTheme.Spacing.small) {
                    appBarTitle
                    Spacer(minLength: MumchitTheme.Spacing.small)
                    if let badge {
                        appBarBadge(badge)
                    }
                }
            }
        }
        .padding(.horizontal, MumchitTheme.Spacing.large)
        .padding(.vertical, MumchitTheme.Spacing.medium)
        .foregroundStyle(MumchitTheme.Palette.ink)
        .background(backgroundColor)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(MumchitTheme.Palette.ink)
                .frame(height: MumchitTheme.Border.standard)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
    }

    private var appBarTitle: some View {
        Text(title)
            .mumchitTextStyle(.appBar)
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
            .minimumScaleFactor(0.8)
    }

    private func appBarBadge(_ badge: String) -> some View {
        Text(badge)
            .mumchitTextStyle(.mono)
            .foregroundStyle(MumchitTheme.Palette.white)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(MumchitTheme.Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct MumchitCard<Content: View>: View {
    var backgroundColor: Color = MumchitTheme.Palette.paper
    var contentInsets: CGFloat = 14
    var shadowOffset: CGSize = MumchitTheme.Shadow.control
    @ViewBuilder let content: Content

    init(
        backgroundColor: Color = MumchitTheme.Palette.paper,
        contentInsets: CGFloat = 14,
        shadowOffset: CGSize = MumchitTheme.Shadow.control,
        @ViewBuilder content: () -> Content
    ) {
        self.backgroundColor = backgroundColor
        self.contentInsets = contentInsets
        self.shadowOffset = shadowOffset
        self.content = content()
    }

    var body: some View {
        content
            .padding(contentInsets)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(backgroundColor)
            .overlay {
                Rectangle()
                    .stroke(
                        MumchitTheme.Palette.ink,
                        lineWidth: MumchitTheme.Border.standard
                    )
                    .accessibilityHidden(true)
            }
            .mumchitHardShadow(shadowOffset)
    }
}

struct MumchitMonoTag: View {
    let text: String
    var backgroundColor: Color = MumchitTheme.Palette.paper
    var foregroundColor: Color = MumchitTheme.Palette.ink

    init(
        text: String,
        backgroundColor: Color = MumchitTheme.Palette.paper,
        foregroundColor: Color = MumchitTheme.Palette.ink
    ) {
        self.text = text
        self.backgroundColor = backgroundColor
        self.foregroundColor = foregroundColor
    }

    var body: some View {
        Text(text)
            .mumchitTextStyle(.monoTag)
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(backgroundColor)
            .overlay {
                Rectangle()
                    .stroke(
                        MumchitTheme.Palette.ink,
                        lineWidth: 2
                    )
                    .accessibilityHidden(true)
            }
            .fixedSize(horizontal: true, vertical: false)
    }
}

enum MumchitButtonTone {
    case standard
    case primary
    case danger
}

struct MumchitButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let tone: MumchitButtonTone

    init(_ tone: MumchitButtonTone = .standard) {
        self.tone = tone
    }

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && isEnabled
        let shadowOffset = pressed
            ? MumchitTheme.Shadow.pressed
            : MumchitTheme.Shadow.control

        configuration.label
            .mumchitTextStyle(.button)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: MumchitTheme.Size.buttonHeight)
            .padding(.horizontal, 14)
            .foregroundStyle(foregroundColor)
            .background(backgroundColor)
            .overlay {
                Rectangle()
                    .stroke(
                        MumchitTheme.Palette.ink,
                        lineWidth: MumchitTheme.Border.standard
                    )
                    .accessibilityHidden(true)
            }
            .mumchitHardShadow(shadowOffset)
            .offset(x: pressed ? 4 : 0, y: pressed ? 4 : 0)
            .opacity(isEnabled ? 1 : 0.52)
            .contentShape(Rectangle())
            .animation(
                reduceMotion ? nil : .easeOut(duration: MumchitTheme.Motion.quick),
                value: pressed
            )
    }

    private var backgroundColor: Color {
        switch tone {
        case .standard: MumchitTheme.Palette.paper
        case .primary: MumchitTheme.Palette.blue
        case .danger: MumchitTheme.Palette.coral
        }
    }

    private var foregroundColor: Color {
        switch tone {
        case .primary: MumchitTheme.Palette.white
        case .standard, .danger: MumchitTheme.Palette.ink
        }
    }
}

struct MumchitSurfaceButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let backgroundColor: Color
    var foregroundColor: Color = MumchitTheme.Palette.ink
    var minimumHeight: CGFloat = MumchitTheme.Size.buttonHeight
    var borderWidth: CGFloat = MumchitTheme.Border.standard
    var shadowOffset: CGSize = MumchitTheme.Shadow.control

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && isEnabled
        let currentShadow = pressed ? MumchitTheme.Shadow.pressed : shadowOffset

        configuration.label
            .frame(maxWidth: .infinity, minHeight: minimumHeight)
            .padding(.horizontal, MumchitTheme.Spacing.large)
            .foregroundStyle(foregroundColor)
            .background(backgroundColor)
            .overlay {
                Rectangle()
                    .stroke(MumchitTheme.Palette.ink, lineWidth: borderWidth)
                    .accessibilityHidden(true)
            }
            .mumchitHardShadow(currentShadow)
            .offset(x: pressed ? 4 : 0, y: pressed ? 4 : 0)
            .opacity(isEnabled ? 1 : 0.52)
            .contentShape(Rectangle())
            .animation(
                reduceMotion ? nil : .easeOut(duration: MumchitTheme.Motion.quick),
                value: pressed
            )
    }
}

/// A rounded, hard-shadow control used for the actions inside an active break.
///
/// The face travels toward a stationary backing plate when pressed, so the
/// interaction reads as a physical control instead of a floating card.
struct MumchitTactileRoundedButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let backgroundColor: Color
    var foregroundColor: Color = MumchitTheme.Palette.ink
    var minimumHeight: CGFloat = MumchitTheme.Size.buttonHeight
    var cornerRadius: CGFloat = 16
    var borderWidth: CGFloat = MumchitTheme.Border.standard
    var shadowOffset: CGSize = MumchitTheme.Shadow.control

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && isEnabled
        let backingOffset = pressed
            ? CGSize(width: 2, height: 2)
            : shadowOffset
        let faceOffset = pressed
            ? CGSize(
                width: max(0, shadowOffset.width - 2),
                height: max(0, shadowOffset.height - 2)
            )
            : .zero
        let shape = RoundedRectangle(
            cornerRadius: cornerRadius,
            style: .continuous
        )

        configuration.label
            .mumchitTextStyle(.button)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: minimumHeight)
            .padding(.horizontal, MumchitTheme.Spacing.large)
            .foregroundStyle(foregroundColor)
            .background(shape.fill(backgroundColor))
            .overlay {
                shape
                    .stroke(MumchitTheme.Palette.ink, lineWidth: borderWidth)
                    .accessibilityHidden(true)
            }
            .background {
                shape
                    .fill(MumchitTheme.Palette.ink)
                    .offset(x: backingOffset.width, y: backingOffset.height)
                    .accessibilityHidden(true)
            }
            .offset(x: faceOffset.width, y: faceOffset.height)
            .opacity(isEnabled ? 1 : 0.52)
            .contentShape(shape)
            .animation(
                reduceMotion ? nil : .easeOut(duration: 0.1),
                value: pressed
            )
    }
}

/// The app's original pause control: a flat coral emergency button inside a
/// dashed focus ring. The button face and label travel together, while the
/// black backing remains fixed so the label never inherits a duplicate shadow.
struct MumchitEmergencyButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && isEnabled
        let travel: CGFloat = pressed ? 8 : 0

        ZStack {
            Circle()
                .fill(MumchitTheme.Palette.ink)
                .frame(width: 218, height: 218)
                .offset(y: 10)

            Circle()
                .fill(MumchitTheme.Palette.coral)
                .frame(width: 218, height: 218)
                .overlay {
                    Circle()
                        .stroke(
                            MumchitTheme.Palette.ink,
                            lineWidth: MumchitTheme.Border.hero
                        )
                }
                .offset(y: travel)

            configuration.label
                .frame(width: 190, height: 96)
                .offset(y: travel)

            Circle()
                .stroke(
                    MumchitTheme.Palette.ink,
                    style: StrokeStyle(lineWidth: 4, dash: [9, 7])
                )
                .frame(width: 250, height: 250)
                .accessibilityHidden(true)
        }
        .frame(width: 250, height: 250)
        .foregroundStyle(MumchitTheme.Palette.ink)
        .contentShape(Circle())
        .opacity(isEnabled ? 1 : 0.52)
        .animation(
            reduceMotion ? nil : .easeOut(duration: 0.1),
            value: pressed
        )
    }
}

struct MumchitHeroButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && isEnabled
        let shadowOffset = pressed
            ? MumchitTheme.Shadow.pressed
            : CGSize(width: 8, height: 10)

        configuration.label
            .frame(maxWidth: .infinity, minHeight: MumchitTheme.Size.heroButtonHeight)
            .padding(.horizontal, MumchitTheme.Spacing.large)
            .foregroundStyle(MumchitTheme.Palette.ink)
            .background(MumchitTheme.Palette.coral)
            .overlay {
                Rectangle()
                    .stroke(
                        MumchitTheme.Palette.ink,
                        lineWidth: MumchitTheme.Border.hero
                    )
                    .accessibilityHidden(true)
            }
            .mumchitHardShadow(shadowOffset)
            .offset(x: pressed ? 6 : 0, y: pressed ? 7 : 0)
            .opacity(isEnabled ? 1 : 0.52)
            .contentShape(Rectangle())
            .animation(
                reduceMotion ? nil : .easeOut(duration: MumchitTheme.Motion.quick),
                value: pressed
            )
    }
}

extension ButtonStyle where Self == MumchitButtonStyle {
    static var mumchitDefault: MumchitButtonStyle {
        MumchitButtonStyle(.standard)
    }

    static var mumchitPrimary: MumchitButtonStyle {
        MumchitButtonStyle(.primary)
    }

    static var mumchitDanger: MumchitButtonStyle {
        MumchitButtonStyle(.danger)
    }
}

extension ButtonStyle where Self == MumchitHeroButtonStyle {
    static var mumchitHero: MumchitHeroButtonStyle {
        MumchitHeroButtonStyle()
    }
}

extension ButtonStyle where Self == MumchitEmergencyButtonStyle {
    static var mumchitEmergency: MumchitEmergencyButtonStyle {
        MumchitEmergencyButtonStyle()
    }
}

struct MumchitIntensityScale: View {
    @Binding var selection: Int?
    var accessibilityLabel: String = "충동 강도"
    var lowerLabel: String = "낮음"
    var upperLabel: String = "매우 강함"

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private let values = Array(1...10)
    init(
        selection: Binding<Int?>,
        accessibilityLabel: String = "충동 강도",
        lowerLabel: String = "낮음",
        upperLabel: String = "매우 강함"
    ) {
        _selection = selection
        self.accessibilityLabel = accessibilityLabel
        self.lowerLabel = lowerLabel
        self.upperLabel = upperLabel
    }

    var body: some View {
        VStack(spacing: 6) {
            LazyVGrid(columns: scaleColumns, spacing: MumchitTheme.Spacing.xSmall) {
                ForEach(values, id: \.self) { value in
                    cell(value)
                }
            }

            HStack {
                Text(lowerLabel)
                Spacer()
                Text(upperLabel)
            }
            .mumchitTextStyle(.monoTag)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
    }

    private var scaleColumns: [GridItem] {
        Array(
            repeating: GridItem(
                .flexible(minimum: MumchitTheme.Size.minimumTapTarget),
                spacing: MumchitTheme.Spacing.xSmall
            ),
            count: dynamicTypeSize >= .accessibility3 ? 2 : 5
        )
    }

    private func cell(_ value: Int) -> some View {
        let selected = selection == value
        let filled = selection.map { value <= $0 } ?? false

        return Button {
            withAnimation(
                reduceMotion ? nil : .easeOut(duration: MumchitTheme.Motion.quick)
            ) {
                selection = value
            }
        } label: {
            Text(String(value))
                .mumchitTextStyle(.mono)
                .frame(
                    maxWidth: .infinity,
                    minHeight: MumchitTheme.Size.minimumTapTarget
                )
                .background(filled ? MumchitTheme.Palette.coral : MumchitTheme.Palette.paper)
                .overlay {
                    Rectangle()
                        .stroke(
                            MumchitTheme.Palette.ink,
                            lineWidth: 2
                        )
                        .accessibilityHidden(true)
                }
                .mumchitHardShadow(
                    selected ? .zero : CGSize(width: 2, height: 2)
                )
                .offset(x: selected ? 2 : 0, y: selected ? 2 : 0)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(accessibilityLabel) \(value)")
        .accessibilityValue(selected ? "선택됨" : "선택 안 됨")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
