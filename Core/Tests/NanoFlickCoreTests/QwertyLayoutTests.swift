// SPDX-License-Identifier: MIT

import Foundation
import Testing
@testable import NanoFlickCore

@Suite("QWERTY 配列と設定")
struct QwertyLayoutTests {
    @Test("設定の初期値はオフで、古い保存データからも読める")
    func settingsDefaultAndRoundTrip() throws {
        #expect(KeyboardSettings().qwerty == false)

        let legacy = Data(#"{"showsStatus":true,"clicks":false,"haptics":true,"predictsNext":false}"#.utf8)
        let decodedLegacy = try JSONDecoder().decode(KeyboardSettings.self, from: legacy)
        #expect(decodedLegacy.qwerty == false)
        #expect(decodedLegacy.showsStatus == true)

        var enabled = KeyboardSettings()
        enabled.qwerty = true
        let roundTripped = try JSONDecoder().decode(KeyboardSettings.self, from: enabled.data)
        #expect(roundTripped.qwerty == true)
    }

    @Test("QWERTY 有効時だけ英字の行き先が QWERTY になる")
    func flickEnglishTargetFollowsSetting() {
        let kanaOff = Layouts.keys(.kana, needsGlobe: false, isComposing: false, enterLabel: "改行", qwertyEnabled: false)
        let sideOff = kanaOff.first { $0.slot == "side0" }
        #expect(sideOff?.action(for: .center) == .switchLayout(.number))
        #expect(sideOff?.action(for: .right) == .switchLayout(.abc))

        let numberOff = Layouts.keys(.number, needsGlobe: false, isComposing: false, enterLabel: "改行", qwertyEnabled: false)
        #expect(numberOff.first { $0.slot == "side0" }?.action(for: .center) == .switchLayout(.abc))

        let kanaOn = Layouts.keys(.kana, needsGlobe: false, isComposing: false, enterLabel: "改行", qwertyEnabled: true)
        let sideOn = kanaOn.first { $0.slot == "side0" }
        #expect(sideOn?.action(for: .center) == .switchLayout(.number))
        #expect(sideOn?.action(for: .right) == .switchLayout(.qwerty))

        let numberOn = Layouts.keys(.number, needsGlobe: false, isComposing: false, enterLabel: "改行", qwertyEnabled: true)
        #expect(numberOn.first { $0.slot == "side0" }?.action(for: .center) == .switchLayout(.qwerty))
    }

    @Test("QWERTY 英字配列は 4 段で構成され、かな復帰と数字切替を持つ")
    func qwertyAlphaStructure() {
        for needsGlobe in [false, true] {
            let keys = Layouts.keys(.qwerty, needsGlobe: needsGlobe, isComposing: false, enterLabel: "改行", qwertyEnabled: true)
            #expect(keys.count == (needsGlobe ? 35 : 34))
            #expect(keys.first { $0.slot == "qAt" }?.action == .text("@"))
            #expect(keys.first { $0.slot == "qKana" }?.action == .switchLayout(.kana))
            #expect(keys.first { $0.slot == "qKana" }?.label == "あいう")
            #expect(keys.first { $0.slot == "qMode" }?.action == .switchLayout(.qwertyNumber))
            #expect(keys.first { $0.slot == "qMode" }?.label == "123")
            #expect(keys.first { $0.slot == "qShift" }?.action == .shift)
            #expect(keys.first { $0.slot == "qDelete" }?.action == .delete)
            #expect((keys.first { $0.slot == "qGlobe" } != nil) == needsGlobe)

            let letters = keys.compactMap { key -> String? in
                guard case .text(let s) = key.action, s.count == 1, s >= "a", s <= "z" else { return nil }
                return s
            }
            #expect(letters.joined() == "qwertyuiopasdfghjklzxcvbnm")
            assertValidRows(keys)
        }
    }

    @Test("QWERTY 数字・記号配列はシフト前後で ASCII 記号を網羅し、英字・かなへ戻せる")
    func qwertyNumberAndShiftCoverAsciiSymbols() {
        let numbers = Layouts.keys(.qwertyNumber, needsGlobe: false, isComposing: false, enterLabel: "改行",
                                   qwertyEnabled: true, qwertyNumberShift: false)
        let symbols = Layouts.keys(.qwertyNumber, needsGlobe: false, isComposing: false, enterLabel: "改行",
                                   qwertyEnabled: true, qwertyNumberShift: true)
        #expect(numbers.count == 34)
        #expect(symbols.count == 34)
        #expect(numbers.first { $0.slot == "qShift" }?.label == "#+=")
        #expect(symbols.first { $0.slot == "qShift" }?.label == "123")
        #expect(numbers.first { $0.slot == "qKana" }?.action == .switchLayout(.kana))
        #expect(numbers.first { $0.slot == "qMode" }?.action == .switchLayout(.qwerty))
        #expect(symbols.first { $0.slot == "qMode" }?.action == .switchLayout(.qwerty))

        assertValidRows(numbers)
        assertValidRows(symbols)

        let texts = Set((numbers + symbols).compactMap { key -> String? in
            if case .text(let s) = key.action { s } else { nil }
        })
        for digit in "0123456789" {
            #expect(texts.contains(String(digit)))
        }
        let asciiSymbols = "!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~"
        for symbol in asciiSymbols {
            #expect(texts.contains(String(symbol)), "missing symbol: \(symbol)")
        }
    }

    @Test("標準矩形の盤面で全 QWERTY キーに当たり判定が通る")
    func qwertyGeometryHitsEveryKey() {
        let keys = Layouts.keys(.qwerty, needsGlobe: true, isComposing: false, enterLabel: "改行", qwertyEnabled: true)
        let geometry = BoardGeometry(shape: BoardShape(), slots: keys.map { ($0.slot, $0.rect) }, width: 390, height: 228, gap: 3)
        for key in geometry.keys {
            #expect(geometry.slot(at: key.center) == key.slot)
        }
    }

    private func assertValidRows(_ keys: [FlickKey]) {
        // 0.5 列刻みの 20 × 4 マスで重なりがないことを確かめる
        var cells = Set<Int>()
        for key in keys {
            #expect(key.rect.x >= -1e-9 && key.rect.x + key.rect.width <= 1 + 1e-9)
            #expect(key.rect.y >= -1e-9 && key.rect.y + key.rect.height <= 1 + 1e-9)
            #expect(key.flicks.isEmpty)
            for y in 0..<Int((key.rect.height * 4).rounded()) {
                for x in 0..<Int((key.rect.width * 20).rounded()) {
                    let cell = (Int((key.rect.y * 4).rounded()) + y) * 20 + Int((key.rect.x * 20).rounded()) + x
                    #expect(cells.insert(cell).inserted, "overlap at \(key.slot)")
                }
            }
        }
        let row3Width = keys.filter { abs($0.rect.y - 0.75) < 1e-6 }.reduce(0.0) { $0 + $1.rect.width }
        #expect(abs(row3Width - 1.0) < 1e-6)
    }
}
