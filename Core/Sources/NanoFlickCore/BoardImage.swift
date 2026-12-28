// SPDX-License-Identifier: MIT

import Foundation

/// キーボードの大きさ (pt)。
public enum KeyboardSize {
    /// 候補の帯。
    public static let bar = 42.0

    public static func height(landscape: Bool, scale: Double) -> Double {
        bar + board(landscape: landscape) * scale
    }

    /// 倍率 1 のときの盤面の高さ。
    public static func board(landscape: Bool) -> Double { landscape ? 158 : 228 }
}

/// 盤面の背景画像の細かさ。メモリは JPEG の画質ではなく画素数で決まるので、画素数を落とした 2 種類を作っておく。
public enum BoardImageQuality: String, CaseIterable, Sendable {
    case full, low

    /// 画面の画素数に対する割合。
    var resolution: Double { self == .full ? 1.0 / 2 : 1.0 / 4 }

    /// 画像を読んだあとに残しておくメモリ。変換や候補の一覧で増える分。
    var reserveBytes: Int { (self == .full ? 24 : 12) * 1_048_576 }

    /// 残りのメモリで読める、いちばん細かいもの。どれも危なければ nil (画像なし)。
    /// decodedBytes は展開したあとの大きさ (画像がなければ nil)。読む途中は 2 倍要るとみなす。
    public static func best(availableBytes: Int, decodedBytes: (Self) -> Int?) -> Self? {
        allCases.first { quality in
            guard let bytes = decodedBytes(quality) else { return false }
            return availableBytes >= bytes * 2 + quality.reserveBytes
        }
    }
}

/// 画像の上に置くキーの色 (灰色と不透明度)。どんな画像でも文字とのコントラストが 4.5 以上になる範囲にする。
public struct BoardImageTone: Equatable, Sendable {
    public let white: Double
    public let alpha: Double

    public enum Key: CaseIterable, Sendable { case character, function, pressed }

    /// 画像の全面に重ねる色。
    public static func veil(dark: Bool) -> Self { dark ? Self(white: 0.08, alpha: 0.30) : Self(white: 1, alpha: 0.24) }

    public static func key(_ key: Key, dark: Bool, opacity: Double) -> Self {
        let opacity = BoardImageStyle.clamp(opacity)
        return switch key {
        case .character: Self(white: dark ? 0.16 : 1, alpha: opacity)
        case .function: Self(white: dark ? 0.20 : 0.72, alpha: opacity)
        case .pressed: Self(white: dark ? 0.38 : 0.70, alpha: 0.92)
        }
    }
}

/// 選んだ画像と見た目の設定。
public struct BoardImageStyle: Codable, Equatable, Sendable {
    public static let opacityRange = 0.5...0.9
    public static let defaultOpacity = 0.6

    /// 画像を選ぶたびに変わる。ファイル名にも使う。
    public let id: String
    /// キーの濃さ。
    public var keyOpacity: Double

    static func clamp(_ value: Double) -> Double {
        value.isFinite ? min(opacityRange.upperBound, max(opacityRange.lowerBound, value)) : defaultOpacity
    }
}

/// 背景画像の保存先。アプリが縮小して書き、キーボードは縮小済みの 1 枚だけを読む。元の写真は保存しない。
public struct BoardImageStore: Sendable {
    public let directoryURL: URL
    private var styleURL: URL { directoryURL.appendingPathComponent("style.json") }

    public init(directoryURL: URL) { self.directoryURL = directoryURL }

    /// アプリとキーボードが、それぞれ自分の領域に持つ。
    public static let own = BoardImageStore(directoryURL: FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("BoardImage", isDirectory: true))

    public func style() -> BoardImageStyle? {
        guard let data = try? Data(contentsOf: styleURL),
              var style = try? JSONDecoder().decode(BoardImageStyle.self, from: data),
              UUID(uuidString: style.id) != nil else { return nil }
        style.keyOpacity = BoardImageStyle.clamp(style.keyOpacity)
        return style
    }

    public func save(_ style: BoardImageStyle) throws {
        try JSONEncoder().encode(style).write(to: styleURL, options: .atomic)
    }

    public func remove() { try? FileManager.default.removeItem(at: directoryURL) }

    public func imageURL(_ style: BoardImageStyle, landscape: Bool, quality: BoardImageQuality) -> URL {
        directoryURL.appendingPathComponent("\(style.id)-\(landscape ? "landscape" : "portrait")-\(quality.rawValue).jpg")
    }

    /// 保存する画像の画素数。キーボードをいちばん高くしても足りる大きさにする。screenShort / screenLong は画面の短辺と長辺 (pt)。
    static func pixelSize(screenShort: Double, screenLong: Double, scale: Double,
                          landscape: Bool, quality: BoardImageQuality) -> (width: Int, height: Int) {
        let width = landscape ? screenLong * 3 / 4 : screenShort // 横向きの両脇は iOS の領域で、キーボードには描けない
        let height = KeyboardSize.height(landscape: landscape, scale: BoardShape.heightRange.upperBound)
        let ratio = scale * quality.resolution
        return (Int((width * ratio).rounded()), Int((height * ratio).rounded()))
    }

    /// 新しい画像に切り替え、前の画像を消す。write は 1 枚を指定の画素数で書く。
    func replace(screenShort: Double, screenLong: Double, scale: Double,
                 write: (URL, Int, Int) throws -> Void) throws -> BoardImageStyle {
        let style = BoardImageStyle(id: UUID().uuidString, keyOpacity: self.style()?.keyOpacity ?? BoardImageStyle.defaultOpacity)
        try activate(style) { url, landscape, quality in
            let size = Self.pixelSize(screenShort: screenShort, screenLong: screenLong, scale: scale, landscape: landscape, quality: quality)
            try write(url, size.width, size.height)
        }
        return style
    }

