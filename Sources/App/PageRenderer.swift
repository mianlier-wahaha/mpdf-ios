import Foundation
import UIKit
@preconcurrency import PDFKit
@preconcurrency import CoreGraphics

/// 页面渲染：把「PDF 页 + 章 + 水印」画成位图，供预览与缩略图使用。
/// 绘制顺序与 PDFExporter 完全一致（原页 → 水印 → 章），保证所见即所得。
enum PageRenderer {

    /// 渲染入参整体跨队列传递；内部对象（CGPDFDocument / PDFDocument / CGImage）均只读使用
    struct Input: @unchecked Sendable {
        var cgDoc: CGPDFDocument
        var kitDoc: PDFDocument?
        var pageIndex: Int
        var scale: CGFloat
        var placements: [StampPlacement]
        var seals: [Int: CGImage]
        var watermark: WatermarkConfig?
    }

    static func render(_ input: Input) -> UIImage? {
        guard !Task.isCancelled else { return nil }
        guard let page = input.cgDoc.page(at: input.pageIndex + 1) else { return nil }
        let (angle, size, mb) = PageBox.rotationAndSize(of: page)
        guard size.width > 1, size.height > 1 else { return nil }

        let w = Int((size.width * input.scale).rounded())
        let h = Int((size.height * input.scale).rounded())
        guard w > 0, h > 0,
              let ctx = CGContext(data: nil, width: w, height: h,
                                  bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }

        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: input.scale, y: input.scale)

        // 原页：有注释层时走 PDFKit 压平（内容+注释一起绘，/Rotate 由 PDFKit 处理）
        if let kitPage = input.kitDoc?.page(at: input.pageIndex), !kitPage.annotations.isEmpty {
            kitPage.draw(with: .mediaBox, to: ctx)
        } else {
            ctx.saveGState()
            PageBox.applyDisplayTransform(angle: angle, mediaBox: mb, in: ctx)
            ctx.drawPDFPage(page)
            ctx.restoreGState()
        }

        // 画完底页后可能被取消（列表已滚走 / 参数已变），丢弃结果省掉后续合成
        guard !Task.isCancelled else { return nil }

        if let wm = input.watermark {
            WatermarkRenderer.draw(wm, in: ctx, pageSize: size)
        }

        for pl in input.placements.sorted(by: { $0.source.minX < $1.source.minX }) {
            guard let img = input.seals[pl.sealKey] else { continue }
            PDFExporter.drawPlacement(pl, seal: img, in: ctx)
        }

        guard let out = ctx.makeImage() else { return nil }
        return UIImage(cgImage: out, scale: UIScreen.main.scale, orientation: .up)
    }

    /// 导出单页 PNG 数据
    static func pngData(_ input: Input) -> Data? {
        render(input)?.pngData()
    }
}
