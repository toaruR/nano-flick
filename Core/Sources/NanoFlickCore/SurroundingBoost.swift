// SPDX-License-Identifier: MIT

import Foundation

/// 入力欄のカーソル前後（最大 800 文字ずつ）に既出の語と一致する変換候補を、
/// 1 位は奪わずに 2 位付近（insertAt）へ引き上げる。
/// 2 文字以上の非ひらがな候補（漢字・カタカナ・英字を含む語）に限定する。
public enum SurroundingBoost {
    public static let maxWindow = 800
    public static let minLength = 2
    public static let maxBoost = 3

    public static func clipBefore(_ text: String) -> String {
        text.count <= maxWindow ? text : String(text.suffix(maxWindow))
    }

    public static func clipAfter(_ text: String) -> String {
        text.count <= maxWindow ? text : String(text.prefix(maxWindow))
    }

    /// 2 文字以上かつ漢字・カタカナ・英字のいずれかを含む候補のみ対象。
    public static func isEligible(_ candidate: String) -> Bool {
        guard candidate.count >= minLength else { return false }
        return candidate.unicodeScalars.contains(where: isBoostScript)
    }

    /// candidates の index >= max(1, insertAt) および extras（辞書・カタカナ等）から、
    /// before/after に出現する対象候補を最大 maxBoost 件だけカーソルに近い順・長い候補優先で insertAt へ引き上げる。
    /// index 0 は動かさず、extras のうち一致しなかった候補は追加しない。
    public static func boost(_ candidates: [String], insertAt: Int, before: String, after: String) -> [String] {
        boostWithExtras(candidates, extras: [], insertAt: insertAt, before: before, after: after).candidates
    }

    public static func boostWithExtras(
        _ candidates: [String],
        extras: [String],
        insertAt: Int,
        before: String,
        after: String
    ) -> (candidates: [String], promotedCount: Int) {
        guard !candidates.isEmpty else { return (candidates, 0) }
        let head = Array(clipBefore(before).unicodeScalars)
        let tail = Array(clipAfter(after).unicodeScalars)
        guard !head.isEmpty || !tail.isEmpty else { return (candidates, 0) }

        let anchor = max(1, min(insertAt, candidates.count))
        let higher = Array(candidates[..<anchor].map { Array($0.unicodeScalars) })
        var seen = Set<String>(candidates)
        var matches: [(text: String, existingIndex: Int?, distance: Int, length: Int, order: Int)] = []
        var order = 0

        func consider(_ candidate: String, existingIndex: Int?) {
            guard isEligible(candidate) else { return }
            let needle = Array(candidate.unicodeScalars)
            let covering = higher.filter { $0.count > needle.count && containsSubarray($0, needle) }
            if let distance = nearestDistance(before: head, after: tail, needle: needle, coveredBy: covering) {
                matches.append((text: candidate, existingIndex: existingIndex, distance: distance, length: candidate.count, order: order))
                order += 1
            }
        }

        if anchor < candidates.count {
            for i in anchor..<candidates.count {
                consider(candidates[i], existingIndex: i)
            }
        }
        for extra in extras where seen.insert(extra).inserted {
            consider(extra, existingIndex: nil)
        }
        guard !matches.isEmpty else { return (candidates, 0) }

        matches.sort { a, b in
            if a.distance != b.distance { return a.distance < b.distance }
            if a.length != b.length { return a.length > b.length }
            return a.order < b.order
        }
        let promoted = Array(matches.prefix(maxBoost))
        var promotedExisting = Set<Int>()
        for item in promoted {
            if let idx = item.existingIndex { promotedExisting.insert(idx) }
        }

        var result: [String] = []
        result.reserveCapacity(candidates.count + promoted.count)
        result.append(contentsOf: candidates[..<anchor])
        for item in promoted { result.append(item.text) }
        if anchor < candidates.count {
            for i in anchor..<candidates.count where !promotedExisting.contains(i) {
                result.append(candidates[i])
            }
        }
        return (result, promoted.count)
    }

