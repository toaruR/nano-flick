// SPDX-License-Identifier: MIT

import Foundation

/// 前に選んだ表記。同じ読みを次に打ったときに、最初の候補にする。かなのまま確定したことも覚える。
@MainActor
public final class ConversionMemory {
    struct Entry: Codable, Equatable, Sendable {
        let reading: String
        let text: String
        /// 選ばれなかった、元の変換。文の中で置き換える場所を探すのに使う。
        let plain: String
        /// false なら、選ばずに確定した語。予測にだけ使う。前の版で保存したものにはなく、どれも選んだ語。
        var isChosen: Bool?
        /// 2 つ以上の文節でできている。分からなければ nil。
        var isSentence: Bool?

        /// 分からないものは、読みの長さで決める。
        var countsAsSentence: Bool { isSentence ?? (reading.count > 8) }
    }

    /// 読みの途中で出す、前に使った語。
    struct Prediction: Equatable {
        /// 今の未確定の全体と置き換える文字。
        let text: String
        /// `text` の全体の読み。
        let reading: String
        let entry: Entry
    }

    static let limit = 1000
    /// これより長い読みは覚えない。同じ文をまた打つことは少なく、打った文章をなるべく残さないため。
    nonisolated static let maxReading = 24
    /// かなのまま使った語を覚える、最短の長さ。
    static let minKana = 3
    /// 選ばずに確定した語を覚える数。語と文は別々に数える。
    static let wordLimit = 500
    static let sentenceLimit = 300
    /// 予測を出し始める読みの長さと、出す数。文は長くて場所を取るので、少し打ってから出す。
    static let sentenceTyped = 3
    static let maxWords = 3
    static let maxSentences = 2

    /// 古い順。
    private(set) var entries: [Entry] = []
    /// 覚えた内容が変わった。保存する中身を渡す。
    public var onChange: ((Data) -> Void)?

    public init(_ data: Data? = nil) { load(data) }

