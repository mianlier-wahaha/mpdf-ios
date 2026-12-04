import Foundation
import CoreGraphics

// MARK: - 单位换算

enum Unit {
    /// 1 cm = 72 / 2.54 pt
    static let ptPerCm: CGFloat = 28.3465
    static func cmToPt(_ cm: Double) -> CGFloat { CGFloat(cm) * ptPerCm }
}

// MARK: - 印章

struct SealAsset: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    /// 物理尺寸（cm），决定盖章后的实际打印大小
    var widthCm: Double
    var heightCm: Double
    /// Application Support/Seals/ 下的 PNG 文件名
    var fileName: String
    var order: Int = 0

    var aspect: CGFloat { CGFloat(widthCm / max(heightCm, 0.01)) }
}

// MARK: - 骑缝章实例

struct QifengInstance: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var sealID: UUID
    var edge: SeamEdge = .right
    var firstPage: Int = 0
    var lastPage: Int = 0
    /// 沿缝（垂直）偏移，归一化到页高：0 = 页面垂直居中，正值向下、负值向上
    var offset: Double = 0
    var firstPageLarger: Bool = true
    var firstPageRatio: Double = 0.25
    var middleRatioEnabled: Bool = true
    var middleRatio: Double = 0.05
    /// 章高（cm）；骑缝章尺寸按当前文档页高换算为比例
    var heightCm: Double
    var opacity: Double = 0.9

    var range: ClosedRange<Int> { firstPage...lastPage }
}

// MARK: - 正文章实例

struct BodyStamp: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var sealID: UUID
    var pageIndex: Int
    /// 章中心归一化位置，原点左上
    var anchorX: Double
    var anchorY: Double
    var heightCm: Double
    /// 顺时针角度
    var rotation: Double = 0
    var opacity: Double = 0.92
}

// MARK: - 文档

struct DocumentItem: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    /// App Documents 目录下的文件名
    var fileName: String
    var displayName: String
    var pageCount: Int
    var openedAt: Date
    /// 是否已盖章落盘（未保存修改时为 true）
    var isDirty: Bool = false
}

/// 一次可撤销的编辑快照
struct StampSnapshot: Codable, Equatable {
    var qifeng: [QifengInstance]
    var body: [BodyStamp]
}
