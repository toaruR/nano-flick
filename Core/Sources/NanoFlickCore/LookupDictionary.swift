// SPDX-License-Identifier: MIT

import Foundation

/// キーのバイト順に並んだ「キー TAB 残り」の表。メモリに写さず、ファイルのまま二分探索する。
struct SortedTable {
    private let data: Data

    init?(url: URL) {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped), !data.isEmpty else { return nil }
        self.data = data
    }

    /// キーが一致する行の、残りの部分。
    func values(for key: String) -> [String] {
        rows(from: key) { $0.elementsEqual($1) }.map(\.value)
    }

    func rows(withPrefix prefix: String) -> [(key: String, value: String)] {
        rows(from: prefix) { $0.starts(with: $1) }
    }

    private func rows(from key: String, while matches: (Slice<UnsafeRawBufferPointer>, [UInt8]) -> Bool) -> [(key: String, value: String)] {
        let key = Array(key.utf8)
        guard !key.isEmpty else { return [] }
        return data.withUnsafeBytes { bytes in
            var found: [(key: String, value: String)] = []
            var at = Self.lowerBound(bytes, key)
            while at < bytes.count {
                let end = Self.end(of: at, in: bytes)
                let tab = bytes[at..<end].firstIndex(of: 9) ?? end
                guard matches(bytes[at..<tab], key) else { break }
                found.append((String(decoding: bytes[at..<tab], as: UTF8.self),
                              String(decoding: bytes[min(tab + 1, end)..<end], as: UTF8.self)))
                at = end + 1
            }
            return found
        }
    }

    func forEachRow(_ body: (_ key: Substring, _ value: Substring) -> Void) {
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            guard let tab = line.firstIndex(of: "\t") else { continue }
            body(line[..<tab], line[line.index(after: tab)...])
        }
    }

    private static func end(of start: Int, in bytes: UnsafeRawBufferPointer) -> Int {
        bytes[start...].firstIndex(of: 10) ?? bytes.count
    }

    /// キー以上の最初の行の先頭。
    private static func lowerBound(_ bytes: UnsafeRawBufferPointer, _ key: [UInt8]) -> Int {
        var low = 0, high = bytes.count
        while low < high {
            var start = (low + high) / 2
            while start > low, bytes[start - 1] != 10 { start -= 1 }
            let end = end(of: start, in: bytes)
            let tab = bytes[start..<end].firstIndex(of: 9) ?? end
            if bytes[start..<tab].lexicographicallyPrecedes(key) { low = min(end + 1, high) } else { high = start }
        }
        return low
    }
}

/// 変換エンジンの外で引く辞書。英訳、国名、絵文字、顔文字、意味、部首、英単語、読みの補正。無いファイルの分は何も返さない。
public final class LookupDictionary {
    private let translations, countries, emoji, meanings, radicals, kanjiParts, english, kaomoji, emojiGroups, corrections: SortedTable?
    private let readingIndex: ReadingIndex?
    private let lexicon: Lexicon?

    public convenience init(directory: URL, lexicon: Lexicon? = nil) {
        self.init(directory: directory, lexicon: lexicon,
                  readingIndex: ReadingIndex(url: directory.appendingPathComponent("reading-index.bin")))
    }

    init(directory: URL, lexicon: Lexicon?, readingIndex: ReadingIndex?) {
        func table(_ name: String) -> SortedTable? { SortedTable(url: directory.appendingPathComponent(name + ".tsv")) }
        translations = table("translations")
        countries = table("countries")
        emoji = table("emoji")
        meanings = table("meanings")
        radicals = table("radicals")
        kanjiParts = table("kanji-parts")
        english = table("english")
        kaomoji = table("kaomoji")
        emojiGroups = table("emoji-groups")
        corrections = table("corrections")
        self.lexicon = lexicon
        self.readingIndex = readingIndex
    }

    /// 変換結果に添える候補。surfaces は上位の変換結果で、前にあるものほど優先する。
    func extras(reading: String, surfaces: [String]) -> [String] {
        var words: [String] = [], signs: [String] = []
        for surface in surfaces {
            for row in translations?.values(for: surface) ?? [] {
                let columns = row.split(separator: "\t", maxSplits: 1)
                if columns.count == 2, columns[0] == reading { words += columns[1].split(separator: ";").map(String.init) }
            }
            words += Self.items(countries, surface)
            signs += Self.items(emoji, surface)
        }
        var seen = Set<String>()
        let texts = words.filter { seen.insert($0).inserted }.prefix(8)
        return Array(texts) + Array(signs.filter { seen.insert($0).inserted }.prefix(40))
    }

    func kaomoji(_ reading: String) -> [String] { kaomoji?.values(for: reading) ?? [] }

