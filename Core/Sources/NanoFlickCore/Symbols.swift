// SPDX-License-Identifier: MIT

import Foundation

public enum SymbolKind: String, Sendable {
    case emoji, kaomoji
}

/// 一覧の中の 1 つの種類。
public struct SymbolGroup: Equatable, Sendable {
    /// 種類を選ぶ帯に出す文字。
    public let title: String
    public let items: [String]
}

/// 最近使った順の記号。
public struct RecentSymbols: Equatable, Sendable {
    static let limit = 32
    public private(set) var items: [String]

    public init(_ items: [String] = []) { self.items = Array(items.prefix(Self.limit)) }

    public mutating func use(_ item: String) {
        self = RecentSymbols([item] + items.filter { $0 != item })
    }
}

extension LookupDictionary {
    /// 絵文字の種類。番号は Unicode の並び (2 は部品なので使わない)。
    private static let emojiGroups = [("0", "😀"), ("1", "👋"), ("3", "🐻"), ("4", "🍔"), ("5", "🚗"), ("6", "⚽️"), ("7", "💡"), ("8", "❤️"), ("9", "🏁")]
    /// 顔文字の種類と、そこに入れる読み。
    private static let kaomojiGroups = [
        ("笑う", ["にこにこ", "にこっ", "わーい", "うれしい", "ばんざい", "ぶい"]),
        ("照れる", ["てれ", "ぽっ", "はーと"]),
        ("泣く", ["なみだ", "なく", "しくしく", "えーん", "しょぼーん"]),
        ("焦る", ["あせ", "ぎくっ", "えーと", "うーん"]),
        ("驚く", ["びっくり", "びくっ", "めがてん", "ぽかーん"]),
        ("怒る", ["むか", "ぷんぷん", "いかり", "むきー", "じとっ"]),
        ("挨拶", ["ぺこり", "おじぎ", "ごめん", "ばいばい", "はーい", "おーい", "けいれい"]),
        ("動物", ["どうぶつ", "ねこ"]),
        ("すべて", ["かおもじ"]),
    ]

    /// 一覧に並べる種類。最近使ったものがあれば先頭に置く。maxEmojiVersion より新しい絵文字は、端末で出せないので外す。
    public func symbolGroups(_ kind: SymbolKind, recent: RecentSymbols, maxEmojiVersion: Double) -> [SymbolGroup] {
        let groups = switch kind {
        case .emoji:
            Self.emojiGroups.map { key, title in SymbolGroup(title: title, items: emojiList(key, maxVersion: maxEmojiVersion)) }
        case .kaomoji:
            Self.kaomojiGroups.map { title, readings in
                var seen = Set<String>()
                return SymbolGroup(title: title, items: readings.flatMap(kaomoji).filter { seen.insert($0).inserted })
            }
        }
        return ([SymbolGroup(title: "最近", items: recent.items)] + groups).filter { !$0.items.isEmpty }
    }
}
