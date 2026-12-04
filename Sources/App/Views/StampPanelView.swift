import SwiftUI

/// 盖章面板：骑缝章 / 正文章 / 水印
struct StampPanelView: View {
    @ObservedObject var session: DocumentSession
    @ObservedObject var library: SealLibrary
    @Binding var placingSealID: UUID?
    /// 面板可用高度上限（由 WorkspaceView 按可视区给出）；内容不足时按内容收缩
    var maxPanelHeight: CGFloat = 372
    /// 点「应用到 N 页 / 完成」后回调（WorkspaceView 切回预览）
    var onDone: () -> Void = {}

    @State private var tab = 0
    @State private var selectedQifengID: UUID?
    @State private var headerH: CGFloat = 0
    @State private var paramsH: CGFloat = 0
    @State private var buttonH: CGFloat = 0

    /// 参数区可用高度 = 上限 - 固定头 - 底部按钮
    private var paramsMax: CGFloat {
        max(72, maxPanelHeight - headerH - buttonH - 10)
    }

    /// 参数区实际高度：贴合内容，超出上限则内部滚动
    private var paramsHeight: CGFloat {
        min(paramsH > 0 ? paramsH : 180, paramsMax)
    }

    var body: some View {
        VStack(spacing: 0) {
            // 固定头：分段 + 印章条（始终可见）
            VStack(spacing: 0) {
                Picker("", selection: $tab) {
                    Text("骑缝章").tag(0)
                    Text("正文章").tag(1)
                    Text("水印").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 12)
                .padding(.top, 8)

                if tab != 2 { sealStrip }
            }
            .background(HeightProbe<PanelHeaderKey>())

            // 零高度测量层：量出参数内容的理想高度（不占位、不可见、不可点）
            paramsArea
                .fixedSize(horizontal: false, vertical: true)
                .background(HeightReader { paramsH = $0 })
                .frame(height: 0, alignment: .top)
                .clipped()
                .allowsHitTesting(false)

            // 参数区：内容不超高时贴合内容（不留空），超高则内部滚动
            ScrollView(.vertical, showsIndicators: false) {
                paramsArea
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: paramsHeight)

            // 主按钮固定在面板最底部，永远不会被下面的胶囊盖住
            if showsApplyButton {
                Button {
                    session.endLive()
                    onDone()
                } label: {
                    Text(applyTitle)
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .padding(.horizontal, 14)
                .padding(.top, 8)
                .padding(.bottom, ScreenInset.barBottom)
                .background(HeightProbe<PanelButtonKey>())
            }
        }
        .bottomBarBackground()
        .onPreferenceChange(PanelHeaderKey.self) { headerH = $0 }
        .onPreferenceChange(PanelButtonKey.self) { buttonH = $0 }
        .onAppear {
            if placingSealID == nil { placingSealID = library.seals.first?.id }
            if selectedQifengID == nil { selectedQifengID = session.qifeng.first?.id }
        }
        .onChange(of: session.qifeng.count) { _, _ in
            if session.qifeng.first(where: { $0.id == selectedQifengID }) == nil {
                selectedQifengID = session.qifeng.first?.id
            }
        }
    }

    @ViewBuilder
    private var paramsArea: some View {
        switch tab {
        case 0: qifengSection
        case 1: bodySection
        default: watermarkSection
        }
    }

    /// 主按钮文案：骑缝章显示作用页数，其余显示「完成」
    private var applyTitle: String {
        if tab == 0, let id = selectedQifengID,
           let inst = session.qifeng.first(where: { $0.id == id }) {
            let n = max(1, inst.lastPage - inst.firstPage + 1)
            return "应用到 \(n) 页"
        }
        return "完成"
    }

    private var showsApplyButton: Bool {
        if tab == 0 { return !session.qifeng.isEmpty }
        return true
    }

    // MARK: - 印章条

    private var sealStrip: some View {
        Group {
            if library.seals.isEmpty {
                Text("印章库为空，先到「印章库」标签页导入一枚章")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSub)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(library.seals) { seal in
                            SealChip(seal: seal,
                                     image: library.image(for: seal.id),
                                     selected: placingSealID == seal.id)
                            .onTapGesture { placingSealID = seal.id }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
            }
        }
    }

    // MARK: - 骑缝章

    private var qifengSection: some View {
        VStack(spacing: 0) {
            if session.qifeng.isEmpty {
                Button {
                    let seal = placingSealID.flatMap { library.seal(id: $0) } ?? library.seals.first
                    guard let seal else { return }
                    session.addQifeng(seal: seal)
                    selectedQifengID = session.qifeng.last?.id
                } label: {
                    Label("添加骑缝章", systemImage: "plus.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(library.seals.isEmpty)
                .padding(.horizontal, 14)
                .padding(.bottom, ScreenInset.barBottom)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(session.qifeng.enumerated()), id: \.element.id) { idx, inst in
                            HStack(spacing: 4) {
                                Text("骑缝 \(idx + 1) · \(inst.edge.label)")
                                    .font(.caption)
                                Button {
                                    session.removeQifeng(id: inst.id)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption2)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .foregroundStyle(selectedQifengID == inst.id ? Theme.accent : Theme.text)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Theme.cardHi)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(selectedQifengID == inst.id ? Theme.accent : .clear,
                                            lineWidth: 1.5)
                            )
                            .onTapGesture { selectedQifengID = inst.id }
                        }
                        Button {
                            let seal = placingSealID.flatMap { library.seal(id: $0) } ?? library.seals.first
                            guard let seal else { return }
                            session.addQifeng(seal: seal)
                            selectedQifengID = session.qifeng.last?.id
                        } label: {
                            Label("再加一条", systemImage: "plus")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 6)
                }

                if let id = selectedQifengID, let inst = session.qifeng.first(where: { $0.id == id }) {
                    qifengParams(inst)
                }
            }
        }
    }

