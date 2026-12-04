import SwiftUI
import UIKit

/// 关闭系统「左滑返回」手势：返回只能点左上角按钮，避免在预览/盖章/页面里误触。
/// SwiftUI 的 NavigationStack 底下仍是 UINavigationController，直接关掉它的
/// interactivePopGestureRecognizer；左上角系统返回按钮不受影响。
struct SwipeBackDisabler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> SwipeBackHostController {
        SwipeBackHostController()
    }

    func updateUIViewController(_ vc: SwipeBackHostController, context: Context) {
        vc.disable()
    }
}

final class SwipeBackHostController: UIViewController {
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        disable()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        disable()
    }

    func disable() {
        // 导航控制器可能还没挂上，延后一拍再试
        DispatchQueue.main.async { [weak self] in
            guard let nav = self?.navigationController ?? self?.parent?.navigationController else { return }
            nav.interactivePopGestureRecognizer?.isEnabled = false
        }
    }
}
