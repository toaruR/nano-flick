// SPDX-License-Identifier: MIT

/// 濁点・半濁点・小書きの違いを直した候補 (「がつこう」→「学校」)。打った読みは変えない。
struct ReadingCorrections {
    /// 打った読みがふつうの語ではないもの。前のほうに出す。
    var likely: [ConversionMemory.Prediction] = []
    /// 打った読みにもふつうの語があるもの (「きよう」→「今日」)。変換の結果の後ろに出す。
    var others: [ConversionMemory.Prediction] = []

    /// 文の中の語を直すときの、打った読みの最短の長さと、出す数。
    static let minTail = 3
    static let maxTails = 2

    /// 訂正表の生成時に許している読みの最長の長さ。
    static let maxWord = 12

    /// 読み全体の変換向け補正。学習済みの語、既存の補正、通常辞書の複数付け忘れと促音活用を合わせる。
    @MainActor
    static func forConversion(lookup: LookupDictionary?, lexicon: Lexicon?, memory: ConversionMemory?,
                              typed: String, converted: String) -> ReadingCorrections {
        let existing = lookup?.corrections(for: typed, converted: converted) ?? ReadingCorrections()
        var result = ReadingCorrections()
        result.likely += memory?.wholeCorrections(for: typed) ?? []
        result.likely += existing.likely

        var matches = lookup?.baseMatches(typed, suffix: "", lexicon: lexicon) ?? []
        if typed.count > 2, let last = typed.last, last == "て" || last == "た" {
            matches += lookup?.baseMatches(String(typed.dropLast()), suffix: String(last), lexicon: lexicon) ?? []
        }
        var seenReadings = Set<String>()
        var seenTexts = Set((result.likely + existing.others).map(\.text))
        var count = 0
        for item in matches {
            guard seenTexts.insert(item.text).inserted, seenReadings.insert(item.reading).inserted else { continue }
            result.likely.append(item)
            count += 1
            if count == 3 { break }
        }
        result.others = existing.others
        return result
    }

    struct ClauseMatch: Sendable {
        let start, end: Int
        let entry: ConversionMemory.Entry
        var weak: Bool = false
    }

    /// 変換の区切りと照合し、前後の表記を残す。誤った読みが複数の区切りに分かれることもある。
    static func inClauses(_ matches: [ClauseMatch], reading: String, converted: String, clauses: [Clause])
        -> [ConversionMemory.Prediction] {
        guard clauses.count > 1, clauses.map(\.text).joined() == converted else { return [] }
        var offsets = [0: converted.startIndex]
        var offset = 0, position = converted.startIndex
        for clause in clauses {
            guard clause.length > 0,
                  let next = converted.index(position, offsetBy: clause.text.count, limitedBy: converted.endIndex) else { return [] }
            offset += clause.length
            position = next
            offsets[offset] = position
        }
        let kana = Array(reading)
        guard offset == kana.count else { return [] }
        var seen: Set<String> = [converted]
        var found: [ConversionMemory.Prediction] = []
        let aligned = matches.filter { offsets[$0.start] != nil && offsets[$0.end] != nil }
        let strong = aligned.filter { !$0.weak }
        func add(_ parts: [ClauseMatch], origin: ClauseMatch) {
            var text = "", corrected = "", previous = 0
            for part in parts.sorted(by: { $0.start < $1.start }) {
                text += String(converted[offsets[previous]!..<offsets[part.start]!]) + part.entry.text
                corrected += String(kana[previous..<part.start]) + part.entry.reading
                previous = part.end
            }
            text += converted[offsets[previous]!...]
            corrected += String(kana[previous...])
            if seen.insert(text).inserted { found.append(.init(text: text, reading: corrected, entry: origin.entry)) }
        }
        var combined: [ClauseMatch] = []
        for match in strong + aligned.filter(\.weak) {
            if !combined.contains(where: { $0.start < match.end && match.start < $0.end }) {
                combined.append(match)
            }
        }
        if let origin = strong.first, combined.count > 1 { add(combined, origin: origin) }
        for match in strong {
            add([match], origin: match)
            if found.count == maxTails { break }
        }
        return found
    }
}

