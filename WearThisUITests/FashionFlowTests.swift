import XCTest

final class FashionFlowTests: XCTestCase {

    @MainActor func testUnifiedPersonalDraftCanBeSavedAndReopened() throws {
        let app = launch("-wearthis-qa-seasonal-fixture")
        app.tabBars.buttons["Stilul meu"].tap()
        let library = app.buttons["fashion-personal-outfits"]
        guard library.waitForExistence(timeout: 5) else { throw XCTSkip("Personal Outfits is a Unified route.") }
        scrollTo(library, in: app)
        library.tap()
        let create = app.buttons["personal-outfit-new"]
        XCTAssertTrue(create.waitForExistence(timeout: 8))
        create.tap()
        let name = app.textFields["Denumire"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Birou personal")
        let add = app.buttons["personal-outfit-add"]
        scrollTo(add, in: app)
        add.tap()
        let shirt = app.buttons["Cămașă albă"].firstMatch
        XCTAssertTrue(shirt.waitForExistence(timeout: 8))
        scrollTo(shirt, in: app)
        shirt.tap()
        let save = app.buttons["personal-outfit-save-draft"]
        scrollTo(save, in: app)
        XCTAssertTrue(save.isHittable)
        save.tap()
        app.navigationBars.buttons["Închide"].tap()
        let saved = app.buttons.containing(.staticText, identifier: "Birou personal").firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 8))
        saved.tap()
        XCTAssertTrue(app.staticTexts["Cămașă albă"].firstMatch.waitForExistence(timeout: 8))
    }

    @MainActor func testEditorialComparisonShowsCurrentOutfitWithoutRecordingWear() {
        let app = launch("-wearthis-qa-seasonal-fixture")
        XCTAssertTrue(element("editorial-outfit-board", in: app).waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons["today-style-direction"].exists)
        let compare = app.buttons["today-alternatives"]
        XCTAssertTrue(compare.waitForExistence(timeout: 8))
        revealTodayAction(compare, in: app)
        compare.tap()
        XCTAssertTrue(app.navigationBars["Combinații"].waitForExistence(timeout: 8))
        XCTAssertTrue(element("today-comparison-current", in: app).exists)
        let keep = app.buttons["Păstrează ținuta"]
        XCTAssertTrue(keep.waitForExistence(timeout: 8))
        scrollTo(keep, in: app)
        keep.tap()
        XCTAssertTrue(app.buttons["wear-today"].waitForExistence(timeout: 8))
        XCTAssertFalse(element("wear-confirmed", in: app).exists)
    }

    @MainActor func testStylistComparisonWorksOfflineWithLockedTrousers() {
        let app = launch("-wearthis-qa-seasonal-fixture", extra: ["-wearthis-pfie21", "full"])
        let adjust = app.buttons["outfit-quick-adjustments"]
        XCTAssertTrue(adjust.waitForExistence(timeout: 12))
        revealTodayAction(adjust, in: app)
        adjust.tap()
        let keep = app.buttons["outfit-intent-keep-trousers"]
        XCTAssertTrue(keep.waitForExistence(timeout: 5))
        scrollTo(keep, in: app)
        keep.tap()
        let alternatives = app.buttons["today-alternatives"]
        XCTAssertTrue(alternatives.waitForExistence(timeout: 8))
        revealTodayAction(alternatives, in: app)
        alternatives.tap()
        let choice = app.buttons.matching(identifier: "today-choose-alternative").firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 10))
        scrollTo(choice, in: app)
        choice.tap()
        XCTAssertTrue(element("outfit-kept-summary", in: app).waitForExistence(timeout: 6))
        XCTAssertFalse(element("wear-confirmed", in: app).exists)
    }

    @MainActor func testPrivateStylistComparisonScreens() throws {
        #if targetEnvironment(simulator)
        guard ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] == "WearThis Stylist QA" else {
            throw XCTSkip("Private photo comparison requires the isolated owner-data simulator.")
        }
        for arm in ["baseline", "full"] {
            let app = XCUIApplication()
            app.launchArguments = ["-wearthis-pfie21", arm]
            app.launch()
            let alternatives = app.buttons["today-alternatives"]
            XCTAssertTrue(alternatives.waitForExistence(timeout: 12))
            revealTodayAction(alternatives, in: app)
            alternatives.tap()
            let option = app.buttons.matching(identifier: "today-choose-alternative").firstMatch
            XCTAssertTrue(option.waitForExistence(timeout: 10))
            let capture = XCTAttachment(screenshot: app.screenshot())
            capture.name = "private-comparison-" + arm
            capture.lifetime = .keepAlways
            add(capture)
            app.buttons["Închide"].tap()
            app.terminate()
        }
        #else
        throw XCTSkip("Private simulator only.")
        #endif
    }

    @MainActor func testWearCanBeConfirmedWithoutPhotoThenJournaled() {
        let app = launch("-wearthis-qa-seasonal-fixture")
        let wear = app.buttons["wear-today"]
        XCTAssertTrue(wear.waitForExistence(timeout: 12))
        XCTAssertTrue(wear.isHittable && wear.isEnabled)
        wear.tap()
        let journal = app.buttons["wear-today-journal"]
        XCTAssertTrue(journal.waitForExistence(timeout: 10))
        XCTAssertFalse(app.navigationBars["Cum arăt"].exists)
        XCTAssertTrue(journal.isHittable && journal.isEnabled)
        journal.tap()
        XCTAssertTrue(app.navigationBars["Cum arăt"].waitForExistence(timeout: 8))
        app.buttons["wear-journal-save"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["wear-confirmed"].waitForExistence(timeout: 8))
    }


    @MainActor func testExplicitGuidedPreviewRunsWithoutSelectingOrWearing() {
        let app = launch("-wearthis-qa-seasonal-fixture")
        let board = element("editorial-outfit-board", in: app)
        XCTAssertTrue(board.waitForExistence(timeout: 12))
        let compare = app.buttons.matching(NSPredicate(format: "identifier IN %@",
            ["today-alternatives", "today-find-alternatives"])).firstMatch
        XCTAssertTrue(compare.waitForExistence(timeout: 7))
        let sheet = app.navigationBars["Combinații"]
        // Initial recommendation refresh can exchange the preloaded and the
        // generate-then-compare controls during their first tap.
        for _ in 0..<2 where !sheet.exists {
            revealTodayAction(compare, in: app)
            XCTAssertTrue(compare.isEnabled)
            compare.tap()
            if sheet.waitForExistence(timeout: 4) { break }
        }
        XCTAssertTrue(sheet.waitForExistence(timeout: 7), app.debugDescription)
        let preview = app.buttons["today-guided-load"]
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["today-guided-result"].exists)
        preview.tap()
        XCTAssertTrue(app.staticTexts["today-guided-result"].waitForExistence(timeout: 10))
        app.buttons["Închide"].tap()
        XCTAssertTrue(board.waitForExistence(timeout: 7))
        XCTAssertTrue(app.buttons["wear-today"].exists)
    }

    @MainActor func testAcademyWearingActionIsVisibleAndAppliesOnlyAfterSelection() {
        let app = launch("-wearthis-qa-academy-fixture")
        let guided = app.buttons["today-guided-entry"]
        XCTAssertTrue(guided.waitForExistence(timeout: 12))
        revealTodayAction(guided, in: app)
        XCTAssertTrue(guided.isEnabled)
        guided.tap()
        let preview = app.buttons["today-choose-guided-alternative"]
        XCTAssertTrue(preview.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(preview.label.contains("Sugestie de purtare"))
        XCTAssertTrue(preview.label.contains("Cămașă albă"))
        app.buttons["Închide"].tap()
        let editor = element("outfit-styling-instructions", in: app)
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["1 piese cu instrucțiuni"].exists)
        revealTodayAction(guided, in: app)
        guided.tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 8))
        scrollTo(preview, in: app)
        preview.tap()
        XCTAssertTrue(app.staticTexts["1 piese cu instrucțiuni"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(app.descendants(matching: .any)["wear-confirmed"].exists)
    }

    @MainActor func testPFIEExpertShadowPreservesTodayOutfitAndAlternativeFlow() {
        let app = launch("-wearthis-qa-seasonal-fixture", extra: ["-wearthis-pfie2-refiner-shadow"])
        XCTAssertTrue(element("editorial-outfit-board", in: app).waitForExistence(timeout: 12))
        let compare = app.buttons.matching(NSPredicate(format: "identifier IN %@",
            ["today-alternatives", "today-find-alternatives"])).firstMatch
        XCTAssertTrue(compare.waitForExistence(timeout: 7))
        revealTodayAction(compare, in: app)
        compare.tap()
        XCTAssertTrue(app.navigationBars["Combinații"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons.matching(identifier: "today-choose-alternative").firstMatch.waitForExistence(timeout: 5))
    }


    @MainActor func testComparisonWithLockedTrousersCannotRecordWear() {
        let app = launch("-wearthis-qa-seasonal-fixture")
        let quick = app.buttons["outfit-quick-adjustments"]
        XCTAssertTrue(quick.waitForExistence(timeout: 10))
        revealTodayAction(quick, in: app)
        quick.tap()
        let keep = app.buttons["outfit-intent-keep-trousers"]
        XCTAssertTrue(keep.waitForExistence(timeout: 5))
        scrollTo(keep, in: app)
        XCTAssertTrue(keep.isHittable)
        keep.tap()
        XCTAssertTrue(element("outfit-kept-summary", in: app).waitForExistence(timeout: 5))

        let compare = app.buttons.matching(NSPredicate(format: "identifier IN %@",
            ["today-alternatives", "today-find-alternatives"])).firstMatch
        XCTAssertTrue(compare.waitForExistence(timeout: 5))
        revealTodayAction(compare, in: app)
        let wear = app.buttons["wear-today"]
        XCTAssertTrue(wear.exists)
        XCTAssertFalse(compare.frame.intersects(wear.frame))
        compare.tap()
        XCTAssertTrue(app.navigationBars["Combinații"].waitForExistence(timeout: 10))
        app.buttons["Închide"].tap()
        XCTAssertTrue(wear.waitForExistence(timeout: 5))
        XCTAssertFalse(element("wear-confirmed", in: app).exists)

        revealTodayAction(compare, in: app)
        compare.tap()
        XCTAssertTrue(app.navigationBars["Combinații"].waitForExistence(timeout: 10))
        let candidate = app.buttons.matching(identifier: "today-choose-alternative").firstMatch
        XCTAssertTrue(candidate.waitForExistence(timeout: 5))
        scrollTo(candidate, in: app)
        candidate.tap()
        XCTAssertTrue(wear.waitForExistence(timeout: 5))
        XCTAssertTrue(element("outfit-kept-summary", in: app).exists)
        XCTAssertFalse(element("wear-confirmed", in: app).exists)
        let history = app.buttons["today-wear-history"]
        revealTodayAction(history, in: app)
        history.tap()
        XCTAssertTrue(app.navigationBars["Istoric de purtare"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Ținutele apar aici după ce apeși „Port ținuta”."].exists)
    }

    /// isHittable alone is insufficient for a partially covered target.
    /// Assert the complete frame is inside the visible scroll region and above
    /// both independent bottom controls before a tap.
    @MainActor private func revealTodayAction(_ target: XCUIElement, in app: XCUIApplication) {
        let scroll = app.scrollViews["today-scroll"]
        XCTAssertTrue(scroll.waitForExistence(timeout: 5))
        for _ in 0..<12 {
            var visible = scroll.frame
            let tab = app.tabBars.buttons["Azi"]
            let wear = app.buttons["wear-today"]
            let undo = app.buttons["undo-wear-today"]
            let boundaries = [tab, wear, undo].filter { $0.exists && !$0.frame.isEmpty }.map { $0.frame.minY }
            if let bottom = boundaries.min(), bottom < visible.maxY {
                visible.size.height = max(0, bottom - visible.minY)
            }
            if target.exists {
                let frame = target.frame
                if target.isHittable && !frame.isEmpty && visible.insetBy(dx: -1, dy: -1).contains(frame) { return }
                if frame.minY < visible.minY {
                    scroll.swipeDown(velocity: .slow)
                    continue
                }
            }
            scroll.swipeUp(velocity: .slow)
        }
        XCTFail("Today action is not fully visible above the wear control and native tab bar: \(target.identifier)")
    }


    @MainActor func testEditorialQuickAdjustmentsOpensReplacementAfterSheetDismisses() {
        let app = launch("-wearthis-qa-seasonal-fixture")
        let quick = app.buttons["outfit-quick-adjustments"]
        XCTAssertTrue(quick.waitForExistence(timeout: 10))
        scrollTo(quick, in: app)
        XCTAssertTrue(quick.isHittable)
        quick.tap()
        let shoes = app.buttons["outfit-intent-swap-shoes"]
        XCTAssertTrue(shoes.waitForExistence(timeout: 5))
        scrollTo(shoes, in: app)
        shoes.tap()
        XCTAssertTrue(app.navigationBars["Schimbă piesa"].waitForExistence(timeout: 8))
        app.buttons["Închide"].tap()
        XCTAssertTrue(quick.waitForExistence(timeout: 5))
    }

    @MainActor func testFavoriteOutfitSavesBrowsesAndRequiresExplicitWear() {
        let app = launch("-wearthis-qa-seasonal-fixture")
        let toggle = app.buttons["outfit-toggle-favorite"]
        revealTodayAction(toggle, in: app)
        XCTAssertEqual(toggle.label, "Salvează ținuta la favorite")
        toggle.tap()
        XCTAssertEqual(toggle.label, "Scoate ținuta de la favorite")
        XCTAssertFalse(element("wear-confirmed", in: app).exists)

        let browse = app.buttons["today-favorite-outfits"]
        revealTodayAction(browse, in: app)
        browse.tap()
        XCTAssertTrue(app.navigationBars["Ținute favorite"].waitForExistence(timeout: 5))
        let favorite = app.buttons.matching(identifier: "favorite-outfit-row").firstMatch
        XCTAssertTrue(favorite.waitForExistence(timeout: 5))
        favorite.tap()
        let detail = app.scrollViews["favorite-outfit-detail-scroll"]
        XCTAssertTrue(detail.waitForExistence(timeout: 8), app.debugDescription)

        // Today also hosts OutfitWearControl underneath the favorite sheet.
        // Scope the shared accessibility identifiers to the visible detail.
        let wear = detail.buttons["wear-today"]
        XCTAssertTrue(wear.waitForExistence(timeout: 5), detail.debugDescription)
        for _ in 0..<8 where !wear.isHittable { detail.swipeUp(velocity: .slow) }
        XCTAssertTrue(wear.isHittable && wear.isEnabled, detail.debugDescription)
        wear.tap()
        XCTAssertTrue(detail.descendants(matching: .any)["wear-confirmed"].firstMatch.waitForExistence(timeout: 5),
                      detail.debugDescription)

        let remove = detail.buttons["favorite-outfit-remove"]
        for _ in 0..<8 where !remove.isHittable { detail.swipeUp(velocity: .slow) }
        XCTAssertTrue(remove.isHittable, detail.debugDescription)
        remove.tap()
        let confirmRemove = app.sheets.buttons["Scoate de la favorite"]
        XCTAssertTrue(confirmRemove.waitForExistence(timeout: 5))
        confirmRemove.tap()
        XCTAssertTrue(app.staticTexts["Nicio ținută favorită"].waitForExistence(timeout: 5))
    }

    @MainActor func testCompactWearConfirmationStillAllowsUndo() {
        let app = launch("-wearthis-qa-seasonal-fixture")
        let wear = app.buttons["wear-today"]
        XCTAssertTrue(wear.waitForExistence(timeout: 10))
        XCTAssertTrue(wear.isHittable)
        wear.tap()
        let undo = app.buttons["undo-wear-today"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        XCTAssertTrue(element("wear-confirmed", in: app).exists)
        XCTAssertTrue(undo.isHittable)
        XCTAssertGreaterThanOrEqual(undo.frame.height, 44)
        undo.tap()
        XCTAssertTrue(wear.waitForExistence(timeout: 5))
    }

    @MainActor func testWardrobeCareOverlapAndQuickReady() {
        let app = launch("-wearthis-qa-anchor-fixture", extra: ["-AppleLanguages", "(ro)", "-AppleLocale", "ro_RO"])
        app.tabBars.buttons["Dulap"].tap()
        let shirt = app.buttons["garment-Cămașă albă"]
        XCTAssertTrue(shirt.waitForExistence(timeout: 8))
        shirt.tap()
        let laundry = element("garment-laundry", in: app)
        scrollTo(laundry, in: app)
        XCTAssertTrue(laundry.isHittable)
        laundry.tap()
        let drying = app.buttons["La uscat"]
        XCTAssertTrue(drying.waitForExistence(timeout: 5))
        drying.tap()
        let iron = app.switches["garment-ironing"]
        scrollTo(iron, in: app)
        XCTAssertTrue(iron.isHittable)
        iron.tap()
        let save = app.buttons["garment-save"]
        XCTAssertTrue(save.isEnabled)
        save.tap()

        XCTAssertTrue(shirt.waitForExistence(timeout: 7))
        shirt.tap()
        XCTAssertTrue(app.staticTexts["La uscat · De călcat"].waitForExistence(timeout: 7))
        XCTAssertFalse(app.buttons["garment-build-outfit"].exists)
        let ready = app.buttons["garment-care-ready"]
        scrollTo(ready, in: app)
        XCTAssertTrue(ready.isHittable)
        ready.tap()

        XCTAssertTrue(shirt.waitForExistence(timeout: 7))
        shirt.tap()
        XCTAssertTrue(app.buttons["garment-build-outfit"].waitForExistence(timeout: 7))
        XCTAssertFalse(app.staticTexts["La uscat · De călcat"].exists)
    }

    @MainActor func testEmptyWardrobeAndAccessibleMultiseasonImport() {
        let app = launch("-wearthis-qa-empty")
        XCTAssertTrue(element("today-wardrobe-need", in: app).waitForExistence(timeout: 10))
        let wardrobe = app.buttons["today-open-wardrobe"]
        revealTodayAction(wardrobe, in: app)
        wardrobe.tap()
        XCTAssertTrue(app.buttons["wardrobe-add"].waitForExistence(timeout: 5))
        app.buttons["wardrobe-add"].tap()
        let chooser = app.buttons["import-category-family-preset"]
        XCTAssertTrue(chooser.waitForExistence(timeout: 5))
        scrollTo(chooser, in: app)
        XCTAssertTrue(chooser.isHittable)
        chooser.tap()
        let category = app.buttons["import-preset-family-shirts"]
        XCTAssertTrue(category.waitForExistence(timeout: 5))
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
            let picker = app.navigationBars["Ocazie"]
            XCTAssertTrue(picker.waitForExistence(timeout: 5))
            let choice = app.buttons[option]
            XCTAssertTrue(choice.waitForExistence(timeout: 5))
            if !choice.isHittable { scrollTo(choice, in: app) }
            XCTAssertTrue(choice.isHittable)
            choice.tap()
            XCTAssertTrue(picker.waitForNonExistence(timeout: 5), "Occasion picker remained open after \(option)")

            let selectedMenu = app.buttons.matching(identifier: "today-occasion")
                .matching(NSPredicate(format: "label CONTAINS %@", option)).firstMatch
            XCTAssertTrue(selectedMenu.waitForExistence(timeout: 10), "Today did not display the selected occasion \(option)")
            let outfitBoard = element("editorial-outfit-board", in: app)
            XCTAssertTrue(outfitBoard.waitForExistence(timeout: 10), "Today did not render an outfit for \(option)")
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

    @MainActor func testWardrobeBuildOutfitKeepsTheRedSkirtOnToday() {
        let app = launch("-wearthis-qa-anchor-fixture")
        buildOutfitFromRedSkirt(in: app)
        let wear = app.buttons["wear-today"]
        XCTAssertTrue(wear.waitForExistence(timeout: 12))
        XCTAssertTrue(element("outfit-kept-summary", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'board-piece-'")).matching(
            NSPredicate(format: "label CONTAINS[c] %@", "Fustă roșie fluidă")).firstMatch.exists)
    }

    @MainActor func testPFIEExpertShadowWardrobeAnchorAndMissingFootwear() {
        let args = ["-wearthis-pfie2-refiner-shadow"]
        var app = launch("-wearthis-qa-anchor-fixture", extra: args)
        buildOutfitFromRedSkirt(in: app)
        XCTAssertTrue(app.buttons["wear-today"].waitForExistence(timeout: 12))
        XCTAssertTrue(element("outfit-kept-summary", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'board-piece-'")).matching(
            NSPredicate(format: "label CONTAINS[c] %@", "Fustă roșie fluidă")).firstMatch.exists)
        app.terminate()

        app = launch("-wearthis-qa-anchor-sparse", extra: args)
        buildOutfitFromRedSkirt(in: app, expectsToday: false)
        let alert = app.alerts["Nu putem crea încă o ținută"]
        XCTAssertTrue(alert.waitForExistence(timeout: 8))
        XCTAssertTrue(alert.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", "încălțăminte")).firstMatch.exists)
        alert.buttons["Am înțeles"].tap()
        XCTAssertTrue(app.navigationBars["Piesă din dulap"].exists)
    }

    @MainActor func testWardrobeBuildOutfitWithOnlyASkirtExplainsWhatIsMissing() {
        let app = launch("-wearthis-qa-anchor-sparse")
        buildOutfitFromRedSkirt(in: app, expectsToday: false)
        let alert = app.alerts["Nu putem crea încă o ținută"]
        XCTAssertTrue(alert.waitForExistence(timeout: 8))
        XCTAssertTrue(alert.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@ AND label CONTAINS[c] %@",
                                                               "încălțăminte", "o bluză sau o cămașă")).firstMatch.exists)
        alert.buttons["Am înțeles"].tap()
        XCTAssertTrue(app.navigationBars["Piesă din dulap"].exists)
    }

    @MainActor func testStyleBuilderCreatesLayeredOutfitFromMultipleWardrobeAnchors() {
        let app = launch("-wearthis-qa-anchor-fixture", extra: ["-wearthis-qa-layering-fixture"])
        let anchor = app.buttons["outfit-anchor"]
        XCTAssertTrue(anchor.waitForExistence(timeout: 10))
        revealTodayAction(anchor, in: app)
        anchor.tap()
        let builder = app.navigationBars["Pornește de la piese"]
        XCTAssertTrue(builder.waitForExistence(timeout: 8))
        let layer = app.switches["style-builder-layering"]
        XCTAssertTrue(layer.waitForExistence(timeout: 8))
        // The switch's accessibility frame includes its long label. Tap the
        // physical trailing control and assert it actually changed state.
        layer.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(layer.value as? String, "1", app.debugDescription)
        for title in ["Cămașă albă", "Pulover de probă"] {
            let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'style-builder-garment-' AND label CONTAINS[c] %@", title)).firstMatch
            // A card below the visible range is not instantiated by the lazy grid.
            scrollTo(row, in: app)
            XCTAssertTrue(row.isHittable, "Could not reach \(title) in the style builder")
            row.tap()
            XCTAssertTrue(row.isSelected, "The selected anchor must be reflected in the picker: \(title)")
        }
        let build = app.buttons["style-builder-generate"]
        XCTAssertTrue(build.isEnabled)
        build.tap()
        let order = element("outfit-layer-order", in: app)
        XCTAssertTrue(order.waitForExistence(timeout: 12), element("today-message", in: app).exists
            ? element("today-message", in: app).label : app.debugDescription)
        XCTAssertTrue(order.label.contains("Cămașă albă → Pulover de probă"))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'board-piece-' AND label CONTAINS[c] %@",
                                                         "Fustă roșie fluidă")).firstMatch.exists)
    }

    @MainActor private func buildOutfitFromRedSkirt(in app: XCUIApplication, expectsToday: Bool = true) {
        app.tabBars.buttons["Dulap"].tap()
        let garment = app.buttons["garment-Fustă roșie fluidă"]
        XCTAssertTrue(garment.waitForExistence(timeout: 10))
        scrollTo(garment, in: app)
        garment.tap()
        let build = app.buttons["garment-build-outfit"]
        scrollTo(build, in: app)
        XCTAssertTrue(build.isHittable)
        build.tap()
        if expectsToday { XCTAssertTrue(app.scrollViews["today-scroll"].waitForExistence(timeout: 8)) }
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

    @MainActor func testTimelessRefusesSparseWardrobeAndSignatureUsesOwnedGarments() {
        let sparse = launch("-wearthis-qa-anchor-sparse", extra: ["-wearthis-qa-wardrobe=\(UUID().uuidString)"])
        sparse.tabBars.buttons["Stilul meu"].tap()
        sparse.buttons["fashion-timeless"].tap()
        let black = sparse.buttons["timeless-collection-TL-all_black"]
        scrollTo(black, in: sparse)
        XCTAssertTrue(black.isHittable)
        black.tap()
        let find = sparse.buttons["timeless-discover"]
        scrollTo(find, in: sparse)
        find.tap()
        let blocked = element("timeless-result-status", in: sparse)
        XCTAssertTrue(blocked.waitForExistence(timeout: 10))
        XCTAssertTrue(blocked.label.contains("Dulapul") || blocked.label.contains("Nicio combinație"))
        sparse.terminate()

        let complete = launch("-wearthis-qa-seasonal-fixture", extra: ["-wearthis-qa-wardrobe=\(UUID().uuidString)"])
        complete.tabBars.buttons["Stilul meu"].tap()
        complete.buttons["fashion-timeless"].tap()
        let signature = element("signature-generate-link", in: complete)
        scrollTo(signature, in: complete)
        XCTAssertTrue(signature.isHittable)
        signature.tap()
        let generate = complete.buttons["signature-generate"]
        scrollTo(generate, in: complete)
        generate.tap()
        let look = complete.buttons["signature-personal-look"]
        XCTAssertTrue(look.waitForExistence(timeout: 20))
        scrollTo(look, in: complete)
        look.tap()
        XCTAssertTrue(complete.buttons["Deschide în editor"].waitForExistence(timeout: 8))
        let proof = XCTAttachment(screenshot: complete.screenshot())
        proof.name = "Phase4 Signature native verified fixture"
        proof.lifetime = .keepAlways
        add(proof)
    }

    @MainActor private func openAdjustments(in app: XCUIApplication) {
        let adjust = app.buttons["outfit-adjust"]
        XCTAssertTrue(adjust.waitForExistence(timeout: 10))
        scrollTo(adjust, in: app)
        XCTAssertTrue(adjust.isHittable)
        if adjust.value as? String != "Deschis" { adjust.tap() }
    }

    @MainActor private func launch(_ fixture: String, extra: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += [fixture] + extra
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

// Separate, opt-in design evidence collection; normal regression runs skip this class.
final class EditorialVisualCaptureTests: XCTestCase {
    private enum Theme: String { case light, dark }

    private enum Screen: String {
        case today = "01_today"
        case wardrobe = "02_wardrobe"
        case detail = "03_detail"
        case plan = "04_plan"
        case style = "05_style"
        case alternatives = "06_alternatives"
        case editor = "07_editor"
        case smartImport = "08_import"
        case evolution = "09_evolution"
        case optimizer = "10_optimizer"
        case purchase = "11_purchase"
        case packing = "12_packing"
        case planResults = "04_plan_results"
        case packingResults = "12_packing_results"
    }

    @MainActor func test01TodayLight() throws { try capture(.today, .light) }
    @MainActor func test01TodayDark() throws { try capture(.today, .dark) }
    @MainActor func test02WardrobeLight() throws { try capture(.wardrobe, .light) }
    @MainActor func test02WardrobeDark() throws { try capture(.wardrobe, .dark) }
    @MainActor func test03DetailLight() throws { try capture(.detail, .light) }
    @MainActor func test03DetailDark() throws { try capture(.detail, .dark) }
    @MainActor func test04PlanLight() throws { try capture(.plan, .light) }
    @MainActor func test04PlanDark() throws { try capture(.plan, .dark) }
    @MainActor func test05StyleLight() throws { try capture(.style, .light) }
    @MainActor func test05StyleDark() throws { try capture(.style, .dark) }
    @MainActor func test06AlternativesLight() throws { try capture(.alternatives, .light) }
    @MainActor func test06AlternativesDark() throws { try capture(.alternatives, .dark) }
    @MainActor func test07EditorLight() throws { try capture(.editor, .light) }
    @MainActor func test07EditorDark() throws { try capture(.editor, .dark) }
    @MainActor func test08ImportLight() throws { try capture(.smartImport, .light) }
    @MainActor func test08ImportDark() throws { try capture(.smartImport, .dark) }
    @MainActor func test09EvolutionLight() throws { try capture(.evolution, .light) }
    @MainActor func test09EvolutionDark() throws { try capture(.evolution, .dark) }
    @MainActor func test10OptimizerLight() throws { try capture(.optimizer, .light) }
    @MainActor func test10OptimizerDark() throws { try capture(.optimizer, .dark) }
    @MainActor func test11PurchaseLight() throws { try capture(.purchase, .light) }
    @MainActor func test11PurchaseDark() throws { try capture(.purchase, .dark) }
    @MainActor func test12PackingLight() throws { try capture(.packing, .light) }
    @MainActor func test12PackingDark() throws { try capture(.packing, .dark) }

    @MainActor func test04PlanResultsLight() throws { try capture(.planResults, .light) }
    @MainActor func test04PlanResultsDark() throws { try capture(.planResults, .dark) }
    @MainActor func test12PackingResultsLight() throws { try capture(.packingResults, .light) }
    @MainActor func test12PackingResultsDark() throws { try capture(.packingResults, .dark) }

    @MainActor private func capture(_ screen: Screen, _ theme: Theme) throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["WEARTHIS_CAPTURE_VISUALS"] == "1", "Optional Editorial visual evidence")
        continueAfterFailure = false
        let xxxl = environment["WEARTHIS_VISUAL_XXXL"] == "1"
        let app = XCUIApplication()
        // The Smart Import QA flag also enables the production view hierarchy's DEBUG appearance override.
        app.launchArguments += [
            "-wearthis-qa-smart-import",
            "-wearthis-qa-import-\(theme.rawValue)",
            "-wearthis-qa-wardrobe=\(UUID().uuidString)"
        ]
        if screen == .smartImport {
            app.launchArguments += ["-wearthis-qa-import-one"]
        } else {
            app.launchArguments += ["-wearthis-qa-seasonal-fixture"]
        }
        if xxxl {
            app.launchArguments += [
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
            ]
        }
        app.launch()

        let marker: XCUIElement
        switch screen {
        case .today:
            marker = element("editorial-outfit-board", in: app)
        case .wardrobe:
            tapTab("Dulap", in: app)
            marker = element("wardrobe-layout", in: app)
        case .detail:
            tapTab("Dulap", in: app)
            tap(app.buttons["garment-Cămașă albă"], in: app)
            marker = app.navigationBars["Piesă din dulap"]
        case .plan:
            tapTab("Plan", in: app)
            marker = element("plan-week-label", in: app)
        case .style:
            tapTab("Stilul meu", in: app)
            marker = element("fashion-style-profile", in: app)
        case .alternatives:
            XCTAssertTrue(element("editorial-outfit-board", in: app).waitForExistence(timeout: 12))
            let alternatives = app.buttons["today-alternatives"]
            if alternatives.waitForExistence(timeout: 3) {
                tap(alternatives, in: app)
            } else {
                // In the saved-look state this button opens the sheet directly.
                tap(app.buttons["today-find-alternatives"], in: app)
            }
            marker = app.navigationBars["Combinații"]
        case .editor:
            XCTAssertTrue(element("editorial-outfit-board", in: app).waitForExistence(timeout: 12))
            let adjust = app.buttons["outfit-adjust"]
            tap(adjust, in: app)
            marker = app.buttons["swap-shoes"]
            reveal(marker, in: app)
            XCTAssertTrue(marker.isHittable, "The expanded editor is not visible")
        case .smartImport:
            tapTab("Dulap", in: app)
            tap(app.buttons["wardrobe-add"], in: app)
            tap(app.buttons["smart-import-qa-photos"], in: app)
            marker = element("import-garment-photo", in: app)
        case .evolution:
            openStyleTool("fashion-style-profile", in: app)
            marker = app.navigationBars["Stilul tău"]
        case .optimizer:
            openStyleTool("fashion-optimizer", in: app)
            marker = app.navigationBars["Redescoperă piese"]
        case .purchase:
            openStyleTool("fashion-purchase", in: app)
            marker = app.buttons["purchase-photo"]
        case .packing:
            openStyleTool("fashion-packing", in: app)
            marker = app.navigationBars["Bagaj de călătorie"]
        case .planResults:
            tapTab("Plan", in: app)
            tap(app.buttons["plan-week-next"], in: app)
            let firstDay = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'plan-day-'")).firstMatch
            tap(firstDay, in: app)
            tap(app.buttons["plan-generate"], in: app)
            marker = app.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier BEGINSWITH 'plan-draft-'")).firstMatch
            XCTAssertTrue(app.buttons["plan-save"].waitForExistence(timeout: 12))
            reveal(marker, in: app)
            XCTAssertTrue(marker.isHittable)
        case .packingResults:
            openStyleTool("fashion-packing", in: app)
            tap(app.buttons["packing-generate"], in: app)
            marker = element("packing-coverage", in: app)
            reveal(marker, in: app)
            XCTAssertTrue(marker.isHittable)
            XCTAssertTrue(marker.label.contains("3 din 3"), marker.label)
        }
        guard marker.waitForExistence(timeout: 15), app.state == .runningForeground else {
            XCTFail("Did not reach \(screen.rawValue); refusing to attach a misleading screenshot")
            return
        }
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "\(screen.rawValue)_\(theme.rawValue)\(xxxl ? "_axxxl" : "")"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor private func tapTab(_ title: String, in app: XCUIApplication) {
        let tab = app.tabBars.buttons[title]
        XCTAssertTrue(tab.waitForExistence(timeout: 8), "Missing tab: \(title)")
        XCTAssertTrue(tab.isHittable, "Tab unavailable: \(title)")
        tab.tap()
    }

    @MainActor private func openStyleTool(_ identifier: String, in app: XCUIApplication) {
        tapTab("Stilul meu", in: app)
        tap(app.buttons[identifier], in: app)
    }

    @MainActor private func tap(_ control: XCUIElement, in app: XCUIApplication) {
        reveal(control, in: app)
        XCTAssertTrue(control.isHittable, "Cannot reach control: \(control)")
        control.tap()
    }

    @MainActor private func reveal(_ control: XCUIElement, in app: XCUIApplication) {
        _ = control.waitForExistence(timeout: 3)
        for _ in 0..<8 {
            if control.isHittable { return }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.69))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.43))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
        }
    }

    @MainActor private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }
}
