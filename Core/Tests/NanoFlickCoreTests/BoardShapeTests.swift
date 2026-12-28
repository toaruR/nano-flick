// SPDX-License-Identifier: MIT

import Foundation
import Testing
@testable import NanoFlickCore

private func close(_ a: BoardPoint, _ b: BoardPoint, _ tolerance: Double = 1e-4) -> Bool {
    hypot(a.x - b.x, a.y - b.y) <= tolerance
}

@Suite("盤面の変形")
struct BoardShapeTests {
    private var warped: BoardShape {
        var s = BoardShape()
        s.move(.topLeft, to: BoardPoint(0.3, 0.1))
        s.move(.bottomLeft, to: BoardPoint(0.15, 1))
        s.move(.topRight, to: BoardPoint(0.95, 0))
        s.move(.center, to: BoardPoint(0.55, 0.6))
        return s
    }

    @Test("5 点は指定した位置に来る")
    func handlesLandWherePlaced() {
        let s = warped
        #expect(close(s.map(0, 0), BoardPoint(0.3, 0.1)))
        #expect(close(s.map(0, 1), BoardPoint(0.15, 1)))
        #expect(close(s.map(1, 0), BoardPoint(0.95, 0)))
        #expect(close(s.position(of: .center), BoardPoint(0.55, 0.6)))
    }

    @Test("中央を動かしても縁は動かない")
    func centerLeavesEdgesAlone() {
        var s = BoardShape()
        s.move(.center, to: BoardPoint(0.55, 0.45))
        for t in stride(from: 0.0, through: 1, by: 0.1) {
            #expect(close(s.map(t, 0), BoardPoint(t, 0)))
            #expect(close(s.map(1, t), BoardPoint(1, t)))
        }
    }

    @Test("逆写像で元に戻る")
    func unmapInvertsMap() {
        let s = warped
        for u in stride(from: 0.0, through: 1, by: 0.125) {
            for v in stride(from: 0.0, through: 1, by: 0.125) {
                #expect(close(s.unmap(s.map(u, v)), BoardPoint(u, v)))
            }
        }
    }

    @Test("どのハンドルをどこへ引いても、使える形のまま止まる")
    func neverFolds() {
        for handle in BoardHandle.allCases {
            for start in [BoardShape(), warped] {
                for x in stride(from: -0.5, through: 1.5, by: 0.25) {
                    for y in stride(from: -0.5, through: 1.5, by: 0.25) {
                        var s = start
                        s.move(handle, to: BoardPoint(x, y))
                        #expect(s.isUsable)
                    }
                }
            }
        }
        var s = BoardShape()
        s.move(.topLeft, to: BoardPoint(.nan, 0))
        #expect(s == BoardShape())
    }

    @Test("ボタンは指した位置に動き、端では盤面内に収まる")
    func movesKeys() {
        var s = warped
        let base = BoardRect(0.2, 0.25, 0.2, 0.25)
        let target = s.map(0.6, 0.6)
        s.moveKey("key3", base: base, to: target)
        let c = s.adjustedRect("key3", base: base).center
        #expect(close(s.map(c.x, c.y), target))

        s.moveKey("key3", base: base, to: BoardPoint(2, 2))
        let r = s.adjustedRect("key3", base: base)
        #expect(r.x + r.width <= 1 + 1e-9 && r.y + r.height <= 1 + 1e-9)
        // 変形し直しても盤面内の相対位置は同じ
        s.resetBoard()
        #expect(s.adjustedRect("key3", base: base) == r)
        s.resetKey("key3")
        #expect(s.adjustedRect("key3", base: base).center == base.center)
    }

    @Test("辺を引くと両端が同じだけ動き、縁に当たった端は止まる")
    func edgesSlide() {
        var s = BoardShape()
        s.move(.topLeft, to: BoardPoint(0.2, 0.1))
        s.move(.topRight, to: BoardPoint(0.8, 0.1))
        s.move(.top, to: BoardPoint(0.6, 0.1))
        #expect(close(s.topLeft, BoardPoint(0.3, 0.1)) && close(s.topRight, BoardPoint(0.9, 0.1)))
        #expect(s.bottomLeft == BoardPoint(0, 1) && s.bottomRight == BoardPoint(1, 1))

        s = BoardShape()
        s.move(.top, to: BoardPoint(0.7, 0))
        #expect(close(s.topLeft, BoardPoint(0.2, 0)) && close(s.topRight, BoardPoint(1, 0)))
        s.move(.left, to: BoardPoint(0.1, 0.7))
        #expect(s.isUsable)
    }