    /// 種類 key の絵文字のうち、版が maxVersion までのもの。
    func emojiList(_ key: String, maxVersion: Double) -> [String] {
        (emojiGroups?.values(for: key) ?? []).compactMap { row in
            let columns = row.split(separator: "\t")
            guard columns.count == 2, let version = Double(columns[0]), version <= maxVersion else { return nil }
            return String(columns[1])
        }
    }

    /// 誤って打った読みを直したもの。`isWord` は、打った読みにもふつうの語がある。
    func correctionRows(_ typed: String) -> [(reading: String, text: String, isWord: Bool)] {
        if let readingIndex, let lexicon {
            return readingIndex.correctionRows(typed: typed, lexicon: lexicon)
        }
        return (corrections?.values(for: typed) ?? []).compactMap { row in
            let columns = row.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            return columns.count == 3 ? (columns[0], columns[1], columns[2] == "*") : nil
        }
    }

    /// 印を省いた読み全体に一致する通常辞書の語。
    @MainActor
    func baseMatches(_ typed: String, suffix: String = "", lexicon overrideLexicon: Lexicon? = nil) -> [ConversionMemory.Prediction] {
        readingIndex?.baseMatches(typed: typed, suffix: suffix, lexicon: overrideLexicon ?? lexicon) ?? []
    }

    func meaning(of surface: String) -> String? { meanings?.values(for: surface).first }

    /// 「ごんべんにふるとり」のような、部首の呼び名を「に」でつないだ読みから漢字を探す。よく使う順。
    func kanji(byRadicals reading: String) -> [String] {
        guard let radicals, let kanjiParts else { return [] }
        let characters = Array(reading)
        /// at から後ろの分け方。要素の集まりと、部首だけの呼び名 (ふだんの語でないもの) を含むか。
        func split(_ at: Int, depth: Int) -> [(parts: Set<Character>, isRadical: Bool)] {
            guard depth < 4 else { return [] }
            var found: [(parts: Set<Character>, isRadical: Bool)] = []
            for end in at + 1...characters.count where end == characters.count || characters[end] == "に" && end + 1 < characters.count {
                let names = radicals.values(for: String(characters[at..<end])).map { $0.split(separator: "\t", omittingEmptySubsequences: false) }
                guard !names.isEmpty else { continue }
                let rest = end == characters.count ? [(parts: [], isRadical: false)] : split(end + 1, depth: depth + 1)
                for name in names {
                    for tail in rest { found.append((tail.parts.union(name[0]), tail.isRadical || name.last == "*")) }
                }
            }
            return found
        }
        // 「きにかける」のような、ふだんの文を部首とみなさない
        let choices = characters.isEmpty ? [] : split(0, depth: 0).filter(\.isRadical).map(\.parts)
        guard !choices.isEmpty else { return [] }
        var found: [String] = []
        kanjiParts.forEachRow { kanji, parts in
            guard found.count < 80 else { return }
            let parts = Set(parts)
            if choices.contains(where: { $0.isSubset(of: parts) }) { found.append(String(kanji)) }
        }
        return found
    }

    /// 打ちかけの英単語の続き。よく使う語、短い語の順。大文字は打ったとおりに残す。
    func completions(of word: String) -> [String] {
        guard word.count >= 2, let english else { return [] }
        let isUpper = word == word.uppercased()
        return english.rows(withPrefix: word.lowercased())
            .filter { $0.key.count > word.count }
            .map { (key: $0.key, level: Int($0.value) ?? 99) }
            .sorted { ($0.level, $0.key.count, $0.key) < ($1.level, $1.key.count, $1.key) }
            .prefix(20)
            .map { row in
                let rest = String(row.key.dropFirst(word.count))
                return word + (isUpper ? rest.uppercased() : rest)
            }
    }

    private static func items(_ table: SortedTable?, _ key: String) -> [String] {
        (table?.values(for: key) ?? []).flatMap { $0.split(separator: ";").map(String.init) }
    }
}

/// 候補を 100 件ずつに分ける。
public struct CandidatePages: Equatable {
    public static let size = 100
    public private(set) var first = 0
    public private(set) var total = 0

    public init() {}

    public var range: Range<Int> { first..<min(first + Self.size, total) }
    public var hasPrevious: Bool { first > 0 }
    public var hasNext: Bool { first + Self.size < total }

    /// 候補が変わった。選んでいる候補のページを出す。
    public mutating func update(total: Int, selected: Int?, isNew: Bool) {
        self.total = total
        if isNew || first >= total { first = 0 }
        if let selected, !range.contains(selected) { first = selected / Self.size * Self.size }
    }

    public mutating func turn(by pages: Int) {
        let next = first + pages * Self.size
        if next >= 0, next < total { first = next }
    }
}
