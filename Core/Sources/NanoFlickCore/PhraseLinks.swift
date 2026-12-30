// SPDX-License-Identifier: MIT

import Foundation

/// 読みと表記の組。文か文節。
public struct Phrase: Equatable, Sendable {
    public var reading: String
    public var text: String

    public init(reading: String, text: String) {
        self.reading = reading
        self.text = text
    }
}

/// 続けて確定した文と文節のつながり。何も打っていないときに、次に来そうなものを出すのに使う。
///
/// 文は確定と同時につなぐ。文節は、エンジンが分け終えてから、確定した順につなぐ。
@MainActor
public final class PhraseLinks {
    enum Kind: String, Codable { case sentence, phrase }

    struct Link: Codable, Equatable {
        let kind: Kind
        /// 直前の文か文節の表記。
        let before: String
        let reading: String
        let text: String
        /// よく続けて使うほど大きい。
        var strength: Int
    }

    private struct Saved: Codable {
        let version: Int
        let links: [Link]
    }

    /// 1 回の確定。
    private struct Commit {
        let id: Int
        /// 直前の確定とつながっていない。
        let isFirst: Bool
        let sentences: [Phrase]
        /// 文節に分け終えるまでは nil。
        var phrases: [Phrase]?
    }

    /// 覚えたつながりと、次につなぐ相手。
    private struct State {
        /// 古い順。
        var links: [Link] = []
        /// 直前の文。なければ、つながりが切れているか、長くて覚えない文だった。
        var lastSentence: String?
        /// 文節に分け終えた分の、最後の文節。
        var lastPhrase: String?
        /// 消したつながり。⌫ で確定を取り消して覚え直すときに、戻らないようにする。
        var forgotten: [Forgotten] = []

        func forgets(_ commit: Commit, _ kind: Kind, _ before: String, _ text: String) -> Bool {
            forgotten.contains { commit.id <= $0.id && $0.kind == kind && $0.before == before && $0.text == text }
        }
    }

    private struct Forgotten {
        /// 消したときの、いちばん新しい確定。これより後に使えば、また覚える。
        let id: Int
        let kind: Kind
        let before: String
        let text: String
    }

    static let version = 1
    static let sentenceLimit = 300
    static let phraseLimit = 500
    /// 上限を低くして、使うものが変わったら早く入れ替わるようにする。
    static let maxStrength = 5
    static let maxSentences = 3
    static let maxPhrases = 2

    /// 取り消せる確定の数。
    static let undoLimit = 8

    var links: [Link] { state.links }
    /// 覚えた内容が変わった。保存する中身を渡す。
    public var onChange: ((Data) -> Void)?

    private var state = State()
    /// `recent` より前までの状態。取り消すときは、ここから覚え直す。
    private var base = State()
    /// 取り消せるように残してある確定。古い順。
    private var recent: [Commit] = []
    /// `recent` のうち、文節をつなぎ終えた数。
    private var linked = 0
    private var nextId = 0
    /// 次の確定は、直前の確定とつながらない。
    private var isBroken = true

    public init(_ data: Data? = nil) { load(data) }

    /// 保存した内容に置き換える。壊れているか、知らない版なら空にする。
    public func load(_ data: Data?) {
        let saved = data.flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        restart(with: saved.flatMap { $0.version == Self.version ? $0.links : nil } ?? [])
    }

    public var isEmpty: Bool { links.isEmpty }

    /// すべて忘れる。文節に分けている途中のものも、覚えない。
    public func clear() {
        restart(with: [])
        save()
    }

    /// 今出している続きを忘れる。次に続けて使えば、また覚える。
    func forget(_ text: String) {
        let gone = [(Kind.sentence, state.lastSentence), (.phrase, state.lastPhrase)].compactMap { kind, before in
            before.map { Forgotten(id: nextId, kind: kind, before: $0, text: text) }
        }
        func isGone(_ link: Link) -> Bool { gone.contains { $0.kind == link.kind && $0.before == link.before && $0.text == link.text } }
        state.links.removeAll(where: isGone)
        state.forgotten += gone
        base.links.removeAll(where: isGone)
        base.forgotten += gone
        save()
    }

    private func restart(with links: [Link]) {
        base = State(links: links)
        state = base
        recent = []
        linked = 0
        isBroken = true
    }

    // MARK: - 覚える

    /// 送信やカーソルの移動などで、次の確定が直前の確定の続きではなくなった。
    public func breakChain() { isBroken = true }

    /// 確定した。文のつながりを覚え、文節に分けた結果を `resolve` に渡すときの番号を返す。番号ごとに必ず 1 回渡すこと。
    public func commit(_ reading: String, as text: String) -> Int {
        nextId += 1
        let commit = Commit(id: nextId, isFirst: isBroken, sentences: Self.sentences(reading, text))
        isBroken = false
        recent.append(commit)
        if Self.linkSentences(of: commit, in: &state) { save() }
        settleOld()
        return nextId
    }

    /// 確定したものを文節に分け終えた。分けられなければ空。順番が前後して届いても、確定した順につなぐ。
    public func resolve(_ id: Int, phrases: [Phrase]) {
        guard let place = recent.firstIndex(where: { $0.id == id }) else { return }
        recent[place].phrases = phrases
        if linkResolved() { save() }
        settleOld()
    }

    /// いちばん新しい確定を消した。覚えたつながりを取り消し、その前の確定の続きに戻す。古くて取り消せなければ false。
    public func undo(_ id: Int) -> Bool {
        guard let last = recent.last, last.id == id else { return false }
        recent.removeLast()
        isBroken = last.isFirst
        state = base
        linked = 0
        for commit in recent { _ = Self.linkSentences(of: commit, in: &state) }
        _ = linkResolved()
        save()
        return true
    }

