// SPDX-License-Identifier: MIT

import Foundation

/// 盤面の調整を使えるかどうか。アプリが購入の記録から作り、キーボードは読むだけ。
/// 入力、変換、学習、保存済みの盤面と画像の表示は、これに関係なく使える。
public struct Entitlement: Codable, Equatable, Sendable {
    public static let trialProduct = "app.nanoflick.ios.trial7"
    public static let fullProduct = "app.nanoflick.ios.full"
    public static let trialDays = 7
    private static let day: TimeInterval = 24 * 60 * 60

    public enum State: Equatable, Sendable {
        case notStarted
        case trial(until: Date)
        case expired
        case purchased

        /// 盤面の変形と、画像の変更ができる。
        public var canAdjust: Bool {
            switch self {
            case .trial, .purchased: return true
            case .notStarted, .expired: return false
            }
        }
    }

    /// 体験の購入日時。始めていなければ nil。
    public var trialStart: Date?
    /// 買い切りを買っている。返金されたら false に戻す。
    public var isPurchased: Bool

    public init(trialStart: Date? = nil, isPurchased: Bool = false) {
        self.trialStart = trialStart
        self.isPurchased = isPurchased
    }

    /// `lastSeen` は、前に判定したときの時刻。時計を戻しても、体験は延びない。
    public func state(now: Date, lastSeen: Date? = nil) -> State {
        if isPurchased { return .purchased }
        guard let trialStart else { return .notStarted }
        let end = trialStart.addingTimeInterval(Double(Self.trialDays) * Self.day)
        return Self.latest(now, lastSeen) < end ? .trial(until: end) : .expired
    }

    /// 体験の残り日数。端数は切り上げる。体験中でなければ nil。
    public func daysLeft(now: Date, lastSeen: Date? = nil) -> Int? {
        guard case .trial(let end) = state(now: now, lastSeen: lastSeen) else { return nil }
        let left = end.timeIntervalSince(Self.latest(now, lastSeen)) / Self.day
        return min(Self.trialDays, Int(left.rounded(.up)))
    }

    /// 次の判定のために覚えておく時刻。
    public static func latest(_ now: Date, _ lastSeen: Date?) -> Date { max(now, lastSeen ?? now) }

    // MARK: - 購入の記録

    /// App Store に残っている、1 つの商品の記録。
    public enum Record: Equatable, Sendable {
        case owned(since: Date)
        case revoked
        /// 記録がない、または確かめられない。通信できないときと区別できない。
        case unknown
    }

    /// 購入の記録を反映する。確かめられなかった分は前のままにして、買った人を止めない。
    public mutating func apply(trial: Record, full: Record) {
        if case .owned(let since) = trial { trialStart = since } // 取り消されても、体験をやり直せるようにはしない
        switch full {
        case .owned: isPurchased = true
        case .revoked: isPurchased = false
        case .unknown: break
        }
    }
}
