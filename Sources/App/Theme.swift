import SwiftUI

/// 设计 token：深色为主（效果图风格），浅色自动适配
enum Theme {
    static let bg = dyn(dark: 0x0B0D12, light: 0xF4F5F7)
    static let card = dyn(dark: 0x171A21, light: 0xFFFFFF)
    static let cardHi = dyn(dark: 0x1F2430, light: 0xEEF1F6)
    static let stroke = dyn(dark: 0x2A303C, light: 0xDDE1E8)
    static let text = dyn(dark: 0xF2F4F8, light: 0x11151C)
    static let textSub = dyn(dark: 0x9AA3B2, light: 0x5B6472)
    static let accent = dyn(dark: 0x4C8DFF, light: 0x2A5AA5)
    static let danger = dyn(dark: 0xFF5A5F, light: 0xD93025)
    static let ok = dyn(dark: 0x35C759, light: 0x1E8E3E)
    static let gold = dyn(dark: 0xF2C063, light: 0xB8860B)

    static let radius: CGFloat = 14
    static let radiusSm: CGFloat = 10
    static let pad: CGFloat = 16
    static let gap: CGFloat = 12

    private static func dyn(dark: UInt32, light: UInt32) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(rgb: dark) : UIColor(rgb: light) })
    }
}

extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(red: CGFloat((rgb >> 16) & 0xFF) / 255,
                  green: CGFloat((rgb >> 8) & 0xFF) / 255,
                  blue: CGFloat(rgb & 0xFF) / 255,
                  alpha: 1)
    }
}

extension Color {
    init(rgb: UInt32) { self.init(uiColor: UIColor(rgb: rgb)) }
}

// MARK: - 外观偏好

enum AppearanceMode: String, CaseIterable, Identifiable {
    case dark, light, system
    var id: String { rawValue }
    var label: String {
        switch self {
        case .dark: return "深色"
        case .light: return "浅色"
        case .system: return "跟随系统"
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }
}

// MARK: - 通用组件

/// 卡片容器：圆角 + 细描边 + 卡片底色
struct CardBox<Content: View>: View {
    var padding: CGFloat = Theme.pad
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                    .stroke(Theme.stroke, lineWidth: 1)
            )
    }
}

/// 分组小标题
struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Theme.textSub)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 参数滑杆行：标题 + 数值 + 滑杆（效果图面板里的参数条样式）
struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let format: (Double) -> String
    var onEditingChanged: ((Bool) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(Theme.text)
                Spacer()
                Text(format(value))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Theme.textSub)
            }
            Slider(value: $value, in: range) { editing in
                onEditingChanged?(editing)
            }
            .tint(Theme.accent)
        }
    }
}

extension View {
    /// 页面级背景（效果图深色底）
    func themedBackground() -> some View {
        background(Theme.bg.ignoresSafeArea())
    }
}
