import Foundation
import UIKit
@preconcurrency import PDFKit
@preconcurrency import CoreGraphics
import Combine

/// 撤销快照：印章实例 + 批注 + 文档数据（页面操作时非 nil）+ 稳定页面 ID
struct SessionSnapshot: Equatable {
    var qifeng: [QifengInstance]
    var body: [BodyStamp]
    /// 批注（编辑分区）
    var annotations: [AnnotationItem] = []
    /// 页面操作前的文档数据；nil 表示该步只改了印章
    var docData: Data?
    var pageIDs: [UUID]

    var stampOnly: SessionSnapshot {
        SessionSnapshot(qifeng: qifeng, body: body, annotations: annotations,
                        docData: nil, pageIDs: pageIDs)
    }
}

/// 单个文档会话：页面尺寸、章实例、页面操作、撤销栈、预览渲染与导出
@MainActor
final class DocumentSession: ObservableObject {
    @Published private(set) var item: DocumentItem
    @Published private(set) var pageSizes: [CGSize] = []
    /// 每页一个稳定 ID，页面重排/删除后印章靠它跟随
    @Published private(set) var pageIDs: [UUID] = []
    @Published private(set) var qifeng: [QifengInstance] = []
    @Published private(set) var body: [BodyStamp] = []
    /// 批注（编辑分区）
    @Published private(set) var annotations: [AnnotationItem] = []
    @Published var selectedAnnotationID: UUID?
    @Published var watermark = WatermarkConfig(text: "内部资料")
    @Published var watermarkEnabled = false
    @Published private(set) var plan = StampPlanner.Plan(placements: [], sealKeys: [:], missing: [])
    /// plan / 文档变化计数，视图据此失效渲染缓存
    @Published private(set) var version = 0
    /// 文档数据代数：只有页面结构/内容变化（页面操作、撤销回滚、转黑白）才 +1。
    /// 底图缓存按它失效，印章参数变化不再冲掉底图——这是滑杆跟手的关键。
    @Published private(set) var docGeneration = 0
    /// 按页分组的贴片，供预览叠加层直接取用（避免每格全量 filter）
    @Published private(set) var placementsByPage: [Int: [StampPlacement]] = [:]
    /// placement.sealKey → 章图（预览叠加层用）
    @Published private(set) var sealImages: [Int: CGImage] = [:]
    @Published var selectedBodyID: UUID?
    @Published var errorMessage: String?
    @Published private(set) var isExporting = false
    @Published private(set) var exportProgress: Double = 0
    /// 页面操作进行中（大文件写盘可能耗时）
    @Published private(set) var isBusy = false

    private let library: SealLibrary
    private var cgDoc: CGPDFDocument?
    private var kitDoc: PDFDocument?
    private var undoStack: [SessionSnapshot] = []
    private var redoStack: [SessionSnapshot] = []
    private var savedSnapshot: SessionSnapshot
    /// 保存点原件：打开/保存时把工作副本另存一份，「撤销所有」从它读回（不常驻内存）
    private var pristineURL: URL {
        workURL.deletingLastPathComponent()
            .appendingPathComponent(item.fileName + ".pristine")
    }
    private let renderQueue = DispatchQueue(label: "mpdf.ios.render", qos: .userInitiated)

    /// 底图缓存键：页码 + 像素宽 + 文档代数
    private struct BaseKey: Hashable {
        let index: Int
        let pixelWidth: Int
        let generation: Int
    }
    private var baseCache: [BaseKey: UIImage] = [:]
    private var baseOrder: [BaseKey] = []
    /// 同一键的渲染去重：多个格子同时要同一页只渲一次
    private var baseInFlight: [BaseKey: Task<UIImage?, Never>] = [:]

    var sourceURL: URL { DocumentStore.documentsDir.appendingPathComponent(item.fileName) }
    /// 工作副本：所有页面操作改它，保存时才覆盖源文件
    private var workURL: URL {
        let dir = DocumentStore.documentsDir.appendingPathComponent(".work", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(item.fileName)
    }
    var pageCount: Int { pageSizes.count }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var isDirty: Bool { snapshot != savedSnapshot }
    var missingSeals: [UUID] { plan.missing }

    private var snapshot: SessionSnapshot {
        SessionSnapshot(qifeng: qifeng, body: body, annotations: annotations,
                        docData: nil, pageIDs: pageIDs)
    }

    init(item: DocumentItem, library: SealLibrary) {
        self.item = item
        self.library = library
        self.savedSnapshot = SessionSnapshot(qifeng: [], body: [], docData: nil, pageIDs: [])
        load()
    }

    // MARK: - 载入

    private func load() {
        let url = sourceURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            errorMessage = "无法打开文档"
            return
        }
        // 源文件 → 工作副本，后续页面操作只碰工作副本
        let w = workURL
        try? FileManager.default.removeItem(at: w)
        do {
            try FileManager.default.copyItem(at: url, to: w)
        } catch {
            errorMessage = "无法创建工作副本：\(error.localizedDescription)"
            return
        }
        reloadFromWork(keepPageIDs: false)
        savedSnapshot = snapshot
        snapshotPristine()
        item.isDirty = false
    }

