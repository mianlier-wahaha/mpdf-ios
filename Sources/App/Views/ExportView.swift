import SwiftUI
import UIKit

/// 导出与分享：覆盖保存 / 另存为 / 分享 / 导出选中页图片 / 打印
@MainActor
struct ExportView: View {
    @ObservedObject var session: DocumentSession
    let currentPage: Int
    /// 页面管理里的选择集；非空时「导出选中页为图片」导出这些页
    var selectedPages: [Int] = []

    @Environment(\.dismiss) private var dismiss

    @State private var busy = false
    @State private var busyText = "正在生成 PDF…"
    @State private var message: String?
    @State private var exportedDoc: ExportedPDF?
    @State private var exportFilename = ""
    @State private var showFileExporter = false
    @State private var shareURLs: [URL] = []
    @State private var showShare = false

    /// 导出图片的目标页：优先用页面管理的选择集，否则当前页
    private var imagePages: [Int] {
        let valid = selectedPages.filter { $0 >= 0 && $0 < session.pageCount }.sorted()
        if !valid.isEmpty { return valid }
        return [min(max(currentPage, 0), max(session.pageCount - 1, 0))]
    }

    private var imageRowTitle: String {
        imagePages.count > 1 ? "导出选中页为图片" : "导出第 \(imagePages[0] + 1) 页为图片"
    }

    private var imageRowSub: String {
        if imagePages.count > 1 {
            let list = imagePages.prefix(6).map { "\($0 + 1)" }.joined(separator: "、")
            let more = imagePages.count > 6 ? " 等" : ""
            return "PNG · 共 \(imagePages.count) 页（第 \(list)\(more) 页）"
        }
        return "PNG"
    }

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
                                        exportFilename = session.item.displayName + "-已盖章"
                                        showFileExporter = true
                                    }
                                } }
                            }
                        }
                    }

                    CardBox {
                        VStack(alignment: .leading, spacing: 4) {
                            SectionLabel(text: "导出")
                                .padding(.bottom, 4)
                            ExportRow(title: "导出成图片",
                                      sub: "PNG · 全部 \(session.pageCount) 页，每页一张",
                                      system: "photo.on.rectangle") {
                                Task { await exportPagesAsImages(pages: Array(0..<session.pageCount)) }
                            }
                            Divider().overlay(Theme.stroke)
                            ExportRow(title: "导出成图片型PDF",
                                      sub: "每页栅格化为图片后封装成 PDF · 文字不可选、不可复制",
                                      system: "doc.richtext") {
                                Task { await exportImagePDF() }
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
                                    shareURLs = [url]
                                    showShare = true
                                } }
                            }
                            Divider().overlay(Theme.stroke)
                            ExportRow(title: imageRowTitle, sub: imageRowSub,
                                      system: "photo") {
                                Task { await exportPagesAsImages(pages: imagePages) }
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
                                Text(busyText)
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
                          defaultFilename: exportFilename.isEmpty
                            ? session.item.displayName + "-已盖章"
                            : exportFilename) { result in
                if case .failure(let err) = result { message = err.localizedDescription }
                exportFilename = ""
            }
            .sheet(isPresented: $showShare) {
                if !shareURLs.isEmpty {
                    ShareSheet(items: shareURLs)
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

    /// 导出指定页为 PNG，多页一次性全部生成后一起分享
    private func exportPagesAsImages(pages: [Int]) async {
        busyText = pages.count > 1 ? "正在生成 \(pages.count) 张图片…" : "正在生成图片…"
        await run {
            var urls: [URL] = []
            for p in pages {
                guard let data = await session.exportPagePNG(index: p) else {
                    throw NSError(domain: "mPDF", code: 2,
                                  userInfo: [NSLocalizedDescriptionKey: "第 \(p + 1) 页导出图片失败"])
                }
                let url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("\(session.item.displayName)-第\(p + 1)页.png")
                try data.write(to: url, options: .atomic)
                urls.append(url)
            }
            shareURLs = urls
            showShare = true
        }
    }

    /// 导出图片型 PDF：生成后走系统「另存为」面板存到文件 App
    private func exportImagePDF() async {
        busyText = "正在生成图片型 PDF…"
        await run {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(session.item.displayName)-图片版.pdf")
            try await session.exportImagePDF(to: url)
            let data = try Data(contentsOf: url)
            exportedDoc = ExportedPDF(data: data)
            exportFilename = session.item.displayName + "-图片版"
            showFileExporter = true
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

/// 导出操作行：图标 + 标题/副标题 + 箭头。整行（含空白处）都可点。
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
            // 撑满整行并把整块矩形都算作点击区域（否则只有文字/图标响应）
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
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
