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
        VStack(spacing: 0) {
            if mode == .pages {
                PageManagerView(session: session)
            } else {
                PageCanvasView(session: session,
                               mode: mode,
                               placingSealID: mode == .stamp ? placingSealID : nil,
                               currentPage: $currentPage)

                if mode == .preview {
                    VStack(spacing: 0) {
                        ThumbnailStrip(session: session, currentPage: $currentPage)
                        Text("\(min(currentPage + 1, max(session.pageCount, 1))) / \(session.pageCount)")
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(Theme.textSub)
                            .padding(.bottom, 6)
                    }
                    .background(Theme.card)
                } else {
                    StampPanelView(session: session, library: library,
                                   placingSealID: $placingSealID,
                                   onDone: { mode = .preview })
                        .frame(maxHeight: 372)
                }
            }
        }
        .themedBackground()
        .navigationTitle(session.item.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("", selection: $mode) {
                    ForEach(WorkspaceMode.allCases, id: \.self) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 210)
            }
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
}
