import SwiftUI

/// 编辑面板：工具条 + 当前工具参数 + 已选批注属性（参考 macOS 版 EditMainView 的工具集）
struct EditPanelView: View {
    @ObservedObject var session: DocumentSession
    @ObservedObject var settings: EditSettings
    var maxPanelHeight: CGFloat
    /// 请求改字（文本批注）
    var onEditText: (AnnotationItem) -> Void
    var onDone: () -> Void

    @State private var contentH: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            toolStrip
            gestureBanner

            // 零高度测量层：量出参数内容的理想高度，面板贴合内容、超高才内部滚动
            paramsContent
                .fixedSize(horizontal: false, vertical: true)
                .background(HeightReader { contentH = $0 })
                .frame(height: 0, alignment: .top)
                .clipped()
                .allowsHitTesting(false)

            ScrollView(.vertical, showsIndicators: false) {
                paramsContent
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(max(contentH, 40), max(120, maxPanelHeight - 150)))

            Button {
                onDone()
            } label: {
                Text("完成")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .padding(.bottom, ScreenInset.barBottom)
        }
        .background(Theme.card)
    }

    private var paramsContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(settings.tool.hint)
                .font(.caption)
                .foregroundStyle(Theme.textSub)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let sel = session.selectedAnnotation {
                selectedCard(sel)
            }

            switch settings.tool {
            case .select: EmptyView()
            case .highlight: highlightParams
            case .underline: underlineParams
            case .strikeOut: strikeParams
            case .pen: penParams
            case .shape: shapeParams
            case .textBox: textParams
            case .redact: redactParams
            case .eraser: eraserParams
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    // MARK: - 工具条

    private var toolStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(EditTool.allCases, id: \.self) { t in
                    Button { settings.tool = t } label: {
                        VStack(spacing: 3) {
                            Image(systemName: t.icon)
                                .font(.system(size: 15))
                            Text(t.title)
                                .font(.caption2)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(width: 43, height: 44)
                        .foregroundStyle(settings.tool == t ? Color.white : Theme.text)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(settings.tool == t ? Theme.accent : Theme.cardHi)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
    }

    // MARK: - 手势提示

    /// 工具条下方常驻的一行手势说明（单指/双指各干什么）
    private var gestureBanner: some View {
        HStack(spacing: 5) {
            Image(systemName: settings.tool == .select || settings.tool == .textBox
                  ? "hand.point.up.left" : "hand.draw")
                .font(.caption2)
            Text(gestureText)
                .font(.caption2)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 0)
        }
        .foregroundStyle(Theme.textSub)
        .padding(.horizontal, 14)
        .padding(.bottom, 4)
    }

    private var gestureText: String {
        switch settings.tool {
        case .select: return "单指：拖动批注 · 按空白处滚动页面"
        case .textBox: return "单指：滚动页面 · 点按放置文字"
        default: return "单指：批注（画到上下边缘自动滚屏） · 双指：滚动页面"
        }
    }

    // MARK: - 各工具参数

    private var highlightParams: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: "颜色")
            ColorSwatchRow(selection: $settings.highlightColor)
        }
    }

    private var underlineParams: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: "颜色")
            ColorSwatchRow(selection: $settings.underlineColor)
            SectionLabel(text: "样式")
            HStack(spacing: 8) {
                Chip(title: "直线", active: !settings.underlineWavy) { settings.underlineWavy = false }
                Chip(title: "波浪", active: settings.underlineWavy) { settings.underlineWavy = true }
            }
            SectionLabel(text: "线条宽度")
            WidthChips(value: $settings.underlineWidth, options: [1, 2, 3, 4, 6])
        }
    }

    private var strikeParams: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: "颜色")
            ColorSwatchRow(selection: $settings.strikeColor)
            SectionLabel(text: "线条宽度")
            WidthChips(value: $settings.strikeWidth, options: [1, 2, 3, 4, 6])
        }
    }

    private var penParams: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: "线条宽度")
            WidthChips(value: $settings.penWidth, options: [1, 2, 3, 5, 8, 12])
            SectionLabel(text: "笔触灵敏度")
            HStack(spacing: 8) {
                Chip(title: "平滑", active: settings.penSmooth) { settings.penSmooth = true }
                Chip(title: "原始", active: !settings.penSmooth) { settings.penSmooth = false }
            }
            SliderRow(title: "不透明度", value: $settings.penOpacity, range: 0.1...1,
                      format: { String(format: "%.0f%%", $0 * 100) })
            SectionLabel(text: "颜色")
            ColorSwatchRow(selection: $settings.penColor)
        }
    }

    private var shapeParams: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: "形状")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ShapeVariant.allCases, id: \.self) { v in
                        Chip(title: v.title, active: settings.shapeVariantEnum == v) {
                            settings.setShapeVariant(v)
                        }
                    }
                }
            }
            SectionLabel(text: "边框线型")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(AnnotationBorderStyle.allCases, id: \.self) { s in
                        Chip(title: s.label, active: settings.shapeBorder == s) { settings.shapeBorder = s }
                    }
                }
            }
            SectionLabel(text: "线条宽度")
            WidthChips(value: $settings.shapeStrokeWidth, options: [1, 2, 3, 5, 8])
            SectionLabel(text: "边框颜色")
            ColorSwatchRow(selection: $settings.shapeStrokeColor)
            SectionLabel(text: "填充颜色")
            OptionalColorSwatchRow(selection: $settings.shapeFill)
            SectionLabel(text: "填充图案")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(AnnotationFillPattern.allCases, id: \.self) { p in
                        Chip(title: p.label, active: settings.shapePattern == p) { settings.shapePattern = p }
                    }
                }
            }
            SliderRow(title: "不透明度", value: $settings.shapeOpacity, range: 0.1...1,
                      format: { String(format: "%.0f%%", $0 * 100) })
        }
    }

    private var textParams: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: "字号")
            WidthChips(value: $settings.textSize, options: [12, 16, 20, 25, 32, 40])
            SectionLabel(text: "字形")
            HStack(spacing: 8) {
                Chip(title: "粗体", active: settings.textBold) { settings.textBold.toggle() }
                Chip(title: "斜体", active: settings.textItalic) { settings.textItalic.toggle() }
            }
            SectionLabel(text: "旋转")
            HStack(spacing: 8) {
                ForEach([0.0, 90.0, 180.0, 270.0], id: \.self) { r in
                    Chip(title: "\(Int(r))°", active: settings.textRotation == r) { settings.textRotation = r }
                }
            }
            SectionLabel(text: "文字颜色")
            ColorSwatchRow(selection: $settings.textColor)
            SectionLabel(text: "背景颜色")
            OptionalColorSwatchRow(selection: $settings.textBg)
        }
    }

    private var redactParams: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: "填充色")
            ColorSwatchRow(selection: $settings.redactColor)
            Toggle(isOn: $settings.redactEveryPage) {
                Text("每页同一位置（一次遮盖全文档）")
                    .font(.subheadline)
                    .foregroundStyle(Theme.text)
            }
            .tint(Theme.accent)
        }
    }

    private var eraserParams: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: "大小")
            WidthChips(value: $settings.eraserSize, options: [8, 14, 20, 30, 44])
            SectionLabel(text: "擦除方式")
            HStack(spacing: 8) {
                Chip(title: "整条消失", active: !settings.eraserPartial) { settings.eraserPartial = false }
                Chip(title: "只擦触及部分", active: settings.eraserPartial) { settings.eraserPartial = true }
            }
        }
    }

    // MARK: - 已选批注

    private func selectedCard(_ a: AnnotationItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("已选批注：\(EditPanelView.name(of: a.kind))")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.text)
                Spacer()
                if a.kind == .text {
                    Button { onEditText(a) } label: {
                        Label("改字", systemImage: "pencil")
                            .font(.footnote)
                    }
                    .tint(Theme.accent)
                }
                Button(role: .destructive) {
                    session.applyAnnotationEdit(removed: [a.id], upserted: [], record: true)
                    session.selectedAnnotationID = nil
                } label: {
                    Label("删除", systemImage: "trash")
                        .font(.footnote)
                }
                .tint(Theme.danger)
            }

            if a.kind != .redact {
                SectionLabel(text: "颜色")
                ColorSwatchRow(selection: Binding(
                    get: { a.stroke },
                    set: { c in update(a) { $0.stroke = c } }))
            } else {
                SectionLabel(text: "填充色")
                ColorSwatchRow(selection: Binding(
                    get: { a.fill ?? .black },
                    set: { c in update(a) { $0.fill = c } }))
            }

            if a.kind != .text && a.kind != .highlight && a.kind != .redact {
                SectionLabel(text: "线条宽度")
                WidthChips(value: Binding(
                    get: { a.lineWidth },
                    set: { w in update(a) { $0.lineWidth = w } }),
                    options: [1, 2, 3, 5, 8, 12])
            }

            if a.kind == .text {
                SectionLabel(text: "字号")
                WidthChips(value: Binding(
                    get: { a.fontSize },
                    set: { s in update(a) { $0.fontSize = s } }),
                    options: [12, 16, 20, 25, 32, 40])
            }

            SliderRow(title: "不透明度",
                      value: Binding(
                        get: { a.opacity },
                        set: { o in updateLive(a) { $0.opacity = o } }),
                      range: 0.1...1,
                      format: { String(format: "%.0f%%", $0 * 100) },
                      onEditingChanged: { editing in
                          if editing { session.beginLive() } else { session.endLive() }
                      })
        }
        .padding(12)
        .background(Theme.cardHi, in: RoundedRectangle(cornerRadius: Theme.radiusSm, style: .continuous))
    }

    private func update(_ a: AnnotationItem, _ transform: (inout AnnotationItem) -> Void) {
        var item = a
        transform(&item)
        session.applyAnnotationEdit(removed: [], upserted: [item], record: true)
    }

    private func updateLive(_ a: AnnotationItem, _ transform: (inout AnnotationItem) -> Void) {
        var item = a
        transform(&item)
        session.updateAnnotationLive(item)
    }

    static func name(of kind: AnnotationKind) -> String {
        switch kind {
        case .highlight: return "高亮"
        case .underline: return "下划线"
        case .strikeOut: return "删除线"
        case .pen: return "画笔"
        case .rect: return "矩形"
        case .ellipse: return "椭圆"
        case .line: return "直线"
        case .arrow: return "箭头"
        case .doubleArrow: return "双箭头"
        case .text: return "文本"
        case .redact: return "隐藏"
        }
    }
}

