import UIKit
import SwiftUI

/// 画布回传事件
enum AnnotationEditEvent {
    case select(UUID?)
    /// 连续手势开始 / 结束（期间用 record: false，结束后统一落一条撤销记录）
    case beginLive
    case endLive
    /// 删除 + 新增/更新（新增、更新、整条擦除、局部擦除切分都用它）
    case mutate(removed: Set<UUID>, upserted: [AnnotationItem], record: Bool)
    /// 请求输入文字（文本工具落点 / 双击改字）
    case requestText(at: CGPoint, existing: UUID?)
}

/// 批注画布：绘制本页批注 + 选中框/控制点，并用触摸完成绘制、移动、缩放、擦除。
/// 坐标系：视图点 ↔ 页面显示空间 pt（原点在左上、y 向下），换算系数 k = 视图宽 / 页宽。
final class AnnotationCanvasView: UIView {
    var pageIndex = 0
    var pageSize: CGSize = .zero { didSet { setNeedsDisplay() } }
    var items: [AnnotationItem] = [] { didSet { setNeedsDisplay() } }
    var selectedID: UUID? { didSet { setNeedsDisplay() } }
    var tool: EditTool = .select { didSet { setNeedsDisplay() } }
    var settings: EditSettings?
    /// 划选文字 → 逐行矩形（页面显示空间）；无文字层返回 nil
    var textRectsProvider: ((CGRect) -> [CGRect]?)?
    var onEvent: ((AnnotationEditEvent) -> Void)?

    private var draft: AnnotationItem?
    private var dragItem: AnnotationItem?
    private var activeHandle: Int?
    private var lastPoint: CGPoint = .zero
    private var erasing = false
    private var eraserTrail: [CGPoint] = []
    private var didChange = false

    /// 本次手势的主手指：第二根手指落下即放弃本次批注（用户改用双指滚动）
    private weak var activeTouch: UITouch?
    /// 主手指最近一次的窗口坐标（自动滚动时按它换算新的画布坐标）
    private var lastWindowPoint: CGPoint = .zero
    private var autoScrollTimer: Timer?
    /// 自动滚动触发区（距可视上下边缘的点数）
    private let autoScrollEdge: CGFloat = 56
    /// 自动滚动最大速度（pt / 帧，60fps）
    private let autoScrollMaxStep: CGFloat = 12

    /// 非选择工具下按下时命中的已有批注：松手没怎么动 = 点按 → 选中；拖动超过阈值 = 照常绘制
    private var tapCandidate: AnnotationItem?
    /// 本次手势起点（页面显示空间），用于区分点按与拖动
    private var gestureStart: CGPoint = .zero
    /// 非选择工具下正在拖动「已选中的批注」（此时不新建批注）
    private var movingSelected = false
    /// 点按判定阈值（视图 pt）
    private let tapSlop: CGFloat = 8

