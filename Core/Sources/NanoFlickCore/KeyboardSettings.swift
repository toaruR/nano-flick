// SPDX-License-Identifier: MIT

import Foundation

/// アプリの画面で決める、キーボードの設定。
public struct KeyboardSettings: Codable, Equatable, Sendable {
    /// 候補の帯に、メモリと変換の速さを出す。
    public var showsStatus = false
    /// キーを押したときの音。
    public var clicks = true
    /// キーを押したときの振動。
    public var haptics = false
    /// 確定したあと、前に続けて使った文や文節を候補の帯に出す。オフの間は覚えもしない。
    public var predictsNext = true
    /// 英字入力に QWERTY 配列を使う。
    public var qwerty = false

    public init() {}

    /// 保存データを読む。項目がなければ初期値にする。
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        showsStatus = try values.decodeIfPresent(Bool.self, forKey: .showsStatus) ?? false
        clicks = try values.decodeIfPresent(Bool.self, forKey: .clicks) ?? true
        haptics = try values.decodeIfPresent(Bool.self, forKey: .haptics) ?? false
        predictsNext = try values.decodeIfPresent(Bool.self, forKey: .predictsNext) ?? true
        qwerty = try values.decodeIfPresent(Bool.self, forKey: .qwerty) ?? false
    }

    private static let key = "settings"

    public static func load(_ defaults: UserDefaults = .standard) -> KeyboardSettings {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? KeyboardSettings()
    }

    public func save(_ defaults: UserDefaults = .standard) { defaults.set(data, forKey: Self.key) }

    public var data: Data { (try? JSONEncoder().encode(self)) ?? Data() }

    // MARK: - アプリからキーボードへ、クリップボードで渡すときの種類

    public static let packageType = "app.nanoflick.settings"
    /// 覚えた表記をすべて消す合図。
    public static let forgetType = "app.nanoflick.forget"
}
