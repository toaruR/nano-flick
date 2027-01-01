// SPDX-License-Identifier: MIT

import Foundation

/// フリックガイドの 1 方向分のタイル。
public struct FlickGuideTile: Sendable, Equatable {
    public let direction: FlickDirection
    public let rect: BoardRect
    public let label: String

    public init(direction: FlickDirection, rect: BoardRect, label: String) {
        self.direction = direction
        self.rect = rect
        self.label = label
    }
}

/// キー押下時に四方スワイプ時の文字を十字配置するための純粋ロジック。
public enum FlickGuide {
    private static let minTileWidth = 44.0
    private static let maxTileWidth = 56.0
    private static let minTileHeight = 40.0
    private static let maxTileHeight = 50.0
    private static let keyWidthRatio = 0.78
    private static let keyHeightRatio = 0.82
    private static let gap = 3.0
    private static let margin = 4.0

    /// 指定キーに表示する方向別ラベル。フリック割り当てのないキーは空辞書。
    public static func labels(for key: FlickKey, letterCase: LetterCase = LetterCase()) -> [FlickDirection: String] {
        guard !key.flicks.isEmpty else { return [:] }
        var result: [FlickDirection: String] = [:]

        switch key.action {
        case .kana(let c):
            result[.center] = String(c)
        case .text(let text):
            result[.center] = letterCase.isUpper ? text.uppercased() : text
        default:
            if !key.label.isEmpty { result[.center] = key.label }
        }

        var hasFlick = false
        for direction in FlickDirection.allCases where direction != .center {
            guard let action = key.flicks[direction] else { continue }
            var text = key.preview(for: direction)
            guard !text.isEmpty else { continue }
            if case .text = action, letterCase.isUpper { text = text.uppercased() }
            result[direction] = text
            hasFlick = true
        }
        return hasFlick ? result : [:]
    }

    /// 押下キー中心 `anchor` を基準に、`bounds` 内に収まる十字タイル配置を計算する。
    public static func layout(
        labels: [FlickDirection: String],
        anchor: BoardPoint,
        keyWidth: Double,
        keyHeight: Double,
        bounds: BoardRect
    ) -> [FlickGuideTile] {
        guard bounds.width > 0, bounds.height > 0, !labels.isEmpty else { return [] }

        let hasLeft = isPresent(labels[.left])
        let hasUp = isPresent(labels[.up])
        let hasRight = isPresent(labels[.right])
        let hasDown = isPresent(labels[.down])

        var tileW = clamp(keyWidth * keyWidthRatio, min: minTileWidth, max: maxTileWidth)
        var tileH = clamp(keyHeight * keyHeightRatio, min: minTileHeight, max: maxTileHeight)

        let cols = Double(1 + (hasLeft ? 1 : 0) + (hasRight ? 1 : 0))
        let rows = Double(1 + (hasUp ? 1 : 0) + (hasDown ? 1 : 0))
        let availW = max(1, bounds.width - 2 * margin - (cols - 1) * gap)
        let availH = max(1, bounds.height - 2 * margin - (rows - 1) * gap)
        tileW = min(tileW, availW / cols)
        tileH = min(tileH, availH / rows)

        let stepX = tileW + gap
        let stepY = tileH + gap

        let leftReach = hasLeft ? tileW * 1.5 + gap : tileW * 0.5
        let rightReach = hasRight ? tileW * 1.5 + gap : tileW * 0.5
        let topReach = hasUp ? tileH * 1.5 + gap : tileH * 0.5
        let bottomReach = hasDown ? tileH * 1.5 + gap : tileH * 0.5

        let minCx = bounds.x + margin + leftReach
        let maxCx = bounds.x + bounds.width - margin - rightReach
        let cx = minCx <= maxCx ? clamp(anchor.x, min: minCx, max: maxCx) : bounds.x + bounds.width * 0.5

        let minCy = bounds.y + margin + topReach
        let maxCy = bounds.y + bounds.height - margin - bottomReach
        let cy = minCy <= maxCy ? clamp(anchor.y, min: minCy, max: maxCy) : bounds.y + bounds.height * 0.5

        let halfW = tileW * 0.5
        let halfH = tileH * 0.5
        var tiles: [FlickGuideTile] = []
        tiles.reserveCapacity(labels.count)

        for direction in FlickDirection.allCases {
            guard let text = labels[direction], !text.isEmpty else { continue }
            let (ox, oy): (Double, Double) = switch direction {
            case .center: (0, 0)
            case .left: (-stepX, 0)
            case .up: (0, -stepY)
            case .right: (stepX, 0)
            case .down: (0, stepY)
            }
            let rect = BoardRect(cx + ox - halfW, cy + oy - halfH, tileW, tileH)
            tiles.append(FlickGuideTile(direction: direction, rect: rect, label: text))
        }
        return tiles
    }

    private static func isPresent(_ text: String?) -> Bool {
        guard let text else { return false }
        return !text.isEmpty
    }

    private static func clamp(_ value: Double, min lower: Double, max upper: Double) -> Double {
        Swift.max(lower, Swift.min(upper, value))
    }
}
