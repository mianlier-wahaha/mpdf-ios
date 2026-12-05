import Foundation
import UIKit
import CoreGraphics
import SwiftUI
import UniformTypeIdentifiers

/// 文档库：导入的 PDF 一律复制到 App Documents（沙盒内），避免安全作用域书签失效
@MainActor
final class DocumentStore: ObservableObject {
    @Published private(set) var items: [DocumentItem] = []

    static var documentsDir: URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    private var indexURL: URL {
        SealLibrary.supportDir.deletingLastPathComponent().appendingPathComponent("documents.json")
    }

    init() { load() }

    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let list = try? JSONDecoder().decode([DocumentItem].self, from: data) else { return }
        // 丢弃磁盘上已不存在的条目
        items = list.filter {
            FileManager.default.fileExists(atPath: Self.documentsDir.appendingPathComponent($0.fileName).path)
        }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    // MARK: - 导入

    /// 从文件 App 导入：复制进沙盒后返回条目
    func importFile(from url: URL) throws -> DocumentItem {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let base = url.deletingPathExtension().lastPathComponent
        let fileName = uniqueFileName(for: base)
        let dest = Self.documentsDir.appendingPathComponent(fileName)
        try FileManager.default.copyItem(at: url, to: dest)

        guard let cg = CGPDFDocument(dest as CFURL) else {
            try? FileManager.default.removeItem(at: dest)
            throw NSError(domain: "mPDF", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "无法打开该 PDF（可能已加密或损坏）"])
        }
        let item = DocumentItem(fileName: fileName,
                                displayName: base,
                                pageCount: cg.numberOfPages,
                                openedAt: Date())
        items.insert(item, at: 0)
        save()
        return item
    }

    /// 重名自动顺延：xxx.pdf → xxx 2.pdf → xxx 3.pdf
    func uniqueFileName(for base: String) -> String {
        let fm = FileManager.default
        var candidate = "\(base).pdf"
        var n = 2
        while fm.fileExists(atPath: Self.documentsDir.appendingPathComponent(candidate).path) {
            candidate = "\(base) \(n).pdf"
            n += 1
        }
        return candidate
    }

    /// 登记一个已经写进 Documents 的 PDF（合并 / 扫描生成），返回条目
    @discardableResult
    func register(fileName: String, displayName: String) -> DocumentItem? {
        let url = Self.documentsDir.appendingPathComponent(fileName)
        guard let cg = CGPDFDocument(url as CFURL) else { return nil }
        // 同名条目已存在就顶掉旧记录，避免重复
        items.removeAll { $0.fileName == fileName }
        let item = DocumentItem(fileName: fileName,
                                displayName: displayName,
                                pageCount: cg.numberOfPages,
                                openedAt: Date())
        items.insert(item, at: 0)
        save()
        DocThumbCache.shared.invalidate(fileName: fileName)
        return item
    }

    /// 重新扫描 Documents，把新生成的文件（提取 / 拆分）加入列表
    func reload() {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: Self.documentsDir,
                                                     includingPropertiesForKeys: nil) else { return }
        let known = Set(items.map(\.fileName))
        var added: [DocumentItem] = []
        for url in urls where url.pathExtension.lowercased() == "pdf" {
            let name = url.lastPathComponent
            guard !name.hasPrefix("."), !known.contains(name) else { continue }
            guard let cg = CGPDFDocument(url as CFURL) else { continue }
            added.append(DocumentItem(fileName: name,
                                      displayName: url.deletingPathExtension().lastPathComponent,
                                      pageCount: cg.numberOfPages,
                                      openedAt: Date()))
        }
        guard !added.isEmpty else { return }
        items.insert(contentsOf: added.sorted { $0.displayName < $1.displayName }, at: 0)
        save()
    }

    func markOpened(_ item: DocumentItem) {
        guard let idx = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[idx].openedAt = Date()
        let it = items.remove(at: idx)
        items.insert(it, at: 0)
        save()
    }

    func setDirty(_ dirty: Bool, for id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].isDirty = dirty
        save()
    }

    func remove(_ item: DocumentItem) {
        try? FileManager.default.removeItem(at: Self.documentsDir.appendingPathComponent(item.fileName))
        items.removeAll { $0.id == item.id }
        save()
    }
}

// MARK: - 导出用 FileDocument

struct ExportedPDF: FileDocument {
    static var readableContentTypes: [UTType] { [.pdf] }
    var data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
