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

    // MARK: - 保存

    private static let key = "entitlement"

    /// 記録がないか、壊れていれば、体験の開始前とみなす。
    public static func load(_ defaults: UserDefaults) -> Entitlement {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Entitlement()
    }

    public func save(_ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}