extension LookupDictionary {
    /// 訂正の可能性があるときだけ文節を問い合わせるため、先に辞書を調べる。
    @MainActor
    func clauseCorrectionMatches(_ reading: String) -> [ReadingCorrections.ClauseMatch] {
        let kana = Array(reading)
        guard kana.count > ReadingCorrections.minTail, kana.count <= 80 else { return [] }
        var matches: [ReadingCorrections.ClauseMatch] = []
        for start in 0...kana.count - ReadingCorrections.minTail {
            let last = min(kana.count, start + ReadingCorrections.maxWord)
            for end in (start + ReadingCorrections.minTail...last).reversed() where start > 0 || end < kana.count {
                let typed = kana[start..<end]
                for row in correctionRows(String(typed)) {
                    // ふつうの読みに濁点を足すと「きょう」が「ぎょう」に変わるため、組み合わせるのは小書きだけ。
                    if row.isWord && (row.reading.count != typed.count ||
                        !zip(typed, row.reading).allSatisfy({ $0 == $1 || "ぁぃぅぇぉっゃゅょ".contains($1) })) {
                        continue
                    }
                    let entry = ConversionMemory.Entry(reading: row.reading, text: row.text, plain: row.text,
                                                       isChosen: false, isSentence: false)
                    matches.append(.init(start: start, end: end, entry: entry, weak: row.isWord))
                }
            }
        }
        return matches
    }

    /// 読みの全体か、助詞などの後ろを直す。後ろの助詞は残す (「これはがつこうに」→「これは学校に」)。`converted` は今の読みの変換。
    @MainActor
    func corrections(for reading: String, converted: String, focused: Bool = false) -> ReadingCorrections {
        typealias Entry = ConversionMemory.Entry
        func entry(_ row: (reading: String, text: String, isWord: Bool), _ tail: String = "") -> Entry {
            Entry(reading: row.reading + tail, text: row.text + tail, plain: row.text + tail, isChosen: false, isSentence: false)
        }
        func prediction(_ entry: Entry) -> ConversionMemory.Prediction { .init(text: entry.text, reading: entry.reading, entry: entry) }

        let exact = correctionRows(reading)
        if !exact.isEmpty || focused {
            var rows = exact, particle = ""
            if rows.isEmpty {
                for tail in ConversionMemory.particleTails where !tail.isEmpty && reading.hasSuffix(tail) {
                    let stem = String(reading.dropLast(tail.count))
                    guard stem.count >= ReadingCorrections.minTail else { continue }
                    rows = correctionRows(stem)
                    if !rows.isEmpty { particle = tail; break }
                }
            }
            return ReadingCorrections(likely: rows.filter { !$0.isWord }.map { prediction(entry($0, particle)) },
                                      others: rows.filter(\.isWord).map { prediction(entry($0, particle)) })
        }
        /// 文の中では、ふつうの語を疑わない。
        func find(_ typed: String) -> [Entry] {
            for particle in ConversionMemory.particleTails where typed.hasSuffix(particle) || particle.isEmpty {
                let stem = String(typed.dropLast(particle.count))
                guard stem.count >= ReadingCorrections.minTail else { continue }
                let found = correctionRows(stem).filter { !$0.isWord }
                if !found.isEmpty { return found.map { entry($0, particle) } }
            }
            return []
        }
        let whole = find(reading).map(prediction)
        let found = whole.isEmpty ? ConversionMemory.search(reading, converted: converted) { typed, isTail in isTail ? find(typed) : [] } : whole
        return ReadingCorrections(likely: Array(found.prefix(ReadingCorrections.maxTails)))
    }
}
