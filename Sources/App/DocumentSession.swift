import Foundation
import UIKit
@preconcurrency import PDFKit
@preconcurrency import CoreGraphics
import Combine

/// 单个文档会话：页面尺寸、章实例、撤销栈、预览渲染与导出
@MainActor
final class DocumentSession: ObservableObject {
    @Published private(set) var item: DocumentItem
    @Published private(set) var pageSizes: [CGSize] = []
    @Published private(set) var qifeng: [QifengInstance] = []
    @Published private(set) var body: [BodyStamp] = []
    @Published var watermark = WatermarkConfig(text: "内部资料")
    @Published var watermarkEnabled = false
    @Published private(set) var plan = StampPlanner.Plan(placements: [], sealKeys: [:], missing: [])
    /// plan 变化计数，视图据此失效渲染缓存
    @Published private(set) var version = 0
    @Published var selectedBodyID: UUID?
    @Published var errorMessage: String?
    @Published private(set) var isExporting = false
    @Published private(set) var exportProgress: Double = 0

    private let library: SealLibrary
    private var cgDoc: CGPDFDocument?
    private var kitDoc: PDFDocument?
    private var undoStack: [StampSnapshot] = []
    private var redoStack: [StampSnapshot] = []
    private var savedSnapshot: StampSnapshot
    private var imageCache: [Int: UIImage] = [:]
    private let renderQueue = DispatchQueue(label: "mpdf.ios.render", qos: .userInitiated)

    var sourceURL: URL { DocumentStore.documentsDir.appendingPathComponent(item.fileName) }
    var pageCount: Int { pageSizes.count }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var isDirty: Bool { snapshot != savedSnapshot }
    var missingSeals: [UUID] { plan.missing }

    private var snapshot: StampSnapshot { StampSnapshot(qifeng: qifeng, body: body) }

    init(item: DocumentItem, library: SealLibrary) {
        self.item = item
        self.library = library
        self.savedSnapshot = StampSnapshot(qifeng: [], body: [])
        load()
    }

    // MARK: - 载入

    private func load() {
        let url = sourceURL
        guard let cg = CGPDFDocument(url as CFURL) else {
            errorMessage = "无法打开文档"
            return
        }
        cgDoc = cg
        kitDoc = PDFDocument(url: url)
        var sizes: [CGSize] = []
        for i in 0..<cg.numberOfPages {
            guard let p = cg.page(at: i + 1) else { continue }
            sizes.append(PageBox.rotationAndSize(of: p).size)
        }
        pageSizes = sizes
        replan()
    }

    // MARK: - 变更（统一进撤销栈）

    private func mutate(_ block: () -> Void) {
        undoStack.append(snapshot)
        if undoStack.count > 20 { undoStack.removeFirst() }
        redoStack.removeAll()
        block()
        replan()
    }

    private func replan() {
        var seals: [UUID: SealAsset] = [:]
        for s in library.seals { seals[s.id] = s }
        plan = StampPlanner.plan(pageSizes: pageSizes, qifeng: qifeng, body: body, seals: seals)
        version &+= 1
        imageCache.removeAll()
        item.isDirty = isDirty
    }

    // MARK: - 查询

    func sealAsset(for id: UUID) -> SealAsset? { library.seal(id: id) }

    /// 章库变化（新增/改尺寸/删除）后重算
    func refreshForSealLibraryChange() { replan() }

    func undo() {
        guard let last = undoStack.popLast() else { return }
        redoStack.append(snapshot)
        qifeng = last.qifeng
        body = last.body
        selectedBodyID = nil
        replan()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(snapshot)
        qifeng = next.qifeng
        body = next.body
        selectedBodyID = nil
        replan()
    }

    // MARK: - 骑缝章

    func addQifeng(seal: SealAsset) {
        guard !pageSizes.isEmpty else { return }
        mutate {
            var inst = QifengInstance(sealID: seal.id, heightCm: seal.heightCm)
            inst.firstPage = 0
            inst.lastPage = pageSizes.count - 1
            qifeng.append(inst)
        }
    }

    func updateQifeng(_ inst: QifengInstance) {
        guard let idx = qifeng.firstIndex(where: { $0.id == inst.id }) else { return }
        guard qifeng[idx] != inst else { return }
        mutate { qifeng[idx] = inst }
    }

    /// 滑杆/拖拽连续变化：先 beginLive()，过程中只重算不落栈，结束 endLive() 落一条撤销记录
    private var liveBase: StampSnapshot?

    func beginLive() {
        if liveBase == nil { liveBase = snapshot }
    }

    func endLive() {
        guard let base = liveBase else { return }
        liveBase = nil
        guard base != snapshot else { return }
        undoStack.append(base)
        if undoStack.count > 20 { undoStack.removeFirst() }
        redoStack.removeAll()
        item.isDirty = isDirty
    }

    func updateQifengLive(_ inst: QifengInstance) {
        guard let idx = qifeng.firstIndex(where: { $0.id == inst.id }) else { return }
        qifeng[idx] = inst
        replan()
    }

    func removeQifeng(id: UUID) {
        mutate { qifeng.removeAll { $0.id == id } }
    }

    // MARK: - 正文章

    func addBody(seal: SealAsset, pageIndex: Int, anchorX: Double, anchorY: Double) {
        mutate {
            let st = BodyStamp(sealID: seal.id, pageIndex: pageIndex,
                               anchorX: anchorX, anchorY: anchorY,
                               heightCm: seal.heightCm)
            body.append(st)
            selectedBodyID = st.id
        }
    }

