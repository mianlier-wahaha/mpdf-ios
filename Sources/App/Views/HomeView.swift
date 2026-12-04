import SwiftUI
import UniformTypeIdentifiers

struct HomeView: View {
    @EnvironmentObject private var store: DocumentStore
    @EnvironmentObject private var library: SealLibrary

    @State private var importing = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            if store.items.isEmpty {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "doc.badge.plus")
                            .font(.system(size: 34, weight: .light))
                            .foregroundStyle(.secondary)
                        Text("还没有文档")
                            .font(.headline)
                        Text("点右上角「导入」，从文件 App 选一个 PDF。文件会复制进本 App，之后可随时盖章。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button("导入 PDF") { importing = true }
                            .buttonStyle(.borderedProminent)
                            .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                    .listRowBackground(Color.clear)
                }
            } else {
                Section("最近文档") {
                    ForEach(store.items) { item in
                        NavigationLink {
                            WorkspaceView(item: item, library: library)
                        } label: {
                            DocumentRow(item: item)
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                store.remove(item)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("mPDF")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { importing = true } label: {
                    Label("导入", systemImage: "square.and.arrow.down")
                }
            }
        }
        .fileImporter(isPresented: $importing,
                      allowedContentTypes: [.pdf],
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                do {
                    _ = try store.importFile(from: url)
                } catch {
                    errorMessage = error.localizedDescription
                }
            case .failure(let err):
                errorMessage = err.localizedDescription
            }
        }
        .alert("导入失败", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } })) {
            Button("好") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }
}

struct DocumentRow: View {
    let item: DocumentItem

    var body: some View {
        HStack(spacing: 12) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(.secondarySystemBackground))
                    .frame(width: 34, height: 44)
                    .overlay(
                        Image(systemName: "doc.text")
                            .font(.system(size: 15))
                            .foregroundStyle(.secondary)
                    )
                if item.isDirty {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 8, height: 8)
                        .offset(x: 3, y: -3)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.displayName)
                    .font(.body)
                    .lineLimit(1)
                Text("\(item.pageCount) 页 · \(item.openedAt.formatted(.relative(presentation: .named)))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
