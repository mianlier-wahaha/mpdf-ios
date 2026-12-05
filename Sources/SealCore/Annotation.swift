import Foundation
import CoreGraphics
import CoreText

// MARK: - 颜色

/// 批注颜色（0...1 分量）。不依赖 SwiftUI / UIKit，SealCore 纯算法层与 UI 层共用。
public struct AnnotationColor: Codable, Hashable, Sendable {
    public var r: Double
    public var g: Double
    public var b: Double
    public var a: Double

    public init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    public var cgColor: CGColor {
        CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(),
                components: [CGFloat(r), CGFloat(g), CGFloat(b), CGFloat(a)])
            ?? CGColor(gray: 0, alpha: 1)
    }

    public func withAlpha(_ alpha: Double) -> AnnotationColor {
        AnnotationColor(r: r, g: g, b: b, a: alpha)
    }

    public static let red = AnnotationColor(r: 0.95, g: 0.20, b: 0.20)
    public static let yellow = AnnotationColor(r: 1.00, g: 0.85, b: 0.20)
    public static let green = AnnotationColor(r: 0.20, g: 0.70, b: 0.30)
    public static let blue = AnnotationColor(r: 0.15, g: 0.40, b: 0.90)
    public static let black = AnnotationColor(r: 0, g: 0, b: 0)
    public static let white = AnnotationColor(r: 1, g: 1, b: 1)
    public static let gray = AnnotationColor(r: 0.5, g: 0.5, b: 0.5)
    /// 面板色板
    public static let palette: [AnnotationColor] = [red, yellow, green, blue, black, white, gray]
}

// MARK: - 枚举

public enum AnnotationKind: String, Codable, CaseIterable, Sendable {
    case highlight, underline, strikeOut
    case pen
    case rect, ellipse, line, arrow, doubleArrow
    case text
    case redact

    /// 矩形类（两个对角点）
    public var isBox: Bool { self == .rect || self == .ellipse || self == .redact }
    /// 线段类（起点 + 终点）
    public var isLine: Bool { self == .line || self == .arrow || self == .doubleArrow }
    /// 文字标记类（按行矩形）
    public var isTextMark: Bool { self == .highlight || self == .underline || self == .strikeOut }
}

public enum AnnotationBorderStyle: String, Codable, CaseIterable, Sendable {
    case solid, dashed, dotted, dashDot

    public var dash: [CGFloat]? {
        switch self {
        case .solid: return nil
        case .dashed: return [6, 4]
        case .dotted: return [1.2, 3]
        case .dashDot: return [6, 3, 1.2, 3]
        }
    }

    public var label: String {
        switch self {
        case .solid: return "实线"
        case .dashed: return "虚线"
        case .dotted: return "点线"
        case .dashDot: return "点划线"
        }
    }
}

public enum AnnotationFillPattern: String, Codable, CaseIterable, Sendable {
    case none, diagonal, crosshatch, dots

    public var label: String {
        switch self {
        case .none: return "无"
        case .diagonal: return "斜线"
        case .crosshatch: return "网格"
        case .dots: return "圆点"
        }
    }
}

// MARK: - 批注