    private func qifengParams(_ inst: QifengInstance) -> some View {
        VStack(spacing: 2) {
            ParamRow(title: "缝位") {
                Picker("", selection: Binding(
                    get: { inst.edge },
                    set: { newEdge in
                        var v = inst; v.edge = newEdge
                        session.updateQifeng(v)
                    }
                )) {
                    ForEach(SeamEdge.allCases) { e in Text(e.label).tag(e) }
                }
                .pickerStyle(.segmented)
                .frame(width: 150)
            }

            ParamRow(title: "页范围") {
                HStack(spacing: 6) {
                    Stepper("\(inst.firstPage + 1)", value: Binding(
                        get: { inst.firstPage },
                        set: { v in
                            var n = inst
                            n.firstPage = min(v, n.lastPage)
                            session.updateQifeng(n)
                        }), in: 0...max(session.pageCount - 1, 0))
                    .fixedSize()
                    Text("–")
                    Stepper("\(inst.lastPage + 1)", value: Binding(
                        get: { inst.lastPage },
                        set: { v in
                            var n = inst
                            n.lastPage = max(v, n.firstPage)
                            session.updateQifeng(n)
                        }), in: 0...max(session.pageCount - 1, 0))
                    .fixedSize()
                }
                .font(.caption)
            }

            // 偏移 0 = 页面垂直居中；正值向下、负值向上，滑杆居中即可上下都能调
            ParamSlider(title: "上下偏移",
                        value: liveBinding(inst, \.offset),
                        range: -0.5...0.5,
                        format: { v in
                            let p = Int((v * 100).rounded())
                            if p == 0 { return "居中" }
                            return p > 0 ? "下 \(p)%" : "上 \(-p)%"
                        },
                        onCommit: { session.endLive() })

            ParamSlider(title: "章高",
                        value: liveBinding(inst, \.heightCm),
                        range: 1...12,
                        format: { String(format: "%.1f cm", $0) },
                        onCommit: { session.endLive() })

            ParamRow(title: "首页占比加大") {
                Toggle("", isOn: Binding(
                    get: { inst.firstPageLarger },
                    set: { v in
                        var n = inst; n.firstPageLarger = v
                        session.updateQifeng(n)
                    }))
                .labelsHidden()
            }

            if inst.firstPageLarger {
                ParamSlider(title: "首页占比",
                            value: liveBinding(inst, \.firstPageRatio),
                            range: 0.05...0.6,
                            format: { String(format: "%.0f%%", $0 * 100) },
                            onCommit: { session.endLive() })
                ParamRow(title: "内页占比控制") {
                    Toggle("", isOn: Binding(
                        get: { inst.middleRatioEnabled },
                        set: { v in
                            var n = inst; n.middleRatioEnabled = v
                            session.updateQifeng(n)
                        }))
                    .labelsHidden()
                }
                if inst.middleRatioEnabled {
                    ParamSlider(title: "内页占比",
                                value: liveBinding(inst, \.middleRatio),
                                range: 0.01...0.3,
                                format: { String(format: "%.0f%%", $0 * 100) },
                                onCommit: { session.endLive() })
                }
            }
        }
        .padding(.bottom, 10)
    }

