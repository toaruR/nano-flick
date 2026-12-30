// SPDX-License-Identifier: MIT

import Foundation
import Testing
@testable import NanoFlickCore

/// lexicon.dict と同じ形の、小さな辞書を作る。
func makeLexicon(_ words: [String: [(text: String, cost: Int32)]], magic: String = "MTSMDICT") -> Lexicon? {
    let rows = words.sorted { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }
    var readings = Data(), surfaces = Data(), readingEnds: [Int] = [0], surfaceEnds: [Int] = [0]
    var starts: [Int] = [0], entries = Data()
    func append(_ n: Int, to data: inout Data) { withUnsafeBytes(of: UInt32(n).littleEndian) { data.append(contentsOf: $0) } }
    for (reading, items) in rows {
        readings.append(contentsOf: reading.utf8)
        readingEnds.append(readings.count)
        for item in items {
            append(surfaceEnds.count - 1, to: &entries)
            withUnsafeBytes(of: item.cost.littleEndian) { entries.append(contentsOf: $0) }
            surfaces.append(contentsOf: item.text.utf8)
            surfaceEnds.append(surfaces.count)
        }
        starts.append(surfaceEnds.count - 1)
    }
    var data = Data(magic.utf8)
    for n in [2, 60, 16, rows.count, surfaceEnds.count - 1, surfaceEnds.count - 1, readings.count, surfaces.count] + [Int](repeating: 0, count: 6) { append(n, to: &data) }
    for n in readingEnds + starts + Array(starts.dropFirst()) { append(n, to: &data) }
    data.append(entries)
    for n in surfaceEnds { append(n, to: &data) }
    data.append(readings)
    data.append(Data(count: (4 - readings.count % 4) % 4))
    data.append(surfaces)
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("lexicon-\(UUID()).dict")
    defer { try? FileManager.default.removeItem(at: url) }
    try! data.write(to: url)
    return Lexicon(url: url)
}

@Suite struct NearKanaTests {
    private let keys = Layouts.keys(.kana, needsGlobe: true, isComposing: true, enterLabel: "改行")
    private var kana: Set<String> { Set(keys.filter(\.isKana).map(\.slot)) }

    /// 標準の形では、1 つのキーが 100 × 100 になる。
    private func board(_ shape: BoardShape = BoardShape(), size: Double = 1) -> BoardGeometry {
        BoardGeometry(shape: shape, slots: keys.map { ($0.slot, $0.rect) }, width: 500 * size, height: 400 * size)
    }

    @Test func onlyKanaKeysAreNeighbors() {
        #expect(kana == Set((0...10).filter { $0 != 9 }.map { "key\($0)" }))
        let ya = keys.first { $0.slot == "key7" }!
        #expect(ya.nearKana(for: .up, weight: 0.1) == NearKana("ゆ", weight: 0.1))
        #expect(ya.nearKana(for: .left, weight: 0.1) == nil) // 「
    }

    @Test func weightFollowsTheDistanceToTheBoundary() {
        func near(_ slot: String, _ x: Double, _ y: Double) -> (slot: String, weight: Double)? { board().neighbor(of: slot, at: BoardPoint(x, y), among: kana) }
        let right = near("key0", 194, 50), below = near("key0", 150, 94)
        #expect(right?.slot == "key1" && abs(right!.weight - 0.175) < 1e-6)
        #expect(below?.slot == "key3" && abs(below!.weight - 0.175) < 1e-6)
        #expect(near("key1", 200, 50)?.slot == "key0")
        #expect(near("key4", 298, 150)?.slot == "key5")
        #expect(near("key0", 150, 50) == nil)  // 中央
        #expect(near("key0", 102, 50) == nil)  // 数英キー
        #expect(near("key6", 150, 298) == nil) // 小゛゜
        #expect(near("key10", 298, 350) == nil) // 句読点
        #expect(near("key11", 302, 350) == nil)
    }

    @Test func weightIsRelativeToTheKeySize() {
        let small = board().neighbor(of: "key4", at: BoardPoint(294, 150), among: kana)
        let large = board(size: 2).neighbor(of: "key4", at: BoardPoint(588, 300), among: kana)
        #expect(small?.slot == "key5" && large?.slot == "key5" && abs(small!.weight - large!.weight) < 1e-6)
    }

    @Test func warpedBoardUsesTheVisibleBoundary() {
        var shape = BoardShape()
        shape.move(.topLeft, to: BoardPoint(0.3, 0.1))
        shape.move(.bottomRight, to: BoardPoint(0.8, 0.9))
        let g = board(shape), cell = g.keys.first { $0.slot == "key4" }!
        #expect(g.neighbor(of: "key4", at: (cell.cell[1] + cell.cell[2]) * 0.5, among: kana)?.slot == "key5")
        #expect(g.neighbor(of: "key4", at: (cell.cell[0] + cell.cell[3]) * 0.5, among: kana)?.slot == "key3")
        #expect(g.neighbor(of: "key4", at: cell.center, among: kana) == nil)
    }

    @Test func movedKeysMustBothBeClose() {
        // 右のキーを離すと、間が空いて境目ではなくなる
        func near(_ dx: Double, _ x: Double) -> String? {
            var shape = BoardShape()
            shape.setAdjustment(KeyAdjustment(dx: dx, dy: 0, scale: 1), for: "key5")
            return board(shape).neighbor(of: "key4", at: BoardPoint(x, 150), among: ["key4", "key5"])?.slot
        }
        #expect(near(0.008, 296) == "key5")  // 4 の隙間
        #expect(near(0.04, 296) == nil)      // 20 の隙間
        #expect(near(-0.008, 298) == "key5") // 少し重なる
        #expect(near(-0.08, 298) == nil)     // 深く重なる
    }

    @Test func lexiconFindsTheMostUsedWord() {
        let lexicon = makeLexicon(["にほん": [("二本", 4000), ("日本", 2000)], "にほんご": [("日本語", 3000)], "にの": [("荷野", 9000)], "あ": [("亜", 5000)]])!
        #expect(lexicon.word(for: "にほん") == "日本" && lexicon.word(for: "あ") == "亜" && lexicon.word(for: "にほんご") == "日本語")
        #expect(lexicon.word(for: "にの") == nil) // めったに使わない語
        #expect(lexicon.word(for: "にほ") == nil && lexicon.word(for: "ん") == nil && lexicon.word(for: "") == nil)
        #expect(lexicon.isStart("にほ") && lexicon.isStart("にほん") && !lexicon.isStart("にほんご") && !lexicon.isStart("ん"))
        #expect(makeLexicon([:], magic: "BADMAGIC") == nil)
    }
}
