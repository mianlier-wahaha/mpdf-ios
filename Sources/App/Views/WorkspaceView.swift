import SwiftUI

struct WorkspaceView: View {
    @StateObject private var session: DocumentSession
    @ObservedObject var library: SealLibrary
    @EnvironmentObject private var store: DocumentStore

    @State private var mode: WorkspaceMode = .preview
    @State private var currentPage = 0
    @State private var placingSealID: UUID?
    @State private var showExport = false

    @MainActor
    init(item: DocumentItem, library: SealLibrary) {
        _session = StateObject(wrappedValue: DocumentSession(item: item, library: library))
        self.library = library
    }

    var body: some View {
        VStack(spacing: 0) {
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
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 6)
                }
                .background(.regularMaterial)
            } else {
                StampPanelView(session: session, library: library, placingSealID: $placingSealID)
                    .frame(maxHeight: 330)
            }
        }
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
                .frame(width: 180)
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
