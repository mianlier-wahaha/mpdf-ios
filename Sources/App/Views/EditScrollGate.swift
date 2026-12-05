import UIKit

/// 编辑分区的「滚动闸门」。
///
/// 背景：批注画布用原始 `touchesBegan/Moved/Ended` 绘制，而外层 SwiftUI `ScrollView`
/// 的 pan 手势一旦识别成功，就会给命中视图发 `touchesCancelled` —— 草稿被丢弃，
/// 于是高亮/下划线/删除线只要纵向有一丁点位移就失效，画笔几乎不可用。
///
/// 做法：在包裹页面的 `UIScrollView` 上挂一个**只认单指**的 pan 手势（闸门），
/// 并让滚动视图自己的 pan **必须等闸门失败**（`require(toFail:)`）：
/// - 批注工具（高亮/下划线/删除线/画笔/形状/隐藏/橡皮擦）：单指落进画布 → 闸门开始 → 滚动被挡住 → 单指批注；
///   第二根手指落下 → 闸门失败（超过 `maximumNumberOfTouches`）→ 双指滚动页面。
/// - 选择工具：单指只有按在批注本体/控制点/删除按钮上才拦滚动，其余位置单指照常滚动。
/// - 文本工具：只用点按，单指照常滚动。
///
/// 闸门手势由单例长持：避免 `require(toFail:)` 引用到已释放的手势（画布随 LazyVStack 反复重建）。
final class EditScrollGate: NSObject, UIGestureRecognizerDelegate {
    static let shared = EditScrollGate()

    private let gate = UIPanGestureRecognizer()
    private weak var installedOn: UIScrollView?

    /// 当前页面滚动视图（画布「画到边缘自动滚动」也用它）
    var scrollView: UIScrollView? { installedOn }

    private override init() {
        super.init()
        gate.minimumNumberOfTouches = 1
        gate.maximumNumberOfTouches = 1
        // 闸门只负责挡滚动，绝不能打断画布自己的 touches 序列
        gate.cancelsTouchesInView = false
        gate.delegate = self
    }

    /// 幂等：同一滚动视图只装一次
    func install(on sv: UIScrollView) {
        guard installedOn !== sv else { return }
        installedOn = sv
        // 触摸立刻下发给画布，不再等系统 150ms 的延迟判定
        sv.delaysContentTouches = false
        if gate.view !== sv {
            gate.view?.removeGestureRecognizer(gate)
            sv.addGestureRecognizer(gate)
        }
        // 滚动 pan 必须等闸门失败：闸门开始 = 本次触摸不滚动
        sv.panGestureRecognizer.require(toFail: gate)
    }

    // MARK: - UIGestureRecognizerDelegate

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === gate, let sv = installedOn,
              let pan = gestureRecognizer as? UIPanGestureRecognizer,
              pan.numberOfTouches == 1 else { return false }

        let p = pan.location(in: sv)
        guard let hit = sv.hitTest(p, with: nil) else { return false }
        var v: UIView? = hit
        while let cur = v {
            if let canvas = cur as? AnnotationCanvasView {
                return canvas.claimsSingleFinger(at: canvas.convert(p, from: sv))
            }
            v = cur.superview
        }
        // 不在批注画布上（页面间隙、上下留白）：单指照常滚动
        return false
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        false
    }
}
