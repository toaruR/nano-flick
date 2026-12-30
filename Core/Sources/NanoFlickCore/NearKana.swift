// SPDX-License-Identifier: MIT

/// キーの境目の近くを押したときの、隣のキーのかな。
public struct NearKana: Equatable, Sendable {
    public let character: Character
    /// 境目に近いほど大きい。
    public let weight: Double

    public init(_ character: Character, weight: Double) {
        self.character = character
        self.weight = weight
    }

    /// 境目とみなす幅。キーの幅と高さに対する割合。
    static let margin = 0.12
    static let maxWeight = 0.35
    /// 重みの大きい順に、読みの中の 1 字だけを替えて試す数。
    static let maxReadings = 3
    static let maxCandidates = 3
    /// 替えて探す語の、最短の長さ。
    static let minWord = 2
}

extension BoardGeometry {
    /// 押したキーと隣のキーの、両方の縁に近ければ、隣のキーと重みを返す。`among` にあるキーだけを見る。
    public func neighbor(of slot: String, at p: BoardPoint, among: Set<String>) -> (slot: String, weight: Double)? {
        guard among.contains(slot), let pressed = keys.first(where: { $0.slot == slot }) else { return nil }
        let own = pressed.relativeDistance(to: p)
        guard own < NearKana.margin else { return nil }
        // 隙間や重なりがあっても、両方に近い所だけを境目とみなす
        let near = keys.filter { $0.slot != slot && among.contains($0.slot) }
            .map { (slot: $0.slot, distance: max(own, $0.relativeDistance(to: p))) }
            .min { $0.distance < $1.distance }
        guard let near, near.distance < NearKana.margin else { return nil }
        return (near.slot, NearKana.maxWeight * (1 - near.distance / NearKana.margin))
    }
}

extension BoardGeometry.Key {
    /// 縁までの距離。変形したあとの、このキーの幅と高さを 1 とする。
    func relativeDistance(to p: BoardPoint) -> Double {
        func middle(_ a: Int, _ b: Int) -> BoardPoint { (cell[a] + cell[b]) * 0.5 }
        let across = middle(1, 2) - middle(0, 3), down = middle(2, 3) - middle(0, 1)
        let width = max(1, (across.x * across.x + across.y * across.y).squareRoot())
        let height = max(1, (down.x * down.x + down.y * down.y).squareRoot())
        func scaled(_ q: BoardPoint) -> BoardPoint { BoardPoint(q.x / width, q.y / height) }
        return BoardGeometry.edgeDistance(cell.map(scaled), scaled(p))
    }
}

extension ReadingCorrections {
    /// 隣のキーのかなに替えると語になるもの。読みの全体か、助詞などの後ろを探す。後ろの助詞は残す。`converted` は今の読みの変換。
    @MainActor
    static func nearKeys(_ reading: [Character], _ nearby: [NearKana?], converted: String,
                         lexicon: Lexicon, memory: ConversionMemory?) -> ReadingCorrections {
        typealias Prediction = ConversionMemory.Prediction
        var result = ReadingCorrections(), predicted: [Prediction] = []
        let typed = String(reading)
        let positions = nearby.indices.filter { nearby[$0] != nil }
            .sorted { (nearby[$0]!.weight, $1) > (nearby[$1]!.weight, $0) }.prefix(NearKana.maxReadings)
        for at in positions {
            var changed = reading
            changed[at] = nearby[at]!.character
            // 前から順に、なるべく長い語を探す
            for start in 0...at {
                var head = "", headReading = ""
                if start > 0 {
                    // 変換の結果のどこまでが前の部分かは、助詞などが 1 つだけあるときにしか分からない
                    let mark = String(reading[start - 1])
                    guard ConversionMemory.boundaries.contains(reading[start - 1]), ConversionMemory.onlyRange(of: mark, in: typed) != nil,
                          let place = ConversionMemory.onlyRange(of: mark, in: converted) else { continue }
                    head = String(converted[..<place.upperBound])
                    headReading = String(reading[..<start])
                }
                guard let found = word(changed, from: start, through: at, lexicon, memory) else { continue }
                let entry = ConversionMemory.Entry(reading: found.reading, text: found.text, plain: found.text, isChosen: false, isSentence: false)
                let prediction = Prediction(text: head + found.text, reading: headReading + found.reading, entry: entry)
                // 打ったとおりの語があるか、まだ打ちかけなら、押し間違いとは限らない
                let own = String(reading[start...]), stem = String(reading[start..<found.end])
                if lexicon.word(for: own) != nil || lexicon.word(for: stem) != nil || lexicon.isStart(own) {
                    result.others.append(prediction)
                } else {
                    result.likely.append(prediction)
                }
                break
            }
            if let memory, changed.count >= ConversionMemory.sentenceTyped {
                predicted += memory.predictions(for: String(changed), converted: converted).filter { $0.reading.hasPrefix(String(changed)) }
            }
        }
        result.others += predicted
        result.likely = Array(result.likely.prefix(NearKana.maxCandidates))
        result.others = Array(result.others.prefix(NearKana.maxCandidates - result.likely.count))
        return result
    }

    /// `start` から終わりまでの語。終わりの助詞は外して探す。替えた字 `at` を含まない語は返さない。
    @MainActor
    private static func word(_ reading: [Character], from start: Int, through at: Int, _ lexicon: Lexicon,
                             _ memory: ConversionMemory?) -> (reading: String, text: String, end: Int)? {
        for particle in ConversionMemory.particleTails {
            let end = reading.count - particle.count
            guard end > at, end - start >= NearKana.minWord, String(reading[end...]) == particle else { continue }
            let stem = String(reading[start..<end])
            if let text = memory?.text(for: stem) ?? lexicon.word(for: stem) { return (stem + particle, text + particle, end) }
        }
        return nil
    }
}
