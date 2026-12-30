// SPDX-License-Identifier: MIT

import Foundation

public enum LayoutId: String, Sendable, CaseIterable {
    case kana, abc, number

    var label: String {
        switch self {
        case .kana: "あいう"
        case .abc: "ABC"
        case .number: "123"
        }
    }
}

public enum KeyAction: Sendable, Equatable {
    /// 変換の対象になる 1 文字。
    case kana(Character)
    /// そのまま入れる文字。
    case text(String)
    /// 直前のかなを濁点、半濁点、小書きに順送りする。
    case modifyKana
    /// 直前のかなに濁点か半濁点を付ける。
    case markKana(KanaMark)
    /// 未確定を変換前のかなに戻して、途中を直す。
    case editReading
    case shift
    case delete
    case space
    case enter
    /// カーソルを動かす。未確定の間は、文節の区切りを動かす。
    case moveCursor(Int)
    case switchLayout(LayoutId)
    case nextKeyboard
    case dismiss
    /// 絵文字や顔文字の一覧を開く。
    case symbols(SymbolKind)
}

public enum FlickDirection: Sendable, CaseIterable {
    case center, left, up, right, down

    /// これより短い動きはタップとみなす (pt)。
    public static let threshold = 16.0

    public init(dx: Double, dy: Double) {
        if hypot(dx, dy) < Self.threshold {
            self = .center
        } else if abs(dx) >= abs(dy) {
            self = dx < 0 ? .left : .right
        } else {
            self = dy < 0 ? .up : .down
        }
    }
}

public struct FlickKey: Sendable, Equatable {
    /// 盤面での場所。配列を切り替えても同じ場所なら同じ名前。
    public let slot: String
    /// 変形する前の盤面 (1 × 1) での場所。
    public let rect: BoardRect
    public let label: String
    public let name: String
    public let action: KeyAction
    public let flicks: [FlickDirection: KeyAction]
    /// false なら、今は押しても何も起きない。
    public let isEnabled: Bool

    init(_ slot: String, _ column: Double, _ row: Int, columns: Double = 1, rows: Int = 1, _ label: String, _ action: KeyAction,
         flicks: [FlickDirection: KeyAction] = [:], name: String? = nil, isEnabled: Bool = true) {
        self.slot = slot
        rect = BoardRect(column / 5, Double(row) / 4, columns / 5, Double(rows) / 4)
        self.label = label
        self.name = name ?? label
        self.action = action
        self.flicks = flicks
        self.isEnabled = isEnabled
    }

    /// 割り当てのない方向は nil。
    public func action(for direction: FlickDirection) -> KeyAction? {
        direction == .center ? action : flicks[direction]
    }

    /// 「あ」から「わ」のキー。「小゛゜」と句読点は含まない。
    public var isKana: Bool { if case .kana(let c) = action { Kana.isKana(c) } else { false } }

    /// このキーを同じ向きに弾いたときのかな。かなでなければ nil。
    public func nearKana(for direction: FlickDirection, weight: Double) -> NearKana? {
        guard case .kana(let c) = action(for: direction), Kana.isKana(c) else { return nil }
        return NearKana(c, weight: weight)
    }

    /// 弾いている間に見せる文字。
    public func preview(for direction: FlickDirection) -> String {
        switch action(for: direction) {
        case .kana(let c): String(c)
        case .text(let s): s
        case .markKana(let mark): String(mark.rawValue)
        case .switchLayout(let id): id.label
        case .none: ""
        default: label
        }
    }
}

/// 英字の大文字と小文字。「a/A」を 1 回押すと次の 1 字だけ、素早く 2 回押すとずっと大文字。
public struct LetterCase: Equatable, Sendable {
    /// あと何字を大文字にするか。
    private var remaining = 0
    private var pressedAt = -Double.infinity
    static let quickPress = 0.3

    public init() {}

    public var isUpper: Bool { remaining > 0 }
    public var isLocked: Bool { remaining == .max }

    public mutating func press(at time: Double) {
        let isQuick = time - pressedAt <= Self.quickPress
        pressedAt = time
        switch remaining {
        case 0: remaining = 1
        case 1 where isQuick: remaining = .max
        default: remaining = 0
        }
    }