/// 一条批注。几何一律存 **页面显示空间 pt，原点左上、y 向下**（与预览叠加层坐标系一致）；
/// 导出时由调用方把 PDF 上下文翻转成同样的坐标系再绘制。
public struct AnnotationItem: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var kind: AnnotationKind
    public var pageIndex: Int
    /// pen = 折线点；isBox = [左上, 右下]；isLine = [起点, 终点]；text = [左上角]
    public var points: [CGPoint]
    /// isTextMark = 逐行矩形（划选文字按行；扫描件降级为框选 / 拉线）
    public var rects: [CGRect]
    public var text: String
    public var stroke: AnnotationColor
    public var fill: AnnotationColor?
    public var lineWidth: Double
    public var border: AnnotationBorderStyle
    public var pattern: AnnotationFillPattern
    public var fontSize: Double
    public var bold: Bool
    public var italic: Bool
    /// 文本旋转（度，90 的倍数，顺时针）
    public var rotation: Double
    public var opacity: Double
    /// 下划线波浪样式
    public var wavy: Bool
    /// 画笔平滑
    public var smooth: Bool

    public init(kind: AnnotationKind,
                pageIndex: Int,
                points: [CGPoint] = [],
                rects: [CGRect] = [],
                text: String = "",
                stroke: AnnotationColor = .red,
                fill: AnnotationColor? = nil,
                lineWidth: Double = 2,
                border: AnnotationBorderStyle = .solid,
                pattern: AnnotationFillPattern = .none,
                fontSize: Double = 16,
                bold: Bool = false,
                italic: Bool = false,
                rotation: Double = 0,
                opacity: Double = 1,
                wavy: Bool = false,
                smooth: Bool = true) {
        self.id = UUID()
        self.kind = kind
        self.pageIndex = pageIndex
        self.points = points
        self.rects = rects
        self.text = text
        self.stroke = stroke
        self.fill = fill
        self.lineWidth = lineWidth
        self.border = border
        self.pattern = pattern
        self.fontSize = fontSize
        self.bold = bold
        self.italic = italic
        self.rotation = rotation
        self.opacity = opacity
        self.wavy = wavy
        self.smooth = smooth
    }

    // MARK: 几何

    public static func rect(from a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y),
               width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// 文本尺寸（CoreText 量出来的真实排版尺寸）
    public var textSize: CGSize {
        AnnotationText.size(text, size: fontSize, bold: bold, italic: italic)
    }

    /// 纯几何包围盒（不含线宽外扩），用于控制点与缩放映射
    public var geometryBounds: CGRect {
        if !rects.isEmpty {
            return rects.dropFirst().reduce(rects[0]) { $0.union($1) }
        }
        switch kind {
        case .text:
            let o = points.first ?? .zero
            let s = textSize
            return CGRect(origin: o, size: s)
        default:
            guard let first = points.first else { return .zero }
            return points.dropFirst().reduce(CGRect(origin: first, size: .zero)) {
                $0.union(CGRect(origin: $1, size: .zero))
            }
        }
    }

    /// 选中框 / 命中测试用的包围盒（含线宽外扩）
    public func bounds(padding: CGFloat = 0) -> CGRect {
        let g = geometryBounds
        let pad = CGFloat(lineWidth) / 2 + padding
        return g.insetBy(dx: -pad, dy: -pad)
    }

    /// 控制点：矩形类 / 文本 / 画笔 / 文字标记 = 四角；线段类 = 两端
    public func handlePoints() -> [CGPoint] {
        if kind.isLine {
            return points.count >= 2 ? [points[0], points[1]] : []
        }
        let r = geometryBounds
        guard r.width > 0 || r.height > 0 else { return [] }
        return [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
                CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
    }

    public mutating func move(by delta: CGPoint) {
        points = points.map { CGPoint(x: $0.x + delta.x, y: $0.y + delta.y) }
        rects = rects.map { $0.offsetBy(dx: delta.x, dy: delta.y) }
    }

    /// 拖控制点改几何。handle 下标与 `handlePoints()` 对应。
    public mutating func resize(handle: Int, to p: CGPoint) {
        if kind.isLine {
            guard points.count >= 2 else { return }
            if handle == 0 { points[0] = p } else { points[1] = p }
            return
        }
        if kind.isBox {
            guard points.count >= 2 else { return }
            let old = AnnotationItem.rect(from: points[0], points[1])
            let nr = AnnotationItem.resized(old, handle: handle, to: p)
            points = [nr.origin, CGPoint(x: nr.maxX, y: nr.maxY)]
            return
        }
        if kind == .text {
            let old = geometryBounds
            guard old.height > 0.5 else { return }
            let k = max(0.2, abs(p.y - old.midY) * 2 / old.height)
            fontSize = min(max(fontSize * Double(k), 6), 400)
            return
        }
        // 画笔 / 文字标记：整体按新包围盒线性映射
        let old = geometryBounds
        guard old.width > 0.5, old.height > 0.5 else { return }
        let nr = AnnotationItem.resized(old, handle: handle, to: p)
        guard nr.width > 1, nr.height > 1 else { return }
        let sx = nr.width / old.width, sy = nr.height / old.height
        func map(_ q: CGPoint) -> CGPoint {
            CGPoint(x: nr.minX + (q.x - old.minX) * sx, y: nr.minY + (q.y - old.minY) * sy)
        }
        points = points.map(map)
        rects = rects.map {
            CGRect(x: nr.minX + ($0.minX - old.minX) * sx, y: nr.minY + ($0.minY - old.minY) * sy,
                   width: $0.width * sx, height: $0.height * sy)
        }
    }

    /// 拖第 handle 个角（0 左上 / 1 右上 / 2 右下 / 3 左下）后的新矩形
    static func resized(_ old: CGRect, handle: Int, to p: CGPoint) -> CGRect {
        var minX = old.minX, minY = old.minY, maxX = old.maxX, maxY = old.maxY
        switch handle {
        case 0: minX = p.x; minY = p.y
        case 1: maxX = p.x; minY = p.y
        case 2: maxX = p.x; maxY = p.y
        default: minX = p.x; maxY = p.y
        }
        return CGRect(x: min(minX, maxX), y: min(minY, maxY),
                      width: abs(maxX - minX), height: abs(maxY - minY))
    }

    // MARK: 命中测试

    public func hit(_ p: CGPoint, tolerance: CGFloat) -> Bool {
        let pad = CGFloat(lineWidth) / 2 + tolerance
        switch kind {
        case .rect, .ellipse, .redact, .text:
            return bounds(padding: tolerance).contains(p)
        case .line, .arrow, .doubleArrow:
            guard points.count >= 2 else { return false }
            return AnnotationItem.distance(from: p, toSegment: points[0], points[1]) <= pad
        case .pen:
            guard points.count >= 2 else {
                return points.first.map { hypot($0.x - p.x, $0.y - p.y) <= pad } ?? false
            }
            for i in 0..<(points.count - 1) {
                if AnnotationItem.distance(from: p, toSegment: points[i], points[i + 1]) <= pad {
                    return true
                }
            }
            return false
        case .highlight, .underline, .strikeOut:
            return rects.contains { $0.insetBy(dx: -tolerance, dy: -tolerance).contains(p) }
        }
    }

    public static func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        if len2 < 0.0001 { return hypot(p.x - a.x, p.y - a.y) }
        let t = min(max(((p.x - a.x) * dx + (p.y - a.y) * dy) / len2, 0), 1)
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }
}

