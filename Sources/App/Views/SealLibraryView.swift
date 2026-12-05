import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct SealLibraryView: View {
    @EnvironmentObject private var library: SealLibrary

    @State private var showImporter = false
    @State private var showPhotos = false
    @State private var photoItem: PhotosPickerItem?
    @State private var editorTarget: EditorTarget?
    @State private var errorMessage: String?
    /// 正在被拖动的印章 / 当前作为落点的印章（用于拖动排序的视觉反馈）
    @State private var draggingID: UUID?
    @State private var dropTargetID: UUID?

    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    var body: some View {
        ScrollView {
            if library.seals.isEmpty {
                CardBox {
                    VStack(spacing: 10) {
                        Image(systemName: "seal")
                            .font(.system(size: 32, weight: .light))
                            .foregroundStyle(Theme.textSub)
                        Text("印章库为空")
                            .font(.headline)
                            .foregroundStyle(Theme.text)
                        Text("导入公章照片或扫描件，可自动抠掉白底并设定物理尺寸。")
                            .font(.footnote)
                            .foregroundStyle(Theme.textSub)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 22)
                }
                .padding(Theme.pad)
                .padding(.bottom, 12)
            } else {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(library.seals) { seal in
                        SealCard(seal: seal, image: library.image(for: seal.id))
                            .opacity(draggingID == seal.id ? 0.35 : 1)
                            .onTapGesture { editorTarget = .edit(seal) }
                            // 长按拖动调整顺序：拖到目标卡片上松手即换位
                            .draggable(seal.id.uuidString) {
                                SealCard(seal: seal, image: library.image(for: seal.id))
                                    .frame(width: 150)
                                    .onAppear { draggingID = seal.id }
                                    .onDisappear { if draggingID == seal.id { draggingID = nil } }
                            }
                            .dropDestination(for: String.self) { items, _ in
                                guard let raw = items.first, let src = UUID(uuidString: raw),
                                      src != seal.id,
                                      let from = library.seals.firstIndex(where: { $0.id == src }),
                                      let to = library.seals.firstIndex(where: { $0.id == seal.id })
                                else { return false }
                                withAnimation(.snappy) {
                                    library.move(fromOffsets: IndexSet(integer: from),
                                                 toOffset: to > from ? to + 1 : to)
                                }
                                draggingID = nil
                                return true
                            } isTargeted: { over in
                                dropTargetID = over ? seal.id : (dropTargetID == seal.id ? nil : dropTargetID)
                            }
                            .overlay(
                                RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                                    .stroke(Theme.accent, lineWidth: 2)
                                    .opacity(dropTargetID == seal.id ? 1 : 0)
                            )
                            .contextMenu {
                                Button { editorTarget = .edit(seal) } label: {
                                    Label("编辑", systemImage: "pencil")
                                }
                                Button(role: .destructive) {
                                    library.remove(id: seal.id)
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                    }
                }
                .padding(Theme.pad)
                Text("长按印章可拖动调整顺序 · 点按编辑 · 长按弹出菜单可删除")
                    .font(.caption2)
                    .foregroundStyle(Theme.textSub)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Theme.pad)
                    .padding(.bottom, 12)
            }
        }
        .themedBackground()
        .navigationTitle("印章库")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { showImporter = true } label: {
                        Label("从文件导入", systemImage: "folder")
                    }
                    // PhotosPicker 直接嵌在 Menu 里点不动（菜单不呈现系统相册面板），
                    // 改为普通按钮 → 用下面的 photosPicker(isPresented:) 独立呈现
                    Button { showPhotos = true } label: {
                        Label("从相册导入", systemImage: "photo")
                    }
                } label: {
                    Label("导入", systemImage: "plus")
                }
            }
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.png, .jpeg, .image],
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url),
                   let img = UIImage(data: data)?.cgImageNormalized {
                    editorTarget = .create(img, url.deletingPathExtension().lastPathComponent, UUID())
                } else {
                    errorMessage = "无法读取该图片"
                }
            case .failure(let err):
                errorMessage = err.localizedDescription
            }
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                let cg: CGImage? = await loadPhotoCGImage(item)
                if let cg {
                    editorTarget = .create(cg, "新印章", UUID())
                } else {
                    errorMessage = "无法读取相册图片（若是 iCloud 照片，请先下载到本机）"
                }
                photoItem = nil
            }
        }
        .photosPicker(isPresented: $showPhotos, selection: $photoItem,
                      matching: .images, preferredItemEncoding: .automatic)
        .sheet(item: $editorTarget) { target in
            SealEditorView(target: target)
                .environmentObject(library)
        }
        .alert("导入失败", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } })) {
            Button("好") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    /// 读取相册选中的图片（PhotosPickerItem 只能走 loadTransferable）
    private func loadPhotoCGImage(_ item: PhotosPickerItem) async -> CGImage? {
        let data: Data? = try? await item.loadTransferable(type: Data.self)
        guard let data else { return nil }
        let ui: UIImage? = UIImage(data: data)
        let cg: CGImage? = ui?.cgImageNormalized
        return cg
    }
}

struct SealCard: View {
    let seal: SealAsset
    let image: CGImage?

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Checkerboard()
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radiusSm, style: .continuous))
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .padding(10)
                }
            }
            .frame(height: 120)

            Text(seal.name)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
            Text(String(format: "%.1f × %.1f cm", seal.widthCm, seal.heightCm))
                .font(.caption2)
                .foregroundStyle(Theme.textSub)
        }
        .padding(10)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                .stroke(Theme.stroke, lineWidth: 1)
        )
    }
}

/// 透明区域棋盘格
struct Checkerboard: View {
    var cell: CGFloat = 10
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { ctx, size in
            let cols = Int(ceil(size.width / cell)), rows = Int(ceil(size.height / cell))
            let light: Double = scheme == .dark ? 0.28 : 0.82
            for row in 0..<rows {
                for col in 0..<cols where (row + col) % 2 == 0 {
                    let rect = CGRect(x: CGFloat(col) * cell, y: CGFloat(row) * cell,
                                      width: cell, height: cell)
                    ctx.fill(Path(rect), with: .color(Color(white: light)))
                }
            }
        }
        .background(Color(white: scheme == .dark ? 0.18 : 0.94))
    }
}

enum EditorTarget: Identifiable {
    case create(CGImage, String, UUID)
    case edit(SealAsset)

    var id: String {
        switch self {
        case .create(_, _, let token): return "create-\(token.uuidString)"
        case .edit(let s): return s.id.uuidString
        }
    }
}
