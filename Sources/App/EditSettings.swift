import Foundation
import SwiftUI

/// 编辑工具（与 macOS 版 EditTool 对齐，多一个「选择」用于选中/移动/缩放批注）
enum EditTool: String, CaseIterable, Hashable {
    case select
    case highlight, underline, strikeOut
    case pen
    case shape
    case textBox
    case redact
    case eraser

    var title: String {
        switch self {
        case .select: return "选择"
        case .highlight: return "高亮"
        case .underline: return "下划线"
        case .strikeOut: return "删除线"
        case .pen: return "画笔"
        case .shape: return "形状"
        case .textBox: return "文本"
        case .redact: return "隐藏"
        case .eraser: return "橡皮擦"
        }
    }

    var icon: String {
        switch self {
        case .select: return "cursorarrow"
        case .highlight: return "highlighter"
        case .underline: return "underline"
        case .strikeOut: return "strikethrough"
        case .pen: return "scribble"
        case .shape: return "square.on.circle"
        case .textBox: return "textformat"
        case .redact: return "rectangle.fill"
        case .eraser: return "eraser"
        }
    }

    var hint: String {
        switch self {
        case .select: return "点批注选中，可拖动、拖控制点缩放；点 ✕ 删除。单指按空白处滚动页面"
        case .highlight: return "单指划选文字精准高亮（扫描件拖动即框选）；双指滚动页面"
        case .underline: return "单指划选文字加下划线（扫描件拖动即拉线）；双指滚动页面"
        case .strikeOut: return "单指划选文字加删除线（扫描件拖动即拉线）；双指滚动页面"
        case .pen: return "单指在页面上按住拖动书写；双指滚动页面"
        case .shape: return "单指在页面上拖动绘制；双指滚动页面"
        case .textBox: return "点页面位置，在弹出的输入框里输入文字；单指可滚动页面"
        case .redact: return "单指拖动框选要遮盖的区域，保存时自动压平；双指滚动页面"
        case .eraser: return "单指点或拖过要删除的批注；双指滚动页面"
        }
    }
}

/// 所有工具的参数设置（与 macOS 版 ToolSettings 一一对应）
@MainActor
final class EditSettings: ObservableObject {
    @Published var tool: EditTool = .select

    // 高亮
    @Published var highlightColor: AnnotationColor = .yellow
    // 下划线（含波浪样式）
    @Published var underlineColor: AnnotationColor = .red
    @Published var underlineWavy = false
    @Published var underlineWidth: Double = 2
    // 删除线
    @Published var strikeColor: AnnotationColor = .red
    @Published var strikeWidth: Double = 2
    // 画笔
    @Published var penColor: AnnotationColor = .red
    @Published var penWidth: Double = 3
    @Published var penSmooth = true
    @Published var penOpacity: Double = 1
    // 橡皮擦
    @Published var eraserSize: Double = 18
    /// false = 触及整条消失；true = 只擦除触及部分（笔迹自动切分）
    @Published var eraserPartial = false
    // 隐藏（遮挡）
    @Published var redactColor: AnnotationColor = .black
    /// 每页同一位置：一次绘制，所有页面同位置落遮盖
    @Published var redactEveryPage = false
    // 文本
    @Published var textSize: Double = 18
    @Published var textBold = false
    @Published var textItalic = false
    @Published var textColor: AnnotationColor = .red
    @Published var textBg: AnnotationColor?
    @Published var textRotation: Double = 0
    // 形状
    @Published var shapeVariant: AnnotationKind = .rect
    @Published var shapeStrokeWidth: Double = 3
    @Published var shapeBorder: AnnotationBorderStyle = .solid
    @Published var shapePattern: AnnotationFillPattern = .none
    @Published var shapeOpacity: Double = 1
    @Published var shapeStrokeColor: AnnotationColor = .red
    @Published var shapeFill: AnnotationColor?
}

/// 形状变体（形状工具内部可选）
enum ShapeVariant: String, CaseIterable, Hashable {
    case rect, ellipse, line, arrow, doubleArrow

    var kind: AnnotationKind {
        switch self {
        case .rect: return .rect
        case .ellipse: return .ellipse
        case .line: return .line
        case .arrow: return .arrow
        case .doubleArrow: return .doubleArrow
        }
    }

    var title: String {
        switch self {
        case .rect: return "矩形"
        case .ellipse: return "椭圆"
        case .line: return "直线"
        case .arrow: return "箭头"
        case .doubleArrow: return "双箭头"
        }
    }

    var icon: String {
        switch self {
        case .rect: return "rectangle"
        case .ellipse: return "circle"
        case .line: return "line.diagonal"
        case .arrow: return "arrow.up.right"
        case .doubleArrow: return "arrow.left.and.right"
        }
    }
}

extension EditSettings {
    /// 由形状变体取 AnnotationKind（shapeVariant 存的是 AnnotationKind）
    var shapeKind: AnnotationKind {
        switch shapeVariant {
        case .rect, .ellipse, .line, .arrow, .doubleArrow: return shapeVariant
        default: return .rect
        }
    }

    var shapeVariantEnum: ShapeVariant {
        ShapeVariant(rawValue: shapeVariant.rawValue) ?? .rect
    }

    func setShapeVariant(_ v: ShapeVariant) { shapeVariant = v.kind }
}
