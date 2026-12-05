import SwiftUI
import UniformTypeIdentifiers
import CoreGraphics

/// 文档首页缩略图缓存（第一页，不带章）
@MainActor
final class DocThumbCache {
    static let shared = DocThumbCache()
    private var cache: [String: UIImage] = [:]

    func thumb(for fileName: String, width: CGFloat = 200) async -> UIImage? {
        if let c = cache[fileName] { return c }
        let url = DocumentStore.documentsDir.appendingPathComponent(fileName)
        let img: UIImage? = await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                cont.resume(returning: Self.render(url: url, width: width))
            }
        }
        if let img { cache[fileName] = img }
        return img
    }

    func invalidate(fileName: String) { cache[fileName] = nil }

    private static func render(url: URL, width: CGFloat) -> UIImage? {
        guard let doc = CGPDFDocument(url as CFURL), let page = doc.page(at: 1) else { return nil }
        let (angle, size, mb) = PageBox.rotationAndSize(of: page)
        let scale = width / max(size.width, 1)
        let w = Int(size.width * scale), h = Int(size.height * scale)
        guard w > 0, h > 0,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.saveGState()
        PageBox.applyDisplayTransform(angle: angle, mediaBox: mb, in: ctx)
        ctx.drawPDFPage(page)
        ctx.restoreGState()
        return ctx.makeImage().map { UIImage(cgImage: $0) }
    }
}

/// 工作中心：入口卡片 + 最近文档
struct HomeView: View {
    @EnvironmentObject private var store: DocumentStore
    @EnvironmentObject private var library: SealLibrary

    @State private var importing = false
    @State private var showScanner = false
    @State private var showMerge = false
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                header
                entryCards

                SectionLabel(text: "最近文档")
                    .padding(.top, 4)

                if store.items.isEmpty {
                    emptyState
                } else {
                    ForEach(store.items) { item in
                        NavigationLink {
                            WorkspaceView(item: item, library: library)
                        } label: {
                            DocumentCard(item: item)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(role: .destructive) {
                                store.remove(item)
                                DocThumbCache.shared.invalidate(fileName: item.fileName)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .padding(Theme.pad)
            .padding(.bottom, 12)
        }
        .themedBackground()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("mPDF").font(.headline)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { importing = true } label: {
                    Image(systemName: "square.and.arrow.down")
                }
                .tint(Theme.accent)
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
        .sheet(isPresented: $showScanner) {
            ScanView()
                .environmentObject(store)
        }
        // 调试：--open-merge / --open-scan 直接进入 v2 入口（仅用于截图核对）
        .navigationDestination(isPresented: $showMerge) {
            MergeView()
        }
        .onAppear {
            let args = ProcessInfo.processInfo.arguments
            if args.contains("--open-merge") { showMerge = true }
            if args.contains("--open-scan") { showScanner = true }
        }
    }

    // MARK: - 区块

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("工作中心")
                .font(.largeTitle.bold())
                .foregroundStyle(Theme.text)
            Text("骑缝章 · 正文章 · 水印 · 页面管理")
                .font(.subheadline)
                .foregroundStyle(Theme.textSub)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 4)
    }

    private var entryCards: some View {
        VStack(spacing: Theme.gap) {
            Button { importing = true } label: {
                CardBox {
                    HStack(spacing: 14) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Theme.accent.opacity(0.18))
                            Image(systemName: "square.and.arrow.down")
                                .font(.title2)
                                .foregroundStyle(Theme.accent)
                        }
                        .frame(width: 52, height: 52)

                        VStack(alignment: .leading, spacing: 3) {
                            Text("导入 PDF")
                                .font(.headline)
                                .foregroundStyle(Theme.text)
                            Text("从「文件」App 选择，复制进本 App 后可随时盖章")
                                .font(.caption)
                                .foregroundStyle(Theme.textSub)
                                .multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 6)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Theme.textSub)
                    }
                }
            }
            .buttonStyle(.plain)

            HStack(spacing: Theme.gap) {
                NavigationLink {
                    MergeView()
                } label: {
                    ToolCard(title: "合并文件", sub: "多个 PDF 合成一份", system: "doc.on.doc")
                }
                .buttonStyle(.plain)

                Button { showScanner = true } label: {
                    ToolCard(title: "相机扫描", sub: "拍照生成 PDF", system: "camera.viewfinder")
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var emptyState: some View {
        CardBox {
            VStack(spacing: 10) {
                Image(systemName: "doc.badge.plus")
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(Theme.textSub)
                Text("还没有文档")
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                Text("点上面的「导入 PDF」或右上角按钮，从文件 App 选一个 PDF。")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSub)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 22)
        }
    }
}

/// v2 功能占位卡片（禁用态，不假装可用）
private struct ComingSoonCard: View {
    let title: String
    let system: String

    var body: some View {
        CardBox(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: system)
                        .font(.title3)
                        .foregroundStyle(Theme.textSub)
                    Spacer()
                    Text("v2")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.textSub)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Theme.cardHi, in: Capsule())
                }
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.textSub)
            }
        }
        .opacity(0.6)
    }
}

/// 首页功能卡片（合并文件 / 相机扫描）
private struct ToolCard: View {
    let title: String
    let sub: String
    let system: String

    var body: some View {
        CardBox(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: system)
                        .font(.title3)
                        .foregroundStyle(Theme.accent)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.textSub)
                }
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.text)
                Text(sub)
                    .font(.caption2)
                    .foregroundStyle(Theme.textSub)
            }
        }
    }
}

/// 文档行：首页缩略图 + 名称 + 页数/时间 + 脏标记
private struct DocumentCard: View {
    let item: DocumentItem
    @State private var thumb: UIImage?

    var body: some View {
        CardBox(padding: 12) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Theme.cardHi)
                    if let thumb {
                        Image(uiImage: thumb)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                }
                .frame(width: 48, height: 64)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(item.displayName)
                            .font(.body.weight(.medium))
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                        if item.isDirty {
                            Circle()
                                .fill(Theme.gold)
                                .frame(width: 7, height: 7)
                        }
                    }
                    Text("\(item.pageCount) 页 · \(Self.relative(item.openedAt))")
                        .font(.caption)
                        .foregroundStyle(Theme.textSub)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.textSub)
            }
        }
        .task { thumb = await DocThumbCache.shared.thumb(for: item.fileName) }
    }

    private static func relative(_ date: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "zh_Hans_CN")
        f.unitsStyle = .short
        return f.localizedString(for: date, relativeTo: Date())
    }
}
