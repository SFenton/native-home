import XCTest

/// Real simulator touches against the generic W08 renderer fixture (no live house).
@MainActor
final class W08GestureJourneyTests: XCTestCase {
    private typealias Object = [String: Any]

    private func json(_ path: String) throws -> Object {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: apple.appendingPathComponent(path))) as? Object)
    }

    private func publication(_ scenario: String) throws -> Data {
        var root = try json("Tests/HassCoreTests/ServerUICompositionFixture.json")
        var document = try json("Apps/iOSTests/W08StoryFixture.json")
        var capabilities = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Apps/iOSTests/W08StoryCapabilities.json"))) as? [String])
        capabilities.removeAll { ["sh.sheet@1", "sh.local-state-read@1", "sh.text-ops@1"].contains($0) }
        var pages = try XCTUnwrap(document["pages"] as? [Object])
        func patch(_ page: Int, _ props: Object) throws {
            var components = try XCTUnwrap(pages[page]["components"] as? [Object])
            var current = try XCTUnwrap(components[0]["props"] as? Object)
            current.merge(props) { _, new in new }; components[0]["props"] = current; pages[page]["components"] = components
        }
        if scenario == "search-filter-sort" {
            capabilities += ["sh.local-state-read@1", "sh.text-ops@1"]
            let text: Object = ["type": "text", "op": "lower", "of": ["type": "item", "path": ["title"]]]
            let search: Object = ["type": "text", "op": "lower", "of": ["type": "read", "from": ["type": "local-state", "stateId": "w08-search"], "as": "string", "missing": "unavailable"]]
            let match: Object = ["type": "compare", "op": "eq", "left": ["type": "text", "op": "contains", "of": text, "search": search], "right": ["type": "literal", "value": true]]
            let filter: Object = ["type": "any", "of": [
                ["type": "compare", "op": "eq", "left": ["type": "read", "from": ["type": "local-state", "stateId": "w08-filter"], "as": "boolean", "missing": "unavailable"], "right": ["type": "literal", "value": false]],
                ["type": "compare", "op": "eq", "left": ["type": "item", "path": ["group"]], "right": ["type": "literal", "value": "Alpha"]]
            ]]
            try patch(0, ["where": ["type": "all", "of": [match, filter]], "filters": [["stateId": "w08-filter", "label": "Filter"]],
                          "sort": ["stateId": "w08-sort", "label": "Sort", "orders": [
                            ["option": "title", "keys": [["value": ["type": "item", "path": ["title"]], "kind": "text", "direction": "ascending"]]],
                            ["option": "group", "keys": [["value": ["type": "item", "path": ["group"]], "kind": "text", "direction": "ascending"]]]
                          ]]])
            var local = try XCTUnwrap(document["localState"] as? [Object])
            local += [["id": "w08-filter", "type": "boolean", "initial": false],
                      ["id": "w08-sort", "type": "choice", "initial": "title", "options": [["id": "title", "label": "Title"], ["id": "group", "label": "Group"]]]]
            document["localState"] = local
        }
        if scenario == "swipe-both" {
            capabilities.removeAll { $0 == "sh.actions.navigation@1" }
            func action(_ id: String, _ label: String, _ service: String, _ tone: String) -> Object {
                ["id": id, "label": label, "symbol": ["type": "sf-symbol", "name": id == "yes" ? "circle" : "trash", "rendering": "canonical", "unavailable": "fallback"], "tone": tone,
                 "action": ["type": "sequence", "steps": [["type": "call-service", "domain": "demo", "service": service,
                     "data": ["type": "object", "fields": ["id": ["type": "item", "path": ["id"]]]]]],
                     "undo": ["message": ["type": "literal", "value": id == "yes" ? "Leading action" : "Trailing action"], "durationMs": 30000,
                              "action": ["steps": [["type": "call-service", "domain": "demo", "service": "restore"]]]]]]
            }
            try patch(4, ["swipeActions": ["leading": ["fullSwipe": false, "actions": [action("yes", "Yes", "run", "positive")]],
                                            "trailing": ["fullSwipe": false, "actions": [action("remove", "Remove", "remove", "destructive")]]]])
        }
        if scenario == "refresh-load-more" { try patch(0, ["loadMore": ["trigger": "button", "label": "Load More"]]) }
        document["pages"] = pages
        var navigation = try XCTUnwrap(document["navigation"] as? Object)
        navigation["initialPageId"] = scenario == "carousel" ? "w08-carousel" : scenario == "swipe-both" || scenario == "check-undo" ? "w08-actions" : "w08-home"
        document["navigation"] = navigation
        root["document"] = document
        root["capabilities"] = capabilities.sorted()
        root["assetManifestSha256"] = "4f53cda18c2baa0c0354bb5f9a3ecbe5ed12ab4d8e11ba873c2f11161202b945"
        return try JSONSerialization.data(withJSONObject: root)
    }

    private func launch(_ scenario: String) throws -> XCUIApplication {
        let app = FentonHomeApp.makeApp()
        app.launchEnvironment["FENTON_W08_GESTURE"] = "1"
        app.launchEnvironment["FENTON_W08_PUBLICATION"] = try publication(scenario).base64EncodedString()
        if scenario == "refresh-load-more" { app.launchEnvironment["FENTON_W08_PAGING"] = "1" }
        app.launchEnvironment["FENTON_UITEST_NO_ANIMATIONS"] = "0"
        app.launch()
        XCTAssertTrue(app.staticTexts[scenario == "carousel" ? "Carousel" : scenario == "swipe-both" || scenario == "check-undo" ? "Row actions" : "Collection"].waitForExistence(timeout: 15))
        return app
    }

    private func drag(_ element: XCUIElement, from: CGVector, to: CGVector) {
        element.coordinate(withNormalizedOffset: from).press(forDuration: 0.12, thenDragTo: element.coordinate(withNormalizedOffset: to),
                                                              withVelocity: .slow, thenHoldForDuration: 0.15)
    }

    private func text(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", name, name + ",")).firstMatch
    }

    func testW08GestureEvidence() throws {
        let directory = ProcessInfo.processInfo.environment["TANDEM_EVIDENCE_DIR"] ?? ProcessInfo.processInfo.environment["TEST_RUNNER_TANDEM_EVIDENCE_DIR"]
        guard let directory else { throw XCTSkip("Set TANDEM_EVIDENCE_DIR to record W08 gestures") }
        let output = URL(fileURLWithPath: directory).appendingPathComponent("after/native/video-markers.json")
        let start = Date(); var markers = ["video-start": start.timeIntervalSince1970]
        let selected = ProcessInfo.processInfo.environment["FENTON_W08_SCENARIO"] ?? ProcessInfo.processInfo.environment["TEST_RUNNER_FENTON_W08_SCENARIO"]
        func mark(_ key: String) {
            markers[key] = Date().timeIntervalSince(start)
            try? JSONSerialization.data(withJSONObject: markers).write(to: output)
        }
        for scenario in ["search-filter-sort", "check-undo", "swipe-both", "refresh-load-more", "carousel"] where selected == nil || selected == scenario {
            mark(scenario)
            let app = try launch(scenario)
            defer { app.terminate() }
            if scenario == "search-filter-sort" {
                XCTAssertTrue(app.staticTexts["Alpha (10)"].exists)
                let field = app.textFields["w08-search"]; field.tap(); field.typeText("Item 1")
                if app.buttons["Continue"].waitForExistence(timeout: 0.4) { app.buttons["Continue"].tap() }
                XCTAssertTrue(app.staticTexts["Alpha (5)"].waitForExistence(timeout: 5)); mark("\(scenario)-1")
                app.buttons["Filter"].tap(); mark("\(scenario)-2")
                app.buttons["Sort"].tap()
                let group = app.buttons["Group"].exists ? app.buttons["Group"] : app.menuItems["Group"]
                XCTAssertTrue(group.waitForExistence(timeout: 3)); group.tap(); mark("\(scenario)-3")
                app.buttons["Clear search"].tap(); mark("\(scenario)-4")
                XCTAssertTrue(app.staticTexts["Alpha (10)"].waitForExistence(timeout: 5))
            } else if scenario == "check-undo" {
                let row = app.otherElements["Item 1"].firstMatch
                XCTAssertTrue(row.waitForExistence(timeout: 5))
                row.tap(); mark("\(scenario)-1")
                XCTAssertTrue(app.buttons["server-ui.action-toast.undo"].waitForExistence(timeout: 5)); mark("\(scenario)-2")
                XCTAssertFalse(row.exists)
                app.buttons["server-ui.action-toast.undo"].tap(); mark("\(scenario)-3")
                XCTAssertTrue(row.waitForExistence(timeout: 5)); mark("\(scenario)-4")
            } else if scenario == "swipe-both" {
                let row = app.cells.element(boundBy: 0)
                XCTAssertTrue(row.waitForExistence(timeout: 5))
                drag(row, from: .init(dx: 0.2, dy: 0.5), to: .init(dx: 0.8, dy: 0.5))
                XCTAssertTrue(app.buttons["Yes"].waitForExistence(timeout: 3)); mark("\(scenario)-1")
                Thread.sleep(forTimeInterval: 0.5); app.buttons["Yes"].tap()
                XCTAssertTrue(app.staticTexts["Leading action"].waitForExistence(timeout: 5)); mark("\(scenario)-2")
                drag(row, from: .init(dx: 0.8, dy: 0.5), to: .init(dx: 0.2, dy: 0.5))
                XCTAssertTrue(app.buttons["Remove"].waitForExistence(timeout: 3)); mark("\(scenario)-3")
                Thread.sleep(forTimeInterval: 0.5); app.buttons["Remove"].tap()
                XCTAssertTrue(app.staticTexts["Trailing action"].waitForExistence(timeout: 5)); mark("\(scenario)-4")
            } else if scenario == "refresh-load-more" {
                let list = app.collectionViews.firstMatch
                XCTAssertTrue(list.waitForExistence(timeout: 5))
                drag(list, from: .init(dx: 0.5, dy: 0.2), to: .init(dx: 0.5, dy: 0.65))
                app.buttons["w08.refresh"].tap()
                mark("\(scenario)-1")
                Thread.sleep(forTimeInterval: 0.8)
                for _ in 0..<6 { list.swipeUp() }
                XCTAssertTrue(app.buttons["Load More"].waitForExistence(timeout: 5)); mark("\(scenario)-2")
                app.buttons["Load More"].tap(); mark("\(scenario)-3")
                for _ in 0..<6 where !text("Item 60", in: app).exists { list.swipeUp() }
                XCTAssertTrue(text("Item 60", in: app).waitForExistence(timeout: 5)); mark("\(scenario)-4")
            } else {
                let strip = app.collectionViews["repeat.strip"]
                XCTAssertTrue(strip.waitForExistence(timeout: 5))
                XCTAssertTrue(text("Item 1", in: app).exists)
                drag(strip, from: .init(dx: 0.85, dy: 0.5), to: .init(dx: 0.15, dy: 0.5))
                XCTAssertTrue(text("Item 3", in: app).waitForExistence(timeout: 5)); mark("\(scenario)-1")
                drag(strip, from: .init(dx: 0.85, dy: 0.5), to: .init(dx: 0.15, dy: 0.5))
                XCTAssertTrue(text("Item 5", in: app).waitForExistence(timeout: 5)); mark("\(scenario)-2")
                XCTAssertTrue(text("Item 6", in: app).isHittable)
                XCTAssertFalse(text("Item 1", in: app).isHittable)
            }
            Thread.sleep(forTimeInterval: 0.7)
        }
        try JSONSerialization.data(withJSONObject: markers).write(to: output)
    }
}
