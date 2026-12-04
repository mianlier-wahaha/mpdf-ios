import Foundation
import CoreGraphics

/// 把「骑缝章实例 + 正文章实例」翻译成 SealCore 的 placements（预览与导出共用，保证所见即所得）
enum StampPlanner {
    struct Plan {
        var placements: [StampPlacement]
        /// sealID → placement.sealKey（导出方需按 key 提供章图）
        var sealKeys: [UUID: Int]
        /// 缺章的 sealID（用于提示，绝不静默丢章）
        var missing: [UUID]
    }

    static func plan(pageSizes: [CGSize],
                     qifeng: [QifengInstance],
                     body: [BodyStamp],
                     seals: [UUID: SealAsset],
                     watermark: WatermarkConfig? = nil,
                     watermarkPages: ClosedRange<Int>? = nil) -> Plan {
        guard !pageSizes.isEmpty else { return Plan(placements: [], sealKeys: [:], missing: []) }

        var keys: [UUID: Int] = [:]
        var missing: [UUID] = []
        func key(for id: UUID) -> Int? {
            if let k = keys[id] { return k }
            guard seals[id] != nil else {
                if !missing.contains(id) { missing.append(id) }
                return nil
            }
            let k = keys.count
            keys[id] = k
            return k
        }

        var out: [StampPlacement] = []

        for inst in qifeng {
            guard let seal = seals[inst.sealID], let k = key(for: inst.sealID) else { continue }
            let lo = max(0, inst.firstPage)
            let hi = min(pageSizes.count - 1, inst.lastPage)
            guard hi >= lo else { continue }
            var c = QifengConfig()
            c.edge = inst.edge
            c.range = lo...hi
            // 章高按页高换算为比例（1cm = 28.3465pt）
            c.sizeRatio = Unit.cmToPt(inst.heightCm) / max(pageSizes[lo].height, 1)
            c.offset = CGFloat(inst.offset)
            c.firstPageLarger = inst.firstPageLarger
            c.firstPageRatio = CGFloat(inst.firstPageRatio)
            c.middleRatioEnabled = inst.middleRatioEnabled
            c.middleRatio = CGFloat(inst.middleRatio)
            var pls = StampGeometry.qifeng(config: c, pageSizes: pageSizes,
                                           sealAspect: seal.aspect,
                                           opacity: CGFloat(inst.opacity))
            for i in pls.indices { pls[i].sealKey = k }
            out.append(contentsOf: pls)
        }

        for st in body {
            guard st.pageIndex >= 0, st.pageIndex < pageSizes.count,
                  let seal = seals[st.sealID], let k = key(for: st.sealID) else { continue }
            var c = FullStampConfig()
            c.anchor = CGPoint(x: st.anchorX, y: st.anchorY)
            c.sizeRatio = Unit.cmToPt(st.heightCm) / max(pageSizes[st.pageIndex].height, 1)
            c.rotation = CGFloat(st.rotation)
            c.range = st.pageIndex...st.pageIndex
            var pls = StampGeometry.full(config: c, pageSizes: pageSizes,
                                         sealAspect: seal.aspect,
                                         opacity: CGFloat(st.opacity))
            for i in pls.indices { pls[i].sealKey = k }
            out.append(contentsOf: pls)
        }

        _ = watermark
        _ = watermarkPages
        return Plan(placements: out, sealKeys: keys, missing: missing)
    }
}
