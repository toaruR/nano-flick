// SPDX-License-Identifier: MIT

import Foundation

/// 利用者がアプリで登録した語。学習とは別に持ち、「学習を消す」では消えない。
public struct UserDictionary: Codable, Equatable, Sendable {
    public struct Word: Codable, Hashable, Sendable {
        public let reading: String
        public let text: String

        /// 読みのカタカナはひらがなにする。読みがかなでないか、長すぎるか、語が空なら nil。
        public init?(reading: String, text: String) {
            let kana = Kana.hiragana(reading.trimmingCharacters(in: .whitespacesAndNewlines))
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let first = kana.first, first != "ー", kana.allSatisfy(Kana.isKana), kana.count <= UserDictionary.maxReading,
                  !text.isEmpty, text.count <= UserDictionary.maxText else { return nil }
            self.reading = kana
            self.text = text
        }
    }

    public static let limit = 1000
    /// 選んだ表記を覚えられる長さに合わせる。
    public static let maxReading = ConversionMemory.maxReading
    public static let maxText = 200
    /// 読みの途中で出し始める長さと、出す数。
    static let minTyped = 2
    static let maxPredictions = 3

    /// 読みの順。
    public private(set) var words: [Word] = []

    public init() {}

    /// 登録する。`old` を渡すと、それと置き換える。同じ語があれば増やさない。上限に達していれば false。
    @discardableResult
    public mutating func add(_ word: Word, replacing old: Word? = nil) -> Bool {
        var next = words.filter { $0 != old && $0 != word }
        guard next.count < Self.limit else { return false }
        next.append(word)
        words = next.sorted { ($0.reading, $0.text) < ($1.reading, $1.text) }
        return true
    }

    public mutating func remove(_ word: Word) { words.removeAll { $0 == word } }

    func texts(for reading: String) -> [String] { words.filter { $0.reading == reading }.map(\.text) }

    /// 打ちかけの読みで始まる語。助詞などの後ろでは、読みを打ち終えた語も返す。
    @MainActor
    func predictions(for reading: String, converted: String) -> [ConversionMemory.Prediction] {
        guard !words.isEmpty else { return [] }
        let found = ConversionMemory.search(reading, converted: converted) { typed, isTail in
            guard typed.count >= Self.minTyped else { return [] }
            return words.filter { $0.reading.hasPrefix(typed) && (isTail || $0.reading != typed) }
                .map { .init(reading: $0.reading, text: $0.text, plain: $0.text, isChosen: false, isSentence: false) }
        }
        return Array(found.prefix(Self.maxPredictions))
    }

    // MARK: - 保存

    private static let key = "dictionary"
    /// アプリからキーボードへ、クリップボードで渡すときの種類。
    public static let packageType = "app.nanoflick.dictionary"

    public static func load(_ defaults: UserDefaults = .standard) -> UserDictionary {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? UserDictionary()
    }

    public func save(_ defaults: UserDefaults = .standard) { defaults.set(data, forKey: Self.key) }

    public var data: Data { (try? JSONEncoder().encode(self)) ?? Data() }
}