    private var k: CGFloat { bounds.width / max(pageSize.width, 1) }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        // 必须允许多指：第二根手指落下时要能主动放弃草稿，把滚动交还给页面
        isMultipleTouchEnabled = true
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        ensureGateInstalled()
    }

    /// 把滚动闸门装到包裹页面的滚动视图上（幂等；SwiftUI 每次刷新都会走一遍）
    func ensureGateInstalled() {
        guard window != nil, let sv = hostScrollView else { return }
        EditScrollGate.shared.install(on: sv)
    }

    /// 向上找最近的 UIScrollView（SwiftUI ScrollView 的底板）
    private var hostScrollView: UIScrollView? {
        var v: UIView? = superview
        while let cur = v {
            if let sv = cur as? UIScrollView { return sv }
            v = cur.superview
        }
        return nil
    }

    // MARK: - 单指归属

    /// 滚动闸门询问：单指落在这里时，是画布要（拦住页面滚动）还是页面要（照常滚动）？
    func claimsSingleFinger(at viewPoint: CGPoint) -> Bool {
        switch tool {
        case .select:
            guard k > 0 else { return false }
            if let sel = selectedItem {
                if deleteButtonRect(for: sel).contains(viewPoint) { return true }
                if handleIndex(at: viewPoint, for: sel) != nil { return true }
            }
            let q = toPage(viewPoint)
            return items.contains { $0.hit(q, tolerance: 10 / k) }
        case .textBox:
            // 文本工具只用到点按，单指照常滚动页面
            return false
        case .highlight, .underline, .strikeOut, .pen, .shape, .redact, .eraser:
            return true
        }
    }

    // MARK: - 坐标换算

    private func toPage(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x / k, y: p.y / k) }
    private func toView(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * k, y: p.y * k) }

    private var selectedItem: AnnotationItem? {
        guard let id = selectedID else { return nil }
        return items.first { $0.id == id }
    }

    /// 控制点命中（视图坐标，容差 16pt 便于手指点按）
    private func handleIndex(at viewPoint: CGPoint, for item: AnnotationItem) -> Int? {
        for (i, h) in item.handlePoints().enumerated() {
            let v = toView(h)
            if hypot(v.x - viewPoint.x, v.y - viewPoint.y) <= 18 { return i }
        }
        return nil
    }

    /// 删除按钮（选中框右上角外侧）
    private func deleteButtonRect(for item: AnnotationItem) -> CGRect {
        let b = item.bounds(padding: 4)
        let topRight = toView(CGPoint(x: b.maxX, y: b.minY))
        return CGRect(x: topRight.x - 4, y: topRight.y - 30, width: 30, height: 30)
    }

    /// 命中已有批注（最上层优先）
    private func hitItem(at q: CGPoint) -> AnnotationItem? {
        guard k > 0 else { return nil }
        return items.reversed().first { $0.hit(q, tolerance: 10 / k) }
    }

    /// 文字标记草稿的「所见即所得」形态：与松手后的落点规则完全一致（不含文字层吸附）。
    ///
    /// 下划线 / 删除线一律按**拖动中线**画细线 —— 先横向拉出线段，再上下移动手指时线条跟着上下走；
    /// 松手后沿用同一规则，位置不再二次跳变（原先下划线预览按拖动框底边画，松手又落到中线，
    /// 且向上拖时底边不动，所以既会跳位又只能往下调）。
    private static func textMarkPreview(_ d: AnnotationItem) -> AnnotationItem {
        guard d.kind.isTextMark, let a = d.points.first, let b = d.points.last else { return d }
        var m = d
        let drag = AnnotationItem.rect(from: a, b)
        if d.kind == .highlight {
            m.rects = [drag]            // 高亮：扫描件降级为框选
            return m
        }
        if abs(b.y - a.y) <= abs(b.x - a.x) * 0.5 {
            let lw = max(CGFloat(d.lineWidth), 1)
            let midY = (a.y + b.y) / 2
            m.rects = [CGRect(x: drag.minX, y: midY - lw / 2, width: drag.width, height: lw)]
        } else {
            m.kind = .line              // 斜向拖动：降级为拉直线
            m.points = [a, b]
            m.rects = []
        }
        return m
    }

    // MARK: - 触摸

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let settings, let touch = touches.first else { return }
        // 第二根手指落下：用户改用双指滚动，放弃本次批注
        if let active = activeTouch, active !== touch {
            finishGesture(cancelled: true)
            return
        }
        activeTouch = touch
        lastWindowPoint = touch.location(in: nil)
        let p = touch.location(in: self)
        let q = toPage(p)
        gestureStart = q
        tapCandidate = nil
        movingSelected = false

        // 任何工具下（橡皮擦除外）：已选批注的 ✕ 与控制点都可用 → 改参数 / 删除 / 缩放
        if tool != .eraser, let sel = selectedItem {
            if deleteButtonRect(for: sel).contains(p) {
                onEvent?(.mutate(removed: [sel.id], upserted: [], record: true))
                onEvent?(.select(nil))
                return
            }
            if let h = handleIndex(at: p, for: sel) {
                activeHandle = h
                dragItem = sel
                didChange = false
                setNeedsDisplay()
                return
            }
        }

        switch tool {
        case .select:
            if let hit = hitItem(at: q) {
                onEvent?(.select(hit.id))
                dragItem = hit
                lastPoint = q
                didChange = false
            } else {
                onEvent?(.select(nil))
                dragItem = nil
            }

        case .textBox:
            // 点到已有文本批注 → 原地改字；点到其他批注 → 选中（可改参数/删除）；否则在落点新建
            if let hit = items.reversed().first(where: { $0.kind == .text && $0.hit(q, tolerance: 6 / k) }) {
                onEvent?(.requestText(at: hit.points.first ?? q, existing: hit.id))
            } else if let hit = hitItem(at: q) {
                onEvent?(.select(hit.id))
            } else {
                onEvent?(.requestText(at: q, existing: nil))
            }

        case .eraser:
            erasing = true
            eraserTrail = [q]
            onEvent?(.beginLive)
            eraseStep(at: q, settings: settings)

        case .highlight, .underline, .strikeOut, .pen, .shape, .redact:
            // 命中已有批注：先当「点按候选」，拖动超过阈值才真正开始画
            if let hit = hitItem(at: q) {
                if hit.id == selectedID {
                    // 已选中的批注：拖动 = 移动（与选择工具一致）
                    dragItem = hit
                    lastPoint = q
                    didChange = false
                    movingSelected = true
                    setNeedsDisplay()
                    return
                }
                tapCandidate = hit
            }
            makeDraft(at: q, settings: settings)
        }
        setNeedsDisplay()
        // 橡皮擦一按下就开始擦；画笔类等真正拖动起来再开自动滚动（点按时不该滚页面）
        if erasing { startAutoScroll() }
    }

    /// 按当前工具在 q 处起一条草稿
    private func makeDraft(at q: CGPoint, settings: EditSettings) {
        switch tool {
        case .highlight, .underline, .strikeOut:
            var d = AnnotationItem(kind: tool == .highlight ? .highlight
                                   : (tool == .underline ? .underline : .strikeOut),
                                   pageIndex: pageIndex)
            applyTextMarkSettings(&d, tool: tool, settings: settings)
            d.rects = [CGRect(origin: q, size: .zero)]
            d.points = [q, q]
            draft = d

        case .pen:
            var d = AnnotationItem(kind: .pen, pageIndex: pageIndex,
                                   stroke: settings.penColor,
                                   lineWidth: settings.penWidth,
                                   opacity: settings.penOpacity,
                                   smooth: settings.penSmooth)
            d.points = [q]
            draft = d

        case .shape:
            var d = AnnotationItem(kind: settings.shapeKind, pageIndex: pageIndex,
                                   stroke: settings.shapeStrokeColor,
                                   fill: settings.shapeFill,
                                   lineWidth: settings.shapeStrokeWidth,
                                   border: settings.shapeBorder,
                                   pattern: settings.shapePattern,
                                   opacity: settings.shapeOpacity)
            d.points = [q, q]
            draft = d

        case .redact:
            var d = AnnotationItem(kind: .redact, pageIndex: pageIndex,
                                   fill: settings.redactColor)
            d.points = [q, q]
            draft = d

        default:
            break
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = activeTouch, touches.contains(touch) else { return }
        lastWindowPoint = touch.location(in: nil)
        let q = toPage(touch.location(in: self))

        if let h = activeHandle, let base = dragItem {
            var m = base
            m.resize(handle: h, to: q)
            replace(m)
            dragItem = m
            didChange = true
            return
        }

        if (tool == .select || movingSelected), let base = dragItem, base.id == selectedID {
            let delta = CGPoint(x: q.x - lastPoint.x, y: q.y - lastPoint.y)
            guard abs(delta.x) > 0.01 || abs(delta.y) > 0.01 else { return }
            var m = base
            m.move(by: delta)
            replace(m)
            dragItem = m
            lastPoint = q
            didChange = true
            return
        }

        // 还没拖出点按阈值：仍算点按（不延伸草稿）
        if tapCandidate != nil,
           hypot(q.x - gestureStart.x, q.y - gestureStart.y) * k <= tapSlop {
            return
        }
        tapCandidate = nil

        extend(to: q)
    }

    /// 把笔迹/橡皮延伸到页面显示空间的点 q（触摸移动与自动滚动共用）
    private func extend(to q: CGPoint) {
        guard let settings else { return }

        if erasing {
            eraserTrail.append(q)
            eraseStep(at: q, settings: settings)
            setNeedsDisplay()
            return
        }

        guard var d = draft else { return }
        startAutoScroll()
        switch d.kind {
        case .pen:
            if let last = d.points.last, hypot(last.x - q.x, last.y - q.y) < 0.8 { return }
            d.points.append(q)
        case .highlight, .underline, .strikeOut:
            guard let start = d.points.first else { return }
            d.points = [start, q]
            d.rects = [AnnotationItem.rect(from: start, q)]
        default:
            guard let start = d.points.first else { return }
            d.points = [start, q]
        }
        draft = d
        setNeedsDisplay()
    }

    // MARK: - 边缘自动滚动

    private func startAutoScroll() {
        guard autoScrollTimer == nil, hostScrollView != nil else { return }
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.autoScrollTick()
        }
        RunLoop.main.add(t, forMode: .common)   // 触摸跟踪期间也照常触发
        autoScrollTimer = t
    }

    private func stopAutoScroll() {
        autoScrollTimer?.invalidate()
        autoScrollTimer = nil
    }

    /// 手指停在可视区上下边缘时把页面滚走，并按新的对应位置继续延伸笔迹
    private func autoScrollTick() {
        guard draft != nil || erasing, let sv = hostScrollView else {
            stopAutoScroll()
            return
        }
        let p = sv.convert(lastWindowPoint, from: nil)
        let vis = sv.bounds
        var ratio: CGFloat = 0
        if p.y > vis.maxY - autoScrollEdge {
            ratio = (p.y - (vis.maxY - autoScrollEdge)) / autoScrollEdge
        } else if p.y < vis.minY + autoScrollEdge {
            ratio = -((vis.minY + autoScrollEdge) - p.y) / autoScrollEdge
        }
        guard ratio != 0 else { return }

        let step = max(-1, min(1, ratio)) * autoScrollMaxStep
        let top = -sv.adjustedContentInset.top
        let bottom = max(top, sv.contentSize.height + sv.adjustedContentInset.bottom - vis.height)
        let ny = min(max(sv.contentOffset.y + step, top), bottom)
        guard abs(ny - sv.contentOffset.y) > 0.01 else { return }
        sv.contentOffset.y = ny

        // 页面滚走后，同一屏幕位置对应的画布坐标变了：按新坐标继续画
        extend(to: toPage(convert(lastWindowPoint, from: nil)))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let active = activeTouch, touches.contains(active) else { return }
        finishGesture()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let active = activeTouch, touches.contains(active) else { return }
        finishGesture(cancelled: true)
    }

    private func finishGesture(cancelled: Bool = false) {
        activeTouch = nil
        stopAutoScroll()

        // 非选择工具下的点按：选中已有批注（面板可改参数、✕ 可删除），不产生新批注
        if let hit = tapCandidate {
            tapCandidate = nil
            draft = nil
            movingSelected = false
            if !cancelled { onEvent?(.select(hit.id)) }
            setNeedsDisplay()
            return
        }

        if activeHandle != nil || dragItem != nil {
            if didChange, let id = selectedID, let item = items.first(where: { $0.id == id }) {
                onEvent?(.mutate(removed: [], upserted: [item], record: true))
            }
            activeHandle = nil
            dragItem = nil
            movingSelected = false
            didChange = false
            setNeedsDisplay()
            return
        }

        if erasing {
            erasing = false
            eraserTrail = []
            onEvent?(.endLive)
            setNeedsDisplay()
            return
        }

        guard var d = draft else { return }
        draft = nil
        guard !cancelled else { setNeedsDisplay(); return }

        switch d.kind {
        case .pen:
            guard d.points.count >= 2 else { setNeedsDisplay(); return }
        case .highlight, .underline, .strikeOut:
            guard let a = d.points.first, let b = d.points.last,
                  abs(a.x - b.x) > 2 || abs(a.y - b.y) > 2 else { setNeedsDisplay(); return }
            let drag = AnnotationItem.rect(from: a, b)
            if let lines = textRectsProvider?(drag), !lines.isEmpty {
                d.rects = lines
                d.points = []
            } else {
                // 无文字层：与拖动时的预览完全一致（细线居中于拖动中线 / 斜向降级为直线），松手不再跳位
                d = AnnotationCanvasView.textMarkPreview(d)
                if d.kind.isTextMark { d.points = [] }
            }
        default:
            guard d.points.count >= 2 else { setNeedsDisplay(); return }
            let r = AnnotationItem.rect(from: d.points[0], d.points[1])
            guard r.width > 2 || r.height > 2 else { setNeedsDisplay(); return }
        }

        onEvent?(.mutate(removed: [], upserted: [d], record: true))
        onEvent?(.select(d.id))
        setNeedsDisplay()
    }

    // MARK: - 橡皮擦

    private func eraseStep(at q: CGPoint, settings: EditSettings) {
        let radius = CGFloat(settings.eraserSize) / 2
        var removed: Set<UUID> = []
        var upserted: [AnnotationItem] = []
        for item in items {
            guard item.hit(q, tolerance: radius) else { continue }
            if settings.eraserPartial, item.kind == .pen {
                let pieces = AnnotationCanvasView.splitPen(item, around: q, radius: radius)
                removed.insert(item.id)
                upserted.append(contentsOf: pieces)
            } else {
                removed.insert(item.id)
            }
        }
        guard !removed.isEmpty else { return }
        items.removeAll { removed.contains($0.id) }
        items.append(contentsOf: upserted)
        if let sel = selectedID, removed.contains(sel) { onEvent?(.select(nil)) }
        onEvent?(.mutate(removed: removed, upserted: upserted, record: false))
    }

    /// 局部擦除：把笔迹按「离擦除点的距离」切成多段
    static func splitPen(_ item: AnnotationItem, around center: CGPoint, radius: CGFloat) -> [AnnotationItem] {
        var runs: [[CGPoint]] = []
        var current: [CGPoint] = []
        for p in item.points {
            if hypot(p.x - center.x, p.y - center.y) <= radius {
                if current.count >= 2 { runs.append(current) }
                current = []
            } else {
                current.append(p)
            }
        }
        if current.count >= 2 { runs.append(current) }
        return runs.map { pts in
            var piece = item
            piece.id = UUID()
            piece.points = pts
            return piece
        }
    }

    // MARK: - 辅助

    private func replace(_ item: AnnotationItem) {
        if let i = items.firstIndex(where: { $0.id == item.id }) {
            items[i] = item
        }
        setNeedsDisplay()
    }

    private func applyTextMarkSettings(_ d: inout AnnotationItem, tool: EditTool, settings: EditSettings) {
        switch tool {
        case .highlight:
            d.stroke = settings.highlightColor
            d.opacity = 1
        case .underline:
            d.stroke = settings.underlineColor
            d.lineWidth = settings.underlineWidth
            d.wavy = settings.underlineWavy
        default:
            d.stroke = settings.strikeColor
            d.lineWidth = settings.strikeWidth
        }
    }

    // MARK: - 绘制

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), pageSize.width > 1, k > 0 else { return }
        ctx.saveGState()
        ctx.scaleBy(x: k, y: k)
        AnnotationRenderer.draw(items, in: ctx)
        // 草稿按「松手后会变成的样子」画（文字标记尤其重要：下划线/删除线预览与落点一致，不跳位）
        if let draft { AnnotationRenderer.draw(AnnotationCanvasView.textMarkPreview(draft), in: ctx) }
        ctx.restoreGState()

        // 选中框在任何工具下都显示（绘制/擦除过程中先隐藏，避免干扰）
        if let sel = selectedItem, draft == nil, !erasing {
            drawSelection(sel, in: ctx)
        }
        if erasing, let settings {
            let r = CGFloat(settings.eraserSize) / 2 * k
            ctx.saveGState()
            ctx.setStrokeColor(UIColor.systemBlue.cgColor)
            ctx.setLineWidth(1.5)
            for p in eraserTrail.suffix(40) {
                let v = toView(p)
                ctx.strokeEllipse(in: CGRect(x: v.x - r, y: v.y - r, width: r * 2, height: r * 2))
            }
            ctx.restoreGState()
        }
    }

    private func drawSelection(_ item: AnnotationItem, in ctx: CGContext) {
        let b = item.bounds(padding: 4)
        let v = CGRect(x: b.minX * k, y: b.minY * k, width: b.width * k, height: b.height * k)
        ctx.saveGState()
        ctx.setStrokeColor(UIColor.systemBlue.cgColor)
        ctx.setLineWidth(1.2)
        ctx.setLineDash(phase: 0, lengths: [5, 3])
        ctx.stroke(v)
        ctx.setLineDash(phase: 0, lengths: [])
        for h in item.handlePoints() {
            let c = toView(h)
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fillEllipse(in: CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12))
            ctx.setStrokeColor(UIColor.systemBlue.cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12))
        }
        // ✕ 删除按钮
        let d = deleteButtonRect(for: item)
        ctx.setFillColor(UIColor.systemRed.cgColor)
        ctx.fillEllipse(in: CGRect(x: d.minX + 3, y: d.minY + 3, width: 24, height: 24))
        ctx.setStrokeColor(UIColor.white.cgColor)
        ctx.setLineWidth(2)
        let cx = d.midX, cy = d.midY
        ctx.move(to: CGPoint(x: cx - 5, y: cy - 5)); ctx.addLine(to: CGPoint(x: cx + 5, y: cy + 5))
        ctx.move(to: CGPoint(x: cx + 5, y: cy - 5)); ctx.addLine(to: CGPoint(x: cx - 5, y: cy + 5))
        ctx.strokePath()
        ctx.restoreGState()
    }
}

