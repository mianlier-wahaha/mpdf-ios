import SwiftUI
import UniformTypeIdentifiers

/// 页面管理：3 列缩略图网格、点选多选、长按拖拽排序、底部操作栏
struct PageManagerView: View {
    @ObservedObject var session: DocumentSession
    @EnvironmentObject private var store: DocumentStore

    @State private var selection: Set<Int> = []
    @State private var message: String?
    @State private var showInsertFile = false
    @State private var confirmDelete = false
    @State private var confirmGrayscale = false

    private let columns = [GridItem(.flexible(), spacing: 10),
                           GridItem(.flexible(), spacing: 10),
                           GridItem(.flexible(), spacing: 10)]

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            ScrollView {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(0..<session.pageCount, id: \.self) { i in
                        PageGridCell(index: i, session: session,
                                     selected: selection.contains(i))
                            .onTapGesture { toggle(i) }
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
        .fileImporter(isPresented: $showInsertFile, allowedContentTypes: [.pdf]) { result in
            if case .success(let url) = result {
                session.insertPDF(from: url, at: insertIndex)
                selection.removeAll()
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
    }

    // MARK: - 顶部

    private var headerBar: some View {
        HStack {
            Text(selection.isEmpty ? "点选页面 · 长按拖动排序" : "已选 \(selection.count) 页")
                .font(.subheadline)
                .foregroundStyle(selection.isEmpty ? Theme.textSub : Theme.text)
            Spacer()
            if session.isBusy { ProgressView().controlSize(.small) }
            Button(selection.count == session.pageCount && session.pageCount > 0 ? "取消全选" : "全选") {
                if selection.count == session.pageCount { selection.removeAll() }
                else { selection = Set(0..<session.pageCount) }
            }
            .font(.subheadline)
            .tint(Theme.accent)
        }
        .padding(.horizontal, Theme.pad)
        .padding(.vertical, 10)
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

            Menu {
                Button { session.insertBlankPage(at: insertIndex) } label: {
                    Label("插入空白页", systemImage: "doc.badge.plus")
                }
                Button { showInsertFile = true } label: {
                    Label("从文件插入 PDF", systemImage: "doc.badge.arrow.up")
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
        .padding(.bottom, 4)
        .background(Theme.card)
        .overlay(Rectangle().fill(Theme.stroke).frame(height: 1), alignment: .top)
    }

    /// 插入位置：选中页之后；未选则追加到末尾
    private var insertIndex: Int {
        (selection.max().map { $0 + 1 }) ?? session.pageCount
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
