// SPDX-License-Identifier: MIT

import Foundation

public enum KanaMark: Character, Sendable {
    case dakuten = "゛", handakuten = "゜"
}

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

    /// 濁点か半濁点を付けた字。付かない字と、もう付いている字は nil。
    public static func adding(_ mark: KanaMark, to c: Character) -> Character? {
        let marked = mark == .dakuten ? "ゔがぎぐげござじずぜぞだぢづでどばびぶべぼ" : "ぱぴぷぺぽ"
        guard let cycle = cycles.first(where: { $0.contains(c) }),
              let result = cycle.first(where: { marked.contains($0) }), result != c else { return nil }
        return result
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

    static func isASCIIAlphanumeric(_ c: Character) -> Bool {
        c.isASCII && (c.isLetter || c.isNumber)
    }

    /// 数字配列で打った月は、変換器が使えないときも候補に出す。
    static func monthOptions(_ reading: String) -> [String] {
        let suffix = reading.hasSuffix("がつ") ? "がつ" : "月"
        guard reading.hasSuffix(suffix) else { return [] }
        let digits = reading.dropLast(suffix.count)
        guard let month = Int(digits), (1...12).contains(month), String(month) == digits else { return [] }
        let kanji = ["一", "二", "三", "四", "五", "六", "七", "八", "九", "十", "十一", "十二"]
        return ["\(month)月", kanji[month - 1] + "月"]
    }

    /// 読みに混ぜた英数字などを打ったとおりに残す変換を先に並べる。どれもなければ読みのままを先頭にする。
    static func keepingLiterals(_ reading: String, in results: [String]) -> [String] {
        func isLiteral(_ c: Character) -> Bool { !isKana(c) && !"、。？！…".contains(c) }
        var runs: [String] = [], run = ""
        for c in reading + "、" {
            if isLiteral(c) { run.append(c) } else if !run.isEmpty { runs.append(run); run = "" }
        }
        guard !runs.isEmpty, !results.isEmpty else { return results }
        var kept: [String] = [], changed: [String] = []
        for text in results {
            var rest = text[...]
            let keeps = runs.allSatisfy { run in
                guard let found = rest.range(of: run, options: .literal) else { return false }
                rest = rest[found.upperBound...]
                return true
            }
            if keeps { kept.append(text) } else { changed.append(text) }
        }
        return (kept.isEmpty ? [reading] : kept) + changed
    }

    /// ひらがなとカタカナだけの語。
    static func isAllKana(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { (0x3041...0x3096).contains($0.value) || (0x30A1...0x30FC).contains($0.value) }
    }

    static func isKanji(_ c: Character) -> Bool {
        c == "々" || c.unicodeScalars.first!.properties.isIdeographic
    }

    static func hiragana(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map {
            (0x30A1...0x30F6).contains($0.value) ? Unicode.Scalar($0.value - 0x60)! : $0
        }))
    }

    public static func katakana(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map {
            (0x3041...0x3096).contains($0.value) ? Unicode.Scalar($0.value + 0x60)! : $0
        }))
    }
}
