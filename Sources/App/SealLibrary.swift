import Foundation
import UIKit
import Combine

/// 印章库：图片存 Application Support/Seals/*.png，元数据存 seals.json
@MainActor
final class SealLibrary: ObservableObject {
    @Published private(set) var seals: [SealAsset] = []
    /// 任何会影响盖章结果的变更（新增/改图/改尺寸/删除/排序）都 +1，供文档会话重算
    @Published private(set) var revision = 0
    /// 内存中的章图缓存（key = sealID）
    private var imageCache: [UUID: CGImage] = [:]

    private let fm = FileManager.default
    private var dir: URL { Self.supportDir }
    static var supportDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("Seals", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private var indexURL: URL { Self.supportDir.appendingPathComponent("seals.json") }

    init() { load() }

    // MARK: - 持久化

    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let list = try? JSONDecoder().decode([SealAsset].self, from: data) else { return }
        seals = list.sorted { $0.order < $1.order }
    }

    private func save() {
        var list = seals
        for i in list.indices { list[i].order = i }
        if let data = try? JSONEncoder().encode(list) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    // MARK: - 查询

    func seal(id: UUID) -> SealAsset? { seals.first { $0.id == id } }

    func image(for id: UUID) -> CGImage? {
        if let c = imageCache[id] { return c }
        guard let s = seal(id: id) else { return nil }
        let url = Self.supportDir.appendingPathComponent(s.fileName)
        guard let data = try? Data(contentsOf: url),
              let img = UIImage(data: data)?.cgImageNormalized else { return nil }
        imageCache[id] = img
        return img
    }

    // MARK: - 编辑

    /// 新建印章：原图落盘为 `<id>-src.png`（供日后重新抠白底），透明化结果存 `<id>.png`
    @discardableResult
    func add(name: String, source: CGImage, widthCm: Double, heightCm: Double,
             makeTransparent: Bool, tolerance: Double) -> SealAsset? {
        guard let base = SealImageProcessor.downscaled(source) else { return nil }
        let processed = makeTransparent
            ? (SealImageProcessor.makeTransparent(cg: base, tolerance: tolerance) ?? base)
            : base
        let id = UUID()
        let file = "\(id.uuidString).png"
        let src = "\(id.uuidString)-src.png"
        guard writePNG(base, to: Self.supportDir.appendingPathComponent(src)),
              writePNG(processed, to: Self.supportDir.appendingPathComponent(file)) else { return nil }
        let asset = SealAsset(id: id, name: name, widthCm: widthCm, heightCm: heightCm,
                              fileName: file, order: seals.count)
        seals.append(asset)
        imageCache[id] = processed
        save()
        revision &+= 1
        return asset
    }

    /// 原图（未抠白底），重新处理时用
    func sourceImage(for id: UUID) -> CGImage? {
        guard let s = seal(id: id) else { return nil }
        let url = Self.supportDir.appendingPathComponent("\(s.id.uuidString)-src.png")
        guard let data = try? Data(contentsOf: url),
              let img = UIImage(data: data)?.cgImageNormalized else { return nil }
        return img
    }

    /// 用新的透明化结果替换某枚章的图（基于原图重算）
    func reprocess(id: UUID, makeTransparent: Bool, tolerance: Double) {
        guard let idx = seals.firstIndex(where: { $0.id == id }),
              let base = sourceImage(for: id) else { return }
        let processed = makeTransparent
            ? (SealImageProcessor.makeTransparent(cg: base, tolerance: tolerance) ?? base)
            : base
        let url = Self.supportDir.appendingPathComponent(seals[idx].fileName)
        guard writePNG(processed, to: url) else { return }
        imageCache[id] = processed
        revision &+= 1
    }

    func update(id: UUID, name: String, widthCm: Double, heightCm: Double) {
        guard let idx = seals.firstIndex(where: { $0.id == id }) else { return }
        seals[idx].name = name
        seals[idx].widthCm = widthCm
        seals[idx].heightCm = heightCm
        save()
        revision &+= 1
    }

    func move(fromOffsets: IndexSet, toOffset: Int) {
        seals.move(fromOffsets: fromOffsets, toOffset: toOffset)
        save()
        revision &+= 1
    }

    func remove(id: UUID) {
        guard let idx = seals.firstIndex(where: { $0.id == id }) else { return }
        let url = Self.supportDir.appendingPathComponent(seals[idx].fileName)
        let src = Self.supportDir.appendingPathComponent("\(id.uuidString)-src.png")
        try? fm.removeItem(at: url)
        try? fm.removeItem(at: src)
        imageCache[id] = nil
        seals.remove(at: idx)
        save()
        revision &+= 1
    }

    // MARK: - 工具

    private func writePNG(_ cg: CGImage, to url: URL) -> Bool {
        let ui = UIImage(cgImage: cg)
        guard let data = ui.pngData() else { return false }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}
