import SwiftUI
import PDFKit
import UniformTypeIdentifiers

// MARK: - 插入位置

/// 插入位置：页面（第一页 / 最后一页 / 当前页 / 自定义）+ 位置（之前 / 之后）
struct InsertPosition: Equatable {
    enum Anchor: Hashable { case first, last, current, custom }

    var anchor: Anchor = .last
    var customPage: Int = 1
    var after: Bool = true

    /// 解析为 0-based 插入间隙下标（0 = 最前面，total = 末尾）
    func resolve(total: Int, current: Int? = nil) -> Int {
        let a: Int
        switch anchor {
        case .first:   a = 0
        case .last:    a = max(total - 1, 0)
        case .current: a = min(max(current ?? total - 1, 0), max(total - 1, 0))
        case .custom:  a = min(max(customPage, 1), max(total, 1)) - 1
        }
        return after ? a + 1 : a
    }

    /// 结果描述：让人一眼看出会插到哪
    func label(total: Int, current: Int? = nil) -> String {
        let at = resolve(total: total, current: current)
        if at <= 0 { return "插入到最前面" }
        if at >= total { return "插入到末尾" }
        return "插入到第 \(at) 页与第 \(at + 1) 页之间"
    }
}

/// 单选行（iOS 没有 radioGroup，用圆形勾选模拟）
private struct RadioRow: View {
    let title: String
    let selected: Bool
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: selected ? "largecircle.filled.circle" : "circle")
                    .font(.system(size: 19))
                    .foregroundStyle(selected ? Theme.accent : Theme.textSub)
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(disabled ? Theme.textSub : Theme.text)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 7)
            .contentShape(Rectangle())
            .opacity(disabled ? 0.45 : 1)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }
}

/// 「页面 + 位置」选择器（与 macOS 版口径一致）
struct InsertPositionPicker: View {
    @Binding var pos: InsertPosition
    let total: Int
    /// 是否提供「当前页」选项（页面管理里选中页）
    var includeCurrent: Bool = false
    /// 选中页的 0-based 下标；nil = 无选中（「当前页」不可选）
    var currentPage: Int? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(text: "页面")
            VStack(alignment: .leading, spacing: 0) {
                RadioRow(title: "第一页", selected: pos.anchor == .first) { pos.anchor = .first }
                RadioRow(title: "最后一页", selected: pos.anchor == .last) { pos.anchor = .last }
                if includeCurrent {
                    RadioRow(title: currentPage == nil ? "当前页（先在网格中选中一页）"
                                                       : "当前页（第 \(currentPage! + 1) 页）",
                             selected: pos.anchor == .current,
                             disabled: currentPage == nil) { pos.anchor = .current }
                }
                RadioRow(title: "自定义", selected: pos.anchor == .custom) { pos.anchor = .custom }
            }

            if pos.anchor == .custom {
                HStack(spacing: 8) {
                    Text("第")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSub)
                    TextField("1", value: $pos.customPage, format: .number)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.center)
                        .frame(width: 64)
                        .textFieldStyle(.roundedBorder)
                    Stepper("", value: $pos.customPage, in: 1...max(total, 1))
                        .labelsHidden()
                    Text("/ \(total) 页")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSub)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 28)
            }

            Divider().overlay(Theme.stroke)

            SectionLabel(text: "位置")
            HStack(spacing: 0) {
                RadioRow(title: "之前", selected: !pos.after) { pos.after = false }
                    .frame(maxWidth: .infinity, alignment: .leading)
                RadioRow(title: "之后", selected: pos.after) { pos.after = true }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Text(pos.label(total: total, current: currentPage))
                .font(.caption)
                .foregroundStyle(Theme.accent)
        }
    }
}

// MARK: - 来源文件卡片（从文件插入 / 交叉插入共用）

