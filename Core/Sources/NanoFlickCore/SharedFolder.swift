// SPDX-License-Identifier: MIT

import Foundation

/// アプリとキーボードが共有する場所 (App Group)。書くのはアプリだけ。
/// キーボードは、フルアクセスがないと読むことしかできない。
public struct SharedFolder: Sendable {
    public static let groupId = "group.app.nanoflick.ios"

    /// 署名に App Group がなければ nil。そのときは、クリップボードで渡す。
    public static let group: SharedFolder? = {
        #if canImport(Darwin)
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupId).map(SharedFolder.init)
        #else
        return nil
        #endif
    }()

    private let url: URL

    public init(_ url: URL) { self.url = url }

    public var images: BoardImageStore {
        BoardImageStore(directoryURL: url.appendingPathComponent("BoardImage", isDirectory: true))
    }

    /// アプリがまだ何も書いていなければ nil。
    public var settings: KeyboardSettings? { read("settings") }

    public func save(_ settings: KeyboardSettings) throws { try write(settings, "settings") }

    public var dictionary: UserDictionary? { read("dictionary") }

    public func save(_ dictionary: UserDictionary) throws { try write(dictionary, "dictionary") }

    /// アプリの領域に残る設定と辞書を、まだ共有していない項目だけ移す。
    public func migrate(settings: KeyboardSettings, dictionary: UserDictionary) throws {
        if !FileManager.default.fileExists(atPath: file("settings").path) { try save(settings) }
        if !FileManager.default.fileExists(atPath: file("dictionary").path) { try save(dictionary) }
    }

    /// 記録がないか、壊れていれば、体験の開始前とみなす。
    public var entitlement: Entitlement { read("entitlement") ?? Entitlement() }

    public func save(_ entitlement: Entitlement) throws { try write(entitlement, "entitlement") }

    /// 学習を消す依頼の番号。キーボードは、処理した番号と違えば消す。
    public var forgetRequest: String? { read("forget") }

    public func requestForget() throws { try write(UUID().uuidString, "forget") }

    private func file(_ name: String) -> URL { url.appendingPathComponent(name + ".json") }

    private func read<T: Decodable>(_ name: String) -> T? {
        (try? Data(contentsOf: file(name))).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    private func write<T: Encodable>(_ value: T, _ name: String) throws {
        try JSONEncoder().encode(value).write(to: file(name), options: .atomic)
    }
}
