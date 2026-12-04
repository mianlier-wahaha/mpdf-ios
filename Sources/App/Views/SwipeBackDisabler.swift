import SwiftUI
import UIKit

/// 关闭系统「左滑返回」手势：返回只能点左上角按钮，避免在预览/盖章/页面里误触。
///
/// SwiftUI 的 NavigationStack 底下仍是 UINavigationController，但 iOS 26 在导航容器上
/// 挂了 **两个** 侧滑返回手势：
/// 1. `nav.interactivePopGestureRecognizer`（经典的那个）；
/// 2. 另一个 `_UIParallaxTransitionPanGestureRecognizer`，delegate 是
///    `_UINavigationInteractiveTransition` —— 只关第 1 个时它照样能滑回去。
/// 所以这里把两个都关掉，并且做双保险：
/// - `isEnabled = false` 直接禁用手势；
/// - delegate 换成 `SwipeBackBlocker`，`gestureRecognizerShouldBegin` 恒返回 false，
///   即使系统/SwiftUI 在某次转场后把 isEnabled 重新打开，手势也起不来。
///
/// 宿主控制器可能挂在很深的层级上拿不到 `navigationController`，所以统一从窗口根控制器往下遍历找。
struct SwipeBackDisabler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> SwipeBackHostController {
        SwipeBackHostController()
    }

    func updateUIViewController(_ vc: SwipeBackHostController, context: Context) {
        vc.apply()
    }
}

final class SwipeBackHostController: UIViewController {
    private var keepAlive: Timer?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        apply()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        apply()
        startKeepAlive()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        keepAlive?.invalidate()
        keepAlive = nil
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        apply()
    }

    /// 系统/SwiftUI 在转场后可能把侧滑手势重新打开，这里定时复查一遍（开销极小）
    private func startKeepAlive() {
        keepAlive?.invalidate()
        let t = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
            self?.apply()
        }
        RunLoop.main.add(t, forMode: .common)
        keepAlive = t
    }

    func apply() {
        // 导航控制器可能还没挂上，延后一拍再试
        DispatchQueue.main.async { [weak self] in
            guard let nav = self?.navigationController ?? Self.findNavigationController() else { return }
            SwipeBackBlocker.shared.install(on: nav)
        }
    }

    /// 从当前窗口的根控制器往下找第一个 UINavigationController
    private static func findNavigationController() -> UINavigationController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for scene in scenes {
            for win in scene.windows where win.isKeyWindow || scene.windows.count == 1 {
                if let nav = search(win.rootViewController) { return nav }
            }
        }
        return nil
    }

    private static func search(_ vc: UIViewController?) -> UINavigationController? {
        guard let vc else { return nil }
        if let nav = vc as? UINavigationController { return nav }
        for child in vc.children {
            if let nav = search(child) { return nav }
        }
        if let presented = vc.presentedViewController, let nav = search(presented) { return nav }
        return nil
    }
}

/// 手势拦截器：只负责让侧滑返回手势永远不开始
final class SwipeBackBlocker: NSObject, UIGestureRecognizerDelegate {
    static let shared = SwipeBackBlocker()
    /// 记下被替换掉的系统 delegate，避免它们被提前释放
    private var originalDelegates: [ObjectIdentifier: UIGestureRecognizerDelegate] = [:]

    func install(on nav: UINavigationController) {
        // 1) 经典侧滑返回手势
        if let g = nav.interactivePopGestureRecognizer {
            block(g)
        }
        // 2) iOS 26 额外挂的视差转场手势：同样触发侧滑返回，必须一起关掉
        var containers: [UIView] = []
        if let v = nav.view { containers.append(v) }
        if let s = nav.view?.superview { containers.append(s) }
        for container in containers {
            for g in container.gestureRecognizers ?? [] {
                guard g !== nav.interactivePopGestureRecognizer else { continue }
                guard g is UIPanGestureRecognizer else { continue }
                let gName = String(describing: type(of: g))
                let dName = g.delegate.map { String(describing: type(of: $0)) } ?? ""
                if gName.contains("ParallaxTransition")
                    || dName.contains("NavigationInteractiveTransition") {
                    block(g)
                }
            }
        }
    }

    private func block(_ g: UIGestureRecognizer) {
        let key = ObjectIdentifier(g)
        if let d = g.delegate, d !== self, originalDelegates[key] == nil {
            originalDelegates[key] = d
        }
        g.isEnabled = false
        if g.delegate !== self { g.delegate = self }
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        false
    }
}
