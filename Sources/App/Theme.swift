import SwiftUI
import UIKit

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

    /// 底部操作区统一底色：背景一直铺到屏幕物理底边（吃掉 Home 指示条那一段），
    /// 内容与底边的间距由 `ScreenInset.barBottom` 统一给，避免各界面各写各的。
    func bottomBarBackground(_ color: Color = Theme.card) -> some View {
        background(color.ignoresSafeArea(.container, edges: .bottom))
    }
}

// MARK: - 屏幕安全区（底部操作区统一间距）

enum ScreenInset {
    /// 当前窗口底部安全区高度（Home 指示条区域；模拟器/无刘海机型为 0）
    @MainActor
    static var bottom: CGFloat {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap { $0.windows }
        let win = windows.first(where: { $0.isKeyWindow }) ?? windows.first
        return win?.safeAreaInsets.bottom ?? 0
    }

    /// 底部操作区内容到屏幕底边的统一间距。
    /// 逻辑：底部栏背景铺满到屏幕底边，按钮/图标允许落进安全区内，
    /// 但始终与 Home 指示条保持 ≥ 12pt 间隙——既把屏幕下方用起来，又不压指示条、不影响点击。
    @MainActor
    static var barBottom: CGFloat {
        let inset = bottom
        guard inset > 0 else { return 12 }
        return max(12, inset - 14)
    }
}
