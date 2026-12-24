import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum Palette {
    #if os(iOS)
    static let canvas = Color(uiColor: .systemGroupedBackground)
    static let surface = Color(uiColor: .secondarySystemGroupedBackground)
    static let raised = adaptive(0xEFF2F6, 0x2C2C2E)
    #else
    static let canvas = adaptive(0xFFFFFF, 0x000000)
    static let surface = adaptive(0xFFFFFF, 0x131313)
    static let raised = adaptive(0xF1F1F1, 0x1D1D1D)
    #endif
    static let sidebar = adaptive(0xF5F5F5, 0x0B0B0B)
    static let line = adaptive(0xE2E2E2, 0x333333)
    static let text = adaptive(0x161616, 0xF5F5F5)
    static let muted = adaptive(0x505050, 0xC5C5C5)
    static let faint = adaptive(0x686868, 0xA5A5A5)
    static let accent = adaptive(0x1558BE, 0x72B8FF)
    static let positive = adaptive(0x067747, 0x45F3A0)
    static let negative = adaptive(0xB52229, 0xFF5961)
    static let amber = adaptive(0x895509, 0xFFC557)
    static let solidAccent = adaptive(0x1558BE, 0x78BAFF)
    static let onSolidAccent = adaptive(0xFFFFFF, 0x0C2036)
    static let heroStart = adaptive(0xFAFAFA, 0x111111)
    static let heroEnd = adaptive(0xEDEDED, 0x242424)
    static let heroText = adaptive(0x161616, 0xF5F5F5)
    static let heroLabel = adaptive(0x505050, 0xC5C5C5)
    static let heroGlow = adaptive(0x767676, 0xA8A8A8)
    static let heroBorder = adaptive(0xDADADA, 0x333333)

    static func color(_ key: String) -> Color {
        let normalized = colorKey(key)
        return switch normalized {
        case "green": positive
        case "ice": adaptive(0x047285, 0x53DDF3)
        case "blue": accent
        case "coral": adaptive(0xA83E23, 0xFF8A71)
        case "orange": amber
        case "red": negative
        case "neutral": adaptive(0x474747, 0xC4C4C4)
        case "slate": faint
        default:
            if let value = UInt32(normalized.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) {
                Color(rgb: value)
            } else {
                accent
            }
        }
    }

    static func colorKey(_ key: String) -> String {
        let normalized = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "purple", "violet", "lavender", "indigo": return "blue"
        case "pink", "rose": return "coral"
        case "amber", "yellow": return "orange"
        case "gray": return "slate"
        case "mint": return "green"
        case "cyan", "teal": return "ice"
        default: break
        }

        if let rgb = UInt32(normalized.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) {
            let red = Int((rgb >> 16) & 255)
            let green = Int((rgb >> 8) & 255)
            let blue = Int(rgb & 255)
            // Legacy hex colors with a violet or magenta hue use the blue accent.
            if red > green, blue > green, (blue - green) * 2 >= red - green {
                return "blue"
            }
        }
        return normalized
    }

    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        #if os(macOS)
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(rgb: isDark ? dark : light)
        })
        #else
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: Double((rgb >> 16) & 255) / 255,
                green: Double((rgb >> 8) & 255) / 255,
                blue: Double(rgb & 255) / 255,
                alpha: 1
            )
        })
        #endif
    }
}

#if os(macOS)
private extension NSColor {
    convenience init(rgb: UInt32) {
        self.init(
            srgbRed: Double((rgb >> 16) & 255) / 255,
            green: Double((rgb >> 8) & 255) / 255,
            blue: Double(rgb & 255) / 255,
            alpha: 1
        )
    }
}
#endif

extension Color {
    init(rgb: UInt32) {
        #if os(macOS)
        self.init(nsColor: NSColor(rgb: rgb))
        #else
        self.init(
            .sRGB,
            red: Double((rgb >> 16) & 255) / 255,
            green: Double((rgb >> 8) & 255) / 255,
            blue: Double(rgb & 255) / 255,
            opacity: 1
        )
        #endif
    }
}

enum FinanceLayout {
    #if os(iOS)
    static let isPhone = true
    #else
    static let isPhone = false
    #endif

