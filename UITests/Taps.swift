import XCTest

final class Taps: XCTestCase {
    private let app = XCUIApplication()

    private func shot(_ n: String) {
        let a = XCTAttachment(screenshot: app.screenshot(), quality: .original)
        a.name = n; a.lifetime = .keepAlways; add(a)
    }
    private func tap(_ e: XCUIElement, _ what: String) {
        // 画面がせり上がっている途中は、見えていても押せない
        let end = Date().addingTimeInterval(90)
        while !(e.exists && e.isHittable), Date() < end { usleep(500_000) }
        if !(e.exists && e.isHittable) { shot("x-shippai") }
        XCTAssertTrue(e.exists, "\(what)が無い")
        XCTAssertTrue(e.isHittable, "\(what)が押せない")
        usleep(1_500_000)
        e.tap()
    }
    private func type(_ new: String) {
        let f = app.alerts.textFields.firstMatch
        XCTAssertTrue(f.waitForExistence(timeout: 30), "名前の欄が無い")
        let old = f.value as? String ?? ""
        XCTAssertFalse(old.isEmpty, "元の名前が入っていない")
        f.tap()
        f.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count) + new)
        shot("n2-kaku")
        app.alerts.buttons["変える"].tap()
    }

    func testRename() {
        continueAfterFailure = false
        app.launchArguments = ["-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launchEnvironment["DEMO_NAME"] = "1"
        app.launch()
        // 一覧の「…」から
        tap(app.buttons["名古屋城の名前を変える・消す"], "「…」のボタン")
        XCTAssertTrue(app.buttons["名前を変える"].waitForExistence(timeout: 30))
        shot("n1-menu")
        tap(app.buttons["名前を変える"], "「名前を変える」")
        type("Oshiro")
        XCTAssertTrue(app.buttons["Oshiroの名前を変える・消す"].waitForExistence(timeout: 30), "一覧の名前が変わっていない")
        shot("n3-list")
        // 場所を開くと、新しい名前で出る。そこからも変えられる
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Oshiro,' OR label BEGINSWITH 'Oshiro、'")).firstMatch, "一覧の行")
        XCTAssertTrue(app.staticTexts["Oshiro"].waitForExistence(timeout: 30), "確かめる画面の名前が違う")
        tap(app.buttons["お気に入り"], "保存のボタン")
        tap(app.buttons["名前を変える"], "メニューの「名前を変える」")
        type("Castle")
        XCTAssertTrue(app.staticTexts["Castle"].waitForExistence(timeout: 30), "確かめる画面の名前が変わっていない")
        shot("n4-place")
        // 開き直しても残る
        app.launchEnvironment["DEMO_NAME"] = nil
        app.terminate(); app.launch()
        tap(app.buttons["保存"], "下の「保存」")
        XCTAssertTrue(app.buttons["Castleの名前を変える・消す"].waitForExistence(timeout: 30), "開き直すと名前が戻っている")
    }
}
