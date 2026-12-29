// SPDX-License-Identifier: MIT

import Testing
@testable import NanoFlickCore

struct EraseSlideTests {
    @Test func countFollowsTheFingerBothWays() {
        let slide = EraseSlide(start: 350)
        #expect(slide.step == 12)
        #expect(slide.count(at: 350) == 0)
        #expect(slide.count(at: 331) == 0) // タップのぶれ
        #expect(slide.count(at: 330) == 1)
        #expect(slide.count(at: 318) == 2)
        #expect(slide.count(at: 0) == 28)
        #expect(slide.count(at: 330) == 1) // 戻した
        #expect(slide.count(at: 400) == 0)
    }

    @Test func stepNarrowsWhenTheKeyIsNearTheLeft() {
        #expect(EraseSlide(start: 220).step == 8)
        #expect(EraseSlide(start: 30).step == 5)
    }
}
