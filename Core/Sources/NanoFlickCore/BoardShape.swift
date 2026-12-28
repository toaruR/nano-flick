// SPDX-License-Identifier: MIT

import Foundation

/// 盤面上の点。用途により正規化座標 (0...1) か pt で使う。
public struct BoardPoint: Codable, Sendable, Equatable {
    public var x: Double
    public var y: Double

    public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }

    static func + (a: BoardPoint, b: BoardPoint) -> BoardPoint { BoardPoint(a.x + b.x, a.y + b.y) }
    static func - (a: BoardPoint, b: BoardPoint) -> BoardPoint { BoardPoint(a.x - b.x, a.y - b.y) }
    static func * (a: BoardPoint, k: Double) -> BoardPoint { BoardPoint(a.x * k, a.y * k) }
    var isFinite: Bool { x.isFinite && y.isFinite }
}

public struct BoardRect: Sendable, Equatable {
    public var x, y, width, height: Double

    public init(_ x: Double, _ y: Double, _ width: Double, _ height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var center: BoardPoint { BoardPoint(x + width / 2, y + height / 2) }
}

/// ドラッグで動かす 5 点。
public enum BoardHandle: String, CaseIterable, Sendable {
    case topLeft, topRight, bottomRight, bottomLeft, center
}

/// ボタン 1 個の調整。ずれは変形前の盤面座標なので、盤面を変形しても相対位置を保つ。
public struct KeyAdjustment: Codable, Sendable, Equatable {
    public static let scaleRange = 0.6...1.6

    public var dx: Double
    public var dy: Double
    public var scale: Double

    public init(dx: Double = 0, dy: Double = 0, scale: Double = 1) {
        self.dx = dx
        self.dy = dy
        self.scale = scale
    }

    var sanitized: KeyAdjustment {
        guard dx.isFinite, dy.isFinite, scale.isFinite else { return KeyAdjustment() }
        return KeyAdjustment(
            dx: min(1, max(-1, dx)),
            dy: min(1, max(-1, dy)),
            scale: min(Self.scaleRange.upperBound, max(Self.scaleRange.lowerBound, scale))
        )
    }
}

/// 四隅・中央・各ボタンの調整で決まる盤面の形。
///
/// 単位正方形 (u, v) を四隅の双一次補間で写し、中央のずれ (bulge) を縁で 0・中央で 1 になる山で足す。
/// 縁の位置は四隅だけで、中のふくらみは中央だけで決まる。
public struct BoardShape: Codable, Sendable, Equatable {
    public static let heightRange = 0.8...1.35
    /// 盤面がどこでもこの面積比より潰れない (裏返らない) ようにする。
    private static let minimumJacobian = 0.12

    public private(set) var topLeft = BoardPoint(0, 0)
    public private(set) var topRight = BoardPoint(1, 0)
    public private(set) var bottomRight = BoardPoint(1, 1)
    public private(set) var bottomLeft = BoardPoint(0, 1)
    /// 四隅の平均から中央ハンドルまでのずれ。四隅を動かすと中央もついてくる。
    public private(set) var bulge = BoardPoint(0, 0)
    public private(set) var heightScale = 1.0
    public private(set) var keys: [String: KeyAdjustment] = [:]

    public init() {}

    /// 保存データを読む。壊れている・使えない形なら標準の形に戻す。
    public static func decode(_ data: Data?) -> BoardShape {
        guard let data, var shape = try? JSONDecoder().decode(BoardShape.self, from: data), shape.isUsable else {
            return BoardShape()
        }
        shape.setHeightScale(shape.heightScale)
        shape.keys = shape.keys.mapValues(\.sanitized)
        return shape
    }

    public func encoded() -> Data? { try? JSONEncoder().encode(self) }

    // MARK: - 四隅と中央

    public func position(of handle: BoardHandle) -> BoardPoint {
        switch handle {
        case .topLeft: topLeft
        case .topRight: topRight
        case .bottomRight: bottomRight
        case .bottomLeft: bottomLeft
        case .center: map(0.5, 0.5)
        }
    }