struct SourceFileCard: View {
    let fileName: String?
    let subline: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: fileName == nil ? "viewfinder" : "doc.fill")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(fileName == nil ? Theme.accent : Theme.textSub)
                if let fileName {
                    Text(fileName)
                        .font(.subheadline)
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let subline {
                        Text(subline)
                            .font(.caption)
                            .foregroundStyle(Theme.textSub)
                    }
                } else {
                    Text("选择文件")
                        .font(.subheadline)
                        .foregroundStyle(Theme.text)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 22)
            .background(Theme.cardHi, in: RoundedRectangle(cornerRadius: Theme.radiusSm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.radiusSm, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.2, dash: [6, 5]))
                    .foregroundStyle(Theme.stroke)
            )
        }
        .buttonStyle(.plain)
    }
}

/// 把外部选中的 PDF 复制到暂存区，脱离安全作用域后仍可随时读取
enum InsertStaging {
    static var dir: URL {
        let d = FileManager.default.temporaryDirectory
            .appendingPathComponent("insert-staging", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// 返回（暂存 URL, 页数）；失败返回 nil
    static func stage(_ url: URL) -> (URL, Int)? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let dest = dir.appendingPathComponent("\(UUID().uuidString).pdf")
        do {
            try FileManager.default.copyItem(at: url, to: dest)
        } catch {
            return nil
        }
        guard let doc = PDFDocument(url: dest), doc.pageCount > 0 else {
            try? FileManager.default.removeItem(at: dest)
            return nil
        }
        return (dest, doc.pageCount)
    }
}

// MARK: - 从文件插入

struct InsertFromFileSheet: View {
    @ObservedObject var session: DocumentSession
    /// 页面管理里选中页的 0-based 下标（nil = 无选中）
    var currentPage: Int? = nil
    let onInsert: (_ inserted: Int, _ at: Int) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var sourceURL: URL?
    @State private var sourceName: String?
    @State private var srcPageCount = 0
    @State private var rangeStart = ""
    @State private var rangeEnd = ""
    @State private var pos = InsertPosition()
    @State private var picking = false
    @State private var errorText: String?

    private var insertIndex: Int? {
        sourceURL == nil ? nil : pos.resolve(total: session.pageCount, current: currentPage)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.gap) {
                    CardBox {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionLabel(text: "来源")
                            SourceFileCard(fileName: sourceName,
                                           subline: sourceURL == nil ? nil : "\(srcPageCount) 页") {
                                picking = true
                            }
                            SectionLabel(text: "页面范围")
                            HStack(spacing: 10) {
                                TextField("起", text: $rangeStart)
                                    .keyboardType(.numberPad)
                                    .multilineTextAlignment(.center)
                                    .textFieldStyle(.roundedBorder)
                                Text("–")
                                    .foregroundStyle(Theme.textSub)
                                TextField("止", text: $rangeEnd)
                                    .keyboardType(.numberPad)
                                    .multilineTextAlignment(.center)
                                    .textFieldStyle(.roundedBorder)
                            }
                            Text("留空 = 插入全部页")
                                .font(.caption)
                                .foregroundStyle(Theme.textSub)
                        }
                    }

