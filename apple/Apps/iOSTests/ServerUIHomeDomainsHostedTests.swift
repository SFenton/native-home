import HassCore
import UIKit
import XCTest
@testable import HassUI

// MARK: - Parent-run complete recipe evidence

/// Network-isolated definitions; the parent runs these journeys on the three device families.
@MainActor
final class ServerUIHomeDomainsHostedTests: XCTestCase {
    private func publication(edit: ((JSONValue) throws -> JSONValue)? = nil) throws -> ServerUICompositionPublication {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: apple.appendingPathComponent("Tests/HassCoreTests/ServerUIHomeDomainsFixture.json"))
        guard let edit else { return try ServerUICompositionPublication.decode(data) }
        return try ServerUICompositionPublication.decode(JSONEncoder().encode(edit(JSONDecoder().decode(JSONValue.self, from: data))))
    }

    private func host(caller: any HassServiceCalling = HostedCaller(), recipe: ServerUICompositionPublication? = nil) throws -> UKServerUIRenderer {
        let publication = try recipe ?? publication()
        try UKServerUIRenderer.preflight(publication)
        let weather = publication.document.dataSources.compactMap { source -> String? in
            if case .homeWeather(_, let config) = source { return config.weatherEntityId }
            return nil
        }
        let cameras = publication.document.dataSources.compactMap { source -> ServerUICameraDescriptor? in
            if case .camera(_, let config) = source { return config }
            return nil
        }
        let ids = publication.document.dataSources.flatMap { source -> [String] in
            if case .homeStatus(_, let config) = source { return config.entityIds }
            if case .homeLight(_, let entity, let members) = source { return [entity] + members }
            if case .climate(_, let config) = source {
                return config.commandEntityIds + [config.sensorEntityId, config.occupancyEntityId].compactMap { $0 }
                    + (config.tracking.map { [$0.policyEntityId] + $0.rooms.flatMap { [$0.selectedEntityId, $0.criticalEntityId, $0.occupiedOnlyEntityId] } } ?? [])
            }
            return []
        }
        let store = EntityStore()
        store.replaceAll(Set(ids).map { EntityState(entityId: $0, state: $0.hasPrefix("sensor.") ? "72" : "on") })
        let reader = ServerUIWeatherReader(entityIds: Set(weather)) { entity, _ in
            .object([entity: .object(["forecast": .array([])])])
        }
        let cameraReader = UKCameraReadProvider(descriptors: cameras, appear: { _ in }, disappear: { _ in },
            retry: { _ in }, snapshotURL: { _ in nil }, offline: { false })
        return try UKServerUIRenderer(publication: publication, context: UKContext(store: store, caller: caller),
            backdrop: ServerUIRendererFixture.backdrop(), cameraPool: CameraStreamPool(modes: [], observesApp: false),
            weatherReader: reader, cameraReader: cameraReader)
    }

    override func tearDown() async throws {
        HostedPage.hideTracked()
        HostedPage.resetGlobals()
        try await super.tearDown()
    }

    func testHomeCompositionKeepsMeasuredStatusAndWeatherAtAllFamilyWidthsAndAX5() throws {
        for width: CGFloat in [390, 744, 1024] {
            let host = try host()
            let window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: width, height: 900)))
            defer { window.isHidden = true }
            window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            HostedPage.layoutTracked()
            let root = try XCTUnwrap(host.stacks[host.navigation.snapshot.selection]?.viewControllers.first as? UKServerUIPage)
            let rail = try XCTUnwrap(root.nodes["hc-status-rail"]?.view as? UKChipRailView)
            let weather = try XCTUnwrap(root.nodes["hc-weather-summary"]?.view)
            XCTAssertEqual(rail.mode, .wrap)
            XCTAssertGreaterThan(rail.bounds.height, 0)
            XCTAssertGreaterThan(weather.bounds.height, 0)
            XCTAssertNotNil(root.nodes["hc-home-guests-visible"]?.view)
            XCTAssertNil(host.pageContext.connection)
            host.bindings.apply(host.publication.document.dataSources)
            XCTAssertTrue(root.nodes["hc-status-rail"]?.view === rail)
            XCTAssertTrue(root.nodes["hc-weather-summary"]?.view === weather)
        }
    }

    func testConditionalGuestsRemainAttachedUntilTheirActualCommandCompletes() async throws {
        let caller = GuestHeldCaller()
        defer { caller.finish() }
        let host = try host(caller: caller)
        let home = try XCTUnwrap(host.publication.document.pages.first { $0.id == "page-home" })
        let section = home.surface.components[2]
        XCTAssertTrue(host.bindings.roomVisible(section))
        let power = try XCTUnwrap(host.bindings.powers["hc-guest-0"])
        let id = try XCTUnwrap(host.bindings.entityID(for: "hc-guest-0").value)
        try power.perform(entityID: id, spec: power.projection(entityID: id, symbol: "person").spec)
        for _ in 0..<30 where caller.continuation == nil { await Task.yield() }
        XCTAssertNotNil(caller.continuation)
        guard case .homeStatus(_, let guests) = host.bindings.definitions["hc-guests-status"] else { return XCTFail("Guest aggregate") }
        host.pageContext.store.apply(guests.entityIds.map { EntityState(entityId: $0, state: "off") })
        power.actions[id]?.overlay.reset(id)
        XCTAssertTrue(host.bindings.roomVisible(section), "A hidden aggregate must not remove an in-flight child.")
        caller.finish()
        await power.actions[id]?.waitForCalls()
        for _ in 0..<30 where power.hasPendingIntent { await Task.yield() }
        XCTAssertFalse(host.bindings.roomVisible(section))
    }

    func testRoomPowerUpdatesDetailAndPinsSourceUntilTheHeldCallCompletes() async throws {
        let caller = GuestHeldCaller()
        defer { caller.finish() }
        let host = try host(caller: caller)
        let source = try XCTUnwrap(host.bindings.lights.values.first { !$0.memberEntityIds.isEmpty })
        let memberID = try XCTUnwrap(source.memberEntityIds.first)
        let member = try XCTUnwrap(host.bindings.lights.values.first { $0.entityId == memberID })
        let task = try source.performRoomPower(title: "Demo Room", expected: source.roomPower(title: "Demo Room"))
        XCTAssertEqual(member.shown?.state, "off")
        for _ in 0..<30 where caller.continuation == nil { await Task.yield() }
        source.actions.overlay.reset(source.entityId)
        source.memberEntityIds.forEach { source.actions.overlay.reset($0) }
        XCTAssertTrue(source.hasPendingIntent)
        let old = try XCTUnwrap(host.publication.document.dataSources.first { host.bindings.lights[$0.id] === source })
        let changed = host.publication.document.dataSources.map {
            $0.id == old.id ? ServerUICompositionDocument.Source.homeLight(id: old.id, entityId: "light.demo_other") : $0
        }
        XCTAssertThrowsError(try host.bindings.validateReplacement(changed))
        caller.finish()
        await task.value
        XCTAssertFalse(source.hasPendingIntent)
    }

    func testOverviewSubtitleSeamUsesOnlyCompatibleScopedSources() throws {
        let host = try host()
        let ids = host.publication.document.dataSources.compactMap { source -> String? in
            if case .homeStatus(let id, let config) = source, config.projection == .lights, config.format == .room { return id }
            return nil
        }
        XCTAssertNotNil(try host.bindings.homeOverviewSubtitle(.lights, sourceIds: ids))
        XCTAssertThrowsError(try host.bindings.homeOverviewSubtitle(.lights, sourceIds: ["hc-guests-status"]))
        XCTAssertThrowsError(try host.bindings.homeOverviewSubtitle(.lights, sourceIds: ids + ids))
    }

    func testAirQualityRoomAppliesTheLiveAccentWithoutFillingOrNavigating() throws {
        let caller = HostedCaller()
        let host = try host(caller: caller)
        let window = HostedPage.show(host)
        defer { window.isHidden = true }
        let root = try XCTUnwrap(host.stacks[host.navigation.snapshot.selection]?.viewControllers.first as? UKServerUIPage)
        let chip = try XCTUnwrap(root.nodes["hc-chip-5"]?.view as? UKStatusChipView)
        chip.sendActions(for: .touchUpInside)
        XCTAssertTrue(HostedPage.until { host.modal?.presentingViewController != nil && host.modal?.transitionCoordinator == nil })
        let overview = try XCTUnwrap(host.modal?.topViewController as? UKServerUIPage)
        let tile = try XCTUnwrap(overview.nodes["hc-air-tile-0"]?.view as? UKGlassTileView)
        guard case .homeStatus(_, let room) = host.bindings.definitions["hc-air-0"] else { return XCTFail("Expected Air Quality room source") }
        let primary = try XCTUnwrap(room.entityIds.first)
        let secondary = try XCTUnwrap(room.secondaryEntityId)
        let color = try XCTUnwrap(room.colorEntityId)
        XCTAssertTrue(tile.accessibilityTraits.contains(.staticText))
        XCTAssertFalse(tile.accessibilityTraits.contains(.button))
        XCTAssertFalse(tile.accessibilityActivate())
        XCTAssertTrue(host.modal?.topViewController === overview)
        XCTAssertNil(tile.model.family, "The standard AQI face tints its icon, not its ground.")
        let initial = tile.face.drawnGlyphColor
        host.pageContext.store.apply([
            EntityState(entityId: primary, state: "unknown"),
            EntityState(entityId: secondary, state: "9.5", attributes: ["unit_of_measurement": .string("µg/m³")]),
            EntityState(entityId: color, state: "#D65F23")
        ])
        XCTAssertTrue(HostedPage.until { tile.accessibilityValue == "Unknown • 9.5 µg/m³" })
        XCTAssertNotEqual(tile.face.drawnGlyphColor, initial)
        XCTAssertEqual(tile.face.drawnGlyphColor.ukRGBA.r, 214.0 / 255, accuracy: 0.005)
        XCTAssertEqual(tile.face.drawnGlyphColor.ukRGBA.g, 95.0 / 255, accuracy: 0.005)
        XCTAssertEqual(tile.face.drawnGlyphColor.ukRGBA.b, 35.0 / 255, accuracy: 0.005)
        XCTAssertTrue(overview.nodes["hc-air-tile-0"]?.view === tile)
        XCTAssertTrue(caller.calls.isEmpty)
    }

    func testClimateReadingWrapsWithoutMovingItsNeighborToAnotherTrack() throws {
        let caller = HostedCaller()
        let recipe = try publication { fixture in
            let modals = try XCTUnwrap(fixture["document"]?["modals"]?.array)
            let index = try XCTUnwrap(modals.firstIndex { $0["id"]?.string == "hc-overview-climate" })
            let modal = "/document/modals/\(index)"
            let tiles = "\(modal)/components/0/children"
            let shortTitle = try ServerUIRendererFixture.changing(fixture, path: "\(tiles)/0/title", to: .string("Office"))
            let titles = try ServerUIRendererFixture.changing(shortTitle, path: "\(tiles)/1/title", to: .string("Studio"))
            // Both short readings fit on one track even with the legacy single-line minimum.
            let leading = try ServerUIRendererFixture.changing(titles, path: "\(modal)/layout/padding/leading/name", to: .string("xs"))
            return try ServerUIRendererFixture.changing(leading, path: "\(modal)/layout/padding/trailing/name", to: .string("xs"))
        }
        let host = try host(caller: caller, recipe: recipe)
        let window = HostedPage.show(host)
        defer { window.isHidden = true }
        window.traitOverrides.preferredContentSizeCategory = .large
        let root = try XCTUnwrap(host.stacks[host.navigation.snapshot.selection]?.viewControllers.first as? UKServerUIPage)
        let chip = try XCTUnwrap(root.nodes["hc-chip-2"]?.view as? UKStatusChipView)
        chip.sendActions(for: .touchUpInside)
        XCTAssertTrue(HostedPage.until { host.modal?.presentingViewController != nil && host.modal?.transitionCoordinator == nil })
        let overview = try XCTUnwrap(host.modal?.topViewController as? UKServerUIPage)
        let room = try XCTUnwrap(overview.nodes["hc-climate-demo-room-1-tile"]?.view as? UKGlassTileView)
        let neighbor = try XCTUnwrap(overview.nodes["hc-climate-demo-room-2-tile"]?.view as? UKGlassTileView)
        guard case .homeStatus(_, let source) = host.bindings.definitions["hc-climate-demo-room-1-source"] else {
            return XCTFail("Expected a bound room projection.")
        }
        let helper = try XCTUnwrap(source.rangeEntityId)
        HostedPage.layoutTracked()
        let initial = room.frame
        let next = neighbor.frame
        XCTAssertEqual(room.accessibilityValue, "72.0")
        XCTAssertGreaterThan(next.minX, initial.maxX)
        XCTAssertEqual(next.minY, initial.minY, accuracy: 0.1)

        let reading = "68.0°F - 104.0°F"
        host.pageContext.store.apply([EntityState(entityId: helper, state: reading)])
        XCTAssertTrue(HostedPage.until { room.accessibilityValue == reading })
        HostedPage.layoutTracked()
        XCTAssertEqual(room.frame.width, initial.width, accuracy: 0.1)
        XCTAssertEqual(neighbor.frame.minX, next.minX, accuracy: 0.1)
        XCTAssertEqual(neighbor.frame.minY, room.frame.minY, accuracy: 0.1)
        let subtitle = try XCTUnwrap(HostedPage.descendants(of: room.face).compactMap { $0 as? UILabel }
            .first { $0.text == reading && !$0.isHidden })
        XCTAssertGreaterThan(subtitle.bounds.height, subtitle.font.lineHeight + 1)

        window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        XCTAssertTrue(HostedPage.until {
            room.traitCollection.preferredContentSizeCategory == .accessibilityExtraExtraExtraLarge && neighbor.frame.minY > room.frame.minY
        })
        XCTAssertEqual(neighbor.frame.minX, room.frame.minX, accuracy: 0.1)
        XCTAssertGreaterThan(room.frame.width, initial.width)
        XCTAssertTrue(room.face.bounds.contains(room.face.subtitleFrame))
        let body = try XCTUnwrap(room.accessibilityElements?.first as? UIAccessibilityElement)
        XCTAssertEqual(body.accessibilityValue, reading)
        XCTAssertTrue(body.accessibilityTraits.contains(.button))
        XCTAssertTrue(body.accessibilityActivate())
        XCTAssertTrue(HostedPage.until { host.modal?.viewControllers.count == 2 && host.modal?.transitionCoordinator == nil })
        XCTAssertTrue(caller.calls.isEmpty)
    }

    func testUnavailableRoomStillOpensItsReadOnlyContactDetail() throws {
        let caller = HostedCaller()
        let host = try host(caller: caller)
        let window = HostedPage.show(host, size: HostedPage.inScene(HostedPage.phoneSize))
        defer { window.isHidden = true }
        window.traitOverrides.preferredContentSizeCategory = .large
        let root = try XCTUnwrap(host.stacks[host.navigation.snapshot.selection]?.viewControllers.first as? UKServerUIPage)
        let chip = try XCTUnwrap(root.nodes["hc-chip-4"]?.view as? UKStatusChipView)
        chip.sendActions(for: .touchUpInside)
        XCTAssertTrue(HostedPage.until { host.modal?.presentingViewController != nil && host.modal?.transitionCoordinator == nil })
        let overview = try XCTUnwrap(host.modal?.topViewController as? UKServerUIPage)
        let room = try XCTUnwrap(overview.nodes["hc-contacts-demo-room-1-tile"]?.view as? UKGlassTileView)
        let nextRoom = try XCTUnwrap(overview.nodes["hc-contacts-demo-room-2-tile"]?.view as? UKGlassTileView)
        HostedPage.layoutTracked()
        let originalTrack = room.frame
        XCTAssertGreaterThan(originalTrack.width, 0)
        XCTAssertGreaterThan(nextRoom.frame.minX, originalTrack.minX)
        XCTAssertEqual(nextRoom.frame.minY, originalTrack.minY, accuracy: 0.1)

        host.pageContext.store.apply([
            EntityState(entityId: "binary_sensor.demo_entity_78", state: "on"),
            EntityState(entityId: "binary_sensor.demo_entity_289", state: "unavailable")
        ])
        XCTAssertTrue(HostedPage.until { nextRoom.accessibilityValue == "1 Window Open, 1 sensor unavailable" })
        XCTAssertTrue(overview.nodes["hc-contacts-demo-room-2-tile"]?.view === nextRoom)
        XCTAssertNil(nextRoom.model.subtitle)

        host.pageContext.store.apply([EntityState(entityId: "binary_sensor.demo_entity_77", state: "unavailable")])
        XCTAssertTrue(HostedPage.until { room.accessibilityValue == "Unavailable" })
        HostedPage.layoutTracked()
        XCTAssertTrue(overview.nodes["hc-contacts-demo-room-1-tile"]?.view === room)
        XCTAssertTrue(room.model.isUnavailable)
        XCTAssertEqual(room.model.subtitle, "Unavailable")
        XCTAssertEqual(room.frame.width, originalTrack.width, accuracy: 0.1)
        XCTAssertEqual(nextRoom.frame.minY, room.frame.minY, accuracy: 0.1)

        window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        XCTAssertTrue(HostedPage.until {
            HostedPage.layoutTracked()
            return room.traitCollection.preferredContentSizeCategory == .accessibilityExtraExtraExtraLarge
                && nextRoom.frame.minY > room.frame.minY
        })
        XCTAssertEqual(nextRoom.frame.minX, room.frame.minX, accuracy: 0.1)
        XCTAssertGreaterThan(room.frame.width, originalTrack.width)
        XCTAssertTrue(room.isEnabled)
        let body = try XCTUnwrap(room.accessibilityElements?.first as? UIAccessibilityElement)
        XCTAssertEqual(body.accessibilityValue, "Unavailable")
        XCTAssertTrue(body.accessibilityTraits.contains(.button))
        XCTAssertFalse(body.accessibilityTraits.contains(.notEnabled))
        XCTAssertTrue(body.accessibilityActivate())
        XCTAssertTrue(HostedPage.until { host.modal?.viewControllers.count == 2 && host.modal?.transitionCoordinator == nil })
        let detail = try XCTUnwrap(host.modal?.topViewController as? UKServerUIPage)
        let sensor = try XCTUnwrap(detail.nodes["hc-contacts-demo-room-1-item-0"]?.view as? UKGlassTileView)
        XCTAssertEqual(sensor.accessibilityValue, "Unavailable")
        XCTAssertTrue(sensor.accessibilityTraits.contains(.staticText))
        XCTAssertFalse(sensor.accessibilityActivate())
        XCTAssertTrue(caller.calls.isEmpty)
    }

    func testUnavailableRoomLightPowerRemainsDisabledApartFromNavigation() throws {
        let caller = HostedCaller()
        let host = try host(caller: caller)
        let window = HostedPage.show(host, size: HostedPage.inScene(HostedPage.phoneSize))
        defer { window.isHidden = true }
        let root = try XCTUnwrap(host.stacks[host.navigation.snapshot.selection]?.viewControllers.first as? UKServerUIPage)
        let chip = try XCTUnwrap(root.nodes["hc-chip-0"]?.view as? UKStatusChipView)
        chip.sendActions(for: .touchUpInside)
        XCTAssertTrue(HostedPage.until { host.modal?.presentingViewController != nil && host.modal?.transitionCoordinator == nil })
        let overview = try XCTUnwrap(host.modal?.topViewController as? UKServerUIPage)
        let room = try XCTUnwrap(overview.nodes["hc-lights-demo-room-1-tile"]?.view as? UKGlassTileView)
        let disc = try XCTUnwrap(room.accessibilityElements?.compactMap { $0 as? UKTileActionDisc }.first)
        XCTAssertTrue(disc.isEnabled)

        host.pageContext.store.apply((307...311).map { EntityState(entityId: "light.demo_entity_\($0)", state: "unavailable") })
        XCTAssertTrue(HostedPage.until { room.model.isUnavailable && !disc.isEnabled })
        XCTAssertTrue(room.isEnabled)
        XCTAssertTrue(disc.accessibilityTraits.contains(.notEnabled))
        XCTAssertFalse(disc.accessibilityActivate())
        XCTAssertTrue(host.modal?.topViewController === overview)
        XCTAssertTrue(caller.calls.isEmpty)
    }

    func testAuthoredSectionAndTileGridMatchRoomSectionGeometry() throws {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let bytes = try Data(contentsOf: apple.appendingPathComponent("Tests/HassCoreTests/ContractCorpus/reject/pending-overview-tile-face.json"))
        let fixture = try JSONDecoder().decode(JSONValue.self, from: bytes)
        guard case let .object(original) = fixture["document"]?["pages"]?.array?.first?["components"]?.array?.first else {
            return XCTFail("Expected a tile fixture")
        }
        let manifest = try XCTUnwrap(fixture["capabilities"]?.array?.compactMap(\.string))
        let caps = Set(manifest + ["sh.room-section@1", "sh.section@1", "sh.grid@1", "sh.grid-dynamic-type@1"])
        let ready = try ServerUIRendererFixture.changing(fixture, path: "/capabilities", to: .array(caps.sorted().map(JSONValue.string)))
        for columns in [2, 4] {
            func tiles(_ prefix: String) -> JSONValue {
                .array((0..<5).map { index in .object(original.merging(["id": .string("\(prefix)-\(index)")]) { _, new in new }) })
            }
            let legacy: JSONValue = .object([
                "id": "legacy", "type": "room-section", "title": "Room devices", "layout": .object(["span": .number(1)]),
                "props": .object(["arrangement": .string(columns == 2 ? "two-column-fill" : "grid"), "leadJoinsAtRegularWidth": false]),
                "children": tiles("legacy-tile")
            ])
            let spacing: JSONValue = .object(["type": "token", "name": "m"])
            let grid: JSONValue = .object([
                "id": "authored-grid", "type": "tile-grid", "title": "Tiles", "layout": .object(["span": .number(1)]),
                "props": .object(["minimum": "tile-dynamic-type@1", "maxColumns": .number(Double(columns)), "spacing": spacing,
                                  "equalRowHeights": true, "shortRow": "share", "fold": "page"]),
                "children": tiles("authored-tile")
            ])
            let section: JSONValue = .object([
                "id": "authored", "type": "section", "title": "Room devices", "layout": .object(["span": .number(1)]),
                "props": .object(["header": "Room devices", "footer": "", "style": "plain", "density": "thin",
                                  "hasGlyphs": false, "spacing": spacing]),
                "children": .array([grid])
            ])
            let edited = try ServerUIRendererFixture.changing(ready, path: "/document/pages/0/components", to: .array([legacy, section]))
            let recipe = try ServerUIRendererFixture.publication(edited)
            for width: CGFloat in [390, 466, 951, 1024] {
                let host = try host(recipe: recipe)
                let window = HostedPage.show(host, size: CGSize(width: width, height: 1900))
                defer { window.isHidden = true }
                XCTAssertEqual(window.bounds.width, width)
                let root = try XCTUnwrap(host.stacks[host.navigation.snapshot.selection]?.viewControllers.first as? UKServerUIPage)
                let before = try XCTUnwrap(root.nodes["legacy"]?.view)
                let after = try XCTUnwrap(root.nodes["authored"]?.view)
                let retained = try XCTUnwrap(root.nodes["authored-tile-0"]?.view)
                for text: UIContentSizeCategory in [.large, .accessibilityExtraExtraExtraLarge] {
                    root.traitOverrides.preferredContentSizeCategory = text
                    HostedPage.wait(0.06)
                    HostedPage.layoutTracked()
                    func header(_ view: UIView) throws -> UILabel {
                        try XCTUnwrap(HostedPage.descendants(of: view).compactMap { $0 as? UILabel }.first {
                            $0.text == "Room devices" && $0.accessibilityTraits.contains(.header)
                        })
                    }
                    let a = try header(before), b = try header(after)
                    XCTAssertEqual(a.convert(a.bounds, to: before), b.convert(b.bounds, to: after))
                    XCTAssertEqual(before.bounds.height, after.bounds.height, accuracy: 1)
                    for index in 0..<5 {
                        let a = try XCTUnwrap(root.nodes["legacy-tile-\(index)"]?.view)
                        let b = try XCTUnwrap(root.nodes["authored-tile-\(index)"]?.view)
                        let frame = b.convert(b.bounds, to: after)
                        XCTAssertEqual(a.convert(a.bounds, to: before), frame)
                        XCTAssertGreaterThanOrEqual(frame.width, 44)
                        XCTAssertGreaterThanOrEqual(frame.height, 44)
                    }
                    XCTAssertTrue(root.nodes["authored-tile-0"]?.view === retained)
                }
            }
        }
    }

    func testGenericOverviewKeepsPowerAndNavigationIndependentAtFamilyWidths() async throws {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let bytes = try Data(contentsOf: apple.appendingPathComponent("Tests/HassCoreTests/ContractCorpus/reject/pending-overview-tile-face.json"))
        let recipe = try ServerUICompositionPublication.decode(bytes)
        for width: CGFloat in [390, 466, 951, 1024] {
            let caller = HostedCaller()
            let host = try host(caller: caller, recipe: recipe)
            let window = HostedPage.show(host, size: CGSize(width: width, height: 900))
            defer { window.isHidden = true }
            XCTAssertEqual(window.bounds.width, width)
            let stack = try XCTUnwrap(host.stacks[host.navigation.snapshot.selection])
            let root = try XCTUnwrap(stack.viewControllers.first as? UKServerUIPage)
            root.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            let face = try XCTUnwrap(root.nodes["overview"]?.view as? UKGlassTileView)
            let drewOverview = await HostedPage.settle { face.model.subtitle == "2 glowing" }
            XCTAssertTrue(drewOverview)
            HostedPage.layoutTracked()
            let body = try XCTUnwrap(face.accessibilityElements?.first as? UIAccessibilityElement)
            let power = try XCTUnwrap(face.accessibilityElements?.compactMap { $0 as? UKTileActionDisc }.first)
            XCTAssertTrue(body.accessibilityTraits.contains(.button))
            XCTAssertTrue(power.isAccessibilityElement)
            XCTAssertEqual(power.accessibilityLabel, "Turn Off Demo Room lights")
            XCTAssertGreaterThanOrEqual(power.bounds.width, 44)
            XCTAssertGreaterThanOrEqual(power.bounds.height, 44)
            let center = power.convert(CGPoint(x: power.bounds.midX, y: power.bounds.midY), to: face)
            XCTAssertTrue(face.hitTest(center, with: nil) === power)
            power.sendActions(for: .touchUpInside)
            let poweredOff = await HostedPage.settle { caller.calls == ["light.turn_off"] && face.model.subtitle == "Off" }
            XCTAssertTrue(poweredOff, "A readable aggregate keeps its own Off text.")
            XCTAssertEqual(caller.data.first?["entity_id"] as? String, "light.demo_group")
            XCTAssertEqual(Set(try XCTUnwrap(caller.data.first).keys), ["entity_id"])
            XCTAssertEqual(stack.viewControllers.count, 1)

            host.pageContext.store.apply([EntityState(entityId: "light.demo_first", state: "off"),
                                         EntityState(entityId: "light.demo_second", state: "off"),
                                         EntityState(entityId: "light.demo_group", state: "unavailable")])
            let unavailable = await HostedPage.settle { !power.isEnabled && face.model.subtitle == "Dark" }
            XCTAssertTrue(unavailable, "Without an aggregate reading the authored off fallback applies.")
            XCTAssertTrue(power.accessibilityTraits.contains(.notEnabled))
            power.sendActions(for: .touchUpInside)
            XCTAssertTrue(face.isEnabled)
            XCTAssertTrue(body.accessibilityActivate())
            let navigated = await HostedPage.settle { stack.viewControllers.count == 2 && stack.transitionCoordinator == nil }
            XCTAssertTrue(navigated)
            XCTAssertEqual(host.navigation.snapshot.stacks[host.navigation.snapshot.selection]?.last, "page-detail")
            XCTAssertTrue(root.nodes["overview"]?.view === face)
            XCTAssertEqual(caller.calls.count, 1)
        }
    }

    func testGenericLightTilesKeepAccessibleBrightnessAndRelayPowerAtFamilyWidths() throws {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let bytes = try Data(contentsOf: apple.appendingPathComponent("Tests/HassCoreTests/ContractCorpus/reject/pending-light-tile-face.json"))
        let recipe = try ServerUICompositionPublication.decode(bytes)
        for width: CGFloat in [390, 466, 951, 1024] {
            let caller = HostedCaller()
            let host = try host(caller: caller, recipe: recipe)
            let window = HostedPage.show(host, size: CGSize(width: width, height: 900))
            defer { window.isHidden = true }
            XCTAssertEqual(window.bounds.width, width)
            let root = try XCTUnwrap(host.stacks[host.navigation.snapshot.selection]?.viewControllers.first as? UKServerUIPage)
            root.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            let dimmer = try XCTUnwrap(root.nodes["lamp"]?.view as? UKServerUIHomeLightView)
            let relay = try XCTUnwrap(root.nodes["relay"]?.view as? UKServerUIHomeLightView)
            let dimmerID = "light.demo_lamp", relayID = "switch.demo_relay"
            host.pageContext.store.apply([
                EntityState(entityId: dimmerID, state: "on", attributes: ["brightness": .number(102)]),
                EntityState(entityId: relayID, state: "off")
            ])
            let brightness = try XCTUnwrap(HostedPage.descendants(of: dimmer).compactMap { $0 as? UKBrightnessTileView }.first)
            let dimmerFace = try XCTUnwrap(HostedPage.descendants(of: brightness).compactMap { $0 as? UKGlassTileView }.first)
            let relayFace = try XCTUnwrap(HostedPage.descendants(of: relay).compactMap { $0 as? UKGlassTileView }.first)
            XCTAssertTrue(HostedPage.until { !brightness.isHidden && relayFace.model.subtitle == "Off" })
            HostedPage.layoutTracked()
            let body = try XCTUnwrap(dimmerFace.accessibilityElements?.first as? NSObject)
            let power = try XCTUnwrap(relayFace.accessibilityElements?.first as? UIAccessibilityElement)
            XCTAssertTrue(body.accessibilityTraits.contains(.adjustable))
            XCTAssertEqual(body.accessibilityValue, "40 percent")
            XCTAssertTrue(power.accessibilityTraits.contains(.button))
            let hitFrame = power.accessibilityFrameInContainerSpace
            XCTAssertGreaterThanOrEqual(hitFrame.width, 44)
            XCTAssertGreaterThanOrEqual(hitFrame.height, 44)
            XCTAssertTrue(relayFace.bounds.contains(hitFrame))

            body.accessibilityIncrement()
            XCTAssertTrue(HostedPage.until { caller.calls == ["light.turn_on"] })
            let levelCall = try XCTUnwrap(caller.data.first)
            XCTAssertEqual(levelCall["entity_id"] as? String, dimmerID)
            XCTAssertEqual(levelCall["brightness_pct"] as? Int, 50)
            XCTAssertTrue(power.accessibilityActivate())
            XCTAssertTrue(HostedPage.until { caller.calls == ["light.turn_on", "switch.turn_on"] })
            let powerCall = try XCTUnwrap(caller.data.dropFirst().first)
            XCTAssertEqual(powerCall["entity_id"] as? String, relayID)
            XCTAssertEqual(Set(powerCall.keys), ["entity_id"])

            host.pageContext.store.apply([EntityState(entityId: relayID, state: "unavailable")])
            XCTAssertTrue(HostedPage.until { relayFace.model.subtitle == "No answer" && !relayFace.isEnabled })
            XCTAssertFalse(relayFace.accessibilityActivate())
            XCTAssertEqual(caller.calls.count, 2)
            XCTAssertTrue(root.nodes["lamp"]?.view === dimmer)
            XCTAssertTrue(root.nodes["relay"]?.view === relay)
        }
    }

    func testClimateRoomLinksAndPredictionPresentationsMeasureAndKeepIdentityAtAllWidths() throws {
        let host = try host()
        func controls(_ values: [ServerUICompositionDocument.Component]) -> [ServerUIClimateControl] {
            values.flatMap { component in
                let own: [ServerUIClimateControl]
                if case .climate(let value) = component { own = [value] } else { own = [] }
                return own + controls(component.childComponents)
            }
        }
        let all = controls(host.publication.document.pages.flatMap(\.surface.components)
                           + host.publication.document.modals.flatMap(\.surface.components))
        for width: CGFloat in [390, 744, 1024] {
            for definition in all.filter({ [.roomTile, .link].contains($0.props.kind) || $0.props.presentation != nil }) {
                let adapter = try XCTUnwrap(host.bindings.climates[definition.props.sourceId])
                let view = UKServerUIClimateControl()
                let page = UIViewController()
                page.view.addSubview(view)
                let window = HostedPage.show(page, size: HostedPage.inScene(CGSize(width: width, height: 900)))
                defer { window.isHidden = true }
                window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
                view.configure(definition, adapter: adapter, context: host.pageContext)
                let height = view.gridHeight(forWidth: width - 48)
                XCTAssertGreaterThan(height, 0)
                XCTAssertTrue(height.isFinite)
                view.frame = CGRect(x: 24, y: 24, width: width - 48, height: height)
                HostedPage.layoutTracked()
                let children = view.subviews
                view.configure(definition, adapter: adapter, context: host.pageContext)
                XCTAssertEqual(view.subviews, children)
                let accessible = try XCTUnwrap(FeatureHost.view(definition.node.id, in: view))
                if definition.props.presentation == .metric {
                    XCTAssertTrue(accessible.isAccessibilityElement)
                    XCTAssertEqual(accessible.accessibilityLabel, definition.node.title)
                    XCTAssertNotNil(accessible.accessibilityValue)
                }
            }
        }
    }
}

@MainActor
private final class GuestHeldCaller: HassServiceCalling {
    var continuation: CheckedContinuation<Void, Never>?
    func callService(_ domain: String, _ service: String, data: [String: any Sendable]) async throws {
        await withCheckedContinuation { continuation = $0 }
    }
    func finish() { continuation?.resume(); continuation = nil }
}