    private func liveBinding(_ inst: QifengInstance,
                             _ kp: WritableKeyPath<QifengInstance, Double>) -> Binding<Double> {
        Binding(
            get: { session.qifeng.first(where: { $0.id == inst.id })?[keyPath: kp] ?? inst[keyPath: kp] },
            set: { newValue in
                guard var v = session.qifeng.first(where: { $0.id == inst.id }) else { return }
                v[keyPath: kp] = newValue
                session.beginLive()
                session.updateQifengLive(v)
            }
        )
    }

    // MARK: - 正文章

    private var bodySection: some View {
        VStack(spacing: 0) {
            if let st = session.selectedBody {
                VStack(spacing: 2) {
                    ParamSlider(title: "旋转",
                                value: bodyLive(st, \.rotation),
                                range: -180...180,
                                format: { String(format: "%.0f°", $0) },
                                onCommit: { session.endLive() })
                    ParamSlider(title: "章高",
                                value: bodyLive(st, \.heightCm),
                                range: 1...12,
                                format: { String(format: "%.1f cm", $0) },
                                onCommit: { session.endLive() })
                    ParamSlider(title: "不透明度",
                                value: bodyLive(st, \.opacity),
                                range: 0.2...1,
                                format: { String(format: "%.0f%%", $0 * 100) },
                                onCommit: { session.endLive() })
                    HStack {
                        Text("第 \(st.pageIndex + 1) 页")
                            .font(.caption)
                            .foregroundStyle(Theme.textSub)
                        Spacer()
                        Button(role: .destructive) {
                            session.removeBody(id: st.id)
                        } label: {
                            Label("删除这枚章", systemImage: "trash")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 4)
                }
                .padding(.bottom, 10)
            } else {
                Text(session.body.isEmpty
                     ? "选好印章后点击页面任意位置落章，可拖动调整位置"
                     : "已放 \(session.body.count) 枚 · 点击页面上的章可继续调整")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSub)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
            }
        }
    }

    private func bodyLive(_ st: BodyStamp,
                          _ kp: WritableKeyPath<BodyStamp, Double>) -> Binding<Double> {
        Binding(
            get: { session.body.first(where: { $0.id == st.id })?[keyPath: kp] ?? st[keyPath: kp] },
            set: { newValue in
                guard var v = session.body.first(where: { $0.id == st.id }) else { return }
                v[keyPath: kp] = newValue
                session.beginLive()
                session.updateBody(v, record: false)
            }
        )
    }

    // MARK: - 水印