    /// ハンドルを動かす。盤面が潰れる・はみ出す所までは行かず、その手前で止まる。
    public mutating func move(_ handle: BoardHandle, to target: BoardPoint) {
        guard target.isFinite else { return }
        let start = position(of: handle)
        let goal = BoardPoint(min(1, max(0, target.x)), min(1, max(0, target.y)))
        var candidate = self
        candidate.set(handle, goal)
        if candidate.isUsable {
            self = candidate
            return
        }
        var low = 0.0
        var high = 1.0
        for _ in 0..<12 {
            let mid = (low + high) / 2
            candidate = self
            candidate.set(handle, start + (goal - start) * mid)
            if candidate.isUsable { low = mid } else { high = mid }
        }
        set(handle, start + (goal - start) * low)
    }

    private mutating func set(_ handle: BoardHandle, _ p: BoardPoint) {
        switch handle {
        case .topLeft: topLeft = p
        case .topRight: topRight = p
        case .bottomRight: bottomRight = p
        case .bottomLeft: bottomLeft = p
        case .center: bulge = p - (topLeft + topRight + bottomRight + bottomLeft) * 0.25
        }
    }

    public mutating func setHeightScale(_ scale: Double) {
        guard scale.isFinite else {
            heightScale = 1
            return
        }
        heightScale = min(Self.heightRange.upperBound, max(Self.heightRange.lowerBound, scale))
    }

    public mutating func resetBoard() {
        let keep = keys
        self = BoardShape()
        keys = keep
    }

    // MARK: - ボタン

    public func adjustment(for slot: String) -> KeyAdjustment { keys[slot] ?? KeyAdjustment() }

    public mutating func setAdjustment(_ adjustment: KeyAdjustment, for slot: String) {
        let next = adjustment.sanitized
        keys[slot] = next == KeyAdjustment() ? nil : next
    }

    public mutating func resetKey(_ slot: String) { keys[slot] = nil }
    public mutating func resetAllKeys() { keys = [:] }

    /// ボタンの中心を、入力エリア内の正規化座標 target へ動かす。
    public mutating func moveKey(_ slot: String, base: BoardRect, to target: BoardPoint) {
        guard target.isFinite else { return }
        var next = adjustment(for: slot)
        let current = adjustedRect(slot, base: base)
        let uv = unmap(target)
        // 端で止まったぶんを溜めない (戻すとすぐ動く)
        let halfW = current.width / 2
        let halfH = current.height / 2
        next.dx = min(1 - halfW, max(halfW, uv.x)) - base.center.x
        next.dy = min(1 - halfH, max(halfH, uv.y)) - base.center.y
        setAdjustment(next, for: slot)
    }

    /// 調整後のボタンの矩形 (変形前の盤面座標)。盤面の外へは出ない。
    public func adjustedRect(_ slot: String, base: BoardRect) -> BoardRect {
        let a = adjustment(for: slot)
        let w = min(1, base.width * a.scale)
        let h = min(1, base.height * a.scale)
        let x = min(1 - w, max(0, base.center.x + a.dx - w / 2))
        let y = min(1 - h, max(0, base.center.y + a.dy - h / 2))
        return BoardRect(x, y, w, h)
    }

    // MARK: - 変形

    /// 盤面座標 (u, v) を、入力エリア内の正規化座標へ写す。
    public func map(_ u: Double, _ v: Double) -> BoardPoint {
        let top = topLeft * (1 - u) + topRight * u
        let bottom = bottomLeft * (1 - u) + bottomRight * u
        return top * (1 - v) + bottom * v + bulge * (16 * u * (1 - u) * v * (1 - v))
    }

    /// map の偏微分。
    func derivatives(_ u: Double, _ v: Double) -> (du: BoardPoint, dv: BoardPoint) {
        let du = (topRight - topLeft) * (1 - v) + (bottomRight - bottomLeft) * v
            + bulge * (16 * (1 - 2 * u) * v * (1 - v))
        let dv = (bottomLeft - topLeft) * (1 - u) + (bottomRight - topRight) * u
            + bulge * (16 * u * (1 - u) * (1 - 2 * v))
        return (du, dv)
    }

    /// map の逆写像。盤面の外の点は、最も近い縁に寄せる。
    public func unmap(_ p: BoardPoint) -> BoardPoint {
        // 格子で最寄りを探してからニュートン法で詰める (初期値しだいで別の解へ飛ばないように)
        var best = BoardPoint(0.5, 0.5)
        var bestDistance = Double.infinity
        for i in 0...12 {
            for j in 0...12 {
                let uv = BoardPoint(Double(i) / 12, Double(j) / 12)
                let d = map(uv.x, uv.y) - p
                let distance = d.x * d.x + d.y * d.y
                if distance < bestDistance { (best, bestDistance) = (uv, distance) }
            }
        }
        for _ in 0..<12 {
            let error = map(best.x, best.y) - p
            let (du, dv) = derivatives(best.x, best.y)
            let det = du.x * dv.y - du.y * dv.x
            guard abs(det) > 1e-9 else { break }
            best = BoardPoint(
                min(1, max(0, best.x - (error.x * dv.y - error.y * dv.x) / det)),
                min(1, max(0, best.y - (du.x * error.y - du.y * error.x) / det))
            )
        }
        return best
    }

