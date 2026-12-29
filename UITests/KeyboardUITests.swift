// SPDX-License-Identifier: MIT
// シミュレータの本物の入力欄で、キーを実際に押す。動かし方は .github/workflows/simulator.yml。

import XCTest

@MainActor
final class KeyboardUITests: XCTestCase {
    private var app: XCUIApplication!
    private var field: XCUIElement { app.descendants(matching: .any)["try"].firstMatch }
    private var text: String {
        let value = field.value as? String ?? ""
        return value == "ここに入力" ? "" : value
    }

    override func setUp() async throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launch()
        field.tap()
        for _ in 0..<4 where !key("盤面を調整").waitForExistence(timeout: 8) {
            let globe = app.buttons["Next keyboard"].exists ? app.buttons["Next keyboard"] : app.buttons["次のキーボード"]
            if globe.exists { globe.tap() } else { app.terminate(); app.launch(); field.tap() }
        }
        XCTAssertTrue(key("盤面を調整").exists, "テナリフリックのキーボードが出ない: " + app.debugDescription)
        let ready = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: key("変換を準備中"))
        await fulfillment(of: [ready], timeout: 60)
    }

    override func tearDown() async throws {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func key(_ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func press(_ labels: String...) {
        for label in labels { key(label).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
    }

    private func pause(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    /// 確定したあとに 1 字打って消す。確定した文だけが、1 回だけ残るはず。
    private func checkNothingComesBack(_ how: String) {
        pause(0.8)
        let committed = text
        print("TRACE \(how): 確定=\(committed)")
        press("あ")
        pause(0.8)
        let next = text
        XCTAssertTrue(next.hasPrefix(committed) && next.count == committed.count + 1, "\(how): 次の入力で \(committed) → \(next)")
        press("削除")
        pause(0.8)
        XCTAssertEqual(text, committed, "\(how): 消したあと")
    }

    func testEnterThenType() {
        for wait in [0.0, 0.1, 0.8] {
            press("か", "な", "ま")
            pause(wait)
            press("確定")
            checkNothingComesBack("確定 \(wait) 秒後")
        }
        XCTAssertLessThanOrEqual(text.count, 9)
    }

    func testConvertThenEnter() {
        for _ in 0..<2 {
            press("か", "な", "ま", "変換", "確定")
            checkNothingComesBack("変換して確定")
        }
    }

    func testChooseCandidate() {
        press("か", "な")
        pause(0.8)
        press("カナ")
        XCTAssertEqual(text, "カナ")
        checkNothingComesBack("候補をタップ")
    }

    func testTypeOverConversion() {
        press("か", "な", "変換")
        pause(0.8)
        let converted = text
        press("ま")
        pause(0.8)
        XCTAssertTrue(text.hasPrefix(converted) && text.count == converted.count + 1, "\(converted) → \(text)")
        press("削除")
        checkNothingComesBack("変換のあと続けて入力")
        XCTAssertEqual(text, converted)
    }

    /// 確定した直後は、アプリが空にしても文字が残る (0.0.15 からある)。空白を足してから空にする。
    private func clear() {
        press("空白")
        app.buttons["文字を消す"].tap()
        pause(0.8)
        XCTAssertEqual(text, "")
    }

    /// 一度続けて打ったものが、次は何も打たずに出る。欄が空になったら消える。
    func testNextIsPredicted() {
        press("か", "な", "確定")
        pause(0.8)
        let first = text
        press("や", "ま", "確定")
        pause(0.8)
        let second = String(text.dropFirst(first.count))
        clear()
        XCTAssertFalse(key(second).exists, "欄を空にしたあと")
        press("か", "な", "確定")
        XCTAssertTrue(key(second).waitForExistence(timeout: 3), "\(first) の続きに \(second) が出ない")
        XCTAssertTrue(key("盤面を調整").exists && key("キーボードを閉じる").exists)
        press(second)
        pause(0.8)
        XCTAssertEqual(text, first + second)
        clear()
        press("か", "な", "確定")
        XCTAssertTrue(key(second).waitForExistence(timeout: 3))
        clear()
        XCTAssertFalse(key(second).exists, "続きを出している間に空にした")
    }

    /// 送信したアプリが、未確定のまま、または確定した直後に欄を空にする。
    func testFieldClearedByTheApp() {
        for (commits, wait) in [(false, 0.0), (false, 1.0), (true, 0.0), (true, 1.0)] {
            press("か", "な", "ま")
            if commits { press("確定") }
            pause(wait)
            app.buttons["文字を消す"].tap()
            pause(0.8)
            XCTAssertEqual(text, "", "空にした直後 確定=\(commits) \(wait) 秒")
            press("あ")
            pause(0.8)
            XCTAssertEqual(text.count, 1, "空にしたあとの入力 確定=\(commits) \(wait) 秒: \(text)")
            press("削除")
            pause(0.8)
            XCTAssertEqual(text, "")
        }
    }
}
