import SwiftUI

struct WorkspaceView: View {
    @StateObject private var session: DocumentSession
    @ObservedObject var library: SealLibrary
    @EnvironmentObject private var store: DocumentStore

    @StateObject private var editSettings = EditSettings()
    @State private var mode: WorkspaceMode
    @State private var currentPage = 0
    @State private var placingSealID: UUID?
    @State private var showExport = false
    /// 页面管理的选择集：导出界面据此「导出选中页为图片」
    @State private var pageSelection: Set<Int> = []
    /// 底部功能区实际高度：页面画布据此在末尾留白，最后一页的底部能滚到功能区上方
    @State private var panelHeight: CGFloat = 0
    /// 文本工具待输入的内容
    @State private var showTextInput = false
    @State private var textDraft = ""
    @State private var pendingText: (page: Int, point: CGPoint, existing: UUID?)?

    /// 调试入口可指定初始分段（--open-pages 直接进页面管理）
    @MainActor
    init(item: DocumentItem, library: SealLibrary, initialMode: WorkspaceMode = .preview) {
        _session = StateObject(wrappedValue: DocumentSession(item: item, library: library))
        self.library = library
        _mode = State(initialValue: initialMode)
    }

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                modeBar

                if mode == .pages {
                    PageManagerView(session: session, selection: $pageSelection) { i in
                        currentPage = i
                        mode = .preview
                    }
                } else {
                    PageCanvasView(session: session,
                                   mode: mode,
                                   placingSealID: mode == .stamp ? placingSealID : nil,
                                   currentPage: $currentPage,
                                   editSettings: editSettings,
                                   bottomInset: panelHeight,
                                   onRequestText: { page, point, existing in
                                       requestText(page: page, point: point, existing: existing)
                                   })

                    if mode == .preview {
                        previewFooter
                            .background(HeightReader { panelHeight = $0 })
                    } else if mode == .edit {
                        EditPanelView(session: session,
                                      settings: editSettings,
                                      maxPanelHeight: geo.size.height * 0.5,
                                      onEditText: { a in
                                          requestText(page: a.pageIndex,
                                                      point: a.points.first ?? .zero,
                                                      existing: a.id)
                                      },
                                      onDone: { mode = .preview })
                            .background(HeightReader { panelHeight = $0 })
                    } else {
                        // 面板高度随内容自适应，上限为可视区的一半
                        StampPanelView(session: session, library: library,
                                       placingSealID: $placingSealID,
                                       maxPanelHeight: geo.size.height * 0.5,
                                       onDone: { mode = .preview })
                            .background(HeightReader { panelHeight = $0 })
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
        }
        // 底部操作区直接用满屏幕下沿（Home 指示条那一段也归它），间距由 ScreenInset.barBottom 统一控制
        .ignoresSafeArea(.container, edges: .bottom)
        .themedBackground()
        .background(SwipeBackDisabler())
        .navigationTitle(session.item.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { session.undo() } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .disabled(!session.canUndo)

                // 撤销所有：与 macOS 版一致——两个「撤销」箭头叠放，后层灰、前层实色，
                // 前层外缘镂空一圈，形成立体层次
                Button { session.undoAll() } label: {
                    UndoAllIcon(enabled: session.canUndo)
                }
                .disabled(!session.canUndo)
                .accessibilityLabel("撤销所有")

                Button { session.redo() } label: {
                    Image(systemName: "arrow.uturn.forward")
                }
                .disabled(!session.canRedo)

                Button { showExport = true } label: {
                    Image(systemName: "square.and.arrow.up")
                }
            }
        }
        .sheet(isPresented: $showExport) {
            ExportView(session: session, currentPage: currentPage,
                       selectedPages: pageSelection.sorted())
        }
        .alert("输入文字", isPresented: $showTextInput) {
            TextField("文字", text: $textDraft)
            Button("取消", role: .cancel) { pendingText = nil }
            Button("确定") { commitText() }
        }
        .onChange(of: session.pageCount) { _, n in
            if currentPage >= n { currentPage = max(0, n - 1) }
            pageSelection = pageSelection.filter { $0 < n }
        }
        .onAppear {
            store.markOpened(session.item)
            if placingSealID == nil { placingSealID = library.seals.first?.id }
            // 调试：--demo-stamps 自动落一枚骑缝章 + 一枚正文章，用于核对叠加层几何
            if ProcessInfo.processInfo.arguments.contains("--demo-stamps"),
               let seal = library.seals.first, session.qifeng.isEmpty, session.body.isEmpty {
                session.addQifeng(seal: seal)
                session.addBody(seal: seal, pageIndex: 0, anchorX: 0.3, anchorY: 0.78)
            }
            // 调试：--demo-selection 预选前 3 页，--open-export 直接弹出导出界面
            let args = ProcessInfo.processInfo.arguments
            if args.contains("--demo-selection") {
                pageSelection = Set(0..<min(3, session.pageCount))
            }
            if args.contains("--open-export") {
                showExport = true
            }
            // 调试：--demo-annotations 落一批各类批注，用于核对编辑分区渲染
            if ProcessInfo.processInfo.arguments.contains("--demo-annotations"),
               session.annotations.isEmpty, session.pageCount > 0 {
                session.applyAnnotationEdit(removed: [], upserted: [
                    AnnotationItem(kind: .rect, pageIndex: 0,
                                   points: [CGPoint(x: 60, y: 80), CGPoint(x: 300, y: 180)],
                                   stroke: .red, lineWidth: 3),
                    AnnotationItem(kind: .arrow, pageIndex: 0,
                                   points: [CGPoint(x: 80, y: 240), CGPoint(x: 280, y: 320)],
                                   stroke: .blue, lineWidth: 3),
                    AnnotationItem(kind: .text, pageIndex: 0,
                                   points: [CGPoint(x: 70, y: 380)], text: "批注测试",
                                   stroke: .red, fontSize: 20),
                    AnnotationItem(kind: .highlight, pageIndex: 0,
                                   rects: [CGRect(x: 70, y: 440, width: 220, height: 20)],
                                   stroke: .yellow),
                    AnnotationItem(kind: .underline, pageIndex: 0,
                                   rects: [CGRect(x: 70, y: 480, width: 220, height: 20)],
                                   stroke: .red, lineWidth: 2, wavy: true),
                    AnnotationItem(kind: .pen, pageIndex: 0,
                                   points: [CGPoint(x: 70, y: 540), CGPoint(x: 120, y: 560),
                                            CGPoint(x: 180, y: 540), CGPoint(x: 240, y: 565)],
                                   stroke: .green, lineWidth: 3),
                    AnnotationItem(kind: .redact, pageIndex: 0,
                                   points: [CGPoint(x: 320, y: 400), CGPoint(x: 470, y: 450)],
                                   fill: .black)
                ], record: false)
            }
            // 调试：--demo-rotate / --demo-measure 验证批注是否跟随页面内容
            if args.contains("--demo-rotate") {
                session.rotatePages([0])
            }
            if args.contains("--demo-measure") {
                let pt = 72.0 / 25.4
                session.resizePages([0], widthPt: CGFloat(148 * pt), heightPt: CGFloat(210 * pt),
                                    ax: 1, ay: 1)
            }
            // 调试：--demo-export 把带批注的文档导出到 Documents（用于从容器拉回来核对导出结果）
            if args.contains("--demo-export") {
                let url = DocumentStore.documentsDir.appendingPathComponent("导出验证.pdf")
                Task { try? await session.export(to: url) }
            }
            // 横向 A4 + 左上锚点：内容缩到左上，右侧与下方留白（便于核对批注是否跟随）
            if args.contains("--demo-measure-landscape") {
                let pt = 72.0 / 25.4
                session.resizePages([0], widthPt: CGFloat(297 * pt), heightPt: CGFloat(210 * pt),
                                    ax: 0, ay: 0)
            }
        }
        .onChange(of: session.item.isDirty) { _, dirty in
            store.setDirty(dirty, for: session.item.id)
        }
        .onChange(of: library.revision) { _, _ in
            session.refreshForSealLibraryChange()
        }
        .alert("出错了", isPresented: Binding(
            get: { session.errorMessage != nil },
            set: { if !$0 { session.errorMessage = nil } })) {
            Button("好") { session.errorMessage = nil }
        } message: {
            Text(session.errorMessage ?? "")
        }
    }

    /// 文本工具：请求输入（新建或改字）
    private func requestText(page: Int, point: CGPoint, existing: UUID?) {
        pendingText = (page, point, existing)
        if let existing, let a = session.annotations.first(where: { $0.id == existing }) {
            textDraft = a.text
        } else {
            textDraft = ""
        }
        showTextInput = true
    }

    private func commitText() {
        guard let p = pendingText else { return }
        session.setAnnotationText(id: p.existing, pageIndex: p.page, at: p.point,
                                  text: textDraft, settings: editSettings)
        pendingText = nil
        textDraft = ""
    }

    /// 预览模式底栏：缩略图条 + 页码，贴到屏幕下沿（统一间距）
    private var previewFooter: some View {
        VStack(spacing: 0) {
            ThumbnailStrip(session: session, currentPage: $currentPage)
            Text("\(min(currentPage + 1, max(session.pageCount, 1))) / \(session.pageCount)")
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(Theme.textSub)
                .padding(.bottom, ScreenInset.barBottom)
        }
        .bottomBarBackground()
    }

    /// 分段切换条：放在内容区顶部，不再挤占导航栏（原先与右侧三个按钮互相干涉）
    private var modeBar: some View {
        Picker("", selection: $mode) {
            ForEach(WorkspaceMode.allCases, id: \.self) { m in
                Text(m.rawValue).tag(m)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, Theme.pad)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(Theme.card)
        .overlay(Rectangle().fill(Theme.stroke).frame(height: 1), alignment: .bottom)
    }
}