    private func linkResolved() -> Bool {
        var isChanged = false
        while linked < recent.count, recent[linked].phrases != nil {
            if Self.linkPhrases(of: recent[linked], in: &state) { isChanged = true }
            linked += 1
        }
        return isChanged
    }

    /// 古い確定は、取り消せないものとして片付ける。文節をつなぎ終えていないものは残す。
    private func settleOld() {
        while recent.count > Self.undoLimit, linked > 0 {
            let old = recent.removeFirst()
            linked -= 1
            _ = Self.linkSentences(of: old, in: &base)
            _ = Self.linkPhrases(of: old, in: &base)
        }
        // 覚え直す確定が残っていないものは、もう要らない
        let oldest = recent.first?.id ?? .max
        state.forgotten.removeAll { $0.id < oldest }
        base.forgotten.removeAll { $0.id < oldest }
    }

    private static func linkSentences(of commit: Commit, in state: inout State) -> Bool {
        var isChanged = false
        if commit.isFirst { state.lastSentence = nil }
        for sentence in commit.sentences {
            if let last = state.lastSentence, !state.forgets(commit, .sentence, last, sentence.text), learn(.sentence, after: last, sentence, in: &state.links) { isChanged = true }
            // 長い文は、次の文の手がかりとしても残さない
            state.lastSentence = sentence.reading.count <= ConversionMemory.maxReading ? sentence.text : nil
        }
        return isChanged
    }

    private static func linkPhrases(of commit: Commit, in state: inout State) -> Bool {
        var isChanged = false
        let phrases = commit.phrases ?? []
        if commit.isFirst || phrases.isEmpty { state.lastPhrase = nil }
        for phrase in phrases.map(withoutMarks) where !phrase.text.isEmpty {
            if let last = state.lastPhrase, !state.forgets(commit, .phrase, last, phrase.text), learn(.phrase, after: last, phrase, in: &state.links) { isChanged = true }
            state.lastPhrase = phrase.reading.count <= ConversionMemory.maxReading ? phrase.text : nil
        }
        return isChanged
    }

    /// 覚える価値がなければ、何もせず false を返す。
    private static func learn(_ kind: Kind, after before: String, _ next: Phrase, in links: inout [Link]) -> Bool {
        guard !next.reading.isEmpty, next.reading.count <= ConversionMemory.maxReading, next.text != before,
              !ConversionMemory.isHiragana(next.text) || next.text.count >= ConversionMemory.minKana else { return false }
        var strength = 0
        links = links.compactMap { link in
            guard link.kind == kind, link.before == before else { return link }
            if link.text == next.text {
                strength = link.strength
                return nil
            }
            var other = link
            other.strength = max(1, link.strength - 1)
            return other
        }
        links.append(Link(kind: kind, before: before, reading: next.reading, text: next.text, strength: min(maxStrength, strength + 1)))
        // 1 件ずつ足すので、あふれるのも 1 件
        let limit = kind == .sentence ? sentenceLimit : phraseLimit
        if links.count(where: { $0.kind == kind }) > limit, let oldest = links.firstIndex(where: { $0.kind == kind }) {
            links.remove(at: oldest)
        }
        return true
    }

    private func save() {
        if let data = try? JSONEncoder().encode(Saved(version: Self.version, links: links)) { onChange?(data) }
    }

    // MARK: - 出す

    /// 直前の確定に続きそうなもの。文の続き、文節の続きの順に並べる。
    /// 文節の続きは、直前の確定を分け終えてから後ろに加わる。先に出した文の続きは動かない。
    public var continuations: [Phrase] {
        guard !isBroken else { return [] }
        let sentences = state.lastSentence.map { best(.sentence, after: $0, Self.maxSentences) } ?? []
        let phrases = linked == recent.count ? state.lastPhrase.map { best(.phrase, after: $0, Self.maxPhrases + sentences.count) } ?? [] : []
        return sentences + phrases.filter { phrase in !sentences.contains { $0.text == phrase.text } }.prefix(Self.maxPhrases)
    }

    /// 強い順。同じ強さなら新しい順。
    private func best(_ kind: Kind, after before: String, _ count: Int) -> [Phrase] {
        links.enumerated()
            .filter { $0.element.kind == kind && $0.element.before == before }
            .sorted { ($0.element.strength, $0.offset) > ($1.element.strength, $1.offset) }
            .prefix(count)
            .map { Phrase(reading: $0.element.reading, text: $0.element.text) }
    }

    // MARK: - 分ける

    /// 「。！？」で文に分ける。読みと表記で文の数が違えば、分けずに 1 つとみなす。
    private static func sentences(_ reading: String, _ text: String) -> [Phrase] {
        func split(_ whole: String) -> [String] {
            whole.split(whereSeparator: ConversionMemory.sentenceEnds.contains).map(String.init)
        }
        let readings = split(reading), texts = split(text)
        let parts = readings.count == texts.count ? zip(readings, texts).map { Phrase(reading: $0, text: $1) } : [Phrase(reading: reading, text: text)]
        return parts.map(withoutMarks).filter { !$0.text.isEmpty }
    }

    /// 終わりの句読点は、そのつど違うので外す。
    private static func withoutMarks(_ phrase: Phrase) -> Phrase {
        func trim(_ text: String) -> String {
            String(text.reversed().drop { ConversionMemory.marks.contains($0) }.reversed())
        }
        return Phrase(reading: trim(phrase.reading), text: trim(phrase.text))
    }
}