    /// 从工作副本重新载入 PDFKit / CGPDFDocument 并重算尺寸
    private func reloadFromWork(keepPageIDs: Bool) {
        let w = workURL
        guard let cg = CGPDFDocument(w as CFURL), let kit = PDFDocument(url: w) else {
            errorMessage = "无法打开文档"
            return
        }
        cgDoc = cg
        kitDoc = kit
        var sizes: [CGSize] = []
        for i in 0..<cg.numberOfPages {
            guard let p = cg.page(at: i + 1) else { continue }
            sizes.append(PageBox.rotationAndSize(of: p).size)
        }
        pageSizes = sizes
        if !keepPageIDs || pageIDs.count != sizes.count {
            pageIDs = (0..<sizes.count).map { _ in UUID() }
        }
        // 文档内容变了：底图全部作废
        docGeneration &+= 1
        baseCache.removeAll()
        baseOrder.removeAll()
        baseInFlight.removeAll()
        baseBytes = 0
        replan()
    }

    // MARK: - 变更（统一进撤销栈）

    private func mutate(_ block: () -> Void) {
        pushUndo(snapshot)
        block()
        replan()
    }

    private func pushUndo(_ snap: SessionSnapshot) {
        undoStack.append(snap)
        // 带文档数据的快照很大，单独限深（8 步）；纯印章快照按设置
        let stampLimit = UserDefaults.standard.object(forKey: "undoLimit") as? Int ?? 20
        let limit = snap.docData == nil ? max(1, stampLimit) : 8
        while undoStack.count > limit { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    private func replan() {
        var seals: [UUID: SealAsset] = [:]
        for s in library.seals { seals[s.id] = s }
        plan = StampPlanner.plan(pageSizes: pageSizes, qifeng: qifeng, body: body, seals: seals)

        var byPage: [Int: [StampPlacement]] = [:]
        for p in plan.placements { byPage[p.pageIndex, default: []].append(p) }
        placementsByPage = byPage

        var imgs: [Int: CGImage] = [:]
        for (id, k) in plan.sealKeys {
            if let img = library.image(for: id) { imgs[k] = img }
        }
        sealImages = imgs

        version &+= 1
        item.isDirty = isDirty
    }

    // MARK: - 查询

    func sealAsset(for id: UUID) -> SealAsset? { library.seal(id: id) }

    /// 章库变化（新增/改尺寸/删除）后重算
    func refreshForSealLibraryChange() { replan() }

    func undo() {
        guard let last = undoStack.popLast() else { return }
        redoStack.append(fullSnapshot())
        restore(last)
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(fullSnapshot())
        restore(next)
    }

    /// 撤销所有：一次性回到上次保存 / 打开时的状态（印章、批注、页面操作全部回退）。
    /// 当前状态压进重做栈 —— 点一次「重做」就能整体恢复，与现有撤销/重做逻辑完全兼容；
    /// 撤销栈清空，所以「撤销」按钮随即变灰。
    func undoAll() {
        guard !undoStack.isEmpty else { return }
        let target = SessionSnapshot(qifeng: savedSnapshot.qifeng,
                                     body: savedSnapshot.body,
                                     annotations: savedSnapshot.annotations,
                                     docData: try? Data(contentsOf: pristineURL),
                                     pageIDs: savedSnapshot.pageIDs)
        redoStack.append(fullSnapshot())
        undoStack.removeAll()
        restore(target)
        item.isDirty = isDirty
        version &+= 1
    }

    /// 把当前工作副本存成「保存点原件」
    private func snapshotPristine() {
        let dst = pristineURL
        try? FileManager.default.removeItem(at: dst)
        try? FileManager.default.copyItem(at: workURL, to: dst)
    }

    /// 含文档数据的当前快照（页面操作后用于撤销栈）
    private func fullSnapshot() -> SessionSnapshot {
        SessionSnapshot(qifeng: qifeng, body: body, annotations: annotations,
                        docData: try? Data(contentsOf: workURL), pageIDs: pageIDs)
    }

    private func restore(_ snap: SessionSnapshot) {
        qifeng = snap.qifeng
        body = snap.body
        annotations = snap.annotations
        selectedBodyID = nil
        selectedAnnotationID = nil
        if let data = snap.docData {
            try? data.write(to: workURL, options: .atomic)
            pageIDs = snap.pageIDs
            reloadFromWork(keepPageIDs: true)
        } else {
            pageIDs = snap.pageIDs
            replan()
        }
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
    private var liveBase: SessionSnapshot?

    func beginLive() {
        if liveBase == nil { liveBase = snapshot }
    }

    func endLive() {
        guard let base = liveBase else { return }
        liveBase = nil
        guard base != snapshot else { return }
        pushUndo(base)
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

    // MARK: - 批注（编辑分区）

    func annotations(forPage index: Int) -> [AnnotationItem] {
        annotations.filter { $0.pageIndex == index }
    }

    var selectedAnnotation: AnnotationItem? {
        guard let id = selectedAnnotationID else { return nil }
        return annotations.first { $0.id == id }
    }

    /// 批注统一变更入口：删除 removed 里的、按 id 覆盖或追加 upserted。
    /// record = false 用于连续手势（配合 beginLive / endLive 落一条撤销记录）。
    func applyAnnotationEdit(removed: Set<UUID>, upserted: [AnnotationItem], record: Bool) {
        if removed.isEmpty && upserted.isEmpty { return }
        if record { pushUndo(snapshot) }
        var list = annotations
        if !removed.isEmpty { list.removeAll { removed.contains($0.id) } }
        for item in upserted {
            if let i = list.firstIndex(where: { $0.id == item.id }) {
                list[i] = item
            } else {
                list.append(item)
            }
        }
        annotations = list
        version &+= 1
        item.isDirty = isDirty
    }

    /// 连续改属性（滑杆等）：先 beginLive()，过程 record: false，结束 endLive()
    func updateAnnotationLive(_ a: AnnotationItem) {
        applyAnnotationEdit(removed: [], upserted: [a], record: false)
    }

    /// 文本批注：新建或改字
    func setAnnotationText(id: UUID?, pageIndex: Int, at point: CGPoint,
                           text: String, settings: EditSettings) {
        let trimmed = text
        guard !trimmed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if let id, var existing = annotations.first(where: { $0.id == id }) {
            existing.text = trimmed
            applyAnnotationEdit(removed: [], upserted: [existing], record: true)
            selectedAnnotationID = id
            return
        }
        var a = AnnotationItem(kind: .text, pageIndex: pageIndex,
                               points: [point],
                               text: trimmed,
                               stroke: settings.textColor,
                               fill: settings.textBg,
                               fontSize: settings.textSize,
                               bold: settings.textBold,
                               italic: settings.textItalic,
                               rotation: settings.textRotation)
        a.points = [point]
        applyAnnotationEdit(removed: [], upserted: [a], record: true)
        selectedAnnotationID = a.id
    }

    /// 划选文字：返回逐行矩形（页面显示空间 pt，原点左上、y 向下）。
    /// 页面没有文字层（扫描件）时返回 nil，调用方降级为框选 / 拉线。
    func textLineRects(pageIndex: Int, displayRect r: CGRect) -> [CGRect]? {
        guard let kit = kitDoc, let page = kit.page(at: pageIndex),
              let cg = cgDoc?.page(at: pageIndex + 1) else { return nil }
        let (angle, size, mb) = PageBox.rotationAndSize(of: cg)
        let t = PageBox.displayTransform(angle: angle, mediaBox: mb)
        let inv = t.inverted()
        func toUser(_ p: CGPoint) -> CGPoint {
            CGPoint(x: p.x, y: size.height - p.y).applying(inv)
        }
        let a = toUser(CGPoint(x: r.minX, y: r.minY))
        let b = toUser(CGPoint(x: r.maxX, y: r.maxY))
        let userRect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y),
                              width: abs(a.x - b.x), height: abs(a.y - b.y))
        guard userRect.width > 0.5, userRect.height > 0.5,
              let sel = page.selection(for: userRect) else { return nil }
        var out: [CGRect] = []
        for line in sel.selectionsByLine() {
            let lb = line.bounds(for: page)
            guard lb.width > 0.5, lb.height > 0.5 else { continue }
            let p1 = CGPoint(x: lb.minX, y: lb.minY).applying(t)
            let p2 = CGPoint(x: lb.maxX, y: lb.maxY).applying(t)
            out.append(CGRect(x: min(p1.x, p2.x),
                              y: size.height - max(p1.y, p2.y),
                              width: abs(p2.x - p1.x),
                              height: abs(p2.y - p1.y)))
        }
        return out.isEmpty ? nil : out
    }

    // MARK: - 水印
    func setWatermark(_ cfg: WatermarkConfig, enabled: Bool) {
        watermark = cfg
        watermarkEnabled = enabled
        // 水印改由预览叠加层实时绘制，不再重渲底图
        version &+= 1
    }

    // MARK: - 页面操作

    /// 页面结构变更统一入口：落撤销点 → 改 kitDoc → 写回工作副本 → 重载 → 修正印章索引
    private func mutatePages(_ block: (PDFDocument) -> Void) {
        guard let kit = kitDoc else { return }
        let before = fullSnapshot()
        let oldIDs = pageIDs
        isBusy = true
        defer { isBusy = false }
        block(kit)
        guard kit.write(to: workURL) else {
            errorMessage = "写入工作副本失败"
            return
        }
        pushUndo(before)
        let newCount = kit.pageCount
        // 页面 ID 跟随：block 负责同步 pageIDs（删除/重排/插入时调用方调整）
        if pageIDs.count != newCount {
            pageIDs = (0..<newCount).map { i in i < pageIDs.count ? pageIDs[i] : UUID() }
        }
        remapStamps(oldIDs: oldIDs, newIDs: pageIDs)
        reloadFromWork(keepPageIDs: true)
    }

    /// 印章页码跟随页面：页面被删则移除实例，范围收缩到仍存在的页
    private func remapStamps(oldIDs: [UUID], newIDs: [UUID]) {
        var map: [Int: Int] = [:]
        for (i, id) in oldIDs.enumerated() {
            if let j = newIDs.firstIndex(of: id) { map[i] = j }
        }
        qifeng = qifeng.compactMap { inst in
            var inst = inst
            let lo = min(inst.firstPage, inst.lastPage)
            let hi = max(inst.firstPage, inst.lastPage)
            guard lo < oldIDs.count else { return nil }
            let surviving = (lo...min(hi, oldIDs.count - 1)).compactMap { map[$0] }
            guard let f = surviving.min(), let l = surviving.max() else { return nil }
            inst.firstPage = f
            inst.lastPage = l
            return inst
        }
        body = body.compactMap { st in
            guard st.pageIndex < oldIDs.count, let j = map[st.pageIndex] else { return nil }
            var st = st
            st.pageIndex = j
            return st
        }
        if let sel = selectedBodyID, !body.contains(where: { $0.id == sel }) {
            selectedBodyID = nil
        }
        // 批注跟随页面：所在页被删则丢弃
        annotations = annotations.compactMap { a in
            guard a.pageIndex < oldIDs.count, let j = map[a.pageIndex] else { return nil }
            var a = a
            a.pageIndex = j
            return a
        }
        if let sel = selectedAnnotationID, !annotations.contains(where: { $0.id == sel }) {
            selectedAnnotationID = nil
        }
    }

    /// 旋转所选页（顺时针 90°）
    func rotatePages(_ indices: [Int]) {
        guard !indices.isEmpty else { return }
        let targets = Set(indices.filter { $0 >= 0 && $0 < pageCount })
        let oldSizes = pageSizes
        mutatePages { kit in
            for i in targets.sorted() where i >= 0 && i < kit.pageCount {
                guard let page = kit.page(at: i) else { continue }
                page.rotation = (page.rotation + 90) % 360
            }
        }
        // 批注是叠加层（不在 PDF 里），页面顺时针转 90° 后要跟着内容一起转：
        // 显示空间（y 向下）里 (x, y) → (旧页高 - y, x)
        guard !annotations.isEmpty, !targets.isEmpty else { return }
        annotations = annotations.map { a in
            guard targets.contains(a.pageIndex),
                  oldSizes.indices.contains(a.pageIndex) else { return a }
            let oldH = oldSizes[a.pageIndex].height
            func map(_ p: CGPoint) -> CGPoint { CGPoint(x: oldH - p.y, y: p.x) }
            var a = a
            a.points = a.points.map(map)
            a.rects = a.rects.map { r in
                let p1 = map(CGPoint(x: r.minX, y: r.minY))
                let p2 = map(CGPoint(x: r.maxX, y: r.maxY))
                return CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y),
                              width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
            }
            if a.kind == .text {
                a.rotation = (a.rotation + 90).truncatingRemainder(dividingBy: 360)
            }
            return a
        }
        version &+= 1
        item.isDirty = isDirty
    }

    /// 删除所选页（至少保留一页）
    func deletePages(_ indices: [Int]) {
        let set = Set(indices.filter { $0 >= 0 && $0 < pageCount })
        guard !set.isEmpty, set.count < pageCount else {
            if set.count >= pageCount { errorMessage = "至少保留一页" }
            return
        }
        mutatePages { kit in
            for i in set.sorted(by: >) {
                kit.removePage(at: i)
                pageIDs.remove(at: i)
            }
        }
    }

    /// 拖拽重排
    func movePages(from source: IndexSet, to destination: Int) {
        mutatePages { kit in
            var moving: [(PDFPage, UUID)] = []
            for i in source.sorted(by: >) where i >= 0 && i < kit.pageCount {
                if let p = kit.page(at: i) { moving.append((p, pageIDs[i])) }
                kit.removePage(at: i)
            }
            let removedBefore = source.filter { $0 < destination }.count
            let target = max(0, min(destination - removedBefore, kit.pageCount))
            for (offset, item) in moving.enumerated() {
                kit.insert(item.0, at: target + offset)
            }
            // 同步 ID 顺序
            var ids = pageIDs
            let moved = source.sorted().map { ids[$0] }
            for i in source.sorted(by: >) { ids.remove(at: i) }
            ids.insert(contentsOf: moved, at: target)
            pageIDs = ids
        }
    }

    /// 倒序
    func reversePages() {
        mutatePages { kit in
            var pages: [(PDFPage, UUID)] = []
            for i in 0..<kit.pageCount {
                if let p = kit.page(at: i) { pages.append((p, pageIDs[i])) }
            }
            for i in stride(from: kit.pageCount - 1, through: 0, by: -1) { kit.removePage(at: i) }
            for (p, _) in pages.reversed() { kit.insert(p, at: kit.pageCount) }
            pageIDs = pageIDs.reversed()
        }
    }

    /// 在指定位置插入空白页（尺寸跟随相邻页）
    func insertBlankPage(at index: Int) {
        let refSize = pageSizes.indices.contains(max(0, min(index, pageCount - 1)))
            ? pageSizes[max(0, min(index, pageCount - 1))] : CGSize(width: 595, height: 842)
        guard let blank = Self.makeBlankPage(size: refSize) else {
            errorMessage = "创建空白页失败"
            return
        }
        mutatePages { kit in
            let at = max(0, min(index, kit.pageCount))
            kit.insert(blank, at: at)
            pageIDs.insert(UUID(), at: at)
        }
    }

    /// 从文件插入 PDF。sourcePages 为 0-based 源页下标（nil = 全部页）。返回实际插入页数。
    @discardableResult
    func insertPDF(from url: URL, sourcePages: [Int]? = nil, at index: Int) -> Int {
        guard url.startAccessingSecurityScopedResource() else {
            errorMessage = "无法读取所选文件"
            return 0
        }
        defer { url.stopAccessingSecurityScopedResource() }
        guard let src = PDFDocument(url: url), src.pageCount > 0 else {
            errorMessage = "无法打开要插入的 PDF"
            return 0
        }
        let order = (sourcePages ?? Array(0..<src.pageCount))
            .filter { $0 >= 0 && $0 < src.pageCount }
        guard !order.isEmpty else {
            errorMessage = "页面范围无效（1 – \(src.pageCount)）"
            return 0
        }
        var inserted = 0
        mutatePages { kit in
            let at = max(0, min(index, kit.pageCount))
            for i in order {
                guard let p = src.page(at: i)?.copy() as? PDFPage else { continue }
                kit.insert(p, at: at + inserted)
                pageIDs.insert(UUID(), at: at + inserted)
                inserted += 1
            }
        }
        return errorMessage == nil ? inserted : 0
    }

    // MARK: - 交叉插入（正反扫描件拼合场景）

    enum InterleaveMode {
        case oddPositions    // 新页占据结果的奇数位：新1 原1 新2 原2 …
        case evenPositions   // 新页占据结果的偶数位：原1 新1 原2 新2 …
    }

    /// 交叉插入：把来源 PDF 的页按模式交错插入当前文档。
    /// sourceReversed / targetReversed 控制各自取页顺序（正反扫描拼合）。
    /// 原页保留自己的页面 ID（印章、正文章、批注随之跟随），新页拿新 ID。返回插入页数。
    @discardableResult
    func interleaveInsert(from url: URL, sourceReversed: Bool, targetReversed: Bool,
                          mode: InterleaveMode) -> Int {
        guard url.startAccessingSecurityScopedResource() else {
            errorMessage = "无法读取所选文件"
            return 0
        }
        defer { url.stopAccessingSecurityScopedResource() }
        guard let src = PDFDocument(url: url), src.pageCount > 0 else {
            errorMessage = "无法打开要插入的 PDF"
            return 0
        }
        var inserted = 0
        mutatePages { kit in
            let total = kit.pageCount
            guard total > 0, pageIDs.count == total else { return }
            var targetOrder = Array(0..<total)
            if targetReversed { targetOrder.reverse() }
            var sourceOrder = Array(0..<src.pageCount)
            if sourceReversed { sourceOrder.reverse() }

            var finalPages: [(PDFPage, UUID)] = []
            var si = 0
            func takeNew() -> (PDFPage, UUID)? {
                guard si < sourceOrder.count,
                      let sp = src.page(at: sourceOrder[si])?.copy() as? PDFPage else { return nil }
                si += 1
                return (sp, UUID())
            }
            for ti in targetOrder {
                if mode == .oddPositions, let n = takeNew() { finalPages.append(n) }
                if let tp = kit.page(at: ti)?.copy() as? PDFPage {
                    finalPages.append((tp, pageIDs[ti]))
                }
                if mode == .evenPositions, let n = takeNew() { finalPages.append(n) }
            }
            while si < sourceOrder.count {   // 原文件页用完后，剩余来源页顺次追加末尾
                guard let n = takeNew() else { break }
                finalPages.append(n)
            }
            guard finalPages.count > total else { return }

            while kit.pageCount > 0 { kit.removePage(at: 0) }
            for (p, _) in finalPages { kit.insert(p, at: kit.pageCount) }
            pageIDs = finalPages.map { $0.1 }
            inserted = finalPages.count - total
        }
        return errorMessage == nil ? inserted : 0
    }

    /// 提取所选页为新 PDF，存到 Documents 并返回 URL
    func extractPages(_ indices: [Int]) -> URL? {
        guard let kit = kitDoc else { return nil }
        let valid = indices.filter { $0 >= 0 && $0 < kit.pageCount }.sorted()
        guard !valid.isEmpty else { return nil }
        let out = PDFDocument()
        for (n, i) in valid.enumerated() {
            guard let p = kit.page(at: i)?.copy() as? PDFPage else { continue }
            out.insert(p, at: n)
        }
        let name = item.displayName + "-提取\(valid.count)页.pdf"
        let url = Self.uniqueURL(named: name)
        guard out.write(to: url) else {
            errorMessage = "提取失败"
            return nil
        }
        return url
    }

    /// 以所选页为分界点把文档拆成多个文件，返回生成的 URL 列表
    func splitAt(_ indices: [Int]) -> [URL] {
        guard let kit = kitDoc else { return [] }
        let cuts = Set(indices.filter { $0 > 0 && $0 < kit.pageCount }).sorted()
        guard !cuts.isEmpty else {
            errorMessage = "请选择要拆分的位置（不能是首页）"
            return []
        }
        var bounds = [0] + cuts + [kit.pageCount]
        var urls: [URL] = []
        for k in 0..<(bounds.count - 1) {
            let range = bounds[k]..<bounds[k + 1]
            let out = PDFDocument()
            for (n, i) in range.enumerated() {
                guard let p = kit.page(at: i)?.copy() as? PDFPage else { continue }
                out.insert(p, at: n)
            }
            let url = Self.uniqueURL(named: "\(item.displayName)-第\(k + 1)部分.pdf")
            guard out.write(to: url) else { continue }
            urls.append(url)
        }
        return urls
    }

    /// 度量：把指定页画幅改为新尺寸（pt），内容等比放缩后按九宫格锚点摆放（放大补白边 / 缩小留白）。
    /// ax / ay ∈ 0...2：水平 左/中/右，垂直 上/中/下（以显示坐标为准）。页序与页面 ID 不变。
    func resizePages(_ indices: [Int], widthPt: CGFloat, heightPt: CGFloat, ax: Int, ay: Int) {
        guard let kit = kitDoc else { return }
        let targets = indices.filter { $0 >= 0 && $0 < kit.pageCount }.sorted()
        guard !targets.isEmpty, widthPt > 5, heightPt > 5 else {
            errorMessage = "请输入有效的宽高（mm，需大于 10）"
            return
        }
        let before = fullSnapshot()
        isBusy = true
        defer { isBusy = false }

        // 每页的内容变换（缩放 + 平移），用于让批注跟随内容
        var transforms: [Int: (scale: CGFloat, dx: CGFloat, dy: CGFloat, oldH: CGFloat)] = [:]

        let tmp = workURL.deletingLastPathComponent()
            .appendingPathComponent(".resize-\(UUID().uuidString).pdf")
        guard let consumer = CGDataConsumer(url: tmp as CFURL) else {
            errorMessage = "创建画幅文档失败"
            return
        }
        var mbBox = CGRect(x: 0, y: 0, width: widthPt, height: heightPt)
        guard let ctx = CGContext(consumer: consumer, mediaBox: &mbBox, nil) else {
            errorMessage = "创建画幅文档失败"
            return
        }
        for i in targets {
            guard let p = kit.page(at: i) else { continue }
            let os = PageBox.displayedSize(p)
            guard os.width > 1, os.height > 1 else { continue }
            // 等比放缩适配新画幅（不裁切，信息不丢失）；锚点只决定留白方向
            let scale = min(widthPt / os.width, heightPt / os.height)
            let sw = os.width * scale, sh = os.height * scale
            let dx: CGFloat
            switch ax { case 0: dx = 0; case 2: dx = widthPt - sw; default: dx = (widthPt - sw) / 2 }
            let dy: CGFloat
            switch ay { case 0: dy = heightPt - sh; case 2: dy = 0; default: dy = (heightPt - sh) / 2 }
            transforms[i] = (scale, dx, dy, os.height)
            var box = CGRect(x: 0, y: 0, width: widthPt, height: heightPt)
            ctx.beginPage(mediaBox: &box)
            ctx.saveGState()
            ctx.translateBy(x: dx, y: dy)
            ctx.scaleBy(x: scale, y: scale)
            // PDFPage.draw 自动处理 /Rotate，绘制后内容占据 (0,0)-(显示宽, 显示高)
            p.draw(with: .mediaBox, to: ctx)
            ctx.restoreGState()
            ctx.endPage()
        }
        ctx.closePDF()

        guard let nd = PDFDocument(url: tmp) else {
            try? FileManager.default.removeItem(at: tmp)
            errorMessage = "画幅调整失败"
            return
        }
        var ok = true
        for (k, i) in targets.enumerated() {
            guard let np = nd.page(at: k) else { ok = false; continue }
            kit.removePage(at: i)
            kit.insert(np, at: i)
        }
        try? FileManager.default.removeItem(at: tmp)
        guard ok, kit.write(to: workURL) else {
            errorMessage = "写入工作副本失败"
            return
        }
        pushUndo(before)
        reloadFromWork(keepPageIDs: true)

        // 批注是叠加层：按同一套「缩放 + 平移」把它们搬到新画幅上
        // （PDF 空间 y 向上 → 显示空间 y 向下：y' = 新页高 - (dy + (旧页高 - y) * scale)）
        if !annotations.isEmpty, !transforms.isEmpty {
            annotations = annotations.map { a in
                guard let t = transforms[a.pageIndex] else { return a }
                func map(_ p: CGPoint) -> CGPoint {
                    CGPoint(x: t.dx + p.x * t.scale,
                            y: heightPt - (t.dy + (t.oldH - p.y) * t.scale))
                }
                var a = a
                a.points = a.points.map(map)
                a.rects = a.rects.map { r in
                    let p1 = map(CGPoint(x: r.minX, y: r.minY))
                    let p2 = map(CGPoint(x: r.maxX, y: r.maxY))
                    return CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y),
                                  width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
                }
                a.lineWidth = a.lineWidth * Double(t.scale)
                a.fontSize = a.fontSize * Double(t.scale)
                return a
            }
            version &+= 1
            item.isDirty = isDirty
        }
    }