    static func rowOnDesktop<Content: View>(
        spacing: CGFloat, alignment: VerticalAlignment = .top,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let layout = isPhone
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing))
            : AnyLayout(HStackLayout(alignment: alignment, spacing: spacing))
        return layout { content() }
    }
}

extension View {
    @ViewBuilder
    func financeConfirmation<Actions: View>(
        _ title: String, isPresented: Binding<Bool>, @ViewBuilder actions: () -> Actions, message: () -> Text
    ) -> some View {
        #if os(iOS)
        alert(title, isPresented: isPresented, actions: actions, message: message)
        #else
        confirmationDialog(title, isPresented: isPresented, titleVisibility: .visible, actions: actions, message: message)
        #endif
    }

    @ViewBuilder
    func financeSheetFrame(width: CGFloat, height: CGFloat? = nil) -> some View {
        #if os(macOS)
        frame(width: width, height: height)
        #else
        frame(maxWidth: .infinity, maxHeight: height == nil ? nil : .infinity, alignment: .top)
        #endif
    }

    @ViewBuilder
    func financeLinkStyle() -> some View {
        #if os(macOS)
        buttonStyle(.link)
        #else
        buttonStyle(.plain)
            .foregroundStyle(Palette.accent)
            .frame(minHeight: 44)
        #endif
    }

    @ViewBuilder
    func financeCheckbox(hidesLabel: Bool = false) -> some View {
        #if os(macOS)
        if hidesLabel {
            toggleStyle(.checkbox).labelsHidden()
        } else {
            toggleStyle(.checkbox)
        }
        #else
        toggleStyle(FinanceMobileCheckboxStyle(hidesLabel: hidesLabel))
        #endif
    }

    @ViewBuilder
    func financePopover() -> some View {
        #if os(iOS)
        presentationCompactAdaptation(.popover)
        #else
        self
        #endif
    }
}

#if os(iOS)
/// The amount stays on one line when possible, moving below a long title
/// before either piece of information has to be truncated.
struct MobileAmountRow: View {
    let icon: String
    let tint: Color
    let title: String
    var caption: String? = nil
    let amount: String
    var amountColor = Palette.text

    var body: some View {
        HStack(spacing: 12) {
            Glyph(icon, tint: tint, size: 40)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    labels
                    Spacer(minLength: 0)
                    value
                }
                VStack(alignment: .leading, spacing: 4) {
                    labels
                    value
                }
            }
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var labels: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.body.weight(.medium)).foregroundStyle(Palette.text)
            if let caption {
                Text(caption).font(.footnote).foregroundStyle(Palette.muted)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var value: some View {
        Text(amount)
            .font(.body.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(amountColor)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct FinanceMobileCheckboxStyle: ToggleStyle {
    let hidesLabel: Bool

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square")
                    .font(.title2)
                    .foregroundStyle(configuration.isOn ? Palette.accent : Palette.muted)
                    .accessibilityHidden(true)
                if !hidesLabel { configuration.label }
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
        }
    }
}
#endif

struct FinanceCard<Content: View>: View {
    var padding: CGFloat
    @ViewBuilder var content: Content

    init(padding: CGFloat = 20, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        #if os(iOS)
        content
            .padding(padding <= 10 ? 12 : 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        #else
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 22))
            .overlay {
                RoundedRectangle(cornerRadius: 22).strokeBorder(Palette.line, lineWidth: 1)
                    .allowsHitTesting(false)
            }
        #endif
    }
}

struct Glyph: View {
    let symbol: String
    let tint: Color
    let size: CGFloat

    init(_ symbol: String, tint: Color = Palette.accent, size: CGFloat = 36) {
        self.symbol = symbol
        self.tint = tint
        self.size = size
    }

    var body: some View {
        #if os(iOS)
        let side = max(size, 40)
        FinanceIcon(symbol)
            .font(.system(size: max(20, side * 0.5), weight: .medium))
            .foregroundStyle(tint)
            .frame(width: side, height: side)
            .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityHidden(true)
        #else
        FinanceIcon(symbol)
            .font(.system(size: max(11, size * 0.42), weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: size * 0.3))
            .accessibilityHidden(true)
        #endif
    }
}

struct FinanceIcon: View {
    let symbol: String

