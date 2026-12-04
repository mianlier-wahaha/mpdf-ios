import SwiftUI
import UIKit

/// 导出与分享：覆盖保存 / 另存为 / 分享 / 导出当前页图片 / 打印
@MainActor
struct ExportView: View {
    @ObservedObject var session: DocumentSession
    let currentPage: Int

    @Environment(\.dismiss) private var dismiss

    @State private var busy = false
    @State private var message: String?
    @State private var exportedDoc: ExportedPDF?
    @State private var showFileExporter = false
    @State private var shareURL: URL?
    @State private var showShare = false

    var body: some View {
        NavigationStack {
            List {
                Section("保存") {
                    Button {
                        Task {
                            await run({ try await session.saveInPlace() },
                                      then: { message = "已保存到原文件" })
                        }
                    } label: {
                        Label("覆盖保存", systemImage: "arrow.down.doc")
                    }

                    Button {
                        Task { await exportTempThen { url in
                            if let data = try? Data(contentsOf: url) {
                                exportedDoc = ExportedPDF(data: data)
                                showFileExporter = true
                            }
                        } }
                    } label: {
                        Label("另存为…", systemImage: "folder")
                    }
                }

                Section("分享与打印") {
                    Button {
                        Task { await exportTempThen { url in
                            shareURL = url
                            showShare = true
                        } }
                    } label: {
                        Label("分享 PDF", systemImage: "square.and.arrow.up")
                    }

                    Button {
                        Task {
                            await run {
                                guard let data = await session.exportPagePNG(index: currentPage) else {
                                    throw NSError(domain: "mPDF", code: 2,
                                                  userInfo: [NSLocalizedDescriptionKey: "导出图片失败"])
                                }
                                let url = FileManager.default.temporaryDirectory
                                    .appendingPathComponent("mPDF-第\(currentPage + 1)页.png")
                                try data.write(to: url, options: .atomic)
                                shareURL = url
                                showShare = true
                            }
                        }
                    } label: {
                        Label("导出第 \(currentPage + 1) 页为图片", systemImage: "photo")
                    }

                    Button {
                        Task { await exportTempThen { url in
                            PrintService.printPDF(url: url, name: session.item.displayName)
                        } }
                    } label: {
                        Label("打印", systemImage: "printer")
                    }
                }

                if busy {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在生成 PDF…")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if !session.missingSeals.isEmpty {
                    Section {
                        Label("有 \(session.missingSeals.count) 枚章已从印章库删除，相关章不会出现在导出结果里",
                              systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
            }
            .navigationTitle("导出与分享")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
            .fileExporter(isPresented: $showFileExporter,
                          document: exportedDoc,
                          contentType: .pdf,
                          defaultFilename: session.item.displayName + "-已盖章") { result in
                if case .failure(let err) = result { message = err.localizedDescription }
            }
            .sheet(isPresented: $showShare) {
                if let shareURL {
                    ShareSheet(items: [shareURL])
                }
            }
            .alert("提示", isPresented: Binding(
                get: { message != nil },
                set: { if !$0 { message = nil } })) {
                Button("好") { message = nil }
            } message: {
                Text(message ?? "")
            }
        }
    }

    // MARK: - 辅助

    private func exportTempThen(_ then: @escaping (URL) -> Void) async {
        await run {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(session.item.displayName)-已盖章.pdf")
            try await session.export(to: url)
            then(url)
        }
    }

    private func run(_ work: @escaping () async throws -> Void,
                     then: (() -> Void)? = nil) async {
        busy = true
        defer { busy = false }
        do {
            try await work()
            then?()
        } catch {
            message = error.localizedDescription
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

enum PrintService {
    static func printPDF(url: URL, name: String) {
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .general
        info.jobName = name
        let controller = UIPrintInteractionController.shared
        controller.printInfo = info
        controller.printingItem = url
        controller.present(animated: true)
    }
}
