// SPDX-License-Identifier: MIT

import Foundation
import Testing
@testable import NanoFlickCore
#if canImport(ImageIO)
import CoreGraphics
import ImageIO
#endif

@Suite("盤面の背景画像")
struct BoardImageTests {
    private let store = BoardImageStore(directoryURL: FileManager.default.temporaryDirectory
        .appendingPathComponent("BoardImage-\(UUID().uuidString)", isDirectory: true))
    private static let mb = 1_048_576

    private func files() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: store.directoryURL.path).sorted()
    }

    @Test("残りのメモリが減ると、粗い画像、画像なしの順に落とす")
    func picksQuality() {
        func best(_ available: Int) -> BoardImageQuality? {
            BoardImageQuality.best(availableBytes: available * Self.mb) { $0 == .full ? 2 * Self.mb : Self.mb / 2 }
        }
        #expect(best(40) == .full)
        #expect(best(28) == .full)
        #expect(best(27) == .low)
        #expect(best(13) == .low)
        #expect(best(12) == nil)
        #expect(best(0) == nil)
        #expect(BoardImageQuality.best(availableBytes: .max) { _ in nil } == nil)
    }

    @Test("展開しても縦は 1.5MB、横は 2MB に収まる (iPhone 14 Pro Max)")
    func staysSmall() {
        func megabytes(_ landscape: Bool, _ quality: BoardImageQuality) -> Double {
            let size = BoardImageStore.pixelSize(screenShort: 430, screenLong: 932, scale: 3, landscape: landscape, quality: quality)
            return Double(size.width * size.height * 4) / Double(Self.mb)
        }
        #expect(megabytes(false, .full) < 1.5)
        #expect(megabytes(true, .full) < 2)
        #expect(megabytes(false, .low) < 0.4)
        #expect(megabytes(true, .low) < 0.7)
    }

    @Test("どんな画像でも、キーの文字のコントラストは 4.5 以上")
    func keysStayReadable() {
        func over(_ tone: BoardImageTone, _ below: Double) -> Double { tone.white * tone.alpha + below * (1 - tone.alpha) }
        func luminance(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        for dark in [false, true] {
            for key in BoardImageTone.Key.allCases {
                for opacity in [0, 0.5, 0.6, 0.9, 1, .nan] {
                    for picture in [0.0, 0.5, 1] {
                        let fill = luminance(over(.key(key, dark: dark, opacity: opacity), over(.veil(dark: dark), picture)))
                        let contrast = dark ? 1.05 / (fill + 0.05) : (fill + 0.05) / 0.05
                        #expect(contrast >= 4.5, "dark=\(dark) \(key) \(opacity) \(picture)")
                    }
                }
            }
        }
    }

    @Test("画像を替えると前の画像は消え、濃さは残る")
    func replaces() throws {
        defer { store.remove() }
        #expect(store.style() == nil)
        func replace() throws -> BoardImageStyle {
            try store.replace(screenShort: 390, screenLong: 844, scale: 3) { url, _, _ in try Data([1]).write(to: url) }
        }
        var first = try replace()
        #expect(first.keyOpacity == BoardImageStyle.defaultOpacity)
        #expect(try files().count == 5)
        first.keyOpacity = 0.8
        try store.save(first)
        let second = try replace()
        #expect(second.id != first.id && second.keyOpacity == 0.8)
        #expect(store.style() == second)
        #expect(try files().filter { $0.hasPrefix(second.id) }.count == 4)
        #expect(try files().count == 5)
        store.remove()
        #expect(store.style() == nil)
    }

    @Test("まとめて送ると、別の場所で同じ画像になる。外すことも送れる")
    func sendsPackage() throws {
        let other = BoardImageStore(directoryURL: store.directoryURL.appendingPathExtension("keyboard"))
        defer { store.remove(); other.remove() }
        func fill(_ byte: UInt8) throws -> BoardImageStyle {
            try store.replace(screenShort: 390, screenLong: 844, scale: 3) { url, _, _ in try Data([byte]).write(to: url) }
        }
        _ = try fill(1)
        try other.install(package: store.package())
        var style = try fill(2)
        style.keyOpacity = 0.7
        try store.save(style)
        try other.install(package: store.package())
        #expect(other.style() == style)
        let names = try files()
        #expect(try FileManager.default.contentsOfDirectory(atPath: other.directoryURL.path).sorted() == names)
        #expect(try Data(contentsOf: other.imageURL(style, landscape: true, quality: .low)) == Data([2]))
        // 同じ画像を、濃さだけ変えて送り直す
        style.keyOpacity = 0.9
        try store.save(style)
        try other.install(package: store.package())
        #expect(other.style() == style)
        // 壊れたデータでは変わらない
        #expect(throws: (any Error).self) { try other.install(package: Data([1, 2, 3])) }
        #expect(other.style() == style)
        store.remove()
        try other.install(package: store.package())
        #expect(other.style() == nil)
    }

    @Test("保存に失敗したら前の画像のまま")
    func keepsOldOnFailure() throws {
        defer { store.remove() }
        let old = try store.replace(screenShort: 390, screenLong: 844, scale: 3) { url, _, _ in try Data([1]).write(to: url) }
        let before = try files()
        var count = 0
        #expect(throws: CocoaError.self) {
            _ = try store.replace(screenShort: 390, screenLong: 844, scale: 3) { url, _, _ in
                count += 1
                if count == 3 { throw CocoaError(.fileWriteUnknown) }
                try Data([2]).write(to: url)
            }
        }
        #expect(store.style() == old)
        #expect(try files() == before)
    }

    #if canImport(ImageIO)
    private func picture(width: Int, height: Int, orientation: Int = 1) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    @Test("写真を縮小して保存し、メモリに合う 1 枚を読む", arguments: [1, 6])
    func savesAndLoads(orientation: Int) throws {
        defer { store.remove() }
        let style = try store.save(imageData: picture(width: 4032, height: 3024, orientation: orientation),
                                   screenShort: 430, screenLong: 932, scale: 3)
        for landscape in [false, true] {
            for (available, quality) in [(100, BoardImageQuality.full), (20, .low)] {
                let loaded = try #require(store.load(style, landscape: landscape, availableBytes: available * Self.mb))
                let size = BoardImageStore.pixelSize(screenShort: 430, screenLong: 932, scale: 3, landscape: landscape, quality: quality)
                #expect(loaded.quality == quality)
                #expect(loaded.image.width == size.width && loaded.image.height == size.height)
            }
            #expect(store.load(style, landscape: landscape, availableBytes: 0) == nil)
        }
    }

    @Test("小さい画像は引き伸ばさず、壊れたデータは受け付けない")
    func smallAndBroken() throws {
        defer { store.remove() }
        let style = try store.save(imageData: picture(width: 100, height: 100), screenShort: 430, screenLong: 932, scale: 3)
        let image = try #require(store.load(style, landscape: false, availableBytes: 100 * Self.mb)).image
        #expect(image.width <= 100 && image.height <= 100)
        #expect(throws: CocoaError.self) {
            _ = try store.save(imageData: Data([1, 2, 3]), screenShort: 430, screenLong: 932, scale: 3)
        }
        #expect(store.style() == style)
    }
    #endif
}