    /// 1 字を打つ。
    public mutating func apply(to text: String) -> String {
        guard isUpper else { return text }
        if !isLocked { remaining = 0 }
        return text.uppercased()
    }
}

/// 5 列 × 4 段の盤面。
public enum Layouts {
    // 順に タップ・左・上・右・下。空白は割り当てなし
    private static let kana = [
        "あいうえお", "かきくけこ", "さしすせそ",
        "たちつてと", "なにぬねの", "はひふへほ",
        "まみむめも", "や「ゆ」よ", "らりるれろ",
        "", "わをんー〜", "、。？！…",
    ]
    private static let abc = [
        "@#/&_", "abc  ", "def  ",
        "ghi  ", "jkl  ", "mno  ",
        "pqrs ", "tuv  ", "wxyz ",
        "", "'\"():", ".,?!-",
    ]
    private static let number = [
        "1☆♪→ ", "2¥$€ ", "3%°# ",
        "4○*・ ", "5+×÷ ", "6<=> ",
        "7「」: ", "8〒々〆 ", "9^|\\ ",
        "()[] ", "0〜…  ", ".,-/ ",
    ]

    public static func keys(_ id: LayoutId, needsGlobe: Bool, isComposing: Bool, enterLabel: String) -> [FlickKey] {
        // タップで、かな、数字、英字の順に替わる。弾けば直接選べる
        let (next, name): (LayoutId, String) = switch id {
        case .kana: (.number, "数字と英字")
        case .number: (.abc, "英字")
        case .abc: (.kana, "かな")
        }
        let direct: [FlickDirection: LayoutId] = [.left: .number, .right: .abc, .up: .kana]
        var keys = [
            FlickKey("side0", 0, 0, id == .kana ? "数英" : next.label, .switchLayout(next),
                     flicks: direct.filter { $0.value != id }.mapValues { .switchLayout($0) }, name: name),
            FlickKey("side1", 0, 1, "読み", .editReading, name: "読みを直す", isEnabled: isComposing),
            FlickKey("side2", 0, 2, columns: needsGlobe ? 0.5 : 1, "☺", .symbols(.emoji), name: "絵文字"),
            FlickKey("kaomoji", needsGlobe ? 0.5 : 0, needsGlobe ? 2 : 3, columns: needsGlobe ? 0.5 : 1, "^_^",
                     .symbols(.kaomoji), name: "顔文字"),
            FlickKey("delete", 4, 0, "⌫", .delete, name: "削除"),
            FlickKey("space", 4, 1, isComposing ? "変換" : "空白", .space),
            FlickKey("left", 4, 2, columns: 0.5, "←", .moveCursor(-1), name: "カーソルを左へ"),
            FlickKey("right", 4.5, 2, columns: 0.5, "→", .moveCursor(1), name: "カーソルを右へ"),
            FlickKey("enter", 4, 3, isComposing ? "確定" : enterLabel, .enter),
        ]
        if needsGlobe { keys.append(FlickKey("side3", 0, 3, "🌐", .nextKeyboard, name: "次のキーボード")) }

        let table = switch id {
        case .kana: kana
        case .abc: abc
        case .number: number
        }
        for (index, characters) in table.enumerated() {
            let slot = "key\(index)", column = Double(1 + index % 3), row = index / 3
            guard !characters.isEmpty else {
                keys.append(id == .kana
                    ? FlickKey(slot, column, row, "小゛゜", .modifyKana,
                               flicks: [.left: .markKana(.dakuten), .right: .markKana(.handakuten)], name: "濁点、半濁点、小文字")
                    : FlickKey(slot, column, row, "a/A", .shift, name: "大文字"))
                continue
            }
            var actions: [FlickDirection: KeyAction] = [:]
            for (direction, c) in zip(FlickDirection.allCases, characters) where c != " " {
                actions[direction] = id == .kana ? .kana(c) : .text(String(c))
            }
            let label = switch id {
            case .kana: index == 11 ? "、。?!" : String(characters.prefix(1))
            case .abc: characters.trimmingCharacters(in: .whitespaces)
            case .number: index == 9 ? "()[]" : index == 11 ? ".,-/" : String(characters.prefix(1))
            }
            let tap = actions.removeValue(forKey: .center)!
            keys.append(FlickKey(slot, column, row, label, tap, flicks: actions))
        }
        return keys
    }
}
