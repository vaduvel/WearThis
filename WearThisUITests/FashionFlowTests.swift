import XCTest

final class FashionFlowTests: XCTestCase {
    @MainActor func testEmptyWardrobeAndAccessibleMultiseasonImport() {
        let app = launch("-wearthis-qa-empty")
        XCTAssertTrue(element("today-wardrobe-need", in: app).waitForExistence(timeout: 10))
        let wardrobe = app.buttons["today-open-wardrobe"]
        scrollTo(wardrobe, in: app)
        XCTAssertTrue(wardrobe.isHittable)
        wardrobe.tap()
        XCTAssertTrue(app.buttons["wardrobe-add"].waitForExistence(timeout: 5))
        app.buttons["wardrobe-add"].tap()
        XCTAssertTrue(app.buttons["import-category-shirts"].waitForExistence(timeout: 5))
        let category = app.buttons["import-category-shirts"]
        scrollTo(category, in: app)
        XCTAssertTrue(category.isHittable)
        category.tap()
        let seasons = app.buttons["garment-seasons"]
        scrollTo(seasons, in: app)
        XCTAssertTrue(seasons.isHittable)
        seasons.tap()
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

    @MainActor func testContextFeedbackLeavesTheLikedOutfitSelectedAndCanBeUndoneSeparately() {
        let app = launch("-wearthis-qa-seasonal-fixture")
        let like = app.buttons["outfit-vote-like"]
        scrollTo(like, in: app)
        XCTAssertTrue(like.isHittable)
        like.tap()
        let dislike = app.buttons["outfit-vote-dislike"]
        scrollTo(dislike, in: app)
        dislike.tap()
        let temporary = app.buttons["feedback-reason-notToday"]
        scrollTo(temporary, in: app)
        XCTAssertTrue(temporary.isHittable)
        temporary.tap()
        let contextual = element("outfit-context-feedback-reason", in: app)
        XCTAssertTrue(contextual.waitForExistence(timeout: 5))
        XCTAssertTrue(like.isSelected)
        XCTAssertTrue(dislike.isSelected)
        let undo = app.buttons["outfit-undo-context-feedback"]
        scrollTo(undo, in: app)
        undo.tap()
        XCTAssertTrue(like.isSelected)
        XCTAssertFalse(dislike.isSelected)
        XCTAssertFalse(contextual.exists)
    }

    @MainActor func testPersonalizationOffExplainsWhyOutfitFeedbackIsUnavailable() {
        let app = launch("-wearthis-qa-seasonal-fixture")
        app.tabBars.buttons["Dulap"].tap()
        app.buttons["wardrobe-fashion-tools"].tap()
        app.buttons["fashion-style-profile"].tap()
        let candidate = app.switches["style-personalization"]
        let inner = candidate.switches.firstMatch
        let toggle = inner.exists ? inner : candidate
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "0")
        app.navigationBars.buttons.firstMatch.tap()
        let close = app.buttons["Închide"]
        if close.exists { close.tap() }
        app.tabBars.buttons["Azi"].tap()
        let paused = element("outfit-personalization-off", in: app)
        scrollTo(paused, in: app)
        XCTAssertTrue(paused.isHittable)
        XCTAssertFalse(app.buttons["outfit-vote-like"].exists)
        XCTAssertFalse(app.buttons["outfit-vote-dislike"].exists)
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

    @MainActor func testStarterImportOpensDirectlyFromToday() {
        let app = launch("-wearthis-qa-empty")
        let starter = app.buttons["today-starter-import"]
        XCTAssertTrue(starter.waitForExistence(timeout: 10))
        scrollTo(starter, in: app)
        XCTAssertTrue(starter.isHittable)
        XCTAssertGreaterThanOrEqual(starter.frame.height, 44)
        starter.tap()
        XCTAssertTrue(app.buttons["import-select-photos"].waitForExistence(timeout: 8))
        app.buttons["Închide"].tap()
        XCTAssertTrue(starter.waitForExistence(timeout: 8))
    }

    @MainActor func testOutfitBoardOpensExistingReplacementPicker() {
        let app = launch("-wearthis-qa-seasonal-fixture")
        let piece = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'board-piece-'")).firstMatch
        XCTAssertTrue(piece.waitForExistence(timeout: 10))
        scrollTo(piece, in: app)
        XCTAssertTrue(piece.isHittable)
        XCTAssertGreaterThanOrEqual(piece.frame.height, 44)
        piece.tap()
        XCTAssertTrue(app.navigationBars["Schimbă piesa"].waitForExistence(timeout: 5))
        app.buttons["Închide"].tap()
        XCTAssertTrue(piece.waitForExistence(timeout: 5))
    }

    @MainActor func testWardrobeLayoutModesRetainGarmentAccess() {
        let app = launch("-wearthis-qa-seasonal-fixture")
        app.tabBars.buttons["Dulap"].tap()
        let layout = app.buttons["wardrobe-layout"]
        for title in ["Compact", "Listă", "Editorial"] {
            scrollTo(layout, in: app, towardTop: true)
            XCTAssertTrue(layout.isHittable)
            layout.tap()
            let choice = app.buttons[title]
            XCTAssertTrue(choice.waitForExistence(timeout: 5))
            choice.tap()
            XCTAssertEqual(layout.value as? String, title)
            XCTAssertTrue(app.buttons["garment-Cămașă albă"].waitForExistence(timeout: 5))
            let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screenshot.name = "Wardrobe – " + title
            screenshot.lifetime = .keepAlways
            add(screenshot)
        }
    }

    @MainActor func testSmartCollectionCombinesWithSearchAndCanReset() {
        let app = launch("-wearthis-qa-seasonal-fixture")
        app.tabBars.buttons["Dulap"].tap()
        let collections = app.buttons["wardrobe-category-filter"]
        scrollTo(collections, in: app)
        XCTAssertTrue(collections.isHittable)
        collections.tap()
        let available = app.buttons["wardrobe-collection-available"]
        XCTAssertTrue(available.waitForExistence(timeout: 5))
        available.tap()
        let search = app.textFields["wardrobe-search"]
        scrollTo(search, in: app, towardTop: true)
        search.tap()
        search.typeText("Cămașă albă")
        XCTAssertTrue(app.buttons["garment-Cămașă albă"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["garment-Mocasini negri"].exists)
        let reset = app.buttons["wardrobe-reset-filters"]
        scrollTo(reset, in: app)
        XCTAssertTrue(reset.isHittable)
        reset.tap()
        XCTAssertEqual(search.value as? String, "Caută în dulap")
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
