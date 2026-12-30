// SPDX-License-Identifier: MIT

/// 濁点や小さい字の付け忘れ、定番の誤り、隣のキーの押し間違いを直した候補 (「がつこう」→「学校」)。打った読みは変えない。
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

    struct ClauseMatch: Sendable {
        let start, end: Int
        let entry: ConversionMemory.Entry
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
        for match in matches {
            guard let start = offsets[match.start], let end = offsets[match.end] else { continue }
            let text = String(converted[..<start]) + match.entry.text + String(converted[end...])
            guard seen.insert(text).inserted else { continue }
            let corrected = String(kana[..<match.start]) + match.entry.reading + String(kana[match.end...])
            found.append(.init(text: text, reading: corrected, entry: match.entry))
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
                for row in correctionRows(String(kana[start..<end])) where !row.isWord {
                    let entry = ConversionMemory.Entry(reading: row.reading, text: row.text, plain: row.text,
                                                       isChosen: false, isSentence: false)
                    matches.append(.init(start: start, end: end, entry: entry))
                }
            }
        }
        return matches
    }

    /// 読みの全体か、助詞などの後ろを直す。後ろの助詞は残す (「これはがつこうに」→「これは学校に」)。`converted` は今の読みの変換。
    @MainActor
    func corrections(for reading: String, converted: String) -> ReadingCorrections {
        typealias Entry = ConversionMemory.Entry
        func entry(_ row: (reading: String, text: String, isWord: Bool), _ tail: String = "") -> Entry {
            Entry(reading: row.reading + tail, text: row.text + tail, plain: row.text + tail, isChosen: false, isSentence: false)
        }
        func prediction(_ entry: Entry) -> ConversionMemory.Prediction { .init(text: entry.text, reading: entry.reading, entry: entry) }

        let rows = correctionRows(reading)
        if !rows.isEmpty {
            return ReadingCorrections(likely: rows.filter { !$0.isWord }.map { prediction(entry($0)) },
                                      others: rows.filter(\.isWord).map { prediction(entry($0)) })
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