    @Test("ボタンを枠の外に置ける。盤面を変形しても動かず、押せる")
    func keysOutsideTheFrame() {
        var s = BoardShape()
        s.move(.topLeft, to: BoardPoint(0.3, 0))
        s.move(.bottomLeft, to: BoardPoint(0.3, 1))
        let base = BoardRect(0, 0, 0.2, 0.25)
        let target = BoardPoint(0.12, 0.6)
        s.moveKey("key0", base: base, to: target)
        func key() -> BoardGeometry.Key {
            BoardGeometry(shape: s, slots: [("key0", base), ("key1", BoardRect(0.2, 0.25, 0.2, 0.25))], width: 390, height: 230).keys[0]
        }
        #expect(close(key().center, BoardPoint(0.12 * 390, 0.6 * 230)))
        #expect(BoardShape.decode(s.encoded()) == s)
        s.move(.bottomLeft, to: BoardPoint(0.4, 1))
        #expect(close(key().center, BoardPoint(0.12 * 390, 0.6 * 230)))
        #expect(BoardGeometry(shape: s, slots: [("key0", base)], width: 390, height: 230).slot(at: key().center) == "key0")

        // 入力エリアからは出ない
        for x in [-1.0, 0, 0.5, 2] {
            for y in [-1.0, 0, 0.5, 2] {
                s.moveKey("key0", base: base, to: BoardPoint(x, y))
                #expect(key().corners.allSatisfy { $0.x >= -1e-6 && $0.x <= 390 + 1e-6 && $0.y >= -1e-6 && $0.y <= 230 + 1e-6 })
            }
        }
        // 枠の中へ戻せば、また盤面と一緒に動く
        s.moveKey("key0", base: base, to: BoardPoint(0.7, 0.5))
        #expect(s.adjustment(for: "key0").outside == nil)
    }

    @Test("枠が入力エリアいっぱいなら、端へ引いても枠の中に置く")
    func fullBoardKeepsKeysInside() {
        var s = BoardShape()
        for x in [-1.0, 0.4, 2] {
            for y in [-1.0, 0.4, 2] {
                s.moveKey("key0", base: BoardRect(0, 0, 0.2, 0.25), to: BoardPoint(x, y))
                #expect(s.adjustment(for: "key0").outside == nil)
            }
        }
    }

    @Test("保存と読み込み。壊れたデータは標準に戻る")
    func persistence() {
        var s = warped
        s.setAdjustment(KeyAdjustment(dx: 0.05, dy: -0.02, scale: 1.2), for: "space")
        s.setHeightScale(1.2)
        #expect(BoardShape.decode(s.encoded()) == s)
        #expect(BoardShape.decode(nil) == BoardShape())
        #expect(BoardShape.decode(Data("{}".utf8)) == BoardShape())
        let folded = String(decoding: BoardShape().encoded()!, as: UTF8.self)
            .replacingOccurrences(of: #""topLeft":{"x":0,"y":0}"#, with: #""topLeft":{"x":1,"y":1}"#)
            .replacingOccurrences(of: #""topLeft":{"y":0,"x":0}"#, with: #""topLeft":{"x":1,"y":1}"#)
        #expect(folded.contains(#""topLeft":{"x":1,"y":1}"#))
        #expect(BoardShape.decode(Data(folded.utf8)) == BoardShape())
    }

    @Test("変形・移動・拡大後も、ボタンの中心を押せばそのボタンになる")
    func hitTesting() {
        var s = warped
        s.setAdjustment(KeyAdjustment(dx: 0.03, dy: 0.02, scale: 0.8), for: "key4")
        for id in LayoutId.allCases {
            let keys = Layouts.keys(id, needsGlobe: true, isComposing: false, enterLabel: "改行").map { (slot: $0.slot, rect: $0.rect) }
            let g = BoardGeometry(shape: s, slots: keys, width: 390, height: 230)
            for key in g.keys { #expect(g.slot(at: key.center) == key.slot) }
            // 盤面の外の余白は反応しない
            #expect(g.slot(at: BoardPoint(0, 0)) == nil)
        }
        // 標準の形では隙間に落ちた指もどれかのボタンになる
        let keys = Layouts.keys(.kana, needsGlobe: true, isComposing: false, enterLabel: "改行").map { (slot: $0.slot, rect: $0.rect) }
        let g = BoardGeometry(shape: BoardShape(), slots: keys, width: 390, height: 230)
        for x in stride(from: 0.0, through: 390, by: 13) {
            for y in stride(from: 0.0, through: 230, by: 11.5) { #expect(g.slot(at: BoardPoint(x, y)) != nil) }
        }
    }
}
