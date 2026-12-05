import SwiftUI
import UIKit

enum WorkspaceMode: String, CaseIterable {
    case preview = "预览"
    case stamp = "盖章"
    case pages = "页面"
    case edit = "编辑"
}

/// 连续滚动的页面画布：每页渲染成位图（含章与水印），盖章模式下可点选/拖动正文章
struct PageCanvasView: View {
    @ObservedObject var session: DocumentSession
    let mode: WorkspaceMode
    /// 正文章模式下用于落章的印章
    let placingSealID: UUID?
    @Binding var currentPage: Int
    @ObservedObject var editSettings: EditSettings
    /// 底部功能区高度：画布末尾按它留白，最后一页的底部能继续往上滚到功能区上方
    var bottomInset: CGFloat = 0
    /// 文本工具请求输入文字（页码、页面显示空间坐标、已有批注 ID）
    var onRequestText: (Int, CGPoint, UUID?) -> Void

    @State private var scrolledID: Int?

    var body: some View {
        GeometryReader { geo in
            // PDF 铺满可视宽度：不再为滚动条预留固定边距，
            // 系统滚动条会直接叠在 PDF 上方（不占宽度、不压缩页面）。
            let cellW = geo.size.width
            // 末尾留白：不超过画布高度的一半，避免把最后一页整个滚出可视区
            let bottomPad = min(bottomInset, geo.size.height * 0.5)
            // 只允许上下滑动：预览/盖章都不再支持横向滚动，避免误触横向位移
            ScrollView(.vertical) {
                LazyVStack(spacing: 12) {
                    ForEach(0..<session.pageCount, id: \.self) { i in
                        PageCell(index: i,
                                 pageSize: session.pageSizes[i],
                                 cellWidth: cellW,
                                 session: session,
                                 mode: mode,
                                 placingSealID: placingSealID,
                                 editSettings: editSettings,
                                 onRequestText: { p, existing in onRequestText(i, p, existing) })
                            .id(i)
                    }
                }
                .scrollTargetLayout()
                .padding(.top, 12)
                .padding(.bottom, 12 + bottomPad)
            }
            // 滚动条用系统默认行为：滚动时出现，直接叠在 PDF 上方，不占宽度、不压缩页面
            // anchor: .top —— 面板占掉半屏时，默认对齐会把页面顶部顶出可视区
            .scrollPosition(id: $scrolledID, anchor: .top)
            .onChange(of: scrolledID) { _, new in
                if let new, new != currentPage { currentPage = new }
            }
            .onChange(of: currentPage) { _, new in
                if scrolledID != new { scrolledID = new }
            }
            .onAppear { scrolledID = currentPage }
        }
    }
}

private struct PageCell: View {
    let index: Int
    let pageSize: CGSize
    let cellWidth: CGFloat
    @ObservedObject var session: DocumentSession
    let mode: WorkspaceMode
    let placingSealID: UUID?
    @ObservedObject var editSettings: EditSettings
    var onRequestText: (CGPoint, UUID?) -> Void

    @State private var image: UIImage?

    private var cellHeight: CGFloat {
        cellWidth * pageSize.height / max(pageSize.width, 1)
    }