                    CardBox {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionLabel(text: "插入到（原文件）")
                            Text("\(session.item.displayName) · \(session.pageCount) 页")
                                .font(.subheadline)
                                .foregroundStyle(Theme.text)
                            InsertPositionPicker(pos: $pos,
                                                 total: session.pageCount,
                                                 includeCurrent: true,
                                                 currentPage: currentPage)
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
            .navigationTitle("从文件插入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }.tint(Theme.accent)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("插入") { doInsert() }
                        .tint(Theme.accent)
                        .disabled(insertIndex == nil)
                }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.pdf]) { res in
                switch res {
                case .success(let url):
                    if let (staged, n) = InsertStaging.stage(url) {
                        sourceURL = staged
                        sourceName = url.lastPathComponent
                        srcPageCount = n
                        errorText = nil
                    } else {
                        errorText = "无法打开该 PDF"
                    }
                case .failure(let err):
                    errorText = err.localizedDescription
                }
            }
            .onAppear {
                // 有选中页时默认插到「当前页」之后（与工具栏口径一致）
                if currentPage != nil { pos.anchor = .current }
            }
        }
    }

    private func doInsert() {
        guard let u = sourceURL, let at = insertIndex else { return }
        var pages: [Int]? = nil
        let s = Int(rangeStart.trimmingCharacters(in: .whitespaces))
        let e = Int(rangeEnd.trimmingCharacters(in: .whitespaces))
        if s != nil || e != nil {
            guard let st = s, let en = e, st >= 1, en >= st, en <= srcPageCount else {
                errorText = "页面范围无效（1 – \(srcPageCount)）"
                return
            }
            pages = Array((st - 1)...(en - 1))
        }
        let n = session.insertPDF(from: u, sourcePages: pages, at: at)
        if let err = session.errorMessage {
            errorText = err
            return
        }
        guard n > 0 else {
            errorText = "没有可插入的内容"
            return
        }
        onInsert(n, at)
        dismiss()
    }
}

// MARK: - 插入空白页

struct InsertBlankSheet: View {
    @ObservedObject var session: DocumentSession
    var currentPage: Int? = nil
    let onInsert: (_ at: Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var pos = InsertPosition()

    private var insertIndex: Int {
        pos.resolve(total: session.pageCount, current: currentPage)
    }

    /// 空白页尺寸跟随相邻页（插入点上的那一页；末尾则跟随最后一页）
    private var refSize: CGSize? {
        let i = max(0, min(insertIndex, session.pageCount - 1))
        return session.pageSizes.indices.contains(i) ? session.pageSizes[i] : nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.gap) {
                    CardBox {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionLabel(text: "插入到（原文件）")
                            Text("\(session.item.displayName) · \(session.pageCount) 页")
                                .font(.subheadline)
                                .foregroundStyle(Theme.text)
                            InsertPositionPicker(pos: $pos,
                                                 total: session.pageCount,
                                                 includeCurrent: true,
                                                 currentPage: currentPage)
                        }
                    }

                    CardBox {
                        VStack(alignment: .leading, spacing: 4) {
                            SectionLabel(text: "空白页尺寸")
                            if let s = refSize {
                                Text(String(format: "%.1f × %.1f pt", s.width, s.height)
                                     + (PaperGuess.guess(widthPt: s.width, heightPt: s.height)
                                        .map { " · \($0)" } ?? ""))
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(Theme.text)
                                Text("跟随相邻页，无需设置")
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSub)
                            } else {
                                Text("跟随相邻页")
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.textSub)
                            }
                        }
                    }
                }
                .padding(Theme.pad)
                .padding(.bottom, 16)
            }
            .themedBackground()
            .navigationTitle("插入空白页")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }.tint(Theme.accent)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("插入") {
                        session.insertBlankPage(at: insertIndex)
                        if session.errorMessage == nil {
                            onInsert(insertIndex)
                            dismiss()
                        }
                    }
                    .tint(Theme.accent)
                }
            }
            .onAppear {
                if currentPage != nil { pos.anchor = .current }
            }
        }
    }
}

// MARK: - 交叉插入（正反扫描件拼合）

