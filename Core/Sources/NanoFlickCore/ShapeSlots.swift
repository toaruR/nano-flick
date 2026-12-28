// SPDX-License-Identifier: MIT

import Foundation

/// 切り替えて使う 3 つの盤面の形。縦と横を別に覚える。
public struct ShapeSlots {
    public static let count = 3
    private static let currentKey = "board.slot"

    private let defaults: UserDefaults

    public init(_ defaults: UserDefaults = .standard) { self.defaults = defaults }

    public var current: Int { min(Self.count - 1, max(0, defaults.integer(forKey: Self.currentKey))) }

    /// 1 つ目は、形が 1 つだけだった頃と同じ場所。
    private func key(_ slot: Int, landscape: Bool) -> String {
        (landscape ? "board.landscape" : "board.portrait") + (slot == 0 ? "" : ".\(slot + 1)")
    }

    private func data(_ slot: Int, landscape: Bool) -> Data? { defaults.data(forKey: key(slot, landscape: landscape)) }

    public func shape(landscape: Bool) -> BoardShape { BoardShape.decode(data(current, landscape: landscape)) }

    public func save(_ shape: BoardShape, landscape: Bool) { defaults.set(shape.encoded(), forKey: key(current, landscape: landscape)) }

    /// 2 つ目と 3 つ目を初めて選んだときは、今の形を写して始める。1 つ目は、調整していなければ標準の形。
    public func select(_ slot: Int) {
        guard slot != current, (0..<Self.count).contains(slot) else { return }
        if slot > 0, data(slot, landscape: false) == nil, data(slot, landscape: true) == nil {
            for landscape in [false, true] { defaults.set(shape(landscape: landscape).encoded(), forKey: key(slot, landscape: landscape)) }
        }
        defaults.set(slot, forKey: Self.currentKey)
    }
}
