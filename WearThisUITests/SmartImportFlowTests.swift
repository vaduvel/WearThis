import XCTest

final class SmartImportFlowTests: XCTestCase {
    private static let privateBeta: Bool = {
        #if WEARTHIS_PRIVATE_BETA
        true
        #else
        false
        #endif
    }()

    @MainActor func testSinglePhotoManualCorrectionAndSaveInLightMode() {
        let app = launch(style: "Light")
        openImport(app)
        snapshot("Smart Import Light – photo entry")
        let samples = app.buttons["smart-import-qa-photos"]
        reveal(samples, in: app)
        XCTAssertTrue(samples.isHittable)
        samples.tap()

        let photo = element("import-garment-photo", in: app)
        XCTAssertTrue(photo.waitForExistence(timeout: 12))
        XCTAssertTrue(element("smart-import-missing-category", in: app).exists)
        let confirm = app.buttons["import-confirm"]
        XCTAssertFalse(confirm.isEnabled)
        snapshot("Smart Import Light – single review")
        choose(.category, "Pantaloni", in: app)
        choose(.subtype, "Blugi", in: app)
        choose(.category, "Cămăși și bluze", in: app)
        let type = app.buttons["garment-subtype"]
        XCTAssertEqual(type.value as? String, "Opțional")
        choose(.subtype, "Cămașă elegantă", in: app)
        if Self.privateBeta {
            let details = app.buttons["Detaliile piesei"].firstMatch
            XCTAssertTrue(details.waitForExistence(timeout: 5))
            reveal(details, in: app, above: confirm)
            XCTAssertTrue(details.isHittable)
            details.tap()
        }
        let name = app.textFields["garment-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        reveal(name, in: app, above: confirm)
        XCTAssertTrue(name.isHittable)
        name.tap()
        name.typeText("Test Smart Import")
        app.keyboards.buttons["Done"].firstMatch.tapIfHittable()
        reveal(confirm, in: app)
        XCTAssertTrue(confirm.isEnabled)
        XCTAssertGreaterThanOrEqual(confirm.frame.height, 44)
        confirm.tap()
        XCTAssertTrue(element("import-saved-confirmation", in: app).waitForExistence(timeout: 8))
        app.buttons["import-done"].tap()
        XCTAssertTrue(element("wardrobe-add", in: app).waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Test Smart Import")).firstMatch.exists)
    }

    @MainActor func testNewCategoryCanBeSavedWithoutSubtypeAndFilteredInWardrobe() {
        let app = launch(style: "Light")
        openImport(app)
        let samples = app.buttons["smart-import-qa-photos"]
        reveal(samples, in: app)
        samples.tap()

        XCTAssertTrue(element("smart-import-missing-category", in: app).waitForExistence(timeout: 12))
        choose(.category, "Genți", in: app)
        let confirm = app.buttons["import-confirm"]
        reveal(confirm, in: app)
        XCTAssertTrue(confirm.isEnabled)
        confirm.tap()
        XCTAssertTrue(element("import-saved-confirmation", in: app).waitForExistence(timeout: 8))
        app.buttons["import-done"].tap()
        let family = app.buttons["wardrobe-family-bags"]
        // The category rail scrolls horizontally; reach Bags without navigating into a menu.
        let rail = app.scrollViews["wardrobe-category-rail"]
        XCTAssertTrue(rail.waitForExistence(timeout: 8))
        for _ in 0..<8 where !family.isHittable { rail.swipeLeft() }
        XCTAssertTrue(family.isHittable)
        family.tap()
        XCTAssertTrue(family.isSelected)
        XCTAssertTrue(app.staticTexts["Genți"].exists)
    }

    @MainActor func testMixedBatchBulkSelectionAndDarkAppearance() {
        let app = launch(style: "Dark", extra: ["-wearthis-qa-import-three"])
        openImport(app)
        let samples = app.buttons["smart-import-qa-photos"]
        reveal(samples, in: app)
        XCTAssertTrue(samples.isHittable)
        samples.tap()
        let select = app.buttons["import-select-rows"]
        XCTAssertTrue(select.waitForExistence(timeout: 12))
        waitUntilEnabled(select)
        snapshot("Smart Import Dark – batch review")
        select.tap()
        app.buttons["import-item-1"].tap()
        let bulk = app.buttons["import-bulk-category"]
        XCTAssertTrue(bulk.isEnabled)
        bulk.tap()
        let familyPicker = app.navigationBars["Categorie pentru lot"]
        XCTAssertTrue(familyPicker.waitForExistence(timeout: 5))
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.isHittable)
        search.tap()
        search.typeText("Încălțăminte")
        let footwear = app.buttons["import-family-footwear"]
        XCTAssertTrue(footwear.isHittable)
        footwear.tap()
        XCTAssertTrue(familyPicker.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["import-item-1"].label.contains("Încălțăminte"))
        XCTAssertFalse(app.buttons["import-item-2"].label.contains("Încălțăminte"))
        reveal(app.buttons["import-item-2"], in: app)
        app.buttons["import-item-2"].tap()
        XCTAssertTrue(element("import-garment-photo", in: app).waitForExistence(timeout: 5))
        choose(.category, "Rochii", in: app)
        snapshot("Smart Import Dark – individual correction")
        app.buttons["Gata"].tap()
        app.buttons["import-confirm"].tap()
        XCTAssertTrue(element("import-review", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["import-confirm"].isEnabled)
        app.buttons["Închide"].tap()
        app.buttons["Renunță"].tap()
        XCTAssertTrue(app.buttons["wardrobe-add"].waitForExistence(timeout: 8))
    }

    @MainActor func testAccessibilitySizeKeepsCategoryAndSaveReachable() {
        let app = launch(style: "Dark", extra: [
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
        ])
        openImport(app)
        let start = app.buttons["import-select-photos"]
        reveal(start, in: app)
        XCTAssertTrue(start.isHittable)
        XCTAssertGreaterThanOrEqual(start.frame.height, 44)
        let sample = app.buttons["smart-import-qa-photos"]
        reveal(sample, in: app)
        sample.tap()
        XCTAssertTrue(element("import-garment-photo", in: app).waitForExistence(timeout: 12))
        choose(.category, "Accesorii", in: app, usingSearch: true)
        let confirm = app.buttons["import-confirm"]
        XCTAssertTrue(confirm.isHittable)
        XCTAssertTrue(confirm.isEnabled)
        XCTAssertGreaterThanOrEqual(confirm.frame.height, 44)
        snapshot("Smart Import Dark – accessibility XXXL")
        confirm.tap()
        XCTAssertTrue(element("import-saved-confirmation", in: app).waitForExistence(timeout: 8))
    }

    @MainActor func testBetaSequentialReviewCanSkipResumeAndSaveExactlyOnce() throws {
        try XCTSkipUnless(Self.privateBeta, "Run this scenario with the WearThis Private Beta scheme.")
        let session = UUID().uuidString
        let args = ["-wearthis-qa-import-three", "-wearthis-qa-wardrobe=\(session)"]
        var app = launch(style: "Light", extra: args)
        openImport(app)
        let samples = app.buttons["smart-import-qa-photos"]
        reveal(samples, in: app)
        samples.tap()

        let review = "import-batch-primary-review"
        XCTAssertTrue(app.buttons[review].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons[review].isEnabled)
        snapshot("Beta Smart Review Light – actionable overview")
        app.buttons[review].tap()
        assertSequentialReview(in: app)
        let position = app.staticTexts["import-sequential-position"]
        XCTAssertEqual(position.label, "Poza 1 din 3")
        app.buttons["import-sequential-next"].tap()
        XCTAssertEqual(position.label, "Poza 2 din 3")

        chooseFocusedFamily("bags", in: app)
        XCTAssertFalse(app.buttons["import-sequential-field-subtype"].exists,
                       "Category-only correction must not require a separate subtype choice.")
        let confirm = app.buttons["import-sequential-confirm"]
        XCTAssertTrue(confirm.isEnabled)
        confirm.tap()
        XCTAssertEqual(position.label, "Poza 2 din 2")
        app.buttons["Înapoi la lot"].tap()
        XCTAssertTrue(element("import-batch-saved", in: app).waitForExistence(timeout: 8))
        app.terminate()

        app = launch(style: "Dark", extra: args)
        app.tabBars.buttons["Dulap"].tap()
        app.buttons["wardrobe-add"].tap()
        XCTAssertTrue(app.buttons[review].waitForExistence(timeout: 12))
        XCTAssertTrue(element("import-batch-saved", in: app).label.contains("1"))
        snapshot("Beta Smart Review Dark – resumed partial batch")
        app.buttons[review].tap()
        assertSequentialReview(in: app)
        XCTAssertEqual(app.staticTexts["import-sequential-position"].label, "Poza 1 din 2")
        for _ in 0..<2 {
            chooseFocusedFamily("shirts", in: app)
            app.buttons["import-sequential-confirm"].tap()
        }
        let summary = element("import-batch-final-summary", in: app)
        XCTAssertTrue(summary.waitForExistence(timeout: 10))
        XCTAssertTrue(summary.label.contains("3 salvate"))
        XCTAssertTrue(summary.label.contains("0 rămase"))
        snapshot("Beta Smart Review Dark – final import counts")
    }

    @MainActor private func chooseFocusedFamily(_ id: String, in app: XCUIApplication) {
        let control = app.buttons["import-sequential-field-category"]
        XCTAssertTrue(control.waitForExistence(timeout: 8))
        reveal(control, in: app, above: app.buttons["import-sequential-confirm"])
        control.tap()
        let picker = app.navigationBars["Categorie"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        let option = app.buttons["import-family-\(id)"]
        if !option.isHittable {
            let search = app.searchFields.firstMatch
            if search.isHittable {
                search.tap()
                search.typeText(id == "bags" ? "Genți" : "Cămăși")
            }
        }
        reveal(option, in: app)
        XCTAssertTrue(option.isHittable)
        option.tap()
        XCTAssertTrue(picker.waitForNonExistence(timeout: 5))
    }

    @MainActor private func assertSequentialReview(in app: XCUIApplication) {
        XCTAssertTrue(app.navigationBars["Verifică piesa"].waitForExistence(timeout: 8),
                      "The review CTA must not present the edit-only sheet.")
        XCTAssertFalse(app.navigationBars["Editează piesa"].exists)
        let skip = app.buttons["import-sequential-next"]
        XCTAssertTrue(skip.waitForExistence(timeout: 8))
        XCTAssertEqual(skip.label, "Verific mai târziu")
        XCTAssertTrue(skip.isEnabled)
        let confirm = app.buttons["import-sequential-confirm"]
        XCTAssertTrue(confirm.exists)
        XCTAssertEqual(confirm.label, "Confirmă și adaugă")
        XCTAssertFalse(app.buttons["import-entry-return-to-batch"].exists)
    }

    private enum Field: String {
        case category = "import-item-category"
        case subtype = "garment-subtype"

        var title: String {
            switch self {
            case .category: "Categorie"
            case .subtype: "Tipul piesei"
            }
        }
    }

    @MainActor private func choose(_ field: Field, _ value: String, in app: XCUIApplication, usingSearch: Bool = false) {
        let control = app.buttons[field.rawValue]
        XCTAssertTrue(control.waitForExistence(timeout: 5), "Missing \(field.title) after the previous selection")
        reveal(control, in: app, above: app.buttons["import-confirm"])
        XCTAssertTrue(control.isHittable)
        XCTAssertGreaterThanOrEqual(control.frame.height, 44)
        control.tap()
        let picker = app.navigationBars[field.title]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        if usingSearch {
            // At Accessibility XXXL, use the built-in search rather than a
            // fixed set of small drags through sixteen multi-line families.
            let search = app.searchFields.firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            XCTAssertTrue(search.isHittable)
            search.tap()
            search.typeText(value)
        }
        let choice = app.buttons[value]
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        if !choice.isHittable { reveal(choice, in: app) }
        XCTAssertTrue(choice.isHittable)
        choice.tap()
        XCTAssertTrue(picker.waitForNonExistence(timeout: 5), "The picker did not close after selecting \(value)")
        XCTAssertTrue(waitForValue(value, of: control), "\(field.title) did not change to \(value)")
    }

    @MainActor private func launch(style: String, extra: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-wearthis-qa-smart-import", "-wearthis-qa-import-\(style.lowercased())"] + extra
        // Every test defaults to an isolated wardrobe AND import draft.
        // Explicit matching IDs are reserved for the relaunch workflow.
        if !extra.contains(where: { $0.hasPrefix("-wearthis-qa-wardrobe=") }) {
            app.launchArguments.append("-wearthis-qa-wardrobe=\(UUID().uuidString)")
        }
        app.launch()
        return app
    }

    @MainActor private func openImport(_ app: XCUIApplication) {
        app.tabBars.buttons["Dulap"].tap()
        XCTAssertTrue(app.buttons["wardrobe-add"].waitForExistence(timeout: 8))
        app.buttons["wardrobe-add"].tap()
        XCTAssertTrue(app.buttons["import-select-photos"].waitForExistence(timeout: 8))
    }

    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication, above footer: XCUIElement? = nil) {
        for _ in 0..<8 {
            guard element.exists else { return }
            let belowFooter = footer?.exists == true && element.frame.maxY >= (footer?.frame.minY ?? 0) - 7
            if element.isHittable && !belowFooter { return }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.44))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
        }
    }

    @MainActor private func waitForValue(_ value: String, of element: XCUIElement) -> Bool {
        let updated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND value == %@", value), object: element)
        return XCTWaiter.wait(for: [updated], timeout: 5) == .completed
    }

    @MainActor private func waitUntilEnabled(_ element: XCUIElement) {
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 15), .completed)
    }

    @MainActor private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @MainActor private func snapshot(_ name: String) {
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}

private extension XCUIElement {
    @MainActor func tapIfHittable() {
        if isHittable { tap() }
    }
}
