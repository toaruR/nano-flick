// SPDX-License-Identifier: MIT

import Foundation

/// 読みの付け忘れ補正用コンパクト参照索引 (reading-index.bin / NFR1)。
/// 読み・表記の実体は lexicon.dict と末尾の差分領域に置き、clean-mapped read-only で参照するためダーティメモリを使わない。
final class ReadingIndex {
    private static let magic: [UInt8] = Array("NFR1".utf8)
    private static let headerSize = 48
    private static let maxBaseCost: Int32 = 6500
    private static let maxCorrectionCost: Int32 = 5200
    private static let maxUsualCost: Int32 = 5000

    private let data: Data
    private let baseCount: Int
    private let startsCount: Int
    private let extraSize: Int
    private let baseOffset: Int
    private let startsOffset: Int
    private let extraOffset: Int

    convenience init?(url: URL) {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return nil }
        self.init(data: data)
    }

    init?(data: Data) {
        guard data.count >= Self.headerSize, data.prefix(4).elementsEqual(Self.magic) else { return nil }
        func u32(_ offset: Int) -> Int {
            data.withUnsafeBytes { Int(UInt32(bigEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self))) }
        }
        let baseCount = u32(4)
        let startsCount = u32(8)
        let extraSize = u32(12)
        let baseOffset = u32(16)
        let startsOffset = u32(20)
        let extraOffset = u32(24)
        guard baseOffset >= Self.headerSize,
              startsOffset >= baseOffset + baseCount * 8,
              extraOffset >= startsOffset + startsCount * 8,
              extraOffset + extraSize <= data.count else { return nil }
        self.data = data
        self.baseCount = baseCount
        self.startsCount = startsCount
        self.extraSize = extraSize
        self.baseOffset = baseOffset
        self.startsOffset = startsOffset
        self.extraOffset = extraOffset
    }

    /// 変換候補の付け忘れ補正 (#base. 相当)。omissions → cost → reading → text 順で返す。
    @MainActor
    func baseMatches(typed: String, suffix: String, lexicon: Lexicon?) -> [ConversionMemory.Prediction] {
        let typedChars = Array(typed)
        guard typedChars.count >= 2 else { return [] }
        let refs = lookupBaseRefs(Self.fnv1a32(Self.baseReading(typed)))
        guard !refs.isEmpty else { return [] }

        var candidates: [(omissions: Int, cost: Int32, reading: String, text: String)] = []
        for ref in refs {
            if (ref & 0x8000_0000) != 0 {
                guard let lexicon else { continue }
                let id = Int(ref & 0x7FFF_FFFF)
                guard let reading = lexicon.reading(at: id) else { continue }
                let readingChars = Array(reading)
                guard readingChars.count == typedChars.count,
                      let omitted = ConversionMemory.omissions(typed: typedChars[...], reading: readingChars[...]),
                      omitted > 0 else { continue }
                if !suffix.isEmpty && !reading.hasSuffix("っ") { continue }
                for item in lexicon.mozcEntries(at: id, maxCost: Self.maxBaseCost) {
                    if item.surface == reading || Self.hasControlChar(item.surface) { continue }
                    if !suffix.isEmpty && !item.surface.hasSuffix("っ") { continue }
                    candidates.append((omitted, item.cost, reading, item.surface))
                }
            } else {
                guard let columns = readExtraRecord(at: Int(ref)), columns.count >= 2 else { continue }
                let reading = columns[0]
                let readingChars = Array(reading)
                guard readingChars.count == typedChars.count,
                      let omitted = ConversionMemory.omissions(typed: typedChars[...], reading: readingChars[...]),
                      omitted > 0 else { continue }
                if !suffix.isEmpty && !reading.hasSuffix("っ") { continue }
                for text in columns.dropFirst() {
                    if text == reading || Self.hasControlChar(text) { continue }
                    if !suffix.isEmpty && !text.hasSuffix("っ") { continue }
                    candidates.append((omitted, Self.maxBaseCost + 1, reading, text))
                }
            }
        }
        guard !candidates.isEmpty else { return [] }
        candidates.sort {
            ($0.omissions, $0.cost, $0.reading, $0.text) < ($1.omissions, $1.cost, $1.reading, $1.text)
        }
        return candidates.map { item in
            let r = item.reading + suffix, t = item.text + suffix
            let entry = ConversionMemory.Entry(reading: r, text: t, plain: t, isChosen: false, isSentence: false)
            return ConversionMemory.Prediction(text: t, reading: r, entry: entry)
        }
    }

    /// 従来の corrections.tsv と同じ規則で補正候補を引く。
    func correctionRows(typed: String, lexicon: Lexicon) -> [(reading: String, text: String, isWord: Bool)] {
        let typedChars = Array(typed)
        guard (2...12).contains(typedChars.count) else { return [] }
        let refs = lookupBaseRefs(Self.fnv1a32(Self.baseReading(typed)))
        guard !refs.isEmpty else { return [] }

        var ownCache: Int32?
        var inStartsCache: Bool?
        var items: [(notExisting: Bool, weak: Bool, cost: Int32, reading: String, text: String)] = []

        for ref in refs where (ref & 0x8000_0000) != 0 {
            let id = Int(ref & 0x7FFF_FFFF)
            guard let reading = lexicon.reading(at: id),
                  Self.isValidCorrectionReading(reading),
                  Self.matchesCorrection(typed: typedChars, reading: Array(reading)) else { continue }
            let marks = Self.marksCount(reading)
            guard (1...5).contains(marks) else { continue }

            let surfaces = lexicon.mozcEntries(at: id).sorted { ($0.cost, $0.surface) < ($1.cost, $1.surface) }
            guard let cost = surfaces.first?.cost, cost <= Self.maxCorrectionCost else { continue }

            let own: Int32
            if let cached = ownCache {
                own = cached
            } else {
                let computed = lexicon.minMozcCost(for: typed) ?? 99999
                ownCache = computed
                own = computed
            }
            let inStarts: Bool
            if let cached = inStartsCache {
                inStarts = cached
            } else {
                let computed = containsStart(Self.fnv1a64(typed))
                inStartsCache = computed
                inStarts = computed
            }

            let isUsual = own <= Self.maxUsualCost
            let isWord = own < cost + 1500 || inStarts
            let existing = cost <= 4700 && !(isWord && cost > 4000 || typedChars.count == 2 && cost > 3800)
            if !existing && (typedChars.count < 3 || isUsual || inStarts) { continue }
            let weak = existing && (isWord || typedChars.count == 2)

            var added = 0
            for item in surfaces {
                if item.cost > cost + 800 { break }
                if item.surface == reading && item.cost > 3500 { continue }
                if item.surface.count > 1 || typedChars.count > 2 {
                    items.append((!existing, weak, cost, reading, item.surface))
                }
                added += 1
                if added == 2 { break }
            }
        }

        guard !items.isEmpty else { return [] }
        items.sort {
            ($0.notExisting ? 1 : 0, $0.weak ? 1 : 0, $0.cost, $0.reading, $0.text)
                < ($1.notExisting ? 1 : 0, $1.weak ? 1 : 0, $1.cost, $1.reading, $1.text)
        }
        return items.prefix(3).map { ($0.reading, $0.text, $0.weak) }
    }

    /// テスト用: Lexicon と追加語からメモリ上で reading-index.bin を組み立てる。
    static func buildData(lexicon: Lexicon, extraWords: [(reading: String, texts: [String])] = []) -> Data {
        var baseEntries = Set<Int64>()
        var starts = Set<Int64>()
        var mozcSurfaces: [String: Set<String>] = [:]

        for id in 0..<lexicon.readingCount {
            let entries = lexicon.mozcEntries(at: id)
            guard let minCost = entries.map(\.cost).min(), minCost <= maxBaseCost,
                  let reading = lexicon.reading(at: id) else { continue }
            if minCost <= maxUsualCost {
                let chars = Array(reading)
                if chars.count > 1 {
                    for n in 1..<chars.count { starts.insert(fnv1a64(String(chars[..<n]))) }
                }
            }
            if isValidBaseReading(reading) {
                let base = baseReading(reading)
                if base != reading {
                    baseEntries.insert(packBaseEntry(hash32: fnv1a32(base), ref: 0x8000_0000 | UInt32(id)))
                    for item in entries where item.cost <= maxBaseCost {
                        mozcSurfaces[reading, default: []].insert(item.surface)
                    }
                }
            }
        }

        var extraBlob = Data()
        for item in extraWords.sorted(by: { $0.reading < $1.reading }) {
            let reading = item.reading
            guard isValidBaseReading(reading) else { continue }
            let base = baseReading(reading)
            guard base != reading else { continue }
            let known = mozcSurfaces[reading] ?? []
            let texts = item.texts.filter { !$0.isEmpty && $0 != reading && !hasControlChar($0) && !known.contains($0) }
            guard !texts.isEmpty else { continue }
            let offset = UInt32(extraBlob.count)
            let line = ([reading] + texts).joined(separator: "\t") + "\n"
            extraBlob.append(contentsOf: line.utf8)
            baseEntries.insert(packBaseEntry(hash32: fnv1a32(base), ref: offset))
        }

        let sortedBase = baseEntries.sorted()
        let sortedStarts = starts.sorted()
        let baseOffset = headerSize
        let startsOffset = baseOffset + sortedBase.count * 8
        let extraOffset = startsOffset + sortedStarts.count * 8

        var out = Data(magic)
        func appendU32(_ v: Int) { withUnsafeBytes(of: UInt32(v).bigEndian) { out.append(contentsOf: $0) } }
        func appendI64(_ v: Int64) { withUnsafeBytes(of: v.bigEndian) { out.append(contentsOf: $0) } }
        appendU32(sortedBase.count)
        appendU32(sortedStarts.count)
        appendU32(extraBlob.count)
        appendU32(baseOffset)
        appendU32(startsOffset)
        appendU32(extraOffset)
        out.append(Data(count: 20))
        for entry in sortedBase { appendI64(entry) }
        for h in sortedStarts { appendI64(h) }
        out.append(extraBlob)
        return out
    }

    private func lookupBaseRefs(_ hash32: UInt32) -> [UInt32] {
        guard baseCount > 0 else { return [] }
        let loKey = Int64(bitPattern: UInt64(hash32) << 32)
        return data.withUnsafeBytes { bytes in
            var low = 0, high = baseCount
            while low < high {
                let mid = (low + high) >> 1
                let val = Int64(bigEndian: bytes.loadUnaligned(fromByteOffset: baseOffset + mid * 8, as: Int64.self))
                if val < loKey { low = mid + 1 } else { high = mid }
            }
            var found: [UInt32] = []
            var at = low
            while at < baseCount {
                let val = Int64(bigEndian: bytes.loadUnaligned(fromByteOffset: baseOffset + at * 8, as: Int64.self))
                let bits = UInt64(bitPattern: val)
                if UInt32(truncatingIfNeeded: bits >> 32) != hash32 { break }
                found.append(UInt32(truncatingIfNeeded: bits))
                at += 1
            }
            return found
        }
    }

    private func containsStart(_ hash64: Int64) -> Bool {
        guard startsCount > 0 else { return false }
        return data.withUnsafeBytes { bytes in
            var low = 0, high = startsCount - 1
            while low <= high {
                let mid = (low + high) >> 1
                let val = Int64(bigEndian: bytes.loadUnaligned(fromByteOffset: startsOffset + mid * 8, as: Int64.self))
                if val == hash64 { return true }
                if val < hash64 { low = mid + 1 } else { high = mid - 1 }
            }
            return false
        }
    }

    private func readExtraRecord(at offset: Int) -> [String]? {
        guard offset >= 0, offset < extraSize else { return nil }
        return data.withUnsafeBytes { bytes in
            let start = extraOffset + offset
            let limit = extraOffset + extraSize
            let end = bytes[start..<limit].firstIndex(of: 10) ?? limit
            guard end > start else { return nil }
            let line = String(decoding: bytes[start..<end], as: UTF8.self)
            return line.split(separator: "\t").map(String.init)
        }
    }

    static func baseReading(_ reading: String) -> String {
        String(reading.map { Kana.base(of: $0)?.0 ?? $0 })
    }

    private static func isValidBaseReading(_ reading: String) -> Bool {
        var count = 0
        for scalar in reading.unicodeScalars {
            let v = scalar.value
            if !((0x3041...0x3094).contains(v) || v == 0x30FC) { return false }
            count += 1
        }
        return count >= 2
    }

    private static func isValidCorrectionReading(_ reading: String) -> Bool {
        guard !reading.hasSuffix("っ") else { return false }
        var count = 0
        for scalar in reading.unicodeScalars {
            let v = scalar.value
            if !((0x3041...0x3096).contains(v) || v == 0x30FC) { return false }
            count += 1
        }
        return (2...12).contains(count)
    }

    private static func matchesCorrection(typed: [Character], reading: [Character]) -> Bool {
        guard typed.count == reading.count, typed != reading else { return false }
        for (t, r) in zip(typed, reading) {
            if t == r || Kana.base(of: r)?.0 == t { continue }
            if let ts = t.unicodeScalars.first?.value, let rs = r.unicodeScalars.first?.value,
               t.unicodeScalars.count == 1, r.unicodeScalars.count == 1,
               (r == "ぱ" || r == "ぴ" || r == "ぷ" || r == "ぺ" || r == "ぽ"), ts == rs - 1 {
                continue
            }
            return false
        }
        return true
    }

    private static func marksCount(_ reading: String) -> Int {
        reading.reduce(0) { count, c in count + ((Kana.base(of: c)?.1 ?? 0) > 0 ? 1 : 0) }
    }

    private static func hasControlChar(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.value == 9 || $0.value == 13 || $0.value == 10 || $0.value == 0x1F }
    }

    private static func packBaseEntry(hash32: UInt32, ref: UInt32) -> Int64 {
        Int64(bitPattern: (UInt64(hash32) << 32) | UInt64(ref))
    }

    static func fnv1a32(_ text: String) -> UInt32 {
        var h: UInt32 = 0x811C_9DC5
        for b in text.utf8 {
            h = (h ^ UInt32(b)) &* 0x0100_0193
        }
        return h
    }

    static func fnv1a64(_ text: String) -> Int64 {
        var h: UInt64 = 0xCBF2_9CE4_8422_2325
        for b in text.utf8 {
            h = (h ^ UInt64(b)) &* 0x100_0000_01B3
        }
        return Int64(bitPattern: h)
    }
}