    /// 转黑白（灰度）。iOS 无 QuartzFilters，改用灰度位图重写，文字将不可选
    func convertToGrayscale() {
        guard let cg = cgDoc else { return }
        let before = fullSnapshot()
        isBusy = true
        defer { isBusy = false }
        let tmp = workURL.deletingLastPathComponent()
            .appendingPathComponent(".gray-\(UUID().uuidString).pdf")
        guard let consumer = CGDataConsumer(url: tmp as CFURL) else {
            errorMessage = "创建灰度文档失败"
            return
        }
        var mediaBox = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            errorMessage = "创建灰度文档失败"
            return
        }
        for i in 1...max(1, cg.numberOfPages) {
            guard let page = cg.page(at: i) else { continue }
            let info = PageBox.rotationAndSize(of: page)
            var box = CGRect(origin: .zero, size: info.size)
            ctx.beginPage(mediaBox: &box)
            // 先画到灰度位图，再整页贴回，保留原页面几何
            if let gray = Self.grayBitmap(of: page, angle: info.angle,
                                          mediaBox: info.mediaBox, size: info.size) {
                ctx.draw(gray, in: box)
            }
            ctx.endPage()
        }
        ctx.closePDF()
        do {
            _ = try FileManager.default.replaceItemAt(workURL, withItemAt: tmp)
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            errorMessage = "替换工作副本失败：\(error.localizedDescription)"
            return
        }
        pushUndo(before)
        reloadFromWork(keepPageIDs: true)
    }

    /// 单页灰度位图（2x）
    private static func grayBitmap(of page: CGPDFPage, angle: Int, mediaBox: CGRect,
                                   size: CGSize) -> CGImage? {
        let scale: CGFloat = 2
        let w = Int(size.width * scale), h = Int(size.height * scale)
        guard w > 0, h > 0,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale, y: scale)
        ctx.saveGState()
        PageBox.applyDisplayTransform(angle: angle, mediaBox: mediaBox, in: ctx)
        ctx.drawPDFPage(page)
        ctx.restoreGState()
        return ctx.makeImage()
    }

    /// 生成空白页（借助临时单页 PDF）
    private static func makeBlankPage(size: CGSize) -> PDFPage? {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("blank-\(UUID().uuidString).pdf")
        guard let consumer = CGDataConsumer(url: tmp as CFURL) else { return nil }
        var box = CGRect(origin: .zero, size: size)
        guard let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        ctx.beginPage(mediaBox: &box)
        ctx.endPage()
        ctx.closePDF()
        defer { try? FileManager.default.removeItem(at: tmp) }
        return PDFDocument(url: tmp)?.page(at: 0)
    }

    private static func uniqueURL(named name: String) -> URL {
        let dir = DocumentStore.documentsDir
        var url = dir.appendingPathComponent(name)
        var n = 2
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent("\(base)-\(n).\(ext)")
            n += 1
        }
        return url
    }

    // MARK: - 渲染

    /// 并发闸门：限制同时渲染的页数，避免快速滚动/操作时把内存和 CPU 打满
    private static let gate = RenderGate(maxConcurrent: 3)

    /// 页面底图（**不含章与水印**）。按「页码 + 像素宽 + 文档代数」缓存并去重。
    /// 章与水印由预览叠加层实时绘制，所以拖滑杆/挪章不会触发任何重渲染。
    func basePage(index: Int, width: CGFloat) async -> UIImage? {
        await baseImage(index: index, scale: max(2, UIScreen.main.scale))
    }

    /// 页面缩略图（不含章），与底图共用缓存
    func thumbnail(index: Int, width: CGFloat) async -> UIImage? {
        guard index >= 0, index < pageSizes.count else { return nil }
        return await baseImage(index: index, scale: width / max(pageSizes[index].width, 1))
    }

    private func baseImage(index: Int, scale: CGFloat) async -> UIImage? {
        guard let cgDoc, index >= 0, index < pageSizes.count else { return nil }
        let key = BaseKey(index: index,
                          pixelWidth: Int((pageSizes[index].width * scale).rounded()),
                          generation: docGeneration)
        if let cached = baseCache[key] { return cached }
        if let running = baseInFlight[key] { return await running.value }

        let input = PageRenderer.Input(cgDoc: cgDoc, kitDoc: kitDoc, pageIndex: index,
                                       scale: scale, placements: [], seals: [:], watermark: nil)
        let gate = Self.gate
        let task = Task<UIImage?, Never>.detached(priority: .userInitiated) {
            await gate.acquire()
            var out: UIImage?
            if !Task.isCancelled { out = PageRenderer.render(input) }
            await gate.release()
            return out
        }
        baseInFlight[key] = task
        let img = await task.value
        baseInFlight[key] = nil
        if let img { storeBase(img, for: key) }
        return img
    }

    /// 按内存预算淘汰最旧的底图（预览页位图每张约 18 MB，不能按张数放开）
    private func storeBase(_ img: UIImage, for key: BaseKey) {
        let bytes = Self.byteCount(of: img)
        if baseCache[key] == nil { baseOrder.append(key) }
        baseCache[key] = img
        baseBytes += bytes
        while baseBytes > Self.baseCacheBudget, let old = baseOrder.first {
            baseOrder.removeFirst()
            if let dropped = baseCache.removeValue(forKey: old) {
                baseBytes -= Self.byteCount(of: dropped)
            }
        }
    }

    private static let baseCacheBudget = 160 << 20   // 160 MB
    private var baseBytes = 0

    private static func byteCount(of img: UIImage) -> Int {
        guard let cg = img.cgImage else { return 0 }
        return cg.width * cg.height * 4
    }

    /// 预览叠加层：某页的贴片
    func placements(forPage index: Int) -> [StampPlacement] { placementsByPage[index] ?? [] }

    /// 预览叠加层：某个 sealKey 对应的章图
    func sealImage(forKey key: Int) -> CGImage? { sealImages[key] }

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
        let input = workURL
        let placements = plan.placements
        let seals = try makeSealImages()
        let wm = watermarkEnabled ? watermark : nil
        let anns = annotations
        isExporting = true
        exportProgress = 0.1
        defer { isExporting = false; exportProgress = 0 }
        let job = ExportJob(input: input, output: url, placements: placements,
                            seals: seals, watermark: wm, annotations: anns)
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            renderQueue.async {
                do {
                    try PDFExporter.export(input: job.input, output: job.output,
                                           placements: job.placements, seals: job.seals,
                                           watermark: job.watermark, watermarkPages: nil,
                                           annotations: job.annotations)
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
        // 已落盘：工作副本与源文件一致，标记为干净
        savedSnapshot = SessionSnapshot(qifeng: qifeng, body: body, annotations: annotations,
                                        docData: nil, pageIDs: pageIDs)
        snapshotPristine()
        item.isDirty = false
        version &+= 1
    }

    /// 打印用 PDF 数据（带章与水印）
    func printingData() async -> Data? {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("print-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: tmp) }
        do {
            try await export(to: tmp)
            return try Data(contentsOf: tmp)
        } catch {
            errorMessage = "生成打印数据失败：\(error.localizedDescription)"
            return nil
        }
    }

    /// 指定页导出 PNG（带章、水印与批注）
    func exportPagePNG(index: Int, width: CGFloat = 1600) async -> Data? {
        guard let cgDoc, index >= 0, index < pageSizes.count else { return nil }
        let scale = width / max(pageSizes[index].width, 1)
        let placements = plan.placements.filter { $0.pageIndex == index }
        guard let seals = try? makeSealImages() else { return nil }
        let input = PageRenderer.Input(cgDoc: cgDoc, kitDoc: kitDoc, pageIndex: index,
                                       scale: scale, placements: placements,
                                       seals: seals, watermark: watermarkEnabled ? watermark : nil,
                                       annotations: annotations.filter { $0.pageIndex == index })
        return await withCheckedContinuation { cont in
            renderQueue.async { cont.resume(returning: PageRenderer.pngData(input)) }
        }
    }

    /// 导出「图片型 PDF」：逐页栅格化为位图后重新封装成 PDF。
    /// 结果与预览所见完全一致（含章、水印、批注），但页面文字不可选、不可复制。
    /// 逐页流式写入，同一时刻内存里只有一页位图。
    func exportImagePDF(to url: URL, pixelWidth: CGFloat = 1600) async throws {
        let count = pageSizes.count
        guard count > 0, let cgDoc else {
            throw NSError(domain: "mPDF", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: "文档没有可导出的页面"])
        }
        let seals = try makeSealImages()
        isExporting = true
        exportProgress = 0.05
        defer { isExporting = false; exportProgress = 0 }

        guard let consumer = CGDataConsumer(url: url as CFURL) else {
            throw NSError(domain: "mPDF", code: 4,
                          userInfo: [NSLocalizedDescriptionKey: "无法创建 PDF 文件"])
        }
        var firstBox = CGRect(origin: .zero, size: pageSizes[0])
        guard let ctx = CGContext(consumer: consumer, mediaBox: &firstBox, nil) else {
            throw NSError(domain: "mPDF", code: 5,
                          userInfo: [NSLocalizedDescriptionKey: "无法创建 PDF 画布"])
        }

        for i in 0..<count {
            try Task.checkCancellation()
            let scale = pixelWidth / max(pageSizes[i].width, 1)
            let input = PageRenderer.Input(cgDoc: cgDoc, kitDoc: kitDoc, pageIndex: i,
                                           scale: scale,
                                           placements: plan.placements.filter { $0.pageIndex == i },
                                           seals: seals,
                                           watermark: watermarkEnabled ? watermark : nil,
                                           annotations: annotations.filter { $0.pageIndex == i })
            let cg: CGImage? = await withCheckedContinuation { cont in
                renderQueue.async { cont.resume(returning: PageRenderer.render(input)?.cgImage) }
            }
            guard let cg else {
                ctx.closePDF()
                try? FileManager.default.removeItem(at: url)
                throw NSError(domain: "mPDF", code: 6,
                              userInfo: [NSLocalizedDescriptionKey: "第 \(i + 1) 页栅格化失败"])
            }
            var box = CGRect(origin: .zero, size: pageSizes[i])
            ctx.beginPage(mediaBox: &box)
            ctx.draw(cg, in: box)
            ctx.endPage()
            exportProgress = 0.05 + 0.9 * Double(i + 1) / Double(count)
        }
        ctx.closePDF()
        exportProgress = 1
    }
}

/// 导出任务：跨队列传递的只读快照
private struct ExportJob: @unchecked Sendable {
    let input: URL
    let output: URL
    let placements: [StampPlacement]
    let seals: [Int: CGImage]
    let watermark: WatermarkConfig?
    let annotations: [AnnotationItem]
}

/// 渲染并发闸门：限制同时进行的页面渲染数，超出的排队等待（不堆积内存）
actor RenderGate {
    private var permits: Int
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(maxConcurrent: Int) { permits = max(1, maxConcurrent) }

    func acquire() async {
        if permits > 0 { permits -= 1; return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        if let next = waiters.first {
            waiters.removeFirst()
            next.resume()
        } else {
            permits += 1
        }
    }
}