    /// 保存した内容に置き換える。壊れていれば空にする。
    public func load(_ data: Data?) {
        entries = data.flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    public func text(for reading: String) -> String? { entries.last { $0.reading == reading && $0.isChosen != false }?.text }

    public func learn(_ reading: String, as text: String, insteadOf plain: String, isSentence: Bool? = nil) {
        guard !reading.isEmpty, !text.isEmpty, reading.count <= Self.maxReading else { return }
        // 今選んだ表記を別の表記に変えてしまう古い記憶は、忘れる
        entries.removeAll { $0.reading == reading || Self.replace($0, in: text, reading: reading) != text }
        entries.append(Entry(reading: reading, text: text, plain: plain, isSentence: isSentence))
        trim()
        save()
    }

    /// 確定した文字を、予測のために覚える。中の語と文節も 1 つずつ覚える。同じ読みの最初の候補は変えない。
    /// `clauses` は同じ読みをエンジンが分けたもの。分けられなければ空。
    func use(_ reading: String, as text: String, clauses: [Clause]) {
        guard !text.isEmpty else { return }
        // アドレスの途中で切ったものは、覚えても使えない
        let parts = MailDomain.isPlainAddress(reading) ? [] : parts(of: reading, clauses)
        let phrases = Self.phrases(parts)
        // 別の候補を選んだときは、分けた表記が確定したものと違う。文節の数だけを使う
        if parts.count > 1, parts.map(\.text).joined() == text {
            for part in parts where !Self.isHiragana(part.text) || part.text.count >= Self.minKana { add(part.reading, part.text, isSentence: false) }
            for phrase in phrases { add(phrase.reading, phrase.text, isSentence: false) }
        }
        let isAsciiWord = !reading.isEmpty && reading.allSatisfy { Kana.isASCIIAlphanumeric($0) || $0 == "'" || $0 == "-" || $0 == "_" }
        add(reading, text, isSentence: isAsciiWord ? false : (parts.isEmpty ? nil : phrases.count > 1))
        trim()
        save()
    }

    /// 確定した文字を、予測に使う文節に分ける。確定した表記がエンジンの分けたものと違えば空。
    public func phrases(_ reading: String, as text: String, clauses: [Clause]) -> [Phrase] {
        let parts = parts(of: reading, clauses)
        return parts.map(\.text).joined() == text ? Self.phrases(parts) : []
    }

    private func parts(of reading: String, _ clauses: [Clause]) -> [Phrase] {
        var rest = Substring(reading)
        return clauses.map { clause in
            let kana = String(rest.prefix(clause.length))
            rest = rest.dropFirst(clause.length)
            return Phrase(reading: kana, text: keepingKana(clause.text, reading: kana))
        }
    }

    /// また使った語を、いちばん新しいものにする。
    func use(_ entry: Entry) {
        // 登録した語から来たものは、選んだ表記として覚えていることを知らない
        let known = entries.last { $0.reading == entry.reading && $0.text == entry.text }
        entries.removeAll { $0.reading == entry.reading && $0.text == entry.text }
        entries.append(known ?? entry)
        trim()
        save()
    }

    /// ユーザー辞書から消した語を忘れる。
    public func forget(_ words: [UserDictionary.Word]) {
        let count = entries.count
        entries.removeAll { entry in words.contains { $0.reading == entry.reading && $0.text == entry.text } }
        if entries.count != count { save() }
    }

    /// 長押しで選んだ候補の元になった語を忘れる。
    func forget(_ forgotten: [Entry]) {
        let count = entries.count
        entries.removeAll { entry in forgotten.contains { $0.reading == entry.reading && $0.text == entry.text } }
        if entries.count != count { save() }
    }

    /// 覚えている中の、同じ語。
    func known(_ reading: String, _ text: String) -> [Entry] { entries.filter { $0.reading == reading && $0.text == text } }

    /// 直した候補の元になった語。直した候補は、覚えた語に助詞を付けていることがある。
    func known(_ entry: Entry) -> [Entry] {
        for particle in Self.particleTails where entry.reading.hasSuffix(particle) && entry.text.hasSuffix(particle) || particle.isEmpty {
            let found = known(String(entry.reading.dropLast(particle.count)), String(entry.text.dropLast(particle.count)))
            if !found.isEmpty { return found }
        }
        return []
    }

    static let particles: Set = ["は", "が", "を", "に", "へ", "と", "で", "も", "の", "や", "から", "まで", "より"]
    /// 語の後ろに付く助詞。なし、長いものの順。
    static let particleTails = [""] + particles.sorted { ($0.count, $0) > ($1.count, $1) }

    /// エンジンは「学習|文字列|を|使い|ます」のように、文節より細かく分ける。
    /// 助詞や語尾は前の語に付け、間に助詞のない漢字の語は 1 つにまとめる (「学習文字列を|使います」)。文の終わりでは必ず分ける。
    private static func phrases(_ parts: [Phrase]) -> [Phrase] {
        var phrases: [Phrase] = [], last = ""
        for part in parts {
            let isTail = isHiragana(part.text), isMark = part.text.allSatisfy(marks.contains)
            let isParticle = particles.contains(part.text) || isMark
            let isNewSentence = !isMark && last.last.map(sentenceEnds.contains) == true
            if phrases.isEmpty || isNewSentence || !isParticle && (particles.contains(last) || !isTail && isHiragana(last)) {
                phrases.append(part)
            } else {
                phrases[phrases.count - 1].reading += part.reading
                phrases[phrases.count - 1].text += part.text
            }
            last = part.text
        }
        return phrases
    }

    static func isHiragana(_ text: String) -> Bool {
        text.allSatisfy { ("ぁ"..."ゖ").contains($0) || $0 == "ー" || marks.contains($0) }
    }

    static let marks = Set("、。！？…")
    static let sentenceEnds = Set("。！？")

    private func add(_ reading: String, _ text: String, isSentence: Bool?) {
        // 「@」で始まるものはドメインだけで、useDomains で覚える
        guard reading.first != "@" else { return }
        if let i = entries.lastIndex(where: { $0.reading == reading && $0.text == text }) {
            var entry = entries.remove(at: i)
            entry.isSentence = isSentence ?? entry.isSentence
            entries.append(entry)
            return
        }
        // 終わりの句読点は、そのつど違うので外す
        if let mark = reading.last, Self.marks.contains(mark), text.last == mark {
            add(String(reading.dropLast()), String(text.dropLast()), isSentence: isSentence)
            return
        }
        let entry = Entry(reading: reading, text: text, plain: text, isChosen: false, isSentence: isSentence)
        let body = reading.filter { !Self.marks.contains($0) }
        let textBody = text.filter { !Self.marks.contains($0) }
        guard !body.isEmpty, body.contains(where: { Kana.isKana($0) || Kana.isASCIIAlphanumeric($0) }),
              reading.count <= Self.maxReading,
              // 予測しても打つ手間が減らないもの
              reading.count > (entry.countsAsSentence ? Self.sentenceTyped : 1),
              !Kana.isAllKana(textBody) || text != reading || reading.count >= Self.minKana else { return }
        entries.append(entry)
    }

    /// 選んだもの、選ばずに確定した語、同じく文を別々に数え、古いものから忘れる。
    private func trim() {
        func kind(_ entry: Entry) -> Int { entry.isChosen != false ? 0 : entry.countsAsSentence ? 2 : 1 }
        var extra = [-Self.limit, -Self.wordLimit, -Self.sentenceLimit]
        for entry in entries { extra[kind(entry)] += 1 }
        guard extra.contains(where: { $0 > 0 }) else { return }
        entries.removeAll {
            guard extra[kind($0)] > 0 else { return false }
            extra[kind($0)] -= 1
            return true
        }
    }

    /// 打ちかけの読みで始まるものを、語、文の順に、それぞれ新しい順で返す。`converted` は今の読みの変換。
    /// 全体のほかに、助詞などの後ろも打ちかけとみなす (「これはがくしゅ」→「これは学習文字列」)。
    /// 名前に続く「@」の後ろでは、覚えたドメインも返す。`context` は読みの前にある文字。
    func predictions(for reading: String, converted: String, context: String = "") -> [Prediction] {
        let found = Self.search(reading, converted: converted) { typed, _ in matches(typed) }
        return Array(found.filter { !$0.entry.countsAsSentence }.prefix(Self.maxWords)
            + found.filter(\.entry.countsAsSentence).prefix(Self.maxSentences))
            + domainPredictions(for: reading, converted: converted, context: context)
    }

    /// 確定した文字の中のメールアドレスのドメインを、「@」から後ろだけで覚える。
    func useDomains(in reading: String, as text: String, context: String) {
        let found = MailDomain.domains(in: reading, context: context).filter { text.contains($0) && $0.count <= Self.maxReading + 1 }
        guard !found.isEmpty else { return }
        for domain in found.map({ $0.lowercased() }) {
            entries.removeAll { $0.reading == domain && $0.text == domain }
            entries.append(Entry(reading: domain, text: domain, plain: domain, isChosen: false, isSentence: false))
        }
        trim()
        save()
    }

    /// 新しい順。
    private func domainPredictions(for reading: String, converted: String, context: String) -> [Prediction] {
        guard let typed = MailDomain.typing(reading, context: context), converted.hasSuffix(typed) else { return [] }
        return entries.reversed()
            .filter { $0.reading.first == "@" && $0.text != typed && $0.reading.hasPrefix(typed.lowercased()) }
            .prefix(Self.maxWords)
            .map { Prediction(text: converted.dropLast(typed.count) + $0.text, reading: reading.dropLast(typed.count) + $0.reading, entry: $0) }
    }

    /// 読みの全体と、助詞などの後ろを `matches` で探す。後ろのときは true を渡す。
    static func search(_ reading: String, converted: String, matches: (String, Bool) -> [Entry]) -> [Prediction] {
        var found = matches(reading, false).map { Prediction(text: $0.text, reading: $0.reading, entry: $0) }
        for i in reading.indices.reversed() where boundaries.contains(reading[i]) {
            let mark = String(reading[i])
            guard onlyRange(of: mark, in: reading) != nil, let place = onlyRange(of: mark, in: converted) else { continue }
            let rest = matches(String(reading[reading.index(after: i)...]), true)
            guard !rest.isEmpty else { continue }
            found += rest.map { Prediction(text: converted[..<place.upperBound] + $0.text, reading: reading[...i] + $0.reading, entry: $0) }
            break
        }
        var seen = Set<String>()
        return found.filter { seen.insert($0.text).inserted }
    }

    /// 語と文節は 1 文字目から、文は `sentenceTyped` 文字目から。打ったとおりに始まるものを先にする。
    private func matches(_ typed: String) -> [Entry] {
        let typed = Array(typed)
        var exact: [Entry] = [], loose: [Entry] = []
        for entry in entries.reversed() where entry.reading.first != "@" && typed.count >= (entry.countsAsSentence ? Self.sentenceTyped : 1) {
            switch Self.match(typed[...], Array(entry.reading)) {
            case .exact: exact.append(entry)
            case .loose: loose.append(entry)
            case .none: break
            }
        }
        return exact + loose
    }

    /// 文中では、覚えた語を省略した字つきで打ち終えた範囲だけを直す。
    func clauseCorrectionMatches(_ reading: String) -> [ReadingCorrections.ClauseMatch] {
        let typed = Array(reading)
        guard typed.count >= 3, typed.count <= 80 else { return [] }
        var found: [ReadingCorrections.ClauseMatch] = []
        for entry in entries.reversed() where !entry.countsAsSentence {
            let word = Array(entry.reading)
            guard word.count >= 2, word.count < typed.count, let first = word.first,
                  word.contains(where: { (Kana.base(of: $0)?.1 ?? 0) > 0 }) else { continue }
            let base = Kana.base(of: first)?.0 ?? first
            for start in 0...typed.count - word.count where typed[start] == first || typed[start] == base {
                let end = start + word.count
                if Self.match(typed[start..<end], word) == .loose {
                    found.append(.init(start: start, end: end, entry: entry))
                }
            }
        }
        return found
    }

    /// 読み全体が印の付け忘れに一致する、学習済みの語。
    func wholeCorrections(for typed: String) -> [Prediction] {
        let count = typed.count
        var seen = Set<String>()
        return matches(typed).compactMap { entry in
            guard entry.reading.count == count, seen.insert(entry.text).inserted else { return nil }
            return Prediction(text: entry.text, reading: entry.reading, entry: entry)
        }
    }

    private enum Match { case exact, loose, none }

    /// 付け忘れた印の数。打った印と辞書の印が違うときは nil。
    nonisolated static func omissions(typed: ArraySlice<Character>, reading: ArraySlice<Character>) -> Int? {
        guard typed.count == reading.count else { return nil }
        var omitted = 0
        for (key, wanted) in zip(typed, reading) where key != wanted {
            if Kana.base(of: wanted)?.0 == key {
                omitted += 1
            } else if key.isASCII, wanted.isASCII, key.isLowercase, wanted.isUppercase,
                      key.uppercased() == String(wanted) {
                omitted += 1
            } else {
                return nil
            }
        }
        return omitted
    }

    /// 濁点、半濁点、小さい字は、付けずに打っても同じとみなす (「たつこ」→「だっこ」)。付けて打った字は、そのとおりに探す。
    private static func match(_ typed: ArraySlice<Character>, _ reading: [Character]) -> Match {
        guard !typed.isEmpty, typed.count <= reading.count,
              let omitted = omissions(typed: typed, reading: reading[..<typed.count]) else { return .none }
        // 読みを打ち終えたら、ふつうの変換に任せる
        return omitted > 0 ? .loose : typed.count < reading.count ? .exact : .none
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
        replacing(text, reading: reading, onlyKana: true).text
    }

    /// 文の中の語を、前に選んだ漢字などに替えたもの。同音語は文によって違うので、最初の候補にはしない。
    public func replacingWords(_ text: String, reading: String) -> String {
        replacing(text, reading: reading, onlyKana: false).text
    }

    /// 文の中の語を覚えた表記に替え、替えるのに使った語と一緒に返す。
    func replacing(_ text: String, reading: String, onlyKana: Bool) -> (text: String, used: [Entry]) {
        entries.reduce(into: (text, [])) { result, entry in
            guard !onlyKana || Kana.isAllKana(entry.text) else { return }
            let next = Self.replace(entry, in: result.text, reading: reading)
            guard next != result.text else { return }
            result.text = next
            result.used.append(entry)
        }
    }

    /// 語の切れ目とみなす、すぐ前の字。
    static let boundaries = Set("はがをにへとでものやか、。！？…「」 \u{3000}")

    /// 読みと元の変換が 1 か所ずつあり、別の語の一部ではなさそうなときだけ置き換える。
    private static func replace(_ entry: Entry, in text: String, reading: String) -> String {
        guard entry.reading.count > 1, entry.plain != entry.text, !Kana.isAllKana(entry.plain) || entry.plain.count > 2,
              let place = onlyRange(of: entry.plain, in: text), onlyRange(of: entry.reading, in: reading) != nil else { return text }
        if place.lowerBound > text.startIndex, !boundaries.contains(text[text.index(before: place.lowerBound)]) { return text }
        if place.upperBound < text.endIndex, Kana.isKanji(text[place.upperBound]) { return text }
        return text.replacingCharacters(in: place, with: entry.text)
    }

    static func onlyRange(of part: String, in text: String) -> Range<String.Index>? {
        guard !part.isEmpty, let first = text.range(of: part, options: .literal),
              text.range(of: part, options: .literal, range: first.upperBound..<text.endIndex) == nil else { return nil }
        return first
    }
}