    private static func nearestDistance(before: [Unicode.Scalar], after: [Unicode.Scalar], needle: [Unicode.Scalar], coveredBy: [[Unicode.Scalar]]) -> Int? {
        guard !needle.isEmpty else { return nil }
        var best: Int?
        if let idx = lastMatch(in: before, needle: needle, coveredBy: coveredBy) {
            best = before.count - (idx + needle.count)
        }
        if let idx = firstMatch(in: after, needle: needle, coveredBy: coveredBy) {
            best = best.map { min($0, idx) } ?? idx
        }
        return best
    }

    private static func firstMatch(in text: [Unicode.Scalar], needle: [Unicode.Scalar], coveredBy: [[Unicode.Scalar]]) -> Int? {
        let limit = text.count - needle.count
        guard limit >= 0 else { return nil }
        for start in 0...limit {
            if matches(text, at: start, needle: needle),
               hasValidBoundaries(text, at: start, needle: needle),
               !isCovered(text, start: start, length: needle.count, by: coveredBy) {
                return start
            }
        }
        return nil
    }

    private static func lastMatch(in text: [Unicode.Scalar], needle: [Unicode.Scalar], coveredBy: [[Unicode.Scalar]]) -> Int? {
        let limit = text.count - needle.count
        guard limit >= 0 else { return nil }
        for start in stride(from: limit, through: 0, by: -1) {
            if matches(text, at: start, needle: needle),
               hasValidBoundaries(text, at: start, needle: needle),
               !isCovered(text, start: start, length: needle.count, by: coveredBy) {
                return start
            }
        }
        return nil
    }

    private static func containsSubarray(_ haystack: [Unicode.Scalar], _ needle: [Unicode.Scalar]) -> Bool {
        let limit = haystack.count - needle.count
        guard limit >= 0 else { return false }
        for start in 0...limit where matches(haystack, at: start, needle: needle) { return true }
        return false
    }

    private static func isCovered(_ text: [Unicode.Scalar], start: Int, length: Int, by covering: [[Unicode.Scalar]]) -> Bool {
        let end = start + length
        for higher in covering {
            let minStart = max(0, end - higher.count)
            let maxStart = min(start, text.count - higher.count)
            guard minStart <= maxStart else { continue }
            for hStart in minStart...maxStart where matches(text, at: hStart, needle: higher) {
                return true
            }
        }
        return false
    }

    private static func matches(_ text: [Unicode.Scalar], at start: Int, needle: [Unicode.Scalar]) -> Bool {
        for offset in 0..<needle.count {
            if text[start + offset] != needle[offset] { return false }
        }
        return true
    }

    private static func hasValidBoundaries(_ text: [Unicode.Scalar], at start: Int, needle: [Unicode.Scalar]) -> Bool {
        if isASCIIAlnum(needle[0]), start > 0, isASCIIAlnum(text[start - 1]) {
            return false
        }
        let end = start + needle.count
        if isASCIIAlnum(needle[needle.count - 1]), end < text.count, isASCIIAlnum(text[end]) {
            return false
        }
        return true
    }

    private static func isBoostScript(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        // Latin (ASCII + full-width)
        if (0x0041...0x005A).contains(v) || (0x0061...0x007A).contains(v)
            || (0xFF21...0xFF3A).contains(v) || (0xFF41...0xFF5A).contains(v) {
            return true
        }
        // Katakana (full-width + phonetic extensions + half-width)
        if (0x30A1...0x30FA).contains(v) || (0x31F0...0x31FF).contains(v)
            || (0xFF66...0xFF9F).contains(v) {
            return true
        }
        // Han (CJK Unified Ideographs + Extensions + Compatibility)
        if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v)
            || (0xF900...0xFAFF).contains(v) || (0x20000...0x2FA1F).contains(v)
            || (0x30000...0x323AF).contains(v) {
            return true
        }
        return false
    }

    private static func isASCIIAlnum(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        return (0x0030...0x0039).contains(v) || (0x0041...0x005A).contains(v) || (0x0061...0x007A).contains(v)
    }
}