    private var cellSize: CGSize { CGSize(width: cellWidth, height: cellHeight) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .frame(width: cellWidth, height: cellHeight)
            } else {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color(.secondarySystemBackground))
                    .frame(width: cellWidth, height: cellHeight)
                    .overlay(ProgressView())
            }

            // 叠加层：绘制顺序与导出完全一致（水印在章之下）。
            // 全部走 SwiftUI 实时绘制，参数一变立刻动，不再重渲整页位图。
            if session.watermarkEnabled {
                WatermarkOverlay(config: session.watermark,
                                 pageSize: pageSize,
                                 cellSize: cellSize)
            }
            ForEach(Array(session.placements(forPage: index).enumerated()), id: \.offset) { _, pl in
                StampOverlay(placement: pl,
                             image: session.sealImage(forKey: pl.sealKey),
                             cellSize: cellSize)
            }

            if mode == .stamp {
                ForEach(session.body.filter { $0.pageIndex == index }) { st in
                    BodyStampHandle(stamp: st,
                                    pageSize: pageSize,
                                    cellSize: cellSize,
                                    session: session)
                }
            }

            if mode == .edit {
                AnnotationOverlay(pageIndex: index,
                                  pageSize: pageSize,
                                  cellSize: cellSize,
                                  session: session,
                                  settings: editSettings,
                                  onRequestText: onRequestText)
            }
        }
        .frame(width: cellWidth, height: cellHeight)
        .background(Color.white)
        .contentShape(Rectangle())
        .onTapGesture(count: 1, coordinateSpace: .local) { location in
            guard mode == .stamp, let sealID = placingSealID,
                  let seal = session.sealAsset(for: sealID) else { return }
            // 命中已有章则不新增（交给 handle 选中）
            if hitExisting(at: location) { return }
            session.addBody(seal: seal, pageIndex: index,
                            anchorX: Double(location.x / cellWidth),
                            anchorY: Double(location.y / cellHeight))
        }
        // 底图只跟文档代数有关：改章参数不会让这里重跑
        .task(id: "\(index)-\(session.docGeneration)-\(Int(cellWidth))") {
            image = await session.basePage(index: index, width: cellWidth)
        }
    }

    private func hitExisting(at point: CGPoint) -> Bool {
        for st in session.body where st.pageIndex == index {
            let cx = CGFloat(st.anchorX) * cellWidth
            let cy = CGFloat(st.anchorY) * cellHeight
            if abs(point.x - cx) < 44, abs(point.y - cy) < 44 { return true }
        }
        return false
    }
}

/// 单枚贴片的预览叠加层：按 destNorm 定位、按 source 裁章图，几何与 PDFExporter.drawPlacement 一致
private struct StampOverlay: View {
    let placement: StampPlacement
    let image: CGImage?
    let cellSize: CGSize

