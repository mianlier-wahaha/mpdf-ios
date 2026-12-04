import Foundation
import UIKit
import CoreGraphics

/// 印章图处理：白底转透明 + 统一 RGBA
enum SealImageProcessor {
    /// whiteness = (min(r,g,b) + (255-(max-min))) / 2，高于阈值的像素按渐变带变透明
    /// 与 macOS 版算法一致（阈值 150 + tolerance，渐变带 45）
    static func makeTransparent(cg: CGImage, tolerance: Double) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: cg.width, height: cg.height,
                                  bitsPerComponent: 8, bytesPerRow: cg.width * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        guard let buf = ctx.data else { return nil }
        let p = buf.bindMemory(to: UInt8.self, capacity: cg.width * cg.height * 4)
        let count = cg.width * cg.height * 4
        let threshold = 150.0 + tolerance
        let fade = 45.0
        for i in stride(from: 0, to: count, by: 4) {
            // 源图已透明的像素保持原样（相册 PNG 常自带透明通道，否则会被算成不透明黑块）
            if p[i + 3] < 8 { continue }
            let r = Double(p[i]), g = Double(p[i + 1]), b = Double(p[i + 2])
            let mn = min(r, g, b), mx = max(r, g, b)
            let whiteness = (mn + (255.0 - (mx - mn))) / 2
            let alpha = max(0, min(255, ((threshold - whiteness) / fade * 255)))
            p[i + 3] = UInt8(alpha)
        }
        return ctx.makeImage()
    }

    /// 统一转为 8bit RGBA（保证像素操作稳定）
    static func normalizedRGBA(_ cg: CGImage) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: cg.width, height: cg.height,
                                  bitsPerComponent: 8, bytesPerRow: cg.width * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        return ctx.makeImage()
    }

    /// 限制最大边长，避免超大照片拖慢渲染与内存
    static func downscaled(_ cg: CGImage, maxSide: CGFloat = 1600) -> CGImage? {
        let side = max(cg.width, cg.height)
        guard side > Int(maxSide) else { return normalizedRGBA(cg) }
        let k = maxSide / CGFloat(side)
        let w = Int(CGFloat(cg.width) * k), h = Int(CGFloat(cg.height) * k)
        guard let ctx = CGContext(data: nil, width: w, height: h,
                                  bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }
}

extension UIImage {
    var cgImageNormalized: CGImage? {
        if let cg = cgImage { return cg }
        guard let ci = ciImage else { return nil }
        let ctx = CIContext()
        return ctx.createCGImage(ci, from: ci.extent)
    }
}
