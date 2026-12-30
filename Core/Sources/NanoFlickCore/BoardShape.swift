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
    var clamped: BoardPoint { BoardPoint(min(1, max(0, x)), min(1, max(0, y))) }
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

/// ドラッグで動かす 9 点。四隅、中央と、辺を曲げたり滑らせたりする四辺の中ほど。
public enum BoardHandle: String, CaseIterable, Sendable {
    case topLeft, topRight, bottomRight, bottomLeft, center
    case top, right, bottom, left

    public var isEdge: Bool {
        switch self {
        case .top, .right, .bottom, .left: true
        default: false
        }
    }
}

/// ボタン 1 個の調整。ずれは変形前の盤面座標なので、盤面を変形しても相対位置を保つ。
public struct KeyAdjustment: Codable, Sendable, Equatable {
    public static let scaleRange = 0.6...1.6

    public var dx: Double
    public var dy: Double
    public var scale: Double
    /// 盤面の枠の外に置いたときの中心 (入力エリア内の正規化座標)。盤面を変形しても動かない。
    public var outside: BoardPoint?

    public init(dx: Double = 0, dy: Double = 0, scale: Double = 1, outside: BoardPoint? = nil) {
        self.dx = dx
        self.dy = dy
        self.scale = scale
        self.outside = outside
    }

    var sanitized: KeyAdjustment {
        guard dx.isFinite, dy.isFinite, scale.isFinite else { return KeyAdjustment() }
        return KeyAdjustment(
            dx: min(1, max(-1, dx)),
            dy: min(1, max(-1, dy)),
            scale: min(Self.scaleRange.upperBound, max(Self.scaleRange.lowerBound, scale)),
            outside: outside.flatMap { $0.isFinite ? $0.clamped : nil }
        )
    }
}

/// 四辺の反り。両端を結ぶ線から辺の中ほどまでのずれで、上下の辺は縦、左右の辺は横にだけ曲がる。
struct EdgeBow: Codable, Sendable, Equatable {
    var top = 0.0, right = 0.0, bottom = 0.0, left = 0.0

    var isFinite: Bool { top.isFinite && right.isFinite && bottom.isFinite && left.isFinite }
}

/// 四隅・四辺・中央・各ボタンの調整で決まる盤面の形。
///
/// 単位正方形 (u, v) を四隅の双一次補間で写し、四辺の反りを放物線で、中央のずれ (bulge) を縁で 0・中央で 1 になる山で足す。
/// 縁の位置は四隅と反りだけで、中のふくらみは中央だけで決まる。
public struct BoardShape: Codable, Sendable, Equatable {
    public static let heightRange = 0.7...1.55
    /// 盤面がどこでもこの面積比より潰れない (裏返らない) ようにする。
    private static let minimumJacobian = 0.12

