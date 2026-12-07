import XCTest

final class FashionFlowTests: XCTestCase {
    @MainActor func testEmptyWardrobeAndAccessibleMultiseasonImport() {
        let app = launch("-wearthis-qa-empty")
        XCTAssertTrue(element("today-wardrobe-need", in: app).waitForExistence(timeout: 10))
        app.buttons["today-open-wardrobe"].tap()
        XCTAssertTrue(app.buttons["wardrobe-add"].waitForExistence(timeout: 5))
        app.buttons["wardrobe-add"].tap()
        XCTAssertTrue(app.buttons["import-category-shirts"].waitForExistence(timeout: 5))
        app.buttons["import-category-shirts"].tap()
        app.buttons["garment-seasons"].tap()
        let summer = app.buttons["season-summer"]
        let autumn = app.buttons["season-autumn"]
        XCTAssertTrue(summer.waitForExistence(timeout: 5))
        summer.tap()
        autumn.tap()
        XCTAssertTrue(summer.isSelected)
        XCTAssertTrue(autumn.isSelected)
        XCTAssertGreaterThanOrEqual(summer.frame.height, 44)
        app.navigationBars.buttons["Adaugă haine"].tap()
        XCTAssertTrue(app.buttons["garment-seasons"].label.contains("Vară, Toamnă"))
    }

    @MainActor func testRecommendationFeedbackAndStyleProfile() {
        let app = launch("-wearthis-qa-seasonal-fixture")
        XCTAssertTrue(app.buttons["today-conditions"].waitForExistence(timeout: 10))
        XCTAssertTrue(element("editorial-outfit-board", in: app).waitForExistence(timeout: 10))
        openAdjustments(in: app)
        XCTAssertTrue(app.buttons["swap-top"].waitForExistence(timeout: 10))
        let like = app.buttons["outfit-vote-like"]
        scrollTo(like, in: app)
        XCTAssertTrue(like.isHittable)
        XCTAssertGreaterThanOrEqual(like.frame.height, 44)
        like.tap()
        XCTAssertTrue(like.isSelected)
        XCTAssertTrue(app.buttons["outfit-undo-feedback"].exists)
        let dislike = app.buttons["outfit-vote-dislike"]
        XCTAssertGreaterThanOrEqual(dislike.frame.height, 44)
        dislike.tap()
        let colorReason = app.buttons["feedback-reason-color"]
        XCTAssertTrue(colorReason.waitForExistence(timeout: 5))
        colorReason.tap()
        XCTAssertTrue(element("outfit-feedback-reason", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(dislike.isSelected)
        app.tabBars.buttons["Stilul meu"].tap()
        app.buttons["fashion-style-profile"].tap()
        let evidence = element("style-evidence-count", in: app)
        XCTAssertTrue(evidence.waitForExistence(timeout: 5))
        XCTAssertTrue(evidence.label.contains("1"))
        XCTAssertTrue(element("style-sparse", in: app).exists)
    }

    @MainActor func testChangingOccasionWithAVisibleOutfitReloadsTheEditor() {
        let app = launch("-wearthis-qa-seasonal-fixture")
        let shoes = app.buttons["swap-shoes"]
        let menu = app.buttons["today-occasion"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        openAdjustments(in: app)
        scrollTo(shoes, in: app)
        XCTAssertTrue(shoes.isHittable)

        for option in ["Cumpărături", "Eveniment", "Birou"] {
            scrollTo(menu, in: app, towardTop: true)
            XCTAssertTrue(menu.isHittable)
            menu.tap()
            app.buttons[option].tap()

            let selectedMenu = app.buttons.matching(identifier: "today-occasion")
                .matching(NSPredicate(format: "label CONTAINS %@", option)).firstMatch
            XCTAssertTrue(selectedMenu.waitForExistence(timeout: 10))
            openAdjustments(in: app)
            scrollTo(shoes, in: app)
            XCTAssertTrue(shoes.isHittable)
            XCTAssertEqual(app.state, .runningForeground)
        }
    }

    @MainActor func testPackingPreviewReachesExplicitCalendarReview() {
        let app = launch("-wearthis-qa-seasonal-fixture")
        app.tabBars.buttons["Stilul meu"].tap()
        let packing = app.buttons["fashion-packing"]
        scrollTo(packing, in: app)
        XCTAssertTrue(packing.waitForExistence(timeout: 10))
        packing.tap()
        let day = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'packing-day-'")).firstMatch
        scrollTo(day, in: app)
        day.tap()
        let override = app.switches["packing-day-conditions"].switches.firstMatch
        let toggle = override.exists ? override : app.switches["packing-day-conditions"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "1")
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "0")
        app.buttons["Gata"].tap()
        let generate = app.buttons["packing-generate"]
        scrollTo(generate, in: app)
        XCTAssertTrue(generate.isHittable)
        generate.tap()
        let coverage = element("packing-coverage", in: app)
        scrollTo(coverage, in: app)
        XCTAssertTrue(coverage.label.contains("3 din 3"))
        let review = app.buttons["packing-calendar-review"]
        scrollTo(review, in: app)
        XCTAssertTrue(review.isHittable)
        review.tap()
        let confirm = app.buttons["packing-calendar-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Poate fi adăugată"].firstMatch.exists)
    }

    @MainActor func testEditorialWardrobeDetailPreservesEditAndPhotoActions() {
        let app = launch("-wearthis-qa-seasonal-fixture")
        app.tabBars.buttons["Dulap"].tap()
        let add = app.buttons["wardrobe-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        XCTAssertGreaterThanOrEqual(add.frame.height, 44)
        let garment = app.buttons["garment-Cămașă albă"]
        scrollTo(garment, in: app)
        XCTAssertTrue(garment.isHittable)
        garment.tap()
        let build = app.buttons["garment-build-outfit"]
        scrollTo(build, in: app)
        XCTAssertTrue(build.isHittable)
        let edit = app.buttons["garment-edit-details"]
        scrollTo(edit, in: app)
        XCTAssertTrue(edit.isHittable)
        edit.tap()
        XCTAssertTrue(app.buttons["garment-category"].waitForExistence(timeout: 5))
        let photoActions = app.buttons["garment-photo-actions"]
        scrollTo(photoActions, in: app, towardTop: true)
        XCTAssertTrue(photoActions.isHittable)
        photoActions.tap()
        XCTAssertTrue(element("garment-photos-picker", in: app).waitForExistence(timeout: 5))
    }

    @MainActor private func openAdjustments(in app: XCUIApplication) {
        let adjust = app.buttons["outfit-adjust"]
        XCTAssertTrue(adjust.waitForExistence(timeout: 10))
        scrollTo(adjust, in: app)
        XCTAssertTrue(adjust.isHittable)
        if adjust.value as? String != "Deschis" { adjust.tap() }
    }

    @MainActor private func launch(_ fixture: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += [fixture]
        app.launch()
        return app
    }

    @MainActor private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @MainActor private func scrollTo(_ target: XCUIElement, in app: XCUIApplication, towardTop: Bool = false) {
        for _ in 0..<10 {
            if target.isHittable { return }
            if towardTop {
                app.swipeDown(velocity: .slow)
            } else {
                app.swipeUp(velocity: .slow)
            }
        }
    }
}
