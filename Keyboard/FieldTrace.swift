// SPDX-License-Identifier: MIT

import Foundation

/// 入力欄に何をしたかの記録。不具合を調べるために使う。本文は残さず、文字数と順番だけを覚える。
struct FieldTrace {
    private var lines: [String] = []

    mutating func add(_ event: String, _ text: String = "") {
        let time = ProcessInfo.processInfo.systemUptime.truncatingRemainder(dividingBy: 1000)
        lines.append(String(format: "%.2f ", time) + event + (text.isEmpty ? "" : "\(text.count)"))
        if lines.count > 60 { lines.removeFirst() }
    }

    var report: String {
        "NanoFlick \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") / "
            + ProcessInfo.processInfo.operatingSystemVersionString + "\n" + lines.joined(separator: " | ")
    }
}