/// SwiftUI 侧包装：把会话里的本页批注喂给画布，并把画布事件转回会话
struct AnnotationOverlay: UIViewRepresentable {
    let pageIndex: Int
    let pageSize: CGSize
    let cellSize: CGSize
    @ObservedObject var session: DocumentSession
    @ObservedObject var settings: EditSettings
    var onRequestText: (CGPoint, UUID?) -> Void

    func makeUIView(context: Context) -> AnnotationCanvasView {
        let v = AnnotationCanvasView()
        v.isUserInteractionEnabled = true
        return v
    }

    func updateUIView(_ v: AnnotationCanvasView, context: Context) {
        v.pageIndex = pageIndex
        v.pageSize = pageSize
        v.items = session.annotations(forPage: pageIndex)
        v.selectedID = session.selectedAnnotationID
        v.tool = settings.tool
        v.settings = settings
        v.ensureGateInstalled()
        v.textRectsProvider = { r in
            MainActor.assumeIsolated { session.textLineRects(pageIndex: pageIndex, displayRect: r) }
        }
        v.onEvent = { ev in
            MainActor.assumeIsolated { handle(ev) }
        }
    }

    @MainActor
    private func handle(_ ev: AnnotationEditEvent) {
        switch ev {
        case .select(let id):
            session.selectedAnnotationID = id
        case .beginLive:
            session.beginLive()
        case .endLive:
            session.endLive()
        case .mutate(let removed, let upserted, let record):
            var list = upserted
            // 隐藏工具「每页同一位置」：把这次画的遮挡复制到所有页
            if settings.redactEveryPage {
                var expanded: [AnnotationItem] = []
                for a in list where a.kind == .redact {
                    for p in 0..<max(session.pageCount, 1) {
                        var copy = a
                        if p != a.pageIndex { copy.id = UUID() }
                        copy.pageIndex = p
                        expanded.append(copy)
                    }
                }
                if !expanded.isEmpty { list = expanded }
            }
            session.applyAnnotationEdit(removed: removed, upserted: list, record: record)
        case .requestText(let point, let existing):
            onRequestText(point, existing)
        }
    }
}