/// 「撤销所有」图标：两个向左的回转箭头叠放。
/// 后层灰色并向左下错开，前层实色并在外缘镂空一圈 → 前后分明的立体层次。
/// 用 Canvas 自绘（工具栏会把 SF Symbol 标签当模板图渲染，混合模式镂空不生效）。
struct UndoAllIcon: View {
    var enabled: Bool

    var body: some View {
        Canvas { ctx, _ in
            let back = Self.arrowPath(in: CGRect(x: 0.8, y: 6.2, width: 12.4, height: 10.6))
            let front = Self.arrowPath(in: CGRect(x: 5.4, y: 2.2, width: 17, height: 14.6))

            // 后层：灰色
            ctx.stroke(back, with: .color(Color.primary.opacity(0.36)),
                       style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))

            // 沿前层外缘镂空，让后层像被压在前层下面
            var knock = ctx
            knock.blendMode = .clear
            knock.stroke(front, with: .color(.black),
                         style: StrokeStyle(lineWidth: 4.4, lineCap: .round, lineJoin: .round))

            // 前层：实色（可用时跟随主题强调色，不可用时与其它按钮同为灰）
            ctx.stroke(front, with: .color(enabled ? Theme.accent : Color.primary.opacity(0.34)),
                       style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 23, height: 20)
    }

    /// 向左的回转箭头（与 SF Symbol `arrow.uturn.backward` 同形）
    static func arrowPath(in r: CGRect) -> Path {
        func p(_ fx: CGFloat, _ fy: CGFloat) -> CGPoint {
            CGPoint(x: r.minX + r.width * fx, y: r.minY + r.height * fy)
        }
        let tip = p(0.0, 0.34)
        var path = Path()
        path.move(to: p(0.26, 0.0))
        path.addLine(to: tip)
        path.addLine(to: p(0.26, 0.68))
        path.move(to: tip)
        path.addLine(to: p(0.62, 0.34))
        path.addCurve(to: p(0.62, 1.0), control1: p(1.08, 0.34), control2: p(1.08, 1.0))
        path.addLine(to: p(0.34, 1.0))
        return path
    }
}