    var body: some View {
        if let image {
            let rect = CGRect(x: placement.destNorm.minX * cellSize.width,
                              y: placement.destNorm.minY * cellSize.height,
                              width: placement.destNorm.width * cellSize.width,
                              height: placement.destNorm.height * cellSize.height)
            let iw = CGFloat(image.width), ih = CGFloat(image.height)
            let crop = CGRect(x: placement.source.minX * iw,
                              y: placement.source.minY * ih,
                              width: max(1, placement.source.width * iw),
                              height: max(1, placement.source.height * ih))
                .intersection(CGRect(x: 0, y: 0, width: iw, height: ih))
            if !crop.isEmpty, let piece = image.cropping(to: crop) {
                Image(decorative: piece, scale: 1, orientation: .up)
                    .resizable()
                    .interpolation(.medium)
                    .frame(width: max(rect.width, 0.5), height: max(rect.height, 0.5))
                    .rotationEffect(.degrees(placement.rotation))
                    .opacity(Double(placement.opacity))
                    .position(x: rect.midX, y: rect.midY)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// 水印预览叠加层：复用 SealCore 的 WatermarkRenderer（同一份绘制代码，保证所见即所得）
struct WatermarkOverlay: UIViewRepresentable {
    let config: WatermarkConfig
    let pageSize: CGSize
    let cellSize: CGSize

    func makeUIView(context: Context) -> WatermarkCanvasView {
        let v = WatermarkCanvasView()
        v.isUserInteractionEnabled = false
        v.isOpaque = false
        v.backgroundColor = .clear
        v.contentMode = .redraw
        return v
    }

    func updateUIView(_ v: WatermarkCanvasView, context: Context) {
        v.apply(config: config, pageSize: pageSize)
    }
}

/// 水印绘制宿主：参数一变就 setNeedsDisplay，同步重绘（纯文本，无需重渲 PDF 页）
final class WatermarkCanvasView: UIView {
    private var config = WatermarkConfig(text: "")
    private var pageSize: CGSize = .zero

    func apply(config: WatermarkConfig, pageSize: CGSize) {
        guard config != self.config || pageSize != self.pageSize else { return }
        self.config = config
        self.pageSize = pageSize
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard !config.isEmpty, pageSize.width > 1, pageSize.height > 1,
              bounds.width > 1, bounds.height > 1,
              let c = UIGraphicsGetCurrentContext() else { return }
        c.saveGState()
        // UIKit 画布 y 向下、WatermarkRenderer 约定 y 向上：缩放到页面 pt 空间后翻转
        c.scaleBy(x: bounds.width / pageSize.width, y: bounds.height / pageSize.height)
        c.translateBy(x: 0, y: pageSize.height)
        c.scaleBy(x: 1, y: -1)
        WatermarkRenderer.draw(config, in: c, pageSize: pageSize)
        c.restoreGState()
    }
}

/// 正文章选中框：拖动移动、点击选中
private struct BodyStampHandle: View {
    let stamp: BodyStamp
    let pageSize: CGSize
    let cellSize: CGSize
    @ObservedObject var session: DocumentSession

    @State private var startAnchor: (x: Double, y: Double)?
    @State private var dragging = false

    private var isSelected: Bool { session.selectedBodyID == stamp.id }

    private var displaySize: CGSize {
        let hPt = Unit.cmToPt(stamp.heightCm)
        let k = cellSize.width / max(pageSize.width, 1)
        let h = hPt * k
        let aspect = session.sealAsset(for: stamp.sealID)?.aspect ?? 1
        return CGSize(width: h * aspect, height: h)
    }

    var body: some View {
        let size = displaySize
        ZStack {
            RoundedRectangle(cornerRadius: 3)
                .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 1.5)
                .frame(width: size.width, height: size.height)
            if isSelected {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 9, height: 9)
                    .offset(x: size.width / 2, y: size.height / 2)
            }
        }
        .frame(width: max(size.width, 44), height: max(size.height, 44))
        .contentShape(Rectangle())
        .position(x: CGFloat(stamp.anchorX) * cellSize.width,
                  y: CGFloat(stamp.anchorY) * cellSize.height)
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    if startAnchor == nil {
                        startAnchor = (stamp.anchorX, stamp.anchorY)
                        session.beginLive()
                        session.selectedBodyID = stamp.id
                    }
                    dragging = true
                    let nx = (startAnchor?.x ?? stamp.anchorX) + Double(value.translation.width / cellSize.width)
                    let ny = (startAnchor?.y ?? stamp.anchorY) + Double(value.translation.height / cellSize.height)
                    session.moveBody(id: stamp.id, anchorX: nx, anchorY: ny, record: false)
                }
                .onEnded { _ in
                    startAnchor = nil
                    dragging = false
                    session.endLive()
                }
        )
        .onTapGesture { session.selectedBodyID = stamp.id }
        .accessibilityLabel("正文章")
    }
}

/// 底部缩略图条
struct ThumbnailStrip: View {
    @ObservedObject var session: DocumentSession
    @Binding var currentPage: Int
    var bodyWidth: CGFloat = 44

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(0..<session.pageCount, id: \.self) { i in
                        ThumbnailCell(index: i, session: session, width: bodyWidth,
                                      isCurrent: currentPage == i)
                            .id(i)
                            .onTapGesture { currentPage = i }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .onChange(of: currentPage) { _, new in
                withAnimation { proxy.scrollTo(new, anchor: .center) }
            }
        }
    }
}

private struct ThumbnailCell: View {
    let index: Int
    @ObservedObject var session: DocumentSession
    let width: CGFloat
    let isCurrent: Bool
    @State private var image: UIImage?

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                } else {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color(.secondarySystemBackground))
                }
            }
            .frame(width: width, height: width * 1.38)
            .overlay(
                RoundedRectangle(cornerRadius: 2)
                    .stroke(isCurrent ? Color.accentColor : Color.clear, lineWidth: 2)
            )
            Text("\(index + 1)")
                .font(.caption2)
                .foregroundStyle(isCurrent ? Color.accentColor : .secondary)
        }
        .task(id: "\(index)-\(session.docGeneration)") {
            image = await session.thumbnail(index: index, width: width * 2)
        }
    }
}
