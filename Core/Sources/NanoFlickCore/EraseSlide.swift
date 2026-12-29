// SPDX-License-Identifier: MIT

/// ⌫ を左へ滑らせて、消す文字数を選ぶ。指の位置だけで決まるので、右へ戻せば減る。
public struct EraseSlide: Sendable, Equatable {
    /// 1 文字目を選ぶまでの幅。タップのぶれと区別する。
    public static let slack = 20.0
    /// 盤面の端までに選べるようにしたい文字数。
    private static let reach = 25.0

    /// 触れた位置の x。
    public let start: Double
    /// 1 文字分の幅。⌫ を左寄りに置いていると、選べる数を保つために狭くする。
    public let step: Double

    public init(start: Double) {
        self.start = start
        step = min(12, max(5, (start - Self.slack) / Self.reach))
    }

    public func count(at x: Double) -> Int {
        let distance = start - x - Self.slack
        return distance < 0 ? 0 : Int(distance / step) + 1
    }
}
