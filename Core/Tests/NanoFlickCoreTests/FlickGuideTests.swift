// SPDX-License-Identifier: MIT

import Foundation
import Testing
@testable import NanoFlickCore

@Suite("フリックガイド")
struct FlickGuideTests {
    @Test("かなキーは 5 方向の文字を返し、小゛゜は中央と左右だけを返す")
    func kanaAndModifyLabels() {
        let keys = Layouts.keys(.kana, needsGlobe: false, isComposing: false, enterLabel: "改行")
        let keyA = keys.first { $0.slot == "key0" }!
        #expect(FlickGuide.labels(for: keyA) == [
            .center: "あ", .left: "い", .up: "う", .right: "え", .down: "お",
        ])

        let keyPunct = keys.first { $0.slot == "key11" }!
        #expect(FlickGuide.labels(for: keyPunct) == [
            .center: "、", .left: "。", .up: "？", .right: "！", .down: "…",
        ])

        let keyMod = keys.first { $0.slot == "key9" }!
        #expect(FlickGuide.labels(for: keyMod) == [
            .center: "小゛゜", .left: "゛", .right: "゜",
        ])

        let keySwitch = keys.first { $0.slot == "side0" }!
        #expect(FlickGuide.labels(for: keySwitch) == [
            .center: "数英", .left: "123", .right: "ABC",
        ])
    }

    @Test("英字キーは大文字シフトを反映し、割り当てのない方向と非フリックキーを省く")
    func abcAndNonFlickKeys() {
        let keys = Layouts.keys(.abc, needsGlobe: false, isComposing: false, enterLabel: "改行")
        let keyAbc = keys.first { $0.slot == "key1" }!
        #expect(FlickGuide.labels(for: keyAbc) == [.center: "a", .left: "b", .up: "c"])

        var upper = LetterCase()
        upper.press(at: 1)
        #expect(FlickGuide.labels(for: keyAbc, letterCase: upper) == [.center: "A", .left: "B", .up: "C"])

        let keyShift = keys.first { $0.slot == "key9" }!
        #expect(FlickGuide.labels(for: keyShift).isEmpty)

        let keyDelete = keys.first { $0.slot == "delete" }!
        #expect(FlickGuide.labels(for: keyDelete).isEmpty)

        let qwerty = Layouts.keys(.qwerty, needsGlobe: false, isComposing: false, enterLabel: "改行", qwertyEnabled: true)
        for key in qwerty {
            #expect(FlickGuide.labels(for: key).isEmpty)
        }
    }

    @Test("中央キーの十字配置は重なりなくアンカー中心に並ぶ")
    func centerCrossLayout() {
        let labels: [FlickDirection: String] = [
            .center: "な", .left: "に", .up: "ぬ", .right: "ね", .down: "の",
        ]
        let tiles = FlickGuide.layout(
            labels: labels,
            anchor: BoardPoint(195, 140),
            keyWidth: 72,
            keyHeight: 54,
            bounds: BoardRect(0, 0, 390, 280)
        )
        let byDir = Dictionary(uniqueKeysWithValues: tiles.map { ($0.direction, $0.rect) })
        #expect(byDir.count == 5)
        let c = byDir[.center]!, l = byDir[.left]!, u = byDir[.up]!, r = byDir[.right]!, d = byDir[.down]!
        #expect(abs(c.center.x - 195) < 1e-6)
        #expect(abs(c.center.y - 140) < 1e-6)
        #expect(l.x + l.width < c.x)
        #expect(r.x > c.x + c.width)
        #expect(u.y + u.height < c.y)
        #expect(d.y > c.y + c.height)
    }

    @Test("端のキーや狭い高さでもすべてのタイルが描画範囲内に収まり重ならない")
    func edgeClampingAndTightBounds() {
        let five: [FlickDirection: String] = [
            .center: "わ", .left: "を", .up: "ん", .right: "ー", .down: "〜",
        ]
        let bounds = BoardRect(0, 0, 390, 270)
        let bottomTiles = FlickGuide.layout(
            labels: five,
            anchor: BoardPoint(195, 250),
            keyWidth: 72,
            keyHeight: 54,
            bounds: bounds
        )
        #expect(bottomTiles.count == 5)
        for tile in bottomTiles {
            #expect(tile.rect.x >= bounds.x)
            #expect(tile.rect.y >= bounds.y)
            #expect(tile.rect.x + tile.rect.width <= bounds.x + bounds.width + 1e-6)
            #expect(tile.rect.y + tile.rect.height <= bounds.y + bounds.height + 1e-6)
        }

        let leftLabels: [FlickDirection: String] = [.center: "数英", .left: "123", .right: "ABC"]
        let leftTiles = FlickGuide.layout(
            labels: leftLabels,
            anchor: BoardPoint(36, 70),
            keyWidth: 72,
            keyHeight: 54,
            bounds: bounds
        )
        #expect(leftTiles.count == 3)
        let byDir = Dictionary(uniqueKeysWithValues: leftTiles.map { ($0.direction, $0.rect) })
        #expect(byDir[.left]!.x >= 3.9)
        #expect(byDir[.left]!.x + byDir[.left]!.width < byDir[.center]!.x)

        let tightBounds = BoardRect(0, 0, 150, 110)
        let tightTiles = FlickGuide.layout(
            labels: five,
            anchor: BoardPoint(75, 55),
            keyWidth: 72,
            keyHeight: 54,
            bounds: tightBounds
        )
        for tile in tightTiles {
            #expect(tile.rect.width > 0 && tile.rect.height > 0)
            #expect(tile.rect.x >= 0 && tile.rect.x + tile.rect.width <= 150 + 1e-6)
            #expect(tile.rect.y >= 0 && tile.rect.y + tile.rect.height <= 110 + 1e-6)
        }
    }
}
