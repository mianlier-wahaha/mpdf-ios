import SwiftUI

struct WorkspaceView: View {
    @StateObject private var session: DocumentSession
    @ObservedObject var library: SealLibrary
    @EnvironmentObject private var store: DocumentStore

    @State private var mode: WorkspaceMode
    @State private var currentPage = 0
    @State private var placingSealID: UUID?
    @State private var showExport = false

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
                    PageManagerView(session: session) { i in
                        currentPage = i
                        mode = .preview
                    }
                } else {
                    PageCanvasView(session: session,
                                   mode: mode,
                                   placingSealID: mode == .stamp ? placingSealID : nil,
                                   currentPage: $currentPage)

                    if mode == .preview {
                        previewFooter
                    } else {
                        // 面板高度随内容自适应，上限为可视区的一半
                        StampPanelView(session: session, library: library,
                                       placingSealID: $placingSealID,
                                       maxPanelHeight: geo.size.height * 0.5,
                                       onDone: { mode = .preview })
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
            ExportView(session: session, currentPage: currentPage)
        }
        .onChange(of: session.pageCount) { _, n in
            if currentPage >= n { currentPage = max(0, n - 1) }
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
