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
            ScrollView {
                VStack(spacing: Theme.gap) {
                    CardBox {
                        VStack(alignment: .leading, spacing: 4) {
                            SectionLabel(text: "保存")
                                .padding(.bottom, 4)
                            ExportRow(title: "覆盖保存", sub: "写回原文件（原子替换）",
                                      system: "arrow.down.doc") {
                                Task {
                                    await run({ try await session.saveInPlace() },
                                              then: { message = "已保存到原文件" })
                                }
                            }
                            Divider().overlay(Theme.stroke)
                            ExportRow(title: "另存为…", sub: "存到「文件」App",
                                      system: "folder") {
                                Task { await exportTempThen { url in
                                    if let data = try? Data(contentsOf: url) {
                                        exportedDoc = ExportedPDF(data: data)
                                        showFileExporter = true
                                    }
                                } }
                            }
                        }
                    }

                    CardBox {
                        VStack(alignment: .leading, spacing: 4) {
                            SectionLabel(text: "分享与打印")
                                .padding(.bottom, 4)
                            ExportRow(title: "分享 PDF", sub: "带章与水印的完整文档",
                                      system: "square.and.arrow.up") {
                                Task { await exportTempThen { url in
                                    shareURL = url
                                    showShare = true
                                } }
                            }
                            Divider().overlay(Theme.stroke)
                            ExportRow(title: "导出第 \(currentPage + 1) 页为图片", sub: "PNG",
                                      system: "photo") {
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
                            }
                            Divider().overlay(Theme.stroke)
                            ExportRow(title: "打印", sub: "系统打印面板",
                                      system: "printer") {
                                Task { await exportTempThen { url in
                                    PrintService.printPDF(url: url, name: session.item.displayName)
                                } }
                            }
                        }
                    }

                    if busy {
                        CardBox {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("正在生成 PDF…")
                                    .font(.footnote)
                                    .foregroundStyle(Theme.textSub)
                            }
                        }
                    }

                    if !session.missingSeals.isEmpty {
                        CardBox {
                            Label("有 \(session.missingSeals.count) 枚章已从印章库删除，相关章不会出现在导出结果里",
                                  systemImage: "exclamationmark.triangle")
                                .font(.footnote)
                                .foregroundStyle(Theme.gold)
                        }
                    }
                }
                .padding(Theme.pad)
                .padding(.bottom, 16)
            }
            .themedBackground()
            .navigationTitle("导出与分享")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                        .tint(Theme.accent)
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

/// 导出操作行：图标 + 标题/副标题 + 箭头
private struct ExportRow: View {
    let title: String
    let sub: String
    let system: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: system)
                    .font(.system(size: 18))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline)
                        .foregroundStyle(Theme.text)
                    Text(sub)
                        .font(.caption)
                        .foregroundStyle(Theme.textSub)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.textSub)
            }
            .padding(.vertical, 8)
        }
        .buttonStyle(.plain)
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
