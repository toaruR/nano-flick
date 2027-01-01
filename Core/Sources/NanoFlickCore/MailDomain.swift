// SPDX-License-Identifier: MIT

import Foundation

/// メールアドレスの「@」から後ろ。名前に続かない「@」は SNS の ID などとみなし、扱わない。
enum MailDomain {
    /// 名前に使う字。
    static func isName(_ c: Character) -> Bool { Kana.isASCIIAlphanumeric(c) || "._%+-".contains(c) }

    /// 「@」を含み、ASCII だけでできている。
    static func isPlainAddress(_ text: String) -> Bool { text.contains("@") && text.allSatisfy(\.isASCII) }

    /// 打ち終えたドメイン。「@」から始まる。`context` は `text` の前にある文字。
    static func domains(in text: String, context: String) -> [String] {
        text.indices.filter { text[$0] == "@" && followsName($0, in: text, context: context) }.compactMap { at in
            var body = String(text[text.index(after: at)...].prefix(while: isBody))
            while let last = body.last, ".-".contains(last) { body.removeLast() }
            return isWhole(body) ? "@" + body : nil
        }
    }

    /// 末尾の打ちかけのドメイン。「@」だけのときも返す。
    static func typing(_ text: String, context: String) -> String? {
        guard let at = text.lastIndex(of: "@"), followsName(at, in: text, context: context),
              text[text.index(after: at)...].allSatisfy(isBody) else { return nil }
        return String(text[at...])
    }

    private static func isBody(_ c: Character) -> Bool { Kana.isASCIIAlphanumeric(c) || ".-".contains(c) }

    private static func followsName(_ at: String.Index, in text: String, context: String) -> Bool {
        (text[..<at].last ?? context.last).map(isName) == true
    }

    /// 「.」で 2 つ以上に分かれ、最後が英字 2 字以上。
    private static func isWhole(_ body: String) -> Bool {
        let labels = body.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, let last = labels.last else { return false }
        return labels.allSatisfy { !$0.isEmpty } && last.count >= 2 && last.allSatisfy(\.isLetter)
    }
}