    init(_ symbol: String) {
        self.symbol = symbol
    }

    var body: some View {
        if symbol.unicodeScalars.contains(where: {
            $0.properties.isEmojiPresentation || $0.value == 0xFE0F || $0.value == 0x20E3
        }) {
            Text(symbol)
        } else {
            Image(systemName: symbol)
        }
    }
}

struct SectionHeading: View {
    let title: String
    let subtitle: String?

    init(_ title: String, subtitle: String? = nil) {
        self.title = title
        self.subtitle = subtitle
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FinanceLayout.isPhone ? 4 : 5) {
            Text(title)
                .font(FinanceLayout.isPhone ? .title3.weight(.semibold) : .system(size: 20, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(Palette.text)
                .accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle)
                    .font(FinanceLayout.isPhone ? .subheadline : .system(size: 12))
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct EmptyNotice: View {
    let title: String
    let detail: String
    let symbol: String

    init(_ title: String, detail: String, symbol: String) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
    }

    var body: some View {
        VStack(spacing: 10) {
            Glyph(symbol, size: 44)
            Text(title)
                .font(FinanceLayout.isPhone ? .headline : .system(size: 15, weight: .semibold))
                .foregroundStyle(Palette.text)
                .multilineTextAlignment(.center)
            Text(detail)
                .font(FinanceLayout.isPhone ? .subheadline : .system(size: 12))
                .foregroundStyle(Palette.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 19)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
    }
}

struct FinanceButtonStyle: ButtonStyle {
    var primary = false

    func makeBody(configuration: Configuration) -> some View {
        HoverButton(configuration: configuration, primary: primary)
    }

    private struct HoverButton: View {
        let configuration: Configuration
        let primary: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovered = false

        var body: some View {
            #if os(iOS)
            configuration.label
                .font(.body.weight(.medium))
                .multilineTextAlignment(.center)
                .foregroundStyle(primary ? Palette.onSolidAccent : Palette.accent)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(minWidth: 44, minHeight: primary ? 48 : 44)
                .background(primary ? Palette.solidAccent : Palette.raised,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(.rect)
                .opacity(!isEnabled ? 0.48 : configuration.isPressed ? 0.72 : 1)
            #else
            configuration.label
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(primary ? Palette.onSolidAccent : Palette.accent)
                .padding(.horizontal, 13)
                .frame(minHeight: 34)
                .background(
                    primary ? Palette.solidAccent.opacity(hovered && isEnabled ? 0.87 : 1)
                        : hovered && isEnabled ? Palette.accent.opacity(0.13) : Palette.raised,
                    in: RoundedRectangle(cornerRadius: 10)
                )
                .contentShape(RoundedRectangle(cornerRadius: 10))
                .opacity(isEnabled ? 1 : 0.44)
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.15), value: hovered)
                .onHover { hovered = $0 }
            #endif
        }
    }
}

extension View {
    func financeField() -> some View {
        self.padding(.horizontal, FinanceLayout.isPhone ? 12 : 10)
            .padding(.vertical, 8)
            .frame(minHeight: FinanceLayout.isPhone ? 48 : nil)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 9))
            .overlay {
                RoundedRectangle(cornerRadius: 9).strokeBorder(Palette.line, lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }
}

private let russianLocale = Locale(identifier: "ru_RU")

func rub(_ amount: Int64, decimals: Bool = false) -> String {
    let value = Decimal(amount) / 100
    let digits = decimals || amount % 100 != 0 ? 2 : 0
    return value.formatted(.currency(code: "RUB").locale(russianLocale).precision(.fractionLength(digits)))
}

func signedRub(_ amount: Int64, decimals: Bool = false) -> String {
    (amount > 0 ? "+" : "") + rub(amount, decimals: decimals)
}

func shortDate(_ date: Date) -> String {
    date.formatted(Date.FormatStyle().day().month(.abbreviated).locale(russianLocale))
}

func fullDate(_ date: Date) -> String {
    date.formatted(Date.FormatStyle().day().month(.wide).year().locale(russianLocale))
}

func monthTitle(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = russianLocale
    formatter.dateFormat = "LLLL yyyy"
    return formatter.string(from: date).capitalized
}
