// SPDX-License-Identifier: MIT

import Foundation

/// 変換モデルに付いている辞書 (lexicon.dict)。読みに語があるかを調べるのに使う。メモリに写さず、ファイルのまま二分探索する。
/// 形は mitsume-engine の dictionary.rs にある。違う形なら開かない。
public final class Lexicon {
    /// これよりコストが高い (めったに使わない) 語は、ないものとみなす。
    static let wordCost: Int32 = 6500
    /// よく使う語とみなすコスト。
    static let usualCost: Int32 = 5000
    /// 打ちかけの読みで始まる語を調べる数。これより多ければ、打ちかけとみなす。
    static let prefixLimit = 200

    private let data: Data
    private let count: Int
    // 各部分の先頭の位置
    private let readings, firsts, lasts, entries, surfaces, readingText, surfaceText: Int

    public init?(url: URL) {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped), data.count >= 64,
              data.prefix(8).elementsEqual("MTSMDICT".utf8) else { return nil }
        func field(_ i: Int) -> Int { data.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 4 * i, as: UInt32.self))) } }
        guard (1...2).contains(field(2)) else { return nil }
        self.data = data
        count = field(5)
        readings = 64
        firsts = readings + 4 * (count + 1)
        lasts = firsts + 4 * (count + 1)
        entries = lasts + 4 * count
        surfaces = entries + 8 * field(7)
        readingText = surfaces + 4 * (field(6) + 1)
        surfaceText = readingText + (field(8) + 3) / 4 * 4
        guard surfaceText + field(9) <= data.count else { return nil }
    }

    /// 読みの総数。
    var readingCount: Int { count }

    /// 番号 `id` の読み文字列。
    func reading(at id: Int) -> String? {
        guard (0..<count).contains(id) else { return nil }
        return data.withUnsafeBytes { bytes in
            String(decoding: bytes[range(readings, readingText, id, bytes)], as: UTF8.self)
        }
    }

    /// 番号 `id` の Mozc 表記とコスト。`maxCost` 以下のものだけを返す。
    func mozcEntries(at id: Int, maxCost: Int32 = .max) -> [(surface: String, cost: Int32)] {
        guard (0..<count).contains(id) else { return [] }
        return data.withUnsafeBytes { bytes in
            let first = number(firsts + 4 * id, bytes), last = number(lasts + 4 * id, bytes)
            guard first < last else { return [] }
            var found: [(surface: String, cost: Int32)] = []
            found.reserveCapacity(last - first)
            for entry in first..<last {
                let cost = Int32(littleEndian: bytes.loadUnaligned(fromByteOffset: entries + 8 * entry + 4, as: Int32.self))
                if cost > maxCost { continue }
                let surfaceId = number(entries + 8 * entry, bytes)
                let surface = String(decoding: bytes[range(surfaces, surfaceText, surfaceId, bytes)], as: UTF8.self)
                found.append((surface, cost))
            }
            return found
        }
    }

    /// その読みに登録されている全表記（Mozc + SudachiDict）。
    func allSurfaces(for reading: String) -> [String] {
        let key = Array(reading.utf8)
        guard !key.isEmpty else { return [] }
        return data.withUnsafeBytes { bytes in
            let at = lowerBound(key, bytes)
            guard at < count, bytes[range(readings, readingText, at, bytes)].elementsEqual(key) else { return [] }
            let first = number(firsts + 4 * at, bytes), end = number(firsts + 4 * (at + 1), bytes)
            guard first < end else { return [] }
            var found: [String] = []
            found.reserveCapacity(end - first)
            for entry in first..<end {
                let surfaceId = number(entries + 8 * entry, bytes)
                let surface = String(decoding: bytes[range(surfaces, surfaceText, surfaceId, bytes)], as: UTF8.self)
                if !surface.isEmpty { found.append(surface) }
            }
            return found
        }
    }

    /// その読みの Mozc 最小コスト。登録がなければ nil。
    func minMozcCost(for reading: String) -> Int32? {
        let key = Array(reading.utf8)
        guard !key.isEmpty else { return nil }
        return data.withUnsafeBytes { bytes in
            let at = lowerBound(key, bytes)
            guard at < count, bytes[range(readings, readingText, at, bytes)].elementsEqual(key) else { return nil }
            return best(at, bytes)?.cost
        }
    }

    /// その読みでいちばんよく使う語。
    func word(for reading: String) -> String? {
        let key = Array(reading.utf8)
        return data.withUnsafeBytes { bytes in
            let at = lowerBound(key, bytes)
            guard !key.isEmpty, at < count, bytes[range(readings, readingText, at, bytes)].elementsEqual(key),
                  let best = best(at, bytes), best.cost <= Self.wordCost else { return nil }
            return String(decoding: bytes[range(surfaces, surfaceText, best.surface, bytes)], as: UTF8.self)
        }
    }

    /// よく使う語の打ちかけ。
    func isStart(_ typed: String) -> Bool {
        let key = Array(typed.utf8)
        return data.withUnsafeBytes { bytes in
            let first = lowerBound(key, bytes)
            for at in first..<min(first + Self.prefixLimit, count) {
                let reading = bytes[range(readings, readingText, at, bytes)]
                guard reading.starts(with: key) else { return false }
                if reading.count > key.count, let best = best(at, bytes), best.cost <= Self.usualCost { return true }
            }
            return first + Self.prefixLimit < count
        }
    }

    private func number(_ offset: Int, _ bytes: UnsafeRawBufferPointer) -> Int {
        Int(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self)))
    }

    private func range(_ table: Int, _ text: Int, _ i: Int, _ bytes: UnsafeRawBufferPointer) -> Range<Int> {
        text + number(table + 4 * i, bytes)..<text + number(table + 4 * i + 4, bytes)
    }

    /// Mozc の語だけを見る。後ろの SudachiDict の語は、めったに使わないものが多い。
    private func best(_ i: Int, _ bytes: UnsafeRawBufferPointer) -> (surface: Int, cost: Int32)? {
        (number(firsts + 4 * i, bytes)..<number(lasts + 4 * i, bytes)).map { entry in
            (number(entries + 8 * entry, bytes), Int32(littleEndian: bytes.loadUnaligned(fromByteOffset: entries + 8 * entry + 4, as: Int32.self)))
        }.min { $0.1 < $1.1 }
    }

    private func lowerBound(_ key: [UInt8], _ bytes: UnsafeRawBufferPointer) -> Int {
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2
            if bytes[range(readings, readingText, middle, bytes)].lexicographicallyPrecedes(key) { low = middle + 1 } else { high = middle }
        }
        return low
    }
}
