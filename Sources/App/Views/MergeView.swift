import SwiftUI
import PDFKit
import UniformTypeIdentifiers
import CoreGraphics

/// 合并来源：文件 App 选中的 PDF 先复制到临时暂存区，合并时不再依赖安全作用域
struct MergeSource: Identifiable, Equatable {
    let id = UUID()
    var url: URL
    var name: String
    var pageCount: Int
}

/// v2 · 合并文件：选多个 PDF → 拖动排序 → 合并成一个新文档
struct MergeView: View {
    @EnvironmentObject private var store: DocumentStore

    @State private var sources: [MergeSource] = []
    @State private var picking = false
    @State private var showLibraryPicker = false
    @State private var name = "合并文档"
    @State private var busy = false
    @State private var errorMessage: String?
    @State private var result: DocumentItem?

    private var totalPages: Int { sources.reduce(0) { $0 + $1.pageCount } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                header

                CardBox {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionLabel(text: "添加文件")
                        HStack(spacing: 10) {
                            Button { picking = true } label: {
                                Label("从文件选择", systemImage: "folder")
                                    .font(.subheadline)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(Theme.cardHi, in: RoundedRectangle(cornerRadius: Theme.radiusSm, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Theme.accent)

                            Button { showLibraryPicker = true } label: {
                                Label("从文档库选择", systemImage: "doc.on.doc")
                                    .font(.subheadline)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(Theme.cardHi, in: RoundedRectangle(cornerRadius: Theme.radiusSm, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Theme.accent)
                        }
                    }
                }

                CardBox {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            SectionLabel(text: "合并顺序")
                            Spacer()
                            if !sources.isEmpty {
                                Text("共 \(sources.count) 个文件 · \(totalPages) 页")
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSub)
                            }
                        }

                        if sources.isEmpty {
                            Text("还没有文件。点上方按钮添加，按合并后的先后顺序排列。")
                                .font(.footnote)
                                .foregroundStyle(Theme.textSub)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 8)
                        } else {
                            ForEach(Array(sources.enumerated()), id: \.element.id) { idx, src in
                                if idx > 0 { Divider().overlay(Theme.stroke) }
                                HStack(spacing: 10) {
                                    Text("\(idx + 1)")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Theme.textSub)
                                        .frame(width: 20)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(src.name)
                                            .font(.subheadline)
                                            .foregroundStyle(Theme.text)
                                            .lineLimit(1)
                                        Text("\(src.pageCount) 页")
                                            .font(.caption)
                                            .foregroundStyle(Theme.textSub)
                                    }
                                    Spacer(minLength: 4)
                                    Button {
                                        withAnimation { _ = sources.remove(at: idx) }
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundStyle(Theme.textSub)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                                // 长按拖动调整合并顺序
                                .draggable(src.id.uuidString) {
                                    Text(src.name)
                                        .font(.subheadline)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radiusSm, style: .continuous))
                                }
                                .dropDestination(for: String.self) { items, _ in
                                    guard let raw = items.first, let id = UUID(uuidString: raw),
                                          let from = sources.firstIndex(where: { $0.id == id }),
                                          let to = sources.firstIndex(where: { $0.id == src.id }),
                                          from != to else { return false }
                                    withAnimation(.snappy) {
                                        let moved = sources.remove(at: from)
                                        sources.insert(moved, at: to)
                                    }
                                    return true
                                }
                            }
                        }
                    }
                }

                CardBox {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionLabel(text: "新文档名称")
                        TextField("合并文档", text: $name)
                            .font(.subheadline)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(Theme.cardHi, in: RoundedRectangle(cornerRadius: Theme.radiusSm, style: .continuous))
                    }
                }

                if let result {
                    CardBox {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("已生成「\(result.displayName)」（\(result.pageCount) 页）", systemImage: "checkmark.circle.fill")
                                .font(.subheadline)
                                .foregroundStyle(Theme.ok)
                            NavigationLink(value: result) {
                                Label("打开并盖章", systemImage: "arrow.right.circle")
                                    .font(.subheadline.weight(.medium))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.radiusSm, style: .continuous))
                                    .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Button {
                    Task { await merge() }
                } label: {
                    HStack(spacing: 8) {
                        if busy { ProgressView().tint(.white) }
                        Text(busy ? "正在合并…" : "合并为新 PDF")
                            .font(.headline)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(sources.isEmpty ? Theme.cardHi : Theme.accent,
                                in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                    .foregroundStyle(sources.isEmpty ? Theme.textSub : Color.white)
                }
                .buttonStyle(.plain)
                .disabled(sources.isEmpty || busy)
            }
            .padding(Theme.pad)
            .padding(.bottom, 16)
        }
        .themedBackground()
        .navigationTitle("合并文件")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $picking,
                      allowedContentTypes: [.pdf],
                      allowsMultipleSelection: true) { res in
            switch res {
            case .success(let urls): addFromFiles(urls)
            case .failure(let err): errorMessage = err.localizedDescription
            }
        }
        .sheet(isPresented: $showLibraryPicker) {
            LibraryPickerSheet { ids in
                addFromLibrary(ids)
            }
            .environmentObject(store)
        }
        .alert("合并失败", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } })) {
            Button("好") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("把多个 PDF 按顺序合成一份")
                .font(.headline)
                .foregroundStyle(Theme.text)
            Text("长按条目可拖动调整顺序；合并结果会存入文档库，可继续盖章、批注。")
                .font(.footnote)
                .foregroundStyle(Theme.textSub)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 添加来源

    private func addFromFiles(_ urls: [URL]) {
        let staging = Self.stagingDir
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let dest = staging.appendingPathComponent("\(UUID().uuidString).pdf")
            do {
                try FileManager.default.copyItem(at: url, to: dest)
                guard let cg = CGPDFDocument(dest as CFURL) else {
                    try? FileManager.default.removeItem(at: dest)
                    throw NSError(domain: "mPDF", code: 11,
                                  userInfo: [NSLocalizedDescriptionKey: "「\(url.lastPathComponent)」不是可读的 PDF"])
                }
                sources.append(MergeSource(url: dest,
                                           name: url.deletingPathExtension().lastPathComponent,
                                           pageCount: cg.numberOfPages))
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func addFromLibrary(_ ids: Set<UUID>) {
        for id in ids {
            guard let item = store.items.first(where: { $0.id == id }) else { continue }
            let src = DocumentStore.documentsDir.appendingPathComponent(item.fileName)
            let dest = Self.stagingDir.appendingPathComponent("\(UUID().uuidString).pdf")
            do {
                try FileManager.default.copyItem(at: src, to: dest)
                guard let cg = CGPDFDocument(dest as CFURL) else { continue }
                sources.append(MergeSource(url: dest, name: item.displayName,
                                           pageCount: cg.numberOfPages))
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - 合并

    private func merge() async {
        guard !sources.isEmpty else { return }
        busy = true
        defer { busy = false }
        let list = sources
        let base = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = base.isEmpty ? "合并文档" : base
        do {
            let fileName = store.uniqueFileName(for: title)
            let dest = DocumentStore.documentsDir.appendingPathComponent(fileName)
            try await Task.detached(priority: .userInitiated) {
                let out = PDFDocument()
                for s in list {
                    guard let doc = PDFDocument(url: s.url) else {
                        throw NSError(domain: "mPDF", code: 12,
                                      userInfo: [NSLocalizedDescriptionKey: "无法读取「\(s.name)」"])
                    }
                    for i in 0..<doc.pageCount {
                        guard let page = doc.page(at: i) else { continue }
                        out.insert(page, at: out.pageCount)
                    }
                }
                guard out.pageCount > 0 else {
                    throw NSError(domain: "mPDF", code: 13,
                                  userInfo: [NSLocalizedDescriptionKey: "没有可合并的页面"])
                }
                guard out.write(to: dest) else {
                    throw NSError(domain: "mPDF", code: 14,
                                  userInfo: [NSLocalizedDescriptionKey: "写入合并结果失败"])
                }
            }.value
            guard let item = store.register(fileName: fileName, displayName: title) else {
                throw NSError(domain: "mPDF", code: 15,
                              userInfo: [NSLocalizedDescriptionKey: "合并结果无法打开"])
            }
            result = item
            sources = []
            Self.clearStaging()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - 暂存区

    private static var stagingDir: URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("merge-staging", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    private static func clearStaging() {
        try? FileManager.default.removeItem(at: stagingDir)
    }
}

/// 从文档库多选
private struct LibraryPickerSheet: View {
    @EnvironmentObject private var store: DocumentStore
    @Environment(\.dismiss) private var dismiss
    var onDone: (Set<UUID>) -> Void
    @State private var selection: Set<UUID> = []

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.gap) {
                    if store.items.isEmpty {
                        CardBox {
                            Text("文档库还是空的，先导入 PDF 或用相机扫描。")
                                .font(.footnote)
                                .foregroundStyle(Theme.textSub)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 12)
                        }
                    } else {
                        ForEach(store.items) { item in
                            Button {
                                if selection.contains(item.id) { selection.remove(item.id) }
                                else { selection.insert(item.id) }
                            } label: {
                                CardBox(padding: 12) {
                                    HStack(spacing: 12) {
                                        Image(systemName: selection.contains(item.id)
                                              ? "checkmark.circle.fill" : "circle")
                                            .font(.title3)
                                            .foregroundStyle(selection.contains(item.id) ? Theme.accent : Theme.textSub)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.displayName)
                                                .font(.subheadline)
                                                .foregroundStyle(Theme.text)
                                                .lineLimit(1)
                                            Text("\(item.pageCount) 页")
                                                .font(.caption)
                                                .foregroundStyle(Theme.textSub)
                                        }
                                        Spacer(minLength: 4)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(Theme.pad)
            }
            .themedBackground()
            .navigationTitle("从文档库选择")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }.tint(Theme.accent)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("添加 \(selection.count) 个") {
                        onDone(selection)
                        dismiss()
                    }
                        .tint(Theme.accent)
                        .disabled(selection.isEmpty)
                }
            }
        }
    }
}