// MARK: - 小组件

private struct Chip: View {
    let title: String
    var active: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(.medium))
                .foregroundStyle(active ? Color.white : Theme.text)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(active ? Theme.accent : Theme.cardHi)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(active ? Theme.accent : Theme.stroke, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }
}

private struct WidthChips: View {
    @Binding var value: Double
    let options: [Double]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(options, id: \.self) { o in
                    Chip(title: "\(Int(o))", active: abs(value - o) < 0.01) { value = o }
                }
            }
        }
    }
}

private struct ColorSwatchRow: View {
    @Binding var selection: AnnotationColor

    var body: some View {
        HStack(spacing: 10) {
            ForEach(Array(AnnotationColor.palette.enumerated()), id: \.offset) { _, c in
                Button { selection = c } label: {
                    Circle()
                        .fill(Color(red: c.r, green: c.g, blue: c.b))
                        .frame(width: 26, height: 26)
                        .overlay(
                            Circle().stroke(selection == c ? Theme.accent : Theme.stroke,
                                            lineWidth: selection == c ? 3 : 1)
                        )
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
    }
}

private struct OptionalColorSwatchRow: View {
    @Binding var selection: AnnotationColor?

    var body: some View {
        HStack(spacing: 10) {
            Button { selection = nil } label: {
                Circle()
                    .fill(Theme.card)
                    .frame(width: 26, height: 26)
                    .overlay(
                        Circle().stroke(selection == nil ? Theme.accent : Theme.stroke,
                                        lineWidth: selection == nil ? 3 : 1)
                    )
                    .overlay(Image(systemName: "slash.circle")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.textSub))
            }
            .buttonStyle(.plain)

            ForEach(Array(AnnotationColor.palette.enumerated()), id: \.offset) { _, c in
                Button { selection = c } label: {
                    Circle()
                        .fill(Color(red: c.r, green: c.g, blue: c.b))
                        .frame(width: 26, height: 26)
                        .overlay(
                            Circle().stroke(selection == c ? Theme.accent : Theme.stroke,
                                            lineWidth: selection == c ? 3 : 1)
                        )
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
    }
}