// MARK: - 文本排版（CoreText，预览与导出共用）

public enum AnnotationText {
    public static func font(size: Double, bold: Bool, italic: Bool) -> CTFont {
        let base = CTFontCreateWithName("PingFangSC-Regular" as CFString, CGFloat(size), nil)
        var traits: CTFontSymbolicTraits = []
        if bold { traits.insert(.boldTrait) }
        if italic { traits.insert(.italicTrait) }
        guard !traits.isEmpty else { return base }
        return CTFontCreateCopyWithSymbolicTraits(base, CGFloat(size), nil, traits, traits) ?? base
    }

    public static func line(_ text: String, font: CTFont) -> CTLine {
        let attrs = [kCTFontAttributeName: font] as CFDictionary
        let s = CFAttributedStringCreate(nil, text as CFString, attrs)!
        return CTLineCreateWithAttributedString(s)
    }

    /// 行高（字号 × 1.25），多行文本按行堆叠
    public static func lineHeight(size: Double) -> CGFloat { CGFloat(size) * 1.25 }

    public static func size(_ text: String, size: Double, bold: Bool, italic: Bool) -> CGSize {
        let f = font(size: size, bold: bold, italic: italic)
        let lines = text.isEmpty ? [""] : text.components(separatedBy: "\n")
        var w: CGFloat = 1
        for l in lines {
            var asc: CGFloat = 0, desc: CGFloat = 0
            let lw = CGFloat(CTLineGetTypographicBounds(line(l, font: f), &asc, &desc, nil))
            w = max(w, lw)
        }
        return CGSize(width: w, height: lineHeight(size: size) * CGFloat(lines.count))
    }
}

// MARK: - 渲染器

/// 批注绘制。**坐标系约定：页面显示空间 pt，原点左上、y 向下**（1 单位 = 1pt）。
/// - 预览叠加层（UIKit）直接调用；
/// - 导出（PDF / 位图）由调用方先 `translateBy(0, pageH)` + `scaleBy(1, -1)` 翻成同一坐标系。
public enum AnnotationRenderer {

