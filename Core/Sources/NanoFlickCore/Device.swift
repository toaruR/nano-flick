// SPDX-License-Identifier: MIT

import Foundation

public enum Device {
    /// 変換エンジンの命令を持つ機種か。iPhone 用のアプリは、A12 の iPad にも入る。
    /// エンジンは A13 向けに作るので、ない機種で読むと落ちる。
    public static let canConvert: Bool = {
        #if canImport(Darwin)
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        // 調べられなかったときは、使えるとみなす。ほとんどの機種は使えるため
        guard sysctlbyname("hw.optional.arm.FEAT_DotProd", &value, &size, nil, 0) == 0 else { return true }
        return value != 0
        #else
        return true
        #endif
    }()
}
