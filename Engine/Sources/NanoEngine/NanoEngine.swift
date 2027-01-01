// SPDX-License-Identifier: MIT

import CNano
import Foundation
import NanoFlickCore

/// 変換エンジン。1 本の列で順番に動かし、古くなった依頼は飛ばす。
public final class NanoEngine: @unchecked Sendable {
    static let candidateLimit: UInt32 = 10

    private let queue = DispatchQueue(label: "nano", qos: .userInteractive)
    private let lock = NSLock()
    // queue の中だけで触る
    private var runtime: OpaquePointer?
    private var lastContext = ""
    private var clauses: OpaquePointer?
    // lock で守る
    private var latest = 0
    private var lastMilliseconds = 0.0

    public init() {}

    /// 直前の変換にかかった時間。
    public var milliseconds: Double { lock.withLock { lastMilliseconds } }

    /// モデルと、加える語の辞書 (.mdict のフォルダー) を開く。2 回目からは何もせず、すぐに知らせる。
    public func open(model: String, dictionaries: String? = nil, completion: @escaping @Sendable (Bool) -> Void) {
        queue.async { [self] in
            if runtime == nil, Device.canConvert {
                // 読むだけの重みを書き出す場所
                setenv("TMPDIR", NSTemporaryDirectory(), 1)
                runtime = model.withCString {
                    var config = MitsumeGgmlConfig(model_dir: $0, device_mode: 1, lm_quant: 2, n_threads: 0)
                    return mitsume_ggml_open(&config)
                }
                if let runtime, let dictionaries {
                    for name in ((try? FileManager.default.contentsOfDirectory(atPath: dictionaries)) ?? []).sorted()
                    where name.hasSuffix(".mdict") {
                        _ = nano_dictionary_add(runtime, dictionaries + "/" + name) // 読めない辞書は無くても変換できる
                    }
                }
            }
            completion(runtime != nil)
        }
    }

    public func convert(id: Int, context: String, reading: String, completion: @escaping @Sendable ([String]) -> Void) {
        lock.withLock { latest = id }
        queue.async { [self] in
            guard lock.withLock({ latest == id }), let results = run(context, reading) else { return }
            completion(results)
        }
    }

    /// 終わるまで待つ。まだ開いていなければ nil。
    public func convertNow(id: Int, context: String, reading: String) -> [String]? {
        // 待っている古い依頼を飛ばして、すぐに順番が来るようにする
        lock.withLock { latest = id + 1 }
        return queue.sync { run(context, reading) }
    }

    /// メモリが足りないという知らせを受けたとき。
    public func releaseCaches() {
        queue.async { [self] in
            if let runtime { mitsume_ggml_clear_cache(runtime) }
        }
    }

    public static var memory: (now: Int, peak: Int, left: Int) {
        let m = nano_memory()
        return (Int(m.now), Int(m.peak), Int(m.left))
    }

    private func run(_ context: String, _ reading: String) -> [String]? {
        guard let runtime else { return nil }
        if context != lastContext {
            mitsume_ggml_reset_live(runtime)
            lastContext = context
        }
        let start = DispatchTime.now()
        var list = MitsumeGgmlCandidateList()
        guard mitsume_ggml_convert_live(runtime, context, reading, Self.candidateLimit, &list) == 0 else { return [] }
        defer { mitsume_ggml_candidate_list_free(&list) }
        let results = Self.texts(list)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e6
        lock.withLock { lastMilliseconds = elapsed }
        return results
    }
}

extension NanoEngine: ClauseEditing {
    static let clauseOptionLimit: UInt32 = 300

    public func openClauses(_ request: ConversionRequest, shown: String) -> [Clause]? {
        queue.sync {
            guard let runtime else { return nil }
            free()
            clauses = nano_clauses_open(runtime, request.context, request.reading, shown)
            return list()
        }
    }

    public func resizeClause(_ index: Int, by delta: Int) -> [Clause]? {
        queue.sync {
            guard let runtime, let clauses, nano_clauses_resize(runtime, clauses, index, Int32(delta)) else { return nil }
            return list()
        }
    }

    public func clauseOptions(_ index: Int) -> [String] {
        queue.sync {
            var list = MitsumeGgmlCandidateList()
            guard let runtime, let clauses,
                  nano_clauses_options(runtime, clauses, index, Self.clauseOptionLimit, &list) == 0 else { return [] }
            defer { mitsume_ggml_candidate_list_free(&list) }
            return Self.texts(list)
        }
    }

    public func allOptions(_ request: ConversionRequest, shown: String) -> [String] {
        queue.sync {
            guard let runtime, let opened = nano_clauses_open(runtime, request.context, request.reading, shown) else { return [] }
            defer { nano_clauses_free(opened) }
            var list = MitsumeGgmlCandidateList()
            guard nano_clauses_all(runtime, opened, Self.clauseOptionLimit, &list) == 0 else { return [] }
            defer { mitsume_ggml_candidate_list_free(&list) }
            return Self.texts(list)
        }
    }

    public func closeClauses() {
        queue.async { [self] in free() }
    }

    public func splitClauses(_ request: ConversionRequest, shown: String, completion: @escaping @MainActor @Sendable ([Clause]) -> Void) {
        queue.async { [self] in
            let opened = runtime.flatMap { nano_clauses_open($0, request.context, request.reading, shown) }
            let result = opened.map(Self.list) ?? []
            nano_clauses_free(opened)
            Task { @MainActor in completion(result) }
        }
    }

    private func free() {
        nano_clauses_free(clauses)
        clauses = nil
    }

    private func list() -> [Clause]? {
        clauses.map(Self.list)
    }

    private static func list(_ clauses: OpaquePointer) -> [Clause] {
        (0..<nano_clauses_count(clauses)).map { index in
            let text = nano_clauses_text(clauses, index)
            defer { nano_string_free(text) }
            return Clause(length: nano_clauses_length(clauses, index), text: text.map { String(cString: $0) } ?? "")
        }
    }

    fileprivate static func texts(_ list: MitsumeGgmlCandidateList) -> [String] {
        UnsafeBufferPointer(start: list.items, count: list.count).map { String(cString: $0.text) }
    }
}