struct InterleaveSheet: View {
    @ObservedObject var session: DocumentSession
    let onInsert: (_ inserted: Int) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var sourceURL: URL?
    @State private var sourceName: String?
    @State private var srcPageCount = 0
    @State private var sourceReversed = false
    @State private var targetReversed = false
    @State private var mode: DocumentSession.InterleaveMode = .oddPositions
    @State private var picking = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.gap) {
                    CardBox {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionLabel(text: "来源")
                            SourceFileCard(fileName: sourceName,
                                           subline: sourceURL == nil ? nil : "\(srcPageCount) 页") {
                                picking = true
                            }
                            Toggle("来源倒序", isOn: $sourceReversed)
                                .font(.subheadline)
                                .foregroundStyle(Theme.text)
                                .tint(Theme.accent)
                        }
                    }

                    CardBox {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionLabel(text: "插入到（原文件）")
                            Text("\(session.item.displayName) · \(session.pageCount) 页")
                                .font(.subheadline)
                                .foregroundStyle(Theme.text)
                            Toggle("原文件倒序", isOn: $targetReversed)
                                .font(.subheadline)
                                .foregroundStyle(Theme.text)
                                .tint(Theme.accent)
                        }
                    }

                    CardBox {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionLabel(text: "插入方式")
                            HStack(spacing: 10) {
                                modeCard(.oddPositions, title: "奇数页插入")
                                modeCard(.evenPositions, title: "偶数页插入")
                            }
                            Text(modeHint)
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
            .navigationTitle("交叉插入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }.tint(Theme.accent)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("插入") { doInsert() }
                        .tint(Theme.accent)
                        .disabled(sourceURL == nil || srcPageCount == 0)
                }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.pdf]) { res in
                switch res {
                case .success(let url):
                    if let (staged, n) = InsertStaging.stage(url) {
                        sourceURL = staged
                        sourceName = url.lastPathComponent
                        srcPageCount = n
                        errorText = nil
                    } else {
                        errorText = "无法打开该 PDF"
                    }
                case .failure(let err):
                    errorText = err.localizedDescription
                }
            }
        }
    }

    private var modeHint: String {
        mode == .oddPositions
            ? "新 PDF 每页依次占据结果的奇数位：新1 原1 新2 原2 新3 原3 …（原文件页用完后新页顺次追加）"
            : "新 PDF 每页依次占据结果的偶数位：原1 新1 原2 新2 原3 新3 …（原文件页用完后新页顺次追加）"
    }

    /// 交错示意图：蓝块 = 新页（来源），灰块 = 原页
    private func modeCard(_ m: DocumentSession.InterleaveMode, title: String) -> some View {
        let chips: [(isNew: Bool, n: Int)] = m == .oddPositions
            ? [(true, 1), (false, 1), (true, 2), (false, 2), (true, 3), (false, 3)]
            : [(false, 1), (true, 1), (false, 2), (true, 2), (false, 3), (true, 3)]
        let selected = mode == m
        return Button { mode = m } label: {
            VStack(spacing: 8) {
                HStack(spacing: 3) {
                    ForEach(Array(chips.enumerated()), id: \.offset) { _, c in
                        Text("\(c.n)")
                            .font(.system(size: 11, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(c.isNew ? Color.white : Theme.text)
                            .frame(width: 20, height: 28)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(c.isNew ? Theme.accent : Theme.cardHi)
                            )
                    }
                }
                HStack(spacing: 10) {
                    Label("原页", systemImage: "square.fill")
                        .font(.caption2)
                        .foregroundStyle(Theme.textSub)
                    Label("新页", systemImage: "square.fill")
                        .font(.caption2)
                        .foregroundStyle(Theme.accent)
                }
                Text(title)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Theme.text)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: Theme.radiusSm, style: .continuous)
                    .fill(selected ? Theme.accent.opacity(0.12) : Theme.cardHi)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.radiusSm, style: .continuous)
                    .stroke(selected ? Theme.accent : Theme.stroke, lineWidth: selected ? 2 : 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func doInsert() {
        guard let u = sourceURL, srcPageCount > 0 else { return }
        let n = session.interleaveInsert(from: u, sourceReversed: sourceReversed,
                                         targetReversed: targetReversed, mode: mode)
        if let err = session.errorMessage {
            errorText = err
            return
        }
        guard n > 0 else {
            errorText = "没有可插入的内容"
            return
        }
        onInsert(n)
        dismiss()
    }
}
