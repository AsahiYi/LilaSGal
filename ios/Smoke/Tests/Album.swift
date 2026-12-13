// [Codex 2026-12-14] 独立模拟器回归。通过收藏入口启动，避免自动启动干扰退出。
import XCTest
final class Album: XCTestCase {
  @MainActor func testAlbum() {
    continueAfterFailure = false
    let app = XCUIApplication(bundleIdentifier: "com.lilasgal.app")
    app.launch()
    let disc = app.buttons["album.disc"]
    XCTAssertTrue(disc.waitForExistence(timeout: 15))
    let old = disc.label
    disc.swipeLeft()
    sleep(2)
    XCTAssertTrue(disc.exists)
    XCTAssertNotEqual(disc.label, old)
    disc.swipeRight()
    sleep(2)
    XCTAssertEqual(disc.label, old)
    app.buttons["album.collection"].tap()
    XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 6))
    app.searchFields.firstMatch.tap()
    app.searchFields.firstMatch.typeText("krkr")
    sleep(2)
    XCTAssertTrue(app.staticTexts["星光咖啡馆与死神之蝶"].exists || app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "星光咖啡馆")).firstMatch.exists)
    let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.11))
    top.press(forDuration: 0.15, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.94)))
    XCTAssertTrue(disc.waitForExistence(timeout: 6))
    sleep(1)
    disc.tap()
    XCTAssertTrue(app.buttons["关闭"].waitForExistence(timeout: 5))
    app.buttons["关闭"].tap()
    sleep(1)
    app.buttons["设置"].tap()
    XCTAssertTrue(app.staticTexts["外观与色彩"].waitForExistence(timeout: 6))
  }
}
extension Album {
    // [Codex 2026-12-14] Optional fixture, includes first conversion on a cold cache.
    @MainActor func testCMVSExit() { checkExit("天津罪") }
    @MainActor func testONSExit() { checkExit("妹调") }
    @MainActor func testKrkrExit() { checkExit("星光咖啡馆") }

    @MainActor private func checkExit(_ name: String) {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.lilasgal.app")
        app.launchEnvironment["LILAS_SIM_AUTO_MODAL"] = "1"
        app.launch()
        let collection = app.buttons["album.collection"]
        XCTAssertTrue(collection.waitForExistence(timeout: 12))
        collection.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 6))
        search.tap()
        // 原 search.typeText(name == "妹调" ? "onscripter" : "krkr")
        search.typeText(name == "天津罪" ? "cmvs" : name == "妹调" ? "onscripter" : "krkr")
        let play = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "启动" + name)).firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 8))
        play.tap()
        let menu = app.buttons["游玩控制菜单"]
        XCTAssertTrue(menu.waitForExistence(timeout: 20))
        let log = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", "[INFO]", "DSH-RUN")).firstMatch
        let exposed = log.waitForExistence(timeout: 2)
        sleep(name == "天津罪" ? 15 : 4) // 原 sleep(4)
        print("player",app.frame,"exposed",exposed)
        XCTAssertGreaterThan(app.frame.width,app.frame.height)
        menu.tap()
        let exit = app.buttons["退出当前游戏"]
        let list = app.collectionViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 6))
        for _ in 0..<6 where !exit.isHittable { list.swipeUp() }
        XCTAssertTrue(exit.isHittable)
        exit.tap()
        let disc = app.buttons["album.disc"]
        XCTAssertTrue(disc.waitForExistence(timeout: 12))
        sleep(3)
        XCTAssertFalse(menu.exists)
        print("library",app.frame)
        XCTAssertLessThan(app.frame.width,app.frame.height)
        XCTAssertFalse(exposed)
    }
}