    private var watermarkSection: some View {
        VStack(spacing: 2) {
            ParamRow(title: "启用水印") {
                Toggle("", isOn: Binding(
                    get: { session.watermarkEnabled },
                    set: { session.setWatermark(session.watermark, enabled: $0) }))
                .labelsHidden()
            }
            ParamRow(title: "文字") {
                TextField("水印内容", text: Binding(
                    get: { session.watermark.text },
                    set: { t in
                        var c = session.watermark; c.text = t
                        session.setWatermark(c, enabled: session.watermarkEnabled)
                    }))
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 180)
            }
            ParamSlider(title: "字号", value: wmFontSize, range: 12...120,
                        format: { String(format: "%.0f pt", $0) })
            ParamSlider(title: "透明度", value: wmOpacity, range: 0.02...0.5,
                        format: { String(format: "%.0f%%", $0 * 100) })
            ParamSlider(title: "旋转", value: wmRotation, range: 0...90,
                        format: { String(format: "%.0f°", $0) })
            ParamRow(title: "模式") {
                Picker("", selection: Binding(
                    get: { session.watermark.mode },
                    set: { m in
                        var c = session.watermark; c.mode = m
                        session.setWatermark(c, enabled: session.watermarkEnabled)
                    })) {
                    Text("单行").tag(WatermarkConfig.Mode.single)
                    Text("两行").tag(WatermarkConfig.Mode.twoRows)
                    Text("平铺").tag(WatermarkConfig.Mode.tiled)
                }
                .pickerStyle(.segmented)
                .frame(width: 170)
            }
        }
        .padding(.bottom, 10)
    }

    private var wmFontSize: Binding<Double> {
        Binding(get: { Double(session.watermark.fontSize) },
                set: { v in
                    var c = session.watermark; c.fontSize = CGFloat(v)
                    session.setWatermark(c, enabled: session.watermarkEnabled)
                })
    }

    private var wmOpacity: Binding<Double> {
        Binding(get: { session.watermark.opacity },
                set: { v in
                    var c = session.watermark; c.opacity = v
                    session.setWatermark(c, enabled: session.watermarkEnabled)
                })
    }

    private var wmRotation: Binding<Double> {
        Binding(get: { Double(session.watermark.rotation) },
                set: { v in
                    var c = session.watermark; c.rotation = CGFloat(v)
                    session.setWatermark(c, enabled: session.watermarkEnabled)
                })
    }
}

// MARK: - 高度探针（面板自适应高度用）

struct PanelHeaderKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct PanelButtonKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// 把自己被分配到的理想高度上报出去（放在 ScrollView 内容里即可量到未压缩的高度）
struct HeightProbe<Key: PreferenceKey>: View where Key.Value == CGFloat {
    var body: some View {
        GeometryReader { g in
            Color.clear.preference(key: Key.self, value: g.size.height)
        }
    }
}

/// 把自己被分配到的高度上报出去（经典 onAppear/onChange 读法，比 PreferenceKey 可靠）
struct HeightReader: View {
    let onChange: (CGFloat) -> Void

    var body: some View {
        GeometryReader { g in
            Color.clear
                .onAppear { onChange(g.size.height) }
                .onChange(of: g.size.height) { _, h in onChange(h) }
        }
    }
}

// MARK: - 小组件

struct SealChip: View {
    let seal: SealAsset
    let image: CGImage?
    let selected: Bool

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Theme.cardHi)
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .padding(5)
                }
            }
            .frame(width: 48, height: 48)
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(selected ? Theme.accent : Theme.stroke, lineWidth: selected ? 2 : 1)
            )
            Text(seal.name)
                .font(.caption2)
                .foregroundStyle(selected ? Theme.accent : Theme.textSub)
                .lineLimit(1)
                .frame(width: 58)
        }
    }
}

struct ParamRow<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        HStack {
            Text(title)
                .font(.footnote)
                .foregroundStyle(Theme.text)
            Spacer()
            content
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 3)
    }
}

struct ParamSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let format: (Double) -> String
    var onCommit: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(Theme.text)
                .frame(width: 68, alignment: .leading)
            Slider(value: $value, in: range) { editing in
                if !editing { onCommit?() }
            }
            .tint(Theme.accent)
            Text(format(value))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(Theme.textSub)
                .frame(width: 56, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 1)
    }
}
