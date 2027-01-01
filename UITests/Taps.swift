import XCTest
import CoreLocation
import UIKit

final class Taps: XCTestCase {
    private let app = XCUIApplication()

    private func shot(_ n: String) {
        let screen = n.hasPrefix("j") ? XCUIScreen.main.screenshot() : app.screenshot()
        let a = XCTAttachment(screenshot: screen, quality: .original)
        a.name = n; a.lifetime = .keepAlways; add(a)
    }
    private func tap(_ e: XCUIElement, _ what: String) {
        if !e.waitForExistence(timeout: 90) { shot("x-shippai"); XCTFail("\(what)が無い") }
        sleep(3)   // 画面がせり上がり終わるまで
        // 指で触るのと同じに、その場所を押す（一覧の中のメニューは、押せるのに isHittable が false と言う）
        e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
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

    /// 設定から三重県の地図を本当にダウンロードして、電波なしで津の地図と道案内を出し、最後に消す
    func testRegion() {
        continueAfterFailure = false
        app.launchArguments = ["-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launchEnvironment["DEMO_SLOW"] = "gifu"
        app.launch()
        tap(app.buttons["設定"], "下の「設定」")
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'オフラインの地図'")).firstMatch
        for _ in 0..<4 where !row.waitForExistence(timeout: 8) || !row.isHittable { app.swipeUp() }
        tap(row, "「オフラインの地図」")
        XCTAssertTrue(app.buttons["岐阜県の地図を入れる"].waitForExistence(timeout: 60), "地域の一覧が出ない")
        shot("a1-list")
        // 途中でやめると、入れる前に戻る
        tap(app.buttons["岐阜県の地図を入れる"], "岐阜の「入れる」")
        sleep(6); shot("a2-down")
        tap(app.buttons["やめる"], "「やめる」")
        if !app.buttons["岐阜県の地図を入れる"].waitForExistence(timeout: 20) { shot("x-yameru"); XCTFail("やめた後の表示がおかしい") }
        tap(app.buttons["三重県の地図を入れる"], "三重の「入れる」")
        if !app.buttons["三重県の地図を消す"].waitForExistence(timeout: 300) { shot("x-shippai"); XCTFail("三重県の地図が入らない") }
        shot("a3-done")
        app.terminate()
        app.launchEnvironment = ["DEMO_OWN": "1", "DEMO_AT": "34.7341,136.5103,2500"]
        app.launch(); sleep(12); shot("a4-tsu")
        app.terminate()
        app.launchEnvironment = ["DEMO_OWN": "1", "DEMO_TO": "34.7341,136.5103", "DEMO_TO_NAME": "津駅"]
        app.launch(); sleep(25); shot("a5-route"); sleep(12); shot("a7-route"); sleep(20); shot("a8-route")
        app.terminate()
        app.launchEnvironment = ["DEMO_SET": "1"]
        app.launch()
        for _ in 0..<4 where !row.waitForExistence(timeout: 8) || !row.isHittable { app.swipeUp() }
        tap(row, "「オフラインの地図」")
        tap(app.buttons["三重県の地図を消す"], "三重のごみ箱")
        tap(app.buttons["消す"], "確かめの「消す」")
        XCTAssertTrue(app.buttons["三重県の地図を入れる"].waitForExistence(timeout: 30), "消した後も残っている")
        shot("a6-gone")
    }

    func testRename() {
        continueAfterFailure = false
        app.launchArguments = ["-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launchEnvironment["DEMO_NAME"] = "1"
        app.launch()
        // 一覧の「…」から
        tap(app.buttons["名古屋城の名前を変える・消す"], "「…」のボタン")
        if !app.buttons["名前を変える"].waitForExistence(timeout: 30) { shot("x-shippai"); XCTFail("押してもメニューが出ない") }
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

    /// オービスを、ボタンと長押しで足して、取り消し・印から消す
    func testCamera() {
        continueAfterFailure = false
        app.launchArguments = ["-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch(); sleep(15)
        let add = app.buttons["ここにオービスを足す"], done = app.staticTexts["ここにオービスを足しました"]
        func mine() -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label == '自分で足したオービス'")).firstMatch }
        tap(add, "カメラのボタン")
        XCTAssertTrue(done.waitForExistence(timeout: 6), "足した知らせが出ない"); shot("c1-tasu")
        app.buttons["取り消す"].tap(); sleep(2)
        XCTAssertFalse(mine().exists, "取り消しても残っている")
        tap(add, "カメラのボタン"); sleep(12)
        tap(add, "カメラのボタン")
        XCTAssertTrue(app.staticTexts["ここのオービスは、もう入っています。"].waitForExistence(timeout: 6), "2回足せてしまう")
        // 開き直しても残る。地図の印から消す
        app.terminate()
        app.launchEnvironment["DEMO_AT"] = "35.2510,136.8130,900"
        app.launch(); sleep(12)
        XCTAssertTrue(mine().exists, "開き直すと消えている")
        tap(mine(), "自分で足した印"); sleep(2); shot("c2-kesu")
        tap(app.buttons["このオービスを消す"], "「このオービスを消す」"); sleep(3)
        XCTAssertFalse(mine().exists, "消しても残っている")
        // 地図を長く押して足す
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.45)).press(forDuration: 1.2)
        tap(add, "場所の札の「ここにオービスを足す」"); sleep(2); shot("c3-nagaoshi")
        XCTAssertTrue(done.exists, "長押しから足せない")
        // 上に高速がある所では、どちらの道か聞く
        app.terminate()
        app.launchEnvironment["DEMO_AT"] = "35.2248,136.9600,220"
        app.launch(); sleep(12)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 1.2)
        tap(add, "場所の札の「ここにオービスを足す」"); sleep(2); shot("c4-dochira")
        XCTAssertTrue(app.buttons["下の道"].exists, "どちらの道か聞かない")
    }

    // tools/shots.sh junction が外観を切り替えて、同じオフライン経路を再生する。
    func testJunctionLight() { checkJunction("j1", "j2") }
    func testJunctionDark() { checkJunction("j3", "j4") }

    private func checkJunction(_ portrait: String, _ landscape: String) {
        let device = XCUIDevice.shared
        device.orientation = .portrait
        defer {
            app.terminate()
            device.orientation = .portrait
            device.location = nil
        }
        device.location = XCUILocation(location: CLLocation(latitude: 35.2510, longitude: 136.8130))
        app.launchArguments = ["-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launchEnvironment = ["DEMO_OWN": "1", "DEMO_TO": "35.1709,136.8815", "DEMO_GO": "1"]
        app.launch()
        let stop = app.buttons["終了"]
        guard stop.waitForExistence(timeout: 75) else { shot("x-start"); XCTFail("案内が始まらない"); return }
        // 稲沢駅付近から名古屋駅へ。最初の右折の35m手前で止める。
        device.location = XCUILocation(location: CLLocation(latitude: 35.25092092, longitude: 136.81415784))
        // SwiftUI は距離と方向をまとめた親要素にも識別子を付けるため、方向の文字まで絞る。
        let turn = app.staticTexts.matching(NSPredicate(format: "identifier == %@ AND label == %@",
                                                       "junction.turn", "右方向")).firstMatch
        guard turn.waitForExistence(timeout: 20) else { shot("x-turn"); XCTFail("右折の小窓が出ない"); return }
        XCTAssertEqual(turn.label, "右方向")
        for (orientation, name) in [(UIDeviceOrientation.portrait, portrait), (.landscapeLeft, landscape)] {
            device.orientation = orientation
            sleep(3)
            let center = app.buttons["現在地に戻る"]
            XCTAssertTrue(center.isHittable && stop.isHittable)
            XCTAssertFalse(center.frame.intersects(stop.frame))
            XCTAssertEqual(app.frame.width > app.frame.height, orientation == .landscapeLeft)
            tap(center, "現在地に戻る")
            sleep(2)
            shot(name)
            XCTAssertTrue(turn.exists && stop.exists)
        }
        tap(stop, "終了")
        XCTAssertTrue(stop.waitForNonExistence(timeout: 10))
    }

    /// 走っている間に地図を指で動かす。結果（指についてきたか・固まらなかったか）は、アプリの記録に出る
    func testTouch() {
        app.launchArguments = ["-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-northUp", "YES"]
        app.launchEnvironment = ["DEMO_TO": "35.1709,136.8815", "DEMO_GO": "1"]
        app.launch(); sleep(45)
        let map = app.maps.firstMatch.exists ? app.maps.firstMatch : app
        func drag(_ from: CGFloat, _ to: CGFloat) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: from))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: to)), withVelocity: 500, thenHoldForDuration: 0.3)
        }
        // 大きさだけ変えたら、その大きさのまま追いかけ続ける
        map.pinch(withScale: 2, velocity: 2); sleep(5); shot("s1-kakudai")
        map.twoFingerTap(); sleep(5); shot("s2-shukusho")
        // ずらした時は10秒で戻る。大きさは自分で決めたまま
        drag(0.42, 0.62); sleep(3); shot("s3-zurasu"); sleep(12); shot("s4-modoru")
        // 矢印で、元の大きさに戻る
        tap(app.buttons["現在地に戻る"], "「現在地に戻る」"); sleep(3); shot("s5-moto")
        map.doubleTap(); sleep(5); shot("s6-nikai"); app.terminate()
        // 案内していない時
        app.launchEnvironment = [:]
        app.launch(); sleep(20)
        map.pinch(withScale: 2, velocity: 2); sleep(8); shot("s7-futsuu"); app.terminate()
    }
}