    /// 4 枚を全部書いてから style に切り替え、ほかの画像を消す。失敗したら前のまま。
    private func activate(_ style: BoardImageStyle, write: (URL, Bool, BoardImageQuality) throws -> Void) throws {
        let files = FileManager.default
        try files.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        func removeImages(where matches: (String) -> Bool) {
            for name in (try? files.contentsOfDirectory(atPath: directoryURL.path)) ?? [] where name.hasSuffix(".jpg") && matches(name) {
                try? files.removeItem(at: directoryURL.appendingPathComponent(name))
            }
        }
        do {
            for landscape in [false, true] {
                for quality in BoardImageQuality.allCases {
                    try write(imageURL(style, landscape: landscape, quality: quality), landscape, quality)
                }
            }
            try save(style)
        } catch {
            if self.style()?.id != style.id { removeImages { $0.hasPrefix(style.id) } }
            throw error
        }
        removeImages { !$0.hasPrefix(style.id) }
    }

    // MARK: - アプリからキーボードへの受け渡し

    /// クリップボードに置くときの種類。
    public static let packageType = "app.nanoflick.board-image"

    /// style が nil なら「画像を外す」。images は imageURL のファイル名ごと。
    private struct Package: Codable {
        let style: BoardImageStyle?
        let images: [String: Data]
    }

    /// 今の画像と設定を 1 つにまとめる。
    public func package() throws -> Data {
        let style = style()
        var images: [String: Data] = [:]
        if let style {
            for landscape in [false, true] {
                for quality in BoardImageQuality.allCases {
                    let url = imageURL(style, landscape: landscape, quality: quality)
                    images[url.lastPathComponent] = try Data(contentsOf: url)
                }
            }
        }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(Package(style: style, images: images))
    }

    /// package() のデータを、ここに入れる。
    public func install(package data: Data) throws {
        let package = try PropertyListDecoder().decode(Package.self, from: data)
        guard let style = package.style else { return remove() }
        // id はファイル名になるので、UUID だけを受け付ける
        guard UUID(uuidString: style.id) != nil else { throw CocoaError(.fileReadCorruptFile) }
        try activate(style) { url, _, _ in
            guard let image = package.images[url.lastPathComponent] else { throw CocoaError(.fileReadCorruptFile) }
            try image.write(to: url, options: .atomic)
        }
    }
}

#if canImport(ImageIO)
import CoreGraphics
import ImageIO

extension BoardImageStore {
    /// 写真を盤面の大きさに切り抜き・縮小して保存する。
    public func save(imageData: Data, screenShort: Double, screenLong: Double, scale: Double) throws -> BoardImageStyle {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let size = Self.size(of: source) else { throw CocoaError(.fileReadCorruptFile) }
        return try replace(screenShort: screenShort, screenLong: screenLong, scale: scale) { url, width, height in
            try Self.write(source, sourceSize: size, to: url, width: width, height: height)
        }
    }

    /// 残りのメモリに合う 1 枚を展開して返す。
    public func load(_ style: BoardImageStyle, landscape: Bool, availableBytes: Int) -> (image: CGImage, quality: BoardImageQuality)? {
        func open(_ quality: BoardImageQuality) -> CGImageSource? {
            CGImageSourceCreateWithURL(imageURL(style, landscape: landscape, quality: quality) as CFURL,
                                       [kCGImageSourceShouldCache: false] as CFDictionary)
        }
        let best = BoardImageQuality.best(availableBytes: availableBytes) { quality in
            open(quality).flatMap { Self.size(of: $0) }.map { Int($0.width * $0.height) * 4 }
        }
        guard let best, let source = open(best),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { return nil }
        return (image, best)
    }

    private static func size(of source: CGImageSource) -> CGSize? {
        guard let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Double,
              let height = info[kCGImagePropertyPixelHeight] as? Double, width > 0, height > 0 else { return nil }
        // 5 以上は 90 度回して表示する写真
        let turned = (info[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        return turned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    private static func write(_ source: CGImageSource, sourceSize: CGSize, to url: URL, width: Int, height: Int) throws {
        // 小さい画像は引き伸ばさない。表示のときに GPU が広げる
        let fill = max(Double(width) / sourceSize.width, Double(height) / sourceSize.height)
        let shrink = max(1, fill)
        let target = CGSize(width: max(1, (Double(width) / shrink).rounded()), height: max(1, (Double(height) / shrink).rounded()))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int((max(sourceSize.width, sourceSize.height) * min(1, fill)).rounded(.up)),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let context = CGContext(data: nil, width: Int(target.width), height: Int(target.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw CocoaError(.fileReadCorruptFile) }
        let box = CGRect(origin: .zero, size: target)
        // 透明な部分は白にする
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(box)
        context.interpolationQuality = .high
        let cover = max(target.width / CGFloat(image.width), target.height / CGFloat(image.height))
        let drawn = CGSize(width: CGFloat(image.width) * cover, height: CGFloat(image.height) * cover)
        context.draw(image, in: CGRect(x: (target.width - drawn.width) / 2, y: (target.height - drawn.height) / 2,
                                       width: drawn.width, height: drawn.height))
        guard let result = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, result, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }
}
#endif