    public private(set) var topLeft = BoardPoint(0, 0)
    public private(set) var topRight = BoardPoint(1, 0)
    public private(set) var bottomRight = BoardPoint(1, 1)
    public private(set) var bottomLeft = BoardPoint(0, 1)
    /// 四辺が真っすぐなら nil。反りのない頃の保存データも読めるように省略可能にしている。
    private var bow: EdgeBow?
    /// 四隅と四辺で決まる中央から、中央ハンドルまでのずれ。四隅や四辺を動かすと中央もついてくる。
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
        case .top: map(0.5, 0)
        case .right: map(1, 0.5)
        case .bottom: map(0.5, 1)
        case .left: map(0, 0.5)
        }
    }

    /// ハンドルを動かす。盤面が潰れる・はみ出す所までは行かず、その手前で止まる。
    public mutating func move(_ handle: BoardHandle, to target: BoardPoint) {
        guard target.isFinite else { return }
        let start = position(of: handle)
        let goal = target.clamped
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
        case .center: bulge = bulge + p - map(0.5, 0.5)
        // 辺に沿った動きは両端を滑らせ、直角の動きは辺を曲げる
        case .top:
            let d = p - position(of: .top)
            slide(\.topLeft, \.topRight, by: BoardPoint(d.x, 0))
            bend(\.top, by: d.y)
        case .right:
            let d = p - position(of: .right)
            slide(\.topRight, \.bottomRight, by: BoardPoint(0, d.y))
            bend(\.right, by: d.x)
        case .bottom:
            let d = p - position(of: .bottom)
            slide(\.bottomLeft, \.bottomRight, by: BoardPoint(d.x, 0))
            bend(\.bottom, by: d.y)
        case .left:
            let d = p - position(of: .left)
            slide(\.topLeft, \.bottomLeft, by: BoardPoint(0, d.y))
            bend(\.left, by: d.x)
        }
    }

    /// 真っすぐに近ければ、ちょうど真っすぐにする。
    private mutating func bend(_ edge: WritableKeyPath<EdgeBow, Double>, by d: Double) {
        guard d != 0 else { return }
        var next = bow ?? EdgeBow()
        next[keyPath: edge] += d
        if abs(next[keyPath: edge]) < 0.02 { next[keyPath: edge] = 0 }
        bow = next == EdgeBow() ? nil : next
    }

    /// 辺の両端を同じだけ動かす。入力エリアの縁に当たった端はそこで止まり、もう一方だけが動く。
    private mutating func slide(_ a: WritableKeyPath<BoardShape, BoardPoint>, _ b: WritableKeyPath<BoardShape, BoardPoint>, by d: BoardPoint) {
        self[keyPath: a] = (self[keyPath: a] + d).clamped
        self[keyPath: b] = (self[keyPath: b] + d).clamped
    }

    /// 盤面全体をずらす。`self` は、ずらし始めたときの形。
    ///
    /// 空きのある向きには、形を保ったまま縁まで動く。初めから縁に付いている向きには、反対側の辺を寄せて幅や高さを縮める。
    public func shifted(by d: BoardPoint) -> BoardShape {
        guard d.isFinite else { return self }
        let steps = (0...12).map { Double($0) / 12 }
        let points = steps.flatMap { u in steps.map { map(u, $0) } }
        /// 形を保って動ける量と、縁に付いているために縮める量。
        func split(_ value: Double, _ positions: [Double]) -> (move: Double, squeeze: Double) {
            let room = max(0, value > 0 ? 1 - positions.max()! : positions.min()!)
            guard room >= 0.02 else { return (0, value) }
            return (min(room, max(-room, value)), 0)
        }
        let x = split(d.x, points.map(\.x)), y = split(d.y, points.map(\.y))
        let move = BoardPoint(x.move, y.move)
        var next = self
        for corner in Self.corners { next[keyPath: corner] = (next[keyPath: corner] + move).clamped }
        next.keys = keys.mapValues { key in
            var key = key
            key.outside = key.outside.map { ($0 + move).clamped }
            return key
        }
        func squeezed(_ k: Double) -> BoardShape {
            var shape = next
            for corner in Self.corners {
                shape[keyPath: corner] = (shape[keyPath: corner] + BoardPoint(x.squeeze, y.squeeze) * k).clamped
            }
            return shape
        }
        guard x.squeeze != 0 || y.squeeze != 0 else { return next.isUsable ? next : self }
        if squeezed(1).isUsable { return squeezed(1) }
        var low = 0.0, high = 1.0
        for _ in 0..<12 {
            let mid = (low + high) / 2
            if squeezed(mid).isUsable { low = mid } else { high = mid }
        }
        return low > 0 ? squeezed(low) : next.isUsable ? next : self
    }

    private static var corners: [WritableKeyPath<BoardShape, BoardPoint>] { [\.topLeft, \.topRight, \.bottomRight, \.bottomLeft] }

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

    /// ボタンの中心を、入力エリア内の正規化座標 target へ動かす。盤面の枠に収まらなければ、枠の外に置く。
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
        next.outside = nil
        func fits(_ p: BoardPoint, _ uv: BoardPoint) -> Bool {
            let gap = map(uv.x, uv.y) - p
            return hypot(gap.x, gap.y) < 1e-3 && abs(uv.x - 0.5) <= 0.5 - halfW + 1e-3 && abs(uv.y - 0.5) <= 0.5 - halfH + 1e-3
        }
        if !fits(target, uv) {
            // 入力エリアの縁で止めた結果、枠に収まるなら枠の中に置く
            let center = outsideFrame(target, width: current.width, height: current.height).center
            if !fits(center, unmap(center)) { next.outside = center }
        }
        setAdjustment(next, for: slot)
    }

    /// 枠の外に置いたボタンの中心と、中心から右・下の辺までの向きと長さ。最寄りの縁の傾きに合わせ、入力エリアからは出さない。
    func outsideFrame(_ target: BoardPoint, width: Double, height: Double) -> (center: BoardPoint, right: BoardPoint, down: BoardPoint) {
        let uv = unmap(target)
        let (du, dv) = derivatives(min(1 - width / 2, max(width / 2, uv.x)), min(1 - height / 2, max(height / 2, uv.y)))
        let right = du * (width / 2), down = dv * (height / 2)
        let x = min(0.5, abs(right.x) + abs(down.x)), y = min(0.5, abs(right.y) + abs(down.y))
        return (BoardPoint(min(1 - x, max(x, target.x)), min(1 - y, max(y, target.y))), right, down)
    }

    /// 調整後のボタンの矩形 (変形前の盤面座標)。盤面の外へは出ない。枠の外に置いたボタンでは大きさだけを使う。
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
        var p = top * (1 - v) + bottom * v + bulge * (16 * u * (1 - u) * v * (1 - v))
        if let bow {
            p.x += 4 * v * (1 - v) * (bow.left * (1 - u) + bow.right * u)
            p.y += 4 * u * (1 - u) * (bow.top * (1 - v) + bow.bottom * v)
        }
        return p
    }

    /// map の偏微分。
    func derivatives(_ u: Double, _ v: Double) -> (du: BoardPoint, dv: BoardPoint) {
        var du = (topRight - topLeft) * (1 - v) + (bottomRight - bottomLeft) * v
            + bulge * (16 * (1 - 2 * u) * v * (1 - v))
        var dv = (bottomLeft - topLeft) * (1 - u) + (bottomRight - topRight) * u
            + bulge * (16 * u * (1 - u) * (1 - 2 * v))
        if let bow {
            du.x += 4 * v * (1 - v) * (bow.right - bow.left)
            du.y += 4 * (1 - 2 * u) * (bow.top * (1 - v) + bow.bottom * v)
            dv.x += 4 * (1 - 2 * v) * (bow.left * (1 - u) + bow.right * u)
            dv.y += 4 * u * (1 - u) * (bow.bottom - bow.top)
        }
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
        guard [topLeft, topRight, bottomRight, bottomLeft, bulge].allSatisfy(\.isFinite), bow?.isFinite ?? true else { return false }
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
        /// ボタンの間の隙間を含めた 4 頂点。となりのボタンとは縁が重なる。
        let cell: [BoardPoint]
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
            if let outside = shape.adjustment(for: slot).outside {
                let frame = shape.outsideFrame(outside, width: r.width, height: r.height)
                func full(_ p: BoardPoint) -> BoardPoint { BoardPoint(p.x * width, p.y * height) }
                func side(_ p: BoardPoint) -> BoardPoint {
                    let whole = full(p)
                    return whole * max(0.5, 1 - gap / 2 / max(1, hypot(whole.x, whole.y)))
                }
                func corners(_ a: BoardPoint, _ b: BoardPoint) -> [BoardPoint] { [center - a - b, center + a - b, center + a + b, center - a + b] }
                let center = BoardPoint(frame.center.x * width, frame.center.y * height)
                return Key(slot: slot, corners: corners(side(frame.right), side(frame.down)), center: center,
                           cell: corners(full(frame.right), full(frame.down)))
            }
            let c = r.center
            // 隙間が画面上でどこでもほぼ gap pt になるよう、変形の伸び率で割る
            let (du, dv) = shape.derivatives(c.x, c.y)
            let lengthU = max(1, hypot(du.x * width, du.y * height))
            let lengthV = max(1, hypot(dv.x * width, dv.y * height))
            let insetU = min(r.width * 0.25, gap / 2 / lengthU)
            let insetV = min(r.height * 0.25, gap / 2 / lengthV)
            let (l, t, rt, b) = (r.x + insetU, r.y + insetV, r.x + r.width - insetU, r.y + r.height - insetV)
            return Key(slot: slot, corners: [point(l, t), point(rt, t), point(rt, b), point(l, b)], center: point(c.x, c.y),
                       cell: [point(r.x, r.y), point(r.x + r.width, r.y), point(r.x + r.width, r.y + r.height), point(r.x, r.y + r.height)])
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

    static func edgeDistance(_ polygon: [BoardPoint], _ p: BoardPoint) -> Double {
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
