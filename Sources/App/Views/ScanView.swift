import SwiftUI
import VisionKit
import PDFKit
import UIKit

/// v2 · 相机扫描：VisionKit 文稿扫描 → 生成 PDF 存入文档库
struct ScanView: View {
    @EnvironmentObject private var store: DocumentStore
    @Environment(\.dismiss) private var dismiss

    @State private var scanning = false
    @State private var busy = false
    @State private var errorMessage: String?
    @State private var result: DocumentItem?
    @State private var name = "扫描文档"

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.gap) {
                    CardBox {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("相机扫描", systemImage: "camera.viewfinder")
                                .font(.headline)
                                .foregroundStyle(Theme.text)
                            Text("对准纸张拍下，自动裁边并校正透视；可连续扫多页，结束后合成一份 PDF 存入文档库。")
                                .font(.footnote)
                                .foregroundStyle(Theme.textSub)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    CardBox {
                        VStack(alignment: .leading, spacing: 8) {
                            SectionLabel(text: "文档名称")
                            TextField("扫描文档", text: $name)
                                .font(.subheadline)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(Theme.cardHi, in: RoundedRectangle(cornerRadius: Theme.radiusSm, style: .continuous))
                        }
                    }

                    if let result {
                        CardBox {
                            VStack(alignment: .leading, spacing: 10) {
                                Label("已生成「\(result.displayName)」（\(result.pageCount) 页）",
                                      systemImage: "checkmark.circle.fill")
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.ok)
                                Button {
                                    dismiss()
                                } label: {
                                    Label("完成并回到文档库", systemImage: "arrow.down.doc")
                                        .font(.subheadline.weight(.medium))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.radiusSm, style: .continuous))
                                        .foregroundStyle(.white)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    Button {
                        startScan()
                    } label: {
                        HStack(spacing: 8) {
                            if busy { ProgressView().tint(.white) }
                            Text(busy ? "正在生成 PDF…" : (result == nil ? "开始扫描" : "再扫一份"))
                                .font(.headline)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                }
                .padding(Theme.pad)
                .padding(.bottom, 16)
            }
            .themedBackground()
            .navigationTitle("相机扫描")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }.tint(Theme.accent)
                }
            }
            .fullScreenCover(isPresented: $scanning) {
                DocumentScannerSheet(
                    onFinish: { images in
                        scanning = false
                        Task { await save(images: images) }
                    },
                    onCancel: { scanning = false },
                    onError: { msg in
                        scanning = false
                        errorMessage = msg
                    })
                .ignoresSafeArea()
            }
            .alert("扫描失败", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } })) {
                Button("好") { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func startScan() {
        guard VNDocumentCameraViewController.isSupported else {
            errorMessage = "这台设备不支持文稿扫描（需要相机）"
            return
        }
        scanning = true
    }

    private func save(images: [UIImage]) async {
        guard !images.isEmpty else { return }
        busy = true
        defer { busy = false }
        let base = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = base.isEmpty ? "扫描文档" : base
        do {
            let fileName = store.uniqueFileName(for: title)
            let dest = DocumentStore.documentsDir.appendingPathComponent(fileName)
            try await Task.detached(priority: .userInitiated) {
                try ScanPDFBuilder.write(images: images, to: dest, title: title)
            }.value
            guard let item = store.register(fileName: fileName, displayName: title) else {
                throw NSError(domain: "mPDF", code: 21,
                              userInfo: [NSLocalizedDescriptionKey: "扫描结果无法打开"])
            }
            result = item
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// 系统文稿扫描器
struct DocumentScannerSheet: UIViewControllerRepresentable {
    var onFinish: ([UIImage]) -> Void
    var onCancel: () -> Void
    var onError: (String) -> Void

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let vc = VNDocumentCameraViewController()
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ uiViewController: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        private let parent: DocumentScannerSheet
        init(_ parent: DocumentScannerSheet) { self.parent = parent }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController,
                                          didFinishWith scan: VNDocumentCameraScan) {
            var images: [UIImage] = []
            for i in 0..<scan.pageCount { images.append(scan.imageOfPage(at: i)) }
            parent.onFinish(images)
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            parent.onCancel()
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController,
                                          didFailWithError error: Error) {
            parent.onError(error.localizedDescription)
        }
    }
}

/// 扫描图 → PDF：页面按 A4 长边归一化（长边 842pt），保持原图宽高比
enum ScanPDFBuilder {
    static func write(images: [UIImage], to url: URL, title: String) throws {
        guard let first = images.first else {
            throw NSError(domain: "mPDF", code: 22,
                          userInfo: [NSLocalizedDescriptionKey: "没有扫描到页面"])
        }
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: title]
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: pageSize(for: first)),
                                             format: format)
        try renderer.writePDF(to: url) { ctx in
            for img in images {
                let size = pageSize(for: img)
                ctx.beginPage(withBounds: CGRect(origin: .zero, size: size), pageInfo: [:])
                img.draw(in: CGRect(origin: .zero, size: size))
            }
        }
    }

    private static func pageSize(for image: UIImage) -> CGSize {
        let longSide: CGFloat = 842
        let w = max(image.size.width, 1), h = max(image.size.height, 1)
        let scale = longSide / max(w, h)
        return CGSize(width: (w * scale).rounded(), height: (h * scale).rounded())
    }
}
