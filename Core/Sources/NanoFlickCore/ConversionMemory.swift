// SPDX-License-Identifier: MIT

import Foundation

/// 前に選んだ表記。同じ読みを次に打ったときに、最初の候補にする。かなのまま確定したことも覚える。
@MainActor
public final class ConversionMemory {
    struct Entry: Codable, Equatable {
        let reading: String
        let text: String
        /// 選ばれなかった、元の変換。文の中で置き換える場所を探すのに使う。
        let plain: String
    }

    static let limit = 1000
    /// これより長い読みは覚えない。同じ文をまた打つことは少なく、打った文章をなるべく残さないため。
    static let maxReading = 24

    /// 古い順。
    private(set) var entries: [Entry] = []
    /// 覚えた内容が変わった。保存する中身を渡す。
    public var onChange: ((Data) -> Void)?

    public init(_ data: Data? = nil) { load(data) }

    /// 保存した内容に置き換える。壊れていれば空にする。
    public func load(_ data: Data?) {
        entries = data.flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    public func text(for reading: String) -> String? { entries.last { $0.reading == reading }?.text }

    public func learn(_ reading: String, as text: String, insteadOf plain: String) {
        guard !reading.isEmpty, !text.isEmpty, reading.count <= Self.maxReading else { return }
        // 今選んだ表記を別の表記に変えてしまう古い記憶は、忘れる
        entries.removeAll { $0.reading == reading || Self.replace($0, in: text, reading: reading) != text }
        entries.append(Entry(reading: reading, text: text, plain: plain))
        entries.removeFirst(max(0, entries.count - Self.limit))
        save()
    }

    public var isEmpty: Bool { entries.isEmpty }

    /// すべて忘れる。
    public func clear() {
        entries = []
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) { onChange?(data) }
    }

    /// かなのまま確定した語を、文の中でもかなにする (「私は」→「わたしは」)。
    public func keepingKana(_ text: String, reading: String) -> String {
        entries.reduce(text) { Kana.isAllKana($1.text) ? Self.replace($1, in: $0, reading: reading) : $0 }
    }

    /// 文の中の語を、前に選んだ漢字などに替えたもの。同音語は文によって違うので、最初の候補にはしない。
    public func replacingWords(_ text: String, reading: String) -> String {
        entries.reduce(text) { Self.replace($1, in: $0, reading: reading) }
    }

    /// 語の切れ目とみなす、すぐ前の字。
    private static let boundaries = Set("はがをにへとでものやか、。！？…「」 \u{3000}")

    /// 読みと元の変換が 1 か所ずつあり、別の語の一部ではなさそうなときだけ置き換える。
    private static func replace(_ entry: Entry, in text: String, reading: String) -> String {
        guard entry.reading.count > 1, entry.plain != entry.text, !Kana.isAllKana(entry.plain) || entry.plain.count > 2,
              let place = onlyRange(of: entry.plain, in: text), onlyRange(of: entry.reading, in: reading) != nil else { return text }
        if place.lowerBound > text.startIndex, !boundaries.contains(text[text.index(before: place.lowerBound)]) { return text }
        if place.upperBound < text.endIndex, Kana.isKanji(text[place.upperBound]) { return text }
        return text.replacingCharacters(in: place, with: entry.text)
    }

    private static func onlyRange(of part: String, in text: String) -> Range<String.Index>? {
        guard !part.isEmpty, let first = text.range(of: part, options: .literal),
              text.range(of: part, options: .literal, range: first.upperBound..<text.endIndex) == nil else { return nil }
        return first
    }
}
