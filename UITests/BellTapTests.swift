import XCTest

/// الضغط على الجرس بصفحة "اليوم" لازم يفتح الإشعارات، مو التطبيق اللي بالبطاقة الكبيرة تحته
final class BellTapTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch(tab: Int) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTest", "YES", "-startTab", "\(tab)"]
        app.launch()
        // صفحة "الجديد بالمتجر" تطلع تلقائي إذا انضاف شي من آخر تشغيل: نسدها حتى نوصل للصفحة
        let whatsNew = app.navigationBars["الجديد بالمتجر"]
        if whatsNew.waitForExistence(timeout: 12) {
            whatsNew.buttons["تم"].firstMatch.tap()
            _ = whatsNew.waitForNonExistence(timeout: 6)
        }
        return app
    }

    private func tapBellAndExpectInbox(_ app: XCUIApplication, round: Int) {
        let bell = app.buttons["inboxBell"].firstMatch
        XCTAssertTrue(bell.waitForExistence(timeout: 30), "ماكو جرس")
        bell.tap()
        let inbox = app.navigationBars["الإشعارات"]
        let ok = inbox.waitForExistence(timeout: 6)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "after-bell-\(round)"; shot.lifetime = .keepAlways; add(shot)
        XCTAssertTrue(ok, "الضغط على الجرس ما فتح الإشعارات (محاولة \(round))")
        inbox.buttons["تم"].firstMatch.tap()
        XCTAssertTrue(inbox.waitForNonExistence(timeout: 6))
    }

    func testBellOnToday() {
        let app = launch(tab: 0)
        // ننتظر البطاقة الكبيرة تحمل صورها وتبدي تكبر بالحركة (هنا جانت تغطي الجرس)
        XCTAssertTrue(app.buttons["storyCard"].firstMatch.waitForExistence(timeout: 45))
        sleep(10)
        for r in 1...3 { tapBellAndExpectInbox(app, round: r); sleep(3) }
    }

    func testBellOnGames() {
        let app = launch(tab: 1)
        sleep(12)
        tapBellAndExpectInbox(app, round: 1)
    }

    /// البطاقة نفسها لازم تبقى تفتح التطبيق
    func testStoryCardStillOpensApp() {
        let app = launch(tab: 0)
        let card = app.buttons["storyCard"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 30))
        sleep(6)
        card.tap()
        XCTAssertTrue(app.staticTexts["الإصدار"].waitForExistence(timeout: 10),
                      "البطاقة ما فتحت صفحة التطبيق")
    }

    /// زر الحساب جنب الجرس هم لازم ينضغط
    func testHeaderNotCoveredByCard() {
        let app = launch(tab: 0)
        XCTAssertTrue(app.buttons["storyCard"].firstMatch.waitForExistence(timeout: 45))
        sleep(10)
        let bell = app.buttons["inboxBell"].firstMatch
        XCTAssertTrue(bell.isHittable, "الجرس مغطى")
    }
}
