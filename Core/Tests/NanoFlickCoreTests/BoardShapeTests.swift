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
