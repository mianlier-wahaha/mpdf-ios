import SwiftUI

struct SealEditorView: View {
    let target: EditorTarget
    @EnvironmentObject private var library: SealLibrary
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var widthCm: Double = 4.0
    @State private var heightCm: Double = 4.0
    @State private var lockAspect = true
    @State private var makeTransparent = true
    @State private var tolerance: Double = 32
    @State private var source: CGImage?
    @State private var preview: CGImage?
    @State private var editingID: UUID?
    @AppStorage("defaultSealHeightCm") private var defaultSealHeightCm = 4.0

    private var imageAspect: Double {
        guard let source, source.height > 0 else { return 1 }
        return Double(source.width) / Double(source.height)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ZStack {
                        Checkerboard()
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        if let preview {
                            Image(decorative: preview, scale: 1)
                                .resizable()
                                .scaledToFit()
                                .padding(14)
                        } else {
                            ProgressView()
                        }
                    }
                    .frame(height: 210)
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                }

                Section("白底转透明") {
                    Toggle("启用", isOn: $makeTransparent)
                    if makeTransparent {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("容差")
                                Spacer()
                                Text("\(Int(tolerance))")
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                            Slider(value: $tolerance, in: 0...100)
                            Text("容差越大，越多浅色区域被抠掉；公章红边应保持不透明。")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("物理尺寸") {
                    HStack {
                        Text("宽")
                        Spacer()
                        TextField("宽", value: $widthCm, format: .number.precision(.fractionLength(1)))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                        Text("cm").foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("高")
                        Spacer()
                        TextField("高", value: $heightCm, format: .number.precision(.fractionLength(1)))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                        Text("cm").foregroundStyle(.secondary)
                    }
                    Toggle("锁定长宽比", isOn: $lockAspect)
                    Text("同一枚章在不同纸张上保持实际打印大小。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Section("名称") {
                    TextField("印章名称", text: $name)
                }
            }
            .navigationTitle(editingID == nil ? "新建印章" : "编辑印章")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") { save() }
                        .fontWeight(.semibold)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear(perform: prepare)
            .onChange(of: tolerance) { _, _ in refreshPreview() }
            .onChange(of: makeTransparent) { _, _ in refreshPreview() }
            .onChange(of: widthCm) { _, new in
                guard lockAspect, imageAspect > 0 else { return }
                heightCm = max(0.1, new / imageAspect)
            }
            .onChange(of: heightCm) { _, new in
                guard lockAspect, imageAspect > 0 else { return }
                widthCm = max(0.1, new * imageAspect)
            }
        }
    }

    private func prepare() {
        switch target {
        case .create(let img, let defaultName, _):
            source = img
            name = defaultName
            // 默认物理高度取设置里的值；宽度按图片比例算
            let h = max(0.1, defaultSealHeightCm)
            heightCm = h
            widthCm = max(0.1, h * max(imageAspect, 0.01))
        case .edit(let seal):
            editingID = seal.id
            source = library.sourceImage(for: seal.id) ?? library.image(for: seal.id)
            name = seal.name
            widthCm = seal.widthCm
            heightCm = seal.heightCm
            lockAspect = false
        }
        refreshPreview()
    }

    private func refreshPreview() {
        guard let source else { return }
        guard makeTransparent else {
            preview = source
            return
        }
        let tol = tolerance
        Task.detached(priority: .userInitiated) {
            let out = SealImageProcessor.makeTransparent(cg: source, tolerance: tol)
            await MainActor.run { preview = out ?? source }
        }
    }

    private func save() {
        let cleanName = name.trimmingCharacters(in: .whitespaces)
        switch target {
        case .create(let img, _, _):
            _ = library.add(name: cleanName, source: img,
                            widthCm: max(0.1, widthCm), heightCm: max(0.1, heightCm),
                            makeTransparent: makeTransparent, tolerance: tolerance)
        case .edit(let seal):
            library.reprocess(id: seal.id, makeTransparent: makeTransparent, tolerance: tolerance)
            library.update(id: seal.id, name: cleanName,
                           widthCm: max(0.1, widthCm), heightCm: max(0.1, heightCm))
        }
        dismiss()
    }
}
