import SwiftUI

/// 设置：外观、默认印章尺寸、撤销步数、缓存、关于
struct SettingsView: View {
    @AppStorage("appearance") private var appearanceRaw = AppearanceMode.dark.rawValue
    @AppStorage("defaultSealHeightCm") private var defaultSealHeightCm = 4.0
    @AppStorage("undoLimit") private var undoLimit = 20

    @State private var cacheSize: String = "计算中…"
    @State private var message: String?

    private var appearance: AppearanceMode {
        AppearanceMode(rawValue: appearanceRaw) ?? .dark
    }

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.gap) {
                CardBox {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionLabel(text: "外观")
                        Picker("外观", selection: $appearanceRaw) {
                            ForEach(AppearanceMode.allCases) { m in
                                Text(m.label).tag(m.rawValue)
                            }
                        }
                        .pickerStyle(.segmented)
                        Text("效果图按深色设计，默认深色。")
                            .font(.caption)
                            .foregroundStyle(Theme.textSub)
                    }
                }

                CardBox {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionLabel(text: "印章")
                        SliderRow(title: "新印章默认高度",
                                  value: $defaultSealHeightCm,
                                  range: 1...8,
                                  format: { String(format: "%.1f cm", $0) })
                        Text("从相册新建印章时的初始物理高度，宽度按图片比例自动算。")
                            .font(.caption)
                            .foregroundStyle(Theme.textSub)
                    }
                }

                CardBox {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionLabel(text: "编辑")
                        VStack(alignment: .leading, spacing: 6) {
                            Text("撤销步数")
                                .font(.subheadline)
                                .foregroundStyle(Theme.text)
                            Picker("撤销步数", selection: $undoLimit) {
                                Text("8 步").tag(8)
                                Text("20 步").tag(20)
                                Text("50 步").tag(50)
                            }
                            .pickerStyle(.segmented)
                        }
                        Text("页面操作（旋转/删除/插入）会占用更多内存，最多保留 8 步。")
                            .font(.caption)
                            .foregroundStyle(Theme.textSub)
                    }
                }

                CardBox {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionLabel(text: "存储")
                        HStack {
                            Text("工作副本与临时文件")
                                .font(.subheadline)
                                .foregroundStyle(Theme.text)
                            Spacer()
                            Text(cacheSize)
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(Theme.textSub)
                        }
                        Button {
                            clearCache()
                        } label: {
                            Label("清理缓存", systemImage: "trash")
                                .font(.subheadline)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(Theme.danger)
                    }
                }

                CardBox {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionLabel(text: "关于")
                        HStack {
                            Text("版本")
                                .font(.subheadline)
                                .foregroundStyle(Theme.text)
                            Spacer()
                            Text(Self.versionString)
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(Theme.textSub)
                        }
                        Text("mPDF iOS · 骑缝章 / 正文章 / 水印 / 页面管理")
                            .font(.caption)
                            .foregroundStyle(Theme.textSub)
                    }
                }
            }
            .padding(Theme.pad)
            .padding(.bottom, 12)
        }
        .themedBackground()
        .navigationTitle("设置")
        .task { cacheSize = Self.computeCacheSize() }
        .alert("完成", isPresented: Binding(
            get: { message != nil },
            set: { if !$0 { message = nil } })) {
            Button("好") { message = nil }
        } message: {
            Text(message ?? "")
        }
    }

    // MARK: - 缓存

    private static var workDir: URL {
        DocumentStore.documentsDir.appendingPathComponent(".work", isDirectory: true)
    }

    private static func dirSize(_ url: URL) -> Int {
        let fm = FileManager.default
        guard let e = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total = 0
        for case let u as URL in e {
            total += (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
        return total
    }

    private static func computeCacheSize() -> String {
        let bytes = dirSize(workDir)
        if bytes < 1024 { return "\(bytes) B" }
        if bytes < 1024 * 1024 { return String(format: "%.0f KB", Double(bytes) / 1024) }
        return String(format: "%.1f MB", Double(bytes) / 1048576)
    }

    private func clearCache() {
        let fm = FileManager.default
        // 工作副本会在下次打开文档时自动重建
        try? fm.removeItem(at: Self.workDir)
        let tmp = fm.temporaryDirectory
        if let items = try? fm.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil) {
            for u in items where u.lastPathComponent.hasPrefix("print-")
                || u.lastPathComponent.hasPrefix("blank-") {
                try? fm.removeItem(at: u)
            }
        }
        cacheSize = Self.computeCacheSize()
        message = "已清理。正在编辑的文档会在下次打开时重建工作副本。"
    }

    private static var versionString: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
        return v == b ? v : "\(v) (\(b))"
    }
}