    /// 裏返り・潰れ・はみ出しがないか。
    var isUsable: Bool {
        guard [topLeft, topRight, bottomRight, bottomLeft, bulge].allSatisfy(\.isFinite) else { return false }
        for i in 0...12 {
            for j in 0...12 {
                let (u, v) = (Double(i) / 12, Double(j) / 12)
                let p = map(u, v)
                guard p.x > -1e-6, p.x < 1 + 1e-6, p.y > -1e-6, p.y < 1 + 1e-6 else { return false }
                let (du, dv) = derivatives(u, v)
                guard du.x * dv.y - du.y * dv.x >= Self.minimumJacobian else { return false }
            }
        }
        return true
    }
}

/// 画面サイズを当てはめたあとのボタンの形と当たり判定 (pt)。
public struct BoardGeometry: Sendable {
    public struct Key: Sendable {
        public let slot: String
        /// 左上から時計回りの 4 頂点。
        public let corners: [BoardPoint]
        public let center: BoardPoint
    }

    /// ボタンの外に落ちた指を最寄りのボタンに寄せる距離。
    static let reach = 24.0

    public let keys: [Key]

    public init(shape: BoardShape, slots: [(slot: String, rect: BoardRect)], width: Double, height: Double, gap: Double = 6) {
        func point(_ u: Double, _ v: Double) -> BoardPoint {
            let p = shape.map(u, v)
            return BoardPoint(p.x * width, p.y * height)
        }
        keys = slots.map { slot, base in
            let r = shape.adjustedRect(slot, base: base)
            let c = r.center
            // 隙間が画面上でどこでもほぼ gap pt になるよう、変形の伸び率で割る
            let (du, dv) = shape.derivatives(c.x, c.y)
            let lengthU = max(1, hypot(du.x * width, du.y * height))
            let lengthV = max(1, hypot(dv.x * width, dv.y * height))
            let insetU = min(r.width * 0.25, gap / 2 / lengthU)
            let insetV = min(r.height * 0.25, gap / 2 / lengthV)
            let (l, t, rt, b) = (r.x + insetU, r.y + insetV, r.x + r.width - insetU, r.y + r.height - insetV)
            return Key(slot: slot, corners: [point(l, t), point(rt, t), point(rt, b), point(l, b)], center: point(c.x, c.y))
        }
    }

    /// 指の位置のボタン。重なっていれば中心が近いほう、隙間なら縁が近いほう。
    public func slot(at p: BoardPoint) -> String? {
        let containing = keys.filter { Self.contains($0.corners, p) }
        if let hit = containing.min(by: { Self.distance($0.center, p) < Self.distance($1.center, p) }) {
            return hit.slot
        }
        let near = keys.map { ($0.slot, Self.edgeDistance($0.corners, p)) }.min { $0.1 < $1.1 }
        guard let near, near.1 <= Self.reach else { return nil }
        return near.0
    }

    private static func distance(_ a: BoardPoint, _ b: BoardPoint) -> Double { hypot(a.x - b.x, a.y - b.y) }

    private static func contains(_ polygon: [BoardPoint], _ p: BoardPoint) -> Bool {
        var inside = false
        var j = polygon.count - 1
        for i in polygon.indices {
            let (a, b) = (polygon[i], polygon[j])
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            j = i
        }
        return inside
    }

    private static func edgeDistance(_ polygon: [BoardPoint], _ p: BoardPoint) -> Double {
        var best = Double.infinity
        for i in polygon.indices {
            let a = polygon[i]
            let ab = polygon[(i + 1) % polygon.count] - a
            let ap = p - a
            let length = ab.x * ab.x + ab.y * ab.y
            let t = length > 0 ? min(1, max(0, (ap.x * ab.x + ap.y * ab.y) / length)) : 0
            best = min(best, distance(a + ab * t, p))
        }
        return best
    }
}