    public static func draw(_ items: [AnnotationItem], in ctx: CGContext) {
        for item in items { draw(item, in: ctx) }
    }

    public static func draw(_ item: AnnotationItem, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setAlpha(CGFloat(item.opacity))
        switch item.kind {
        case .highlight:
            ctx.setFillColor(item.stroke.withAlpha(0.45).cgColor)
            for r in item.rects { ctx.fill(r) }
        case .underline:
            for r in item.rects {
                let y = r.maxY - CGFloat(item.lineWidth) / 2
                if item.wavy {
                    strokePath(wavyPath(from: CGPoint(x: r.minX, y: y), to: CGPoint(x: r.maxX, y: y)),
                               item: item, in: ctx)
                } else {
                    strokePath(linePath(from: CGPoint(x: r.minX, y: y), to: CGPoint(x: r.maxX, y: y)),
                               item: item, in: ctx)
                }
            }
        case .strikeOut:
            for r in item.rects {
                let y = r.midY
                strokePath(linePath(from: CGPoint(x: r.minX, y: y), to: CGPoint(x: r.maxX, y: y)),
                           item: item, in: ctx)
            }
        case .pen:
            strokePath(penPath(item.points, smooth: item.smooth), item: item, in: ctx)
        case .rect, .ellipse:
            guard item.points.count >= 2 else { break }
            let r = AnnotationItem.rect(from: item.points[0], item.points[1])
            if let fill = item.fill {
                ctx.setFillColor(fill.cgColor)
                ctx.fill(r)
            }
            drawPattern(item.pattern, in: r, color: item.stroke, ctx: ctx)
            let p = CGMutablePath()
            if item.kind == .rect { p.addRect(r) } else { p.addEllipse(in: r) }
            strokePath(p, item: item, in: ctx)
        case .line, .arrow, .doubleArrow:
            guard item.points.count >= 2 else { break }
            let a = item.points[0], b = item.points[1]
            strokePath(linePath(from: a, to: b), item: item, in: ctx)
            let head = max(8, CGFloat(item.lineWidth) * 3.5)
            fillArrowHead(tip: b, from: a, size: head, color: item.stroke, ctx: ctx)
            if item.kind == .doubleArrow {
                fillArrowHead(tip: a, from: b, size: head, color: item.stroke, ctx: ctx)
            }
        case .text:
            drawText(item, in: ctx)
        case .redact:
            guard item.points.count >= 2 else { break }
            let r = AnnotationItem.rect(from: item.points[0], item.points[1])
            ctx.setFillColor((item.fill ?? .black).cgColor)
            ctx.fill(r)
        }
        ctx.restoreGState()
    }

    // MARK: 路径

    private static func linePath(from a: CGPoint, to b: CGPoint) -> CGPath {
        let p = CGMutablePath()
        p.move(to: a)
        p.addLine(to: b)
        return p
    }

    private static func wavyPath(from a: CGPoint, to b: CGPoint) -> CGPath {
        let p = CGMutablePath()
        let amplitude: CGFloat = 2.5
        let period: CGFloat = 8
        let midY = a.y
        p.move(to: a)
        var x = a.x
        while x < b.x {
            x = min(x + 1, b.x)
            p.addLine(to: CGPoint(x: x, y: midY + amplitude * sin((x - a.x) / period * 2 * .pi)))
        }
        return p
    }

    /// 画笔折线；smooth = 过中点的二次曲线（自动圆滑抖动）
    private static func penPath(_ pts: [CGPoint], smooth: Bool) -> CGPath {
        let p = CGMutablePath()
        guard let first = pts.first else { return p }
        p.move(to: first)
        guard pts.count > 2 else {
            if pts.count == 2 { p.addLine(to: pts[1]) }
            return p
        }
        if smooth {
            for i in 1..<(pts.count - 1) {
                let mid = CGPoint(x: (pts[i].x + pts[i + 1].x) / 2,
                                  y: (pts[i].y + pts[i + 1].y) / 2)
                p.addQuadCurve(to: mid, control: pts[i])
            }
            p.addLine(to: pts[pts.count - 1])
        } else {
            for q in pts.dropFirst() { p.addLine(to: q) }
        }
        return p
    }

