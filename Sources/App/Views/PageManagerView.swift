import SwiftUI
import UniformTypeIdentifiers

/// 页面管理：3 列缩略图网格、选择工具条、点选多选、长按拖拽排序、底部操作栏
struct PageManagerView: View {
    @ObservedObject var session: DocumentSession
    @EnvironmentObject private var store: DocumentStore
    /// 选择集由工作区持有：导出界面要据此「导出选中页为图片」
    @Binding var selection: Set<Int>
    /// 非选择态下点某页 → 跳到预览该页
    var onOpenPage: (Int) -> Void = { _ in }

    /// 是否处于「选择」态：开启后点选页面才改选中，否则点页面跳到预览
    @State private var isSelecting = false
    @State private var message: String?
    @State private var showInsertFile = false
    @State private var showInsertBlank = false
    @State private var showInterleave = false
    @State private var confirmDelete = false
    @State private var confirmGrayscale = false
    @State private var showMeasure = false

    private let columns = [GridItem(.flexible(), spacing: 10),
                           GridItem(.flexible(), spacing: 10),
                           GridItem(.flexible(), spacing: 10)]

    private var isAllSelected: Bool {
        session.pageCount > 0 && selection.count == session.pageCount
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            ScrollView {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(0..<session.pageCount, id: \.self) { i in
                        PageGridCell(index: i, session: session,
                                     selected: selection.contains(i))
                            .onTapGesture { tap(i) }
                            .draggable(String(i))
                            .dropDestination(for: String.self) { items, _ in
                                guard let s = items.first.flatMap(Int.init), s != i,
                                      s >= 0, s < session.pageCount else { return false }
                                session.movePages(from: IndexSet(integer: s), to: i)
                                selection.removeAll()
                                return true
                            }
                    }
                }
                .padding(Theme.pad)
            }
            actionBar
        }
        .themedBackground()
        .onChange(of: session.pageCount) { _, n in
            selection = selection.filter { $0 < n }
        }
        .sheet(isPresented: $showInsertFile) {
            InsertFromFileSheet(session: session, currentPage: currentPageForInsert) { n, at in
                selection.removeAll()
                message = "已插入 \(n) 页（\(insertLabel(at))）"
            }
        }
        .sheet(isPresented: $showInsertBlank) {
            InsertBlankSheet(session: session, currentPage: currentPageForInsert) { at in
                selection.removeAll()
                message = "已插入空白页（\(insertLabel(at))）"
            }
        }
        .sheet(isPresented: $showInterleave) {
            InterleaveSheet(session: session) { n in
                selection.removeAll()
                message = "已交叉插入 \(n) 页"
            }
        }
        .alert("删除页面", isPresented: $confirmDelete) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                session.deletePages(Array(selection).sorted())
                selection.removeAll()
            }
        } message: {
            Text("将删除选中的 \(selection.count) 页，可撤销。")
        }
        .alert("转黑白", isPresented: $confirmGrayscale) {
            Button("取消", role: .cancel) {}
            Button("转换") { session.convertToGrayscale() }
        } message: {
            Text("整份文档转灰度。转换后文字将不可选（iOS 无系统级灰度滤镜），可撤销。")
        }
        .alert("完成", isPresented: Binding(
            get: { message != nil },
            set: { if !$0 { message = nil } })) {
            Button("好") { message = nil }
        } message: {
            Text(message ?? "")
        }
        .sheet(isPresented: $showMeasure) {
            MeasureSheet(session: session, selection: selection)
        }
        .onAppear {
            // 调试：直接弹出对应弹窗（截图核对用）
            let args = ProcessInfo.processInfo.arguments
            if args.contains("--open-measure") { showMeasure = true }
            if args.contains("--open-insert-file") { showInsertFile = true }
            if args.contains("--open-insert-blank") { showInsertBlank = true }
            if args.contains("--open-interleave") { showInterleave = true }
        }
    }

    // MARK: - 顶部

    private var headerBar: some View {
        VStack(spacing: 8) {
            HStack {
                Text(hintText)
                    .font(.subheadline)
                    .foregroundStyle(selection.isEmpty ? Theme.textSub : Theme.text)
                Spacer()
                if session.isBusy { ProgressView().controlSize(.small) }
            }

            // 选择工具条：选择 / 奇数页 / 偶数页 / 全选
            HStack(spacing: 8) {
                SelectChip(title: "选择", active: isSelecting) {
                    isSelecting.toggle()
                    if !isSelecting { selection.removeAll() }
                }
                SelectChip(title: "奇数页") { selectPages(odd: true) }
                SelectChip(title: "偶数页") { selectPages(odd: false) }
                SelectChip(title: isAllSelected ? "取消全选" : "全选") { toggleAll() }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, Theme.pad)
        .padding(.top, 10)
        .padding(.bottom, 10)
    }

    private var hintText: String {
        if !selection.isEmpty { return "已选 \(selection.count) 页" }
        return isSelecting ? "点选页面 · 长按拖动排序" : "点页面可跳转预览 · 长按拖动排序"
    }

    /// 奇数页 = 第 1、3、5… 页（0-based 偶数下标）；偶数页反之
    private func selectPages(odd: Bool) {
        let picks = (0..<session.pageCount).filter { ($0 % 2 == 0) == odd }
        selection = Set(picks)
        isSelecting = true
    }

    private func toggleAll() {
        if isAllSelected {
            selection.removeAll()
        } else {
            selection = Set(0..<session.pageCount)
            isSelecting = true
        }
    }

    private func tap(_ i: Int) {
        guard isSelecting else {
            onOpenPage(i)
            return
        }
        toggle(i)
    }

    // MARK: - 底部操作栏

    private var actionBar: some View {
        HStack(spacing: 0) {
            ActionButton(title: "旋转", system: "rotate.right") {
                session.rotatePages(Array(selection).sorted())
            }
            .disabled(selection.isEmpty)

            ActionButton(title: "删除", system: "trash", danger: true) {
                confirmDelete = true
            }
            .disabled(selection.isEmpty)

            ActionButton(title: "提取", system: "doc.on.doc") {
                guard let url = session.extractPages(Array(selection).sorted()) else { return }
                store.reload()
                selection.removeAll()
                message = "已提取到文档列表：\(url.lastPathComponent)"
            }
            .disabled(selection.isEmpty)

            ActionButton(title: "度量", system: "ruler") {
                showMeasure = true
            }

            Menu {
                Button { showInsertBlank = true } label: {
                    Label("插入空白页…", systemImage: "doc.badge.plus")
                }
                Button { showInsertFile = true } label: {
                    Label("从文件插入 PDF…", systemImage: "doc.badge.arrow.up")
                }
                Divider()
                Button { showInterleave = true } label: {
                    Label("交叉插入…", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                }
                Divider()
                Button { session.reversePages(); selection.removeAll() } label: {
                    Label("倒序", systemImage: "arrow.up.arrow.down")
                }
                Button { confirmGrayscale = true } label: {
                    Label("转黑白", systemImage: "circle.lefthalf.filled")
                }
                Button { split() } label: {
                    Label("按所选页拆分", systemImage: "scissors")
                }
                .disabled(selection.isEmpty)
                Button { printDocument() } label: {
                    Label("打印", systemImage: "printer")
                }
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 20))
                    Text("更多")
                        .font(.caption2)
                }
                .frame(maxWidth: .infinity)
                .foregroundStyle(Theme.text)
            }
        }
        .padding(.top, 10)
        .padding(.bottom, ScreenInset.barBottom)
        .bottomBarBackground()
        .overlay(Rectangle().fill(Theme.stroke).frame(height: 1), alignment: .top)
    }

    /// 插入弹窗里的「当前页」：网格选中的最后一页
    private var currentPageForInsert: Int? { selection.max() }

    /// 插入结果提示里的位置描述
    private func insertLabel(_ at: Int) -> String {
        if at <= 0 { return "最前面" }
        if at >= session.pageCount { return "末尾" }
        return "第 \(at) 页之后"
    }

    private func toggle(_ i: Int) {
        if selection.contains(i) { selection.remove(i) } else { selection.insert(i) }
    }

    private func split() {
        let urls = session.splitAt(Array(selection).sorted())
        guard !urls.isEmpty else { return }
        store.reload()
        selection.removeAll()
        message = "已拆成 \(urls.count) 个文件，可在文档列表打开。"
    }

    private func printDocument() {
        Task {
            guard let data = await session.printingData() else { return }
            let pc = UIPrintInteractionController.shared
            pc.printingItem = data
            pc.present(animated: true)
        }
    }
}