    func moveBody(id: UUID, anchorX: Double, anchorY: Double, record: Bool = true) {
        guard let idx = body.firstIndex(where: { $0.id == id }) else { return }
        let clampedX = min(max(anchorX, 0.02), 0.98)
        let clampedY = min(max(anchorY, 0.02), 0.98)
        if record {
            mutate {
                body[idx].anchorX = clampedX
                body[idx].anchorY = clampedY
            }
        } else {
            body[idx].anchorX = clampedX
            body[idx].anchorY = clampedY
            replan()
        }
    }

    func updateBody(_ st: BodyStamp, record: Bool = true) {
        guard let idx = body.firstIndex(where: { $0.id == st.id }) else { return }
        if record {
            mutate { body[idx] = st }
        } else {
            body[idx] = st
            replan()
        }
    }

    func removeBody(id: UUID) {
        mutate {
            body.removeAll { $0.id == id }
            if selectedBodyID == id { selectedBodyID = nil }
        }
    }

    var selectedBody: BodyStamp? {
        guard let id = selectedBodyID else { return nil }
        return body.first { $0.id == id }
    }

    // MARK: - 水印

    func setWatermark(_ cfg: WatermarkConfig, enabled: Bool) {
        watermark = cfg
        watermarkEnabled = enabled
        version &+= 1
        imageCache.removeAll()
    }

    // MARK: - 渲染

    /// 页面位图（带章与水印）。width 为屏幕点宽；按 2x 渲染保证清晰
    func pageImage(index: Int, width: CGFloat) async -> UIImage? {
        if let cached = imageCache[index] { return cached }
        guard let cgDoc, index >= 0, index < pageSizes.count else { return nil }
        let scale = max(2, UIScreen.main.scale) * max(1, width / 320)
        let placements = plan.placements.filter { $0.pageIndex == index }
        var seals: [Int: CGImage] = [:]
        for (id, k) in plan.sealKeys {
            if let img = library.image(for: id) { seals[k] = img }
        }
        let input = PageRenderer.Input(cgDoc: cgDoc, kitDoc: kitDoc, pageIndex: index,
                                       scale: scale, placements: placements,
                                       seals: seals, watermark: watermarkEnabled ? watermark : nil)
        let v = version
        let img: UIImage? = await withCheckedContinuation { cont in
            renderQueue.async { cont.resume(returning: PageRenderer.render(input)) }
        }
        if let img, v == version { imageCache[index] = img }
        return img
    }

    func thumbnail(index: Int, width: CGFloat) async -> UIImage? {
        guard let cgDoc, index >= 0, index < pageSizes.count else { return nil }
        let input = PageRenderer.Input(cgDoc: cgDoc, kitDoc: kitDoc, pageIndex: index,
                                       scale: width / max(pageSizes[index].width, 1),
                                       placements: [], seals: [:], watermark: nil)
        return await withCheckedContinuation { cont in
            renderQueue.async { cont.resume(returning: PageRenderer.render(input)) }
        }
    }

    // MARK: - 导出

    private func makeSealImages() throws -> [Int: CGImage] {
        guard plan.missing.isEmpty else { throw SealError.sealImageMissing(0) }
        var seals: [Int: CGImage] = [:]
        for (id, k) in plan.sealKeys {
            guard let img = library.image(for: id) else { throw SealError.sealImageMissing(k) }
            seals[k] = img
        }
        return seals
    }

    /// 另存到指定 URL（不触碰原文件）
    func export(to url: URL) async throws {
        let input = sourceURL
        let placements = plan.placements
        let seals = try makeSealImages()
        let wm = watermarkEnabled ? watermark : nil
        isExporting = true
        exportProgress = 0.1
        defer { isExporting = false; exportProgress = 0 }
        let job = ExportJob(input: input, output: url, placements: placements,
                            seals: seals, watermark: wm)
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            renderQueue.async {
                do {
                    try PDFExporter.export(input: job.input, output: job.output,
                                           placements: job.placements, seals: job.seals,
                                           watermark: job.watermark, watermarkPages: nil)
                    cont.resume()
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
        exportProgress = 1
    }

    /// 覆盖保存：临时文件 → 原子替换，绝不先删原文件
    func saveInPlace() async throws {
        let dir = sourceURL.deletingLastPathComponent()
        let tmp = dir.appendingPathComponent(".mpdf-tmp-\(UUID().uuidString).pdf")
        try await export(to: tmp)
        do {
            _ = try FileManager.default.replaceItemAt(sourceURL, withItemAt: tmp)
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            throw error
        }
        savedSnapshot = snapshot
        item.isDirty = false
        load()          // 重新载入已落盘文件，页数/尺寸与文件一致
        replan()
    }

    /// 当前页导出 PNG
    func exportPagePNG(index: Int, width: CGFloat = 1600) async -> Data? {
        guard let cgDoc, index >= 0, index < pageSizes.count else { return nil }
        let scale = width / max(pageSizes[index].width, 1)
        let placements = plan.placements.filter { $0.pageIndex == index }
        guard let seals = try? makeSealImages() else { return nil }
        let input = PageRenderer.Input(cgDoc: cgDoc, kitDoc: kitDoc, pageIndex: index,
                                       scale: scale, placements: placements, seals: seals,
                                       watermark: watermarkEnabled ? watermark : nil)
        return await withCheckedContinuation { cont in
            renderQueue.async { cont.resume(returning: PageRenderer.pngData(input)) }
        }
    }
}

/// 导出任务：跨队列传递的只读快照
private struct ExportJob: @unchecked Sendable {
    let input: URL
    let output: URL
    let placements: [StampPlacement]
    let seals: [Int: CGImage]
    let watermark: WatermarkConfig?
}