    private static func strokePath(_ path: CGPath, item: AnnotationItem, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setStrokeColor(item.stroke.cgColor)
        ctx.setLineWidth(CGFloat(item.lineWidth))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        if let dash = item.border.dash { ctx.setLineDash(phase: 0, lengths: dash) }
        ctx.addPath(path)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func fillArrowHead(tip: CGPoint, from origin: CGPoint,
                                      size: CGFloat, color: AnnotationColor, ctx: CGContext) {
        let dx = tip.x - origin.x, dy = tip.y - origin.y
        let len = max(hypot(dx, dy), 0.001)
        let ux = dx / len, uy = dy / len
        let bx = tip.x - ux * size, by = tip.y - uy * size
        let half = size * 0.45
        let p = CGMutablePath()
        p.move(to: tip)
        p.addLine(to: CGPoint(x: bx - uy * half, y: by + ux * half))
        p.addLine(to: CGPoint(x: bx + uy * half, y: by - ux * half))
        p.closeSubpath()
        ctx.saveGState()
        ctx.setFillColor(color.cgColor)
        ctx.addPath(p)
        ctx.fillPath()
        ctx.restoreGState()
    }

    /// 填充图案（斜线 / 网格 / 圆点），与 macOS 版 ShapePatternGeometry 同参数
    private static func drawPattern(_ pattern: AnnotationFillPattern, in rect: CGRect,
                                    color: AnnotationColor, ctx: CGContext) {
        guard pattern != .none, rect.width > 1, rect.height > 1 else { return }
        let alpha: CGFloat = 0.55
        let step: CGFloat = 7
        ctx.saveGState()
        ctx.clip(to: rect)
        ctx.setStrokeColor(color.withAlpha(Double(alpha)).cgColor)
        ctx.setFillColor(color.withAlpha(Double(alpha)).cgColor)
        ctx.setLineWidth(1)
        switch pattern {
        case .diagonal, .crosshatch:
            var x = rect.minX - rect.height
            while x < rect.maxX {
                ctx.move(to: CGPoint(x: x, y: rect.minY))
                ctx.addLine(to: CGPoint(x: x + rect.height, y: rect.maxY))
                if pattern == .crosshatch {
                    ctx.move(to: CGPoint(x: x, y: rect.maxY))
                    ctx.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
                }
                x += step
            }
            ctx.strokePath()
        case .dots:
            var y = rect.minY + 4
            while y < rect.maxY {
                var x = rect.minX + 4
                while x < rect.maxX {
                    ctx.fillEllipse(in: CGRect(x: x - 1.2, y: y - 1.2, width: 2.4, height: 2.4))
                    x += step
                }
                y += step
            }
        case .none:
            break
        }
        ctx.restoreGState()
    }

    // MARK: 文本

    private static func drawText(_ item: AnnotationItem, in ctx: CGContext) {
        guard let origin = item.points.first else { return }
        let f = AnnotationText.font(size: item.fontSize, bold: item.bold, italic: item.italic)
        let lines = item.text.isEmpty ? [""] : item.text.components(separatedBy: "\n")
        let lh = AnnotationText.lineHeight(size: item.fontSize)
        let size = CGSize(width: item.textSize.width, height: lh * CGFloat(lines.count))

        ctx.saveGState()
        // 旋转：绕文本框中心顺时针（y 向下坐标系里正角度即顺时针）
        if item.rotation != 0 {
            let c = CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
            ctx.translateBy(x: c.x, y: c.y)
            ctx.rotate(by: CGFloat(item.rotation) * .pi / 180)
            ctx.translateBy(x: -c.x, y: -c.y)
        }
        if let bg = item.fill {
            ctx.setFillColor(bg.cgColor)
            ctx.fill(CGRect(origin: origin, size: size))
        }
        ctx.setFillColor(item.stroke.cgColor)
        ctx.textMatrix = .identity
        for (i, l) in lines.enumerated() {
            let baselineY = origin.y + lh * CGFloat(i) + lh * 0.80
            ctx.saveGState()
            // CoreText 约定 y 向上：局部翻回 y 向上再画，字形才正
            ctx.translateBy(x: origin.x, y: baselineY)
            ctx.scaleBy(x: 1, y: -1)
            CTLineDraw(AnnotationText.line(l, font: f), ctx)
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }
}
