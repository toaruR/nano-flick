// SPDX-License-Identifier: MIT

/// 学習から出た候補。長押しで学習から消すときに使う。
public struct LearnedCandidate: Equatable {
    enum Source: Equatable {
        case words([ConversionMemory.Entry])
        /// 確定したあとに出す続き。
        case next
    }

    /// 帯に出ている候補。
    public let text: String
    let source: Source

    /// 忘れる語。候補が「これは学習文字列」でも、覚えているのは「学習文字列」だけのことがある。
    public var words: [String] {
        switch source {
        case .words(let entries): entries.map(\.text)
        case .next: [text]
        }
    }
}
