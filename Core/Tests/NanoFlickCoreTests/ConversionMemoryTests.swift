// SPDX-License-Identifier: MIT

import Foundation
import Testing
@testable import NanoFlickCore

@MainActor
struct ConversionMemoryTests {
    @Test func survivesSavingAndIgnoresBrokenData() {
        var saved: Data?
        let memory = ConversionMemory()
        memory.onChange = { saved = $0 }
        memory.learn("けんじ", as: "賢治", insteadOf: "健二")
        #expect(ConversionMemory(saved).text(for: "けんじ") == "賢治")
        #expect(ConversionMemory(Data("x".utf8)).entries.isEmpty)
    }

    @Test func clearingIsSavedToo() {
        var saved: Data?
        let memory = ConversionMemory()
        memory.onChange = { saved = $0 }
        memory.learn("けんじ", as: "賢治", insteadOf: "健二")
        memory.clear()
        #expect(memory.isEmpty && memory.text(for: "けんじ") == nil)
        #expect(saved != nil && ConversionMemory(saved).isEmpty)
    }

    @Test func oldAndLongOnesAreDropped() {
        let memory = ConversionMemory()
        for i in 0...ConversionMemory.limit { memory.learn("よみ\(i)", as: "語\(i)", insteadOf: "") }
        #expect(memory.entries.count == ConversionMemory.limit)
        #expect(memory.text(for: "よみ0") == nil)
        memory.learn(String(repeating: "あ", count: 25), as: "長", insteadOf: "")
        #expect(memory.entries.last?.text != "長")
    }

    @Test func homophonesInSentencesAreOnlyOffered() {
        let memory = ConversionMemory()
        memory.learn("はし", as: "橋", insteadOf: "箸")
        #expect(memory.keepingKana("箸で食べる", reading: "はしでたべる") == "箸で食べる")
        #expect(memory.replacingWords("箸で食べる", reading: "はしでたべる") == "橋で食べる")
    }

    @Test func partsOfOtherWordsAreLeftAlone() {
        let memory = ConversionMemory()
        memory.learn("とき", as: "とき", insteadOf: "時")
        memory.learn("なか", as: "なか", insteadOf: "中")
        #expect(memory.keepingKana("その時は", reading: "そのときは") == "そのときは")
        #expect(memory.keepingKana("時々", reading: "ときどき") == "時々")
        #expect(memory.keepingKana("真ん中", reading: "まんなか") == "真ん中")
        #expect(memory.keepingKana("時間", reading: "じかん") == "時間")
    }
}