/// 底部操作按钮
private struct ActionButton: View {
    let title: String
    let system: String
    var danger: Bool = false
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: system)
                    .font(.system(size: 20))
                Text(title)
                    .font(.caption2)
            }
            .frame(maxWidth: .infinity)
            .foregroundStyle(danger ? Theme.danger : Theme.text)
            .opacity(isEnabled ? 1 : 0.35)
        }
    }
}

/// 顶部选择工具条上的胶囊按钮
private struct SelectChip: View {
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

/// 网格里的单页缩略图
private struct PageGridCell: View {
    let index: Int
    @ObservedObject var session: DocumentSession
    let selected: Bool
    @State private var image: UIImage?

    var body: some View {
        VStack(spacing: 5) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                    } else {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Theme.cardHi)
                            .aspectRatio(0.707, contentMode: .fit)
                            .overlay(ProgressView().controlSize(.small))
                    }
                }
                .frame(maxWidth: .infinity)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(selected ? Theme.accent : Theme.stroke,
                                lineWidth: selected ? 2.5 : 1)
                )

                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(Theme.accent)
                        .background(Circle().fill(Color.white))
                        .padding(5)
                }
            }
            Text("\(index + 1)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(selected ? Theme.accent : Theme.textSub)
        }
        .task(id: session.docGeneration) {
            image = await session.thumbnail(index: index, width: 240)
        }
    }
}
