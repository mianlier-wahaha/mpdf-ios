import SwiftUI
import UIKit

enum WorkspaceMode: String, CaseIterable {
    case preview = "预览"
    case stamp = "盖章"
    case pages = "页面"
}

/// 连续滚动的页面画布：每页渲染成位图（含章与水印），盖章模式下可点选/拖动正文章
struct PageCanvasView: View {
    @ObservedObject var session: DocumentSession
    let mode: WorkspaceMode
    /// 正文章模式下用于落章的印章
    let placingSealID: UUID?
    @Binding var currentPage: Int

    @State private var scrolledID: Int?
    /// 双指缩放（仅预览模式，盖章模式要保证落点坐标精确）
    @State private var zoom: CGFloat = 1
    @State private var liveZoom: CGFloat = 1

    private var effectiveZoom: CGFloat {
        mode == .preview ? min(max(zoom * liveZoom, 1), 4) : 1
    }

    var body: some View {
        GeometryReader { geo in
            let cellW = geo.size.width - 24
            let z = effectiveZoom
            ScrollView(mode == .preview ? [.vertical, .horizontal] : .vertical) {
                LazyVStack(spacing: 12) {
                    ForEach(0..<session.pageCount, id: \.self) { i in
                        PageCell(index: i,
                                 pageSize: session.pageSizes[i],
                                 cellWidth: cellW,
                                 session: session,
                                 mode: mode,
                                 placingSealID: placingSealID)
                            .id(i)
                    }
                }
                .scrollTargetLayout()
                .padding(.vertical, 12)
                .scaleEffect(z, anchor: .topLeading)
                .frame(width: cellW * z, alignment: .topLeading)
            }
            .scrollPosition(id: $scrolledID)
            .gesture(
                MagnificationGesture()
                    .onChanged { liveZoom = $0 }
                    .onEnded { v in
                        zoom = min(max(zoom * v, 1), 4)
                        liveZoom = 1
                    }
            )
            .onTapGesture(count: 2) {
                guard mode == .preview else { return }
                withAnimation(.snappy) { zoom = 1 }
            }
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

    @State private var image: UIImage?

    private var cellHeight: CGFloat {
        cellWidth * pageSize.height / max(pageSize.width, 1)
    }

    var body: some View {
        ZStack {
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

            if mode == .stamp {
                ForEach(session.body.filter { $0.pageIndex == index }) { st in
                    BodyStampHandle(stamp: st,
                                    pageSize: pageSize,
                                    cellSize: CGSize(width: cellWidth, height: cellHeight),
                                    session: session)
                }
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
        .task(id: "\(index)-\(session.version)") {
            image = await session.pageImage(index: index, width: cellWidth)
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
        .task { image = await session.thumbnail(index: index, width: width * 2) }
    }
}
