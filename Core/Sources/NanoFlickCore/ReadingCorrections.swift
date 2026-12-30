// SPDX-License-Identifier: MIT

/// 濁点や小さい字の付け忘れと、定番の誤りを直した候補 (「がつこう」→「学校」)。打った読みは変えない。
struct ReadingCorrections {
    /// 打った読みがふつうの語ではないもの。前のほうに出す。
    var likely: [ConversionMemory.Prediction] = []
    /// 打った読みにもふつうの語があるもの (「きよう」→「今日」)。変換の結果の後ろに出す。
    var others: [ConversionMemory.Prediction] = []

    /// 文の中の語を直すときの、打った読みの最短の長さと、出す数。
    static let minTail = 3
    static let maxTails = 2
}

extension LookupDictionary {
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
            for particle in [""] + ConversionMemory.particles.sorted(by: { $0.count > $1.count }) where typed.hasSuffix(particle) || particle.isEmpty {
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
