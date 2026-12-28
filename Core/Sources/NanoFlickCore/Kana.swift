// SPDX-License-Identifier: MIT

import Foundation

public enum Kana {
    private static let cycles = [
        "あぁ", "いぃ", "うぅゔ", "えぇ", "おぉ", "かが", "きぎ", "くぐ", "けげ", "こご",
        "さざ", "しじ", "すず", "せぜ", "そぞ", "ただ", "ちぢ", "つっづ", "てで", "とど",
        "はばぱ", "ひびぴ", "ふぶぷ", "へべぺ", "ほぼぽ", "やゃ", "ゆゅ", "よょ",
    ].map(Array.init)

    /// 「小゛゜」キーで次になる字。
    public static func next(after c: Character) -> Character? {
        for cycle in cycles {
            if let i = cycle.firstIndex(of: c) { return cycle[(i + 1) % cycle.count] }
        }
        return nil
    }

    /// その字を打つのに押すキーと、「小゛゜」を押す回数。
    public static func base(of c: Character) -> (Character, Int)? {
        for cycle in cycles {
            if let i = cycle.firstIndex(of: c) { return (cycle[0], i) }
        }
        return nil
    }

    public static func isKana(_ c: Character) -> Bool {
        c == "ー" || ("ぁ"..."ゖ").contains(c)
    }

    /// ひらがなとカタカナだけの語。
    static func isAllKana(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { (0x3041...0x3096).contains($0.value) || (0x30A1...0x30FC).contains($0.value) }
    }

    static func isKanji(_ c: Character) -> Bool {
        c == "々" || c.unicodeScalars.first!.properties.isIdeographic
    }

    public static func katakana(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map {
            (0x3041...0x3096).contains($0.value) ? Unicode.Scalar($0.value + 0x60)! : $0
        }))
    }
}
