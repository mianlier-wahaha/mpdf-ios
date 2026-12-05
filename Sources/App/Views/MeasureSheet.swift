import SwiftUI

/// 度量弹窗的常用纸型预设（mm），与 macOS 版 PaperPreset 一致
enum PaperPreset: CaseIterable, Hashable {
    case a3, a4, a5, b5, letter, legal

    var name: String {
        switch self {
        case .a3: return "A3"
        case .a4: return "A4"
        case .a5: return "A5"
        case .b5: return "B5"
        case .letter: return "Letter"
        case .legal: return "Legal"
        }
    }

    var widthMm: Double {
        switch self {
        case .a3: return 297; case .a4: return 210; case .a5: return 148
        case .b5: return 176; case .letter: return 216; case .legal: return 216
        }
    }

    var heightMm: Double {
        switch self {
        case .a3: return 420; case .a4: return 297; case .a5: return 210
        case .b5: return 250; case .letter: return 279; case .legal: return 356
        }
    }
}

enum PaperGuess {
    /// 由页面尺寸（pt）估计纸型名；非标准纸型返回 nil
    static func guess(widthPt: CGFloat, heightPt: CGFloat) -> String? {
        let mm = { (pt: CGFloat) in Int((pt / 72 * 25.4).rounded()) }
        let (w, h) = (mm(widthPt), mm(heightPt))
        let pair = [min(w, h), max(w, h)]
        let table: [(Int, Int, String)] = [
            (210, 297, "A4"), (148, 210, "A5"), (297, 420, "A3"),
            (105, 148, "A6"), (176, 250, "B5"), (250, 353, "B4"),
            (216, 279, "Letter"), (216, 356, "Legal")
        ]
        for (a, b, name) in table where pair[0] == a && pair[1] == b { return name }
        return nil
    }
}

/// 度量：实测画幅 → 改宽高（mm）→ 九宫格锚点 → 应用
struct MeasureSheet: View {
    @ObservedObject var session: DocumentSession
    let selection: Set<Int>

    @Environment(\.dismiss) private var dismiss

    @State private var widthMm: String = ""
    @State private var heightMm: String = ""
    @State private var ax: Int = 1   // 0 左 1 中 2 右
    @State private var ay: Int = 1   // 0 上 1 中 2 下
    @State private var useAll = false
    @State private var errorText: String?

    private var targets: [Int] {
        useAll ? Array(0..<session.pageCount) : selection.sorted()
    }

    private var referenceSize: CGSize? {
        guard let first = targets.first, session.pageSizes.indices.contains(first) else { return nil }
        return session.pageSizes[first]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let s = referenceSize {
                        CardBox {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("当前画幅")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(Theme.textSub)
                                Text("\(Self.mm(s.width)) × \(Self.mm(s.height)) mm")
                                    .font(.title3.monospacedDigit())
                                    .foregroundStyle(Theme.text)
                                Text("\(String(format: "%.1f", s.width)) × \(String(format: "%.1f", s.height)) pt"
                                     + (PaperGuess.guess(widthPt: s.width, heightPt: s.height)
                                        .map { " · 纸型估计：\($0)" } ?? " · 非标准纸型"))
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSub)
                            }
                        }
                    }

                    CardBox {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionLabel(text: "新画幅（mm）")
                            HStack(spacing: 10) {
                                Text("宽")
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.textSub)
                                TextField("210", text: $widthMm)
                                    .keyboardType(.decimalPad)
                                    .textFieldStyle(.roundedBorder)
                                Text("高")
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.textSub)
                                TextField("297", text: $heightMm)
                                    .keyboardType(.decimalPad)
                                    .textFieldStyle(.roundedBorder)
                            }
                            SectionLabel(text: "预设")
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(PaperPreset.allCases, id: \.self) { p in
                                        Button {
                                            widthMm = String(format: "%.0f", p.widthMm)
                                            heightMm = String(format: "%.0f", p.heightMm)
                                        } label: {
                                            Text(p.name)
                                                .font(.footnote.weight(.medium))
                                                .foregroundStyle(Theme.text)
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 6)
                                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                    .fill(Theme.cardHi))
                                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                    .stroke(Theme.stroke, lineWidth: 1))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }

                    CardBox {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionLabel(text: "内容锚点")
                            HStack(spacing: 18) {
                                anchorGrid
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("内容等比放缩适配新画幅，不会截取丢失信息")
                                        .font(.caption)
                                        .foregroundStyle(Theme.textSub)
                                    Text("锚点只决定留白落在哪一侧")
                                        .font(.caption2)
                                        .foregroundStyle(Theme.textSub)
                                }
                            }
                        }
                    }

                    CardBox {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionLabel(text: "应用范围")
                            Picker("", selection: $useAll) {
                                Text("选中页（\(selection.count)）").tag(false)
                                Text("全部页（\(session.pageCount)）").tag(true)
                            }
                            .pickerStyle(.segmented)
                            Text("共 \(targets.count) 页")
                                .font(.caption)
                                .foregroundStyle(Theme.textSub)
                        }
                    }

                    if let e = errorText {
                        Text(e)
                            .font(.footnote)
                            .foregroundStyle(Theme.danger)
                    }
                }
                .padding(Theme.pad)
                .padding(.bottom, 16)
            }
            .themedBackground()
            .navigationTitle("度量 — 修改画幅")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                        .tint(Theme.accent)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("应用") { apply() }
                        .tint(Theme.accent)
                        .disabled(targets.isEmpty)
                }
            }
            .onAppear { prefill() }
            .onChange(of: useAll) { _, _ in prefill(force: true) }
        }
    }

    private static func mm(_ pt: CGFloat) -> String {
        String(format: "%.1f", pt / 72 * 25.4)
    }

    private func prefill(force: Bool = false) {
        guard let s = referenceSize else { return }
        if force || widthMm.isEmpty { widthMm = String(format: "%.0f", s.width / 72 * 25.4) }
        if force || heightMm.isEmpty { heightMm = String(format: "%.0f", s.height / 72 * 25.4) }
    }

    private var anchorGrid: some View {
        VStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { col in
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(ax == col && ay == row ? Theme.accent : Theme.cardHi)
                            .frame(width: 30, height: 30)
                            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .stroke(Theme.stroke, lineWidth: 1))
                            .contentShape(Rectangle())
                            .onTapGesture { ax = col; ay = row }
                    }
                }
            }
        }
    }

    private func apply() {
        guard !targets.isEmpty else {
            errorText = "请先选择页"
            return
        }
        guard let w = Double(widthMm), let h = Double(heightMm), w > 10, h > 10 else {
            errorText = "请输入有效的宽高（mm，需大于 10）"
            return
        }
        let pt = 72.0 / 25.4
        session.resizePages(targets, widthPt: CGFloat(w * pt), heightPt: CGFloat(h * pt), ax: ax, ay: ay)
        if session.errorMessage == nil { dismiss() }
    }
}
