@testable import HassCore
import UIKit
import XCTest
@testable import HassUI

// MARK: - Status face containment

@MainActor
final class ServerUIVacuumStatusMeasurementTests: XCTestCase {
    /// Measure before layout, as the parent grid does. Install only the read-only content, without a domain source.
    func testColdStatusHostEnclosesEveryVisibleFaceAtTheProposedWidth() throws {
        let kinds: [VacuumStatusTile.Kind] = [.status, .battery, .dock]
        let tiles = kinds.map {
            VacuumStatusTile(kind: $0, caption: $0.rawValue, value: "Sample", symbol: "circle",
                             symbolIsMDI: false, tint: .primary)
        }
        // Each configured atom has one face. The grouped case makes a stale width observable when the rows reflow.
        for models in tiles.map({ [$0] }) + [tiles] {
            let host = UKServerUIVacuumView()
            let column = try XCTUnwrap(host.subviews.compactMap { $0 as? UIStackView }.first)
            let status = UKVacuumStatusTiles(tiles: models, environment: .init())
            column.addArrangedSubview(status)
            let grid = try XCTUnwrap(HostedPage.descendants(of: status).compactMap { $0 as? UKDynamicGridView }.first)
            let track = grid.configuration.minCellWidth
            for width in [track, 3 * track + 2 * grid.configuration.spacing] {
                let height = host.gridHeight(forWidth: width)
                XCTAssertEqual(height, ceil(grid.gridHeight(forWidth: width)), "first measure at \(width)")
                host.frame.size = CGSize(width: width, height: height)
                host.layoutIfNeeded()

                let faces = grid.items.map(\.view).filter { !$0.isHidden }
                XCTAssertEqual(faces.count, models.count)
                for face in faces {
                    let rect = face.convert(face.bounds, to: host)
                    XCTAssertGreaterThan(rect.width, 0)
                    XCTAssertGreaterThan(rect.height, 1)
                    XCTAssertTrue(host.bounds.insetBy(dx: -0.5, dy: -0.5).contains(rect),
                                  "\(models.map(\.kind)) at \(width): \(rect) outside \(host.bounds)")
                }
            }
            status.isHidden = true
            XCTAssertEqual(host.gridHeight(forWidth: track), 0)
        }
    }
}

// MARK: - Passive Info section composition

@MainActor
final class ServerUIVacuumInfoSectionTests: XCTestCase {
    func testPlainAndGroupedInfoKeepTheirMeasuredRowsAndSeparatorAcrossUpdates() async throws {
        typealias D = ServerUICompositionDocument
        let ids = ["sensor.fixture_first", "sensor.fixture_second"]
        for style in [D.Section.Style.plain, .moduleList] {
            let store = EntityStore(), bag = UKObservationBag()
            defer { bag.removeAll() }
            store.apply(ids.map { EntityState(entityId: $0, state: "601") })
            let members = try ids.map { id in
                let atom = UKServerUIVacuumView()
                let row = UKServerUIVacuumView.consumableRow(.init(title: "Part", entityId: id, icon: "mdi:brush", valueKind: .duration),
                                                             title: "Shared reading", store: store, observing: bag)
                let column = try XCTUnwrap(atom.subviews.compactMap { $0 as? UIStackView }.first)
                column.addArrangedSubview(row)
                return (atom: atom, row: row, label: try XCTUnwrap(row.accessory as? UILabel))
            }
            let section = UKServerUISection()
            let definition = D.Section(node: .init(id: "info", title: "Info", span: 1), header: "", footer: "",
                                       style: style, density: .thin, hasGlyphs: true, spacing: .token(.s), children: [])
            let atoms = members.map { $0.atom }
            section.apply(definition, children: atoms, surface: .sheet)

            func rows() throws -> [UIView] {
                let children = HostedPage.descendants(of: section)
                let lists = children.compactMap { $0 as? UKModuleListView }
                if style == .moduleList {
                    XCTAssertEqual(lists.count, 1)
                    return try XCTUnwrap(lists.first).rows
                }
                XCTAssertTrue(lists.isEmpty)
                return try XCTUnwrap(children.compactMap { $0 as? UKColumnView }.first { $0.views == atoms }).views
            }
            func separators() -> [UKHairline] { HostedPage.descendants(of: section).compactMap { $0 as? UKHairline } }
            let initial = try rows(), lines = separators()
            XCTAssertEqual(initial.count, 2)
            XCTAssertEqual(lines.count, style == .moduleList ? 1 : 0)
            for (host, atom) in zip(initial, atoms) {
                if style == .plain {
                    XCTAssertTrue(host === atom)
                } else {
                    let wrapper = try XCTUnwrap(host as? UKMeasuredView<UKServerUIVacuumView>)
                    XCTAssertTrue(wrapper.content === atom)
                    for width: CGFloat in [220, 358] {
                        wrapper.prepare(forWidth: width)
                        let height = wrapper.systemLayoutSizeFitting(CGSize(width: width, height: 0),
                            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
                        XCTAssertGreaterThan(height, 1)
                        XCTAssertEqual(height, ceil(atom.gridHeight(forWidth: width)), accuracy: 0.5)
                    }
                }
                XCTAssertFalse(HostedPage.descendants(of: atom).contains { $0 is UKHairline })
            }
            if let line = lines.first { XCTAssertTrue(line.above === initial.first) }

            store.apply([.init(entityId: ids[0], state: "600")])
            let warned = await HostedPage.settle { members[0].row.rowContent.symbol == "timer" }
            XCTAssertTrue(warned)
            XCTAssertEqual(members[0].label.text, "10h left")
            XCTAssertEqual(members[1].row.rowContent.symbol, "paintbrush")
            store.apply([.init(entityId: ids[1], state: "unavailable")])
            let unreadable = await HostedPage.settle { members[1].label.text == "Unknown" }
            XCTAssertTrue(unreadable)
            section.apply(definition, children: atoms, surface: .sheet)
            XCTAssertEqual(try rows(), initial)
            XCTAssertEqual(separators(), lines)
            XCTAssertEqual(members[0].row.accessibilityValue, "10h left")
            for member in members {
                XCTAssertEqual(HostedPage.descendants(of: member.atom).compactMap { $0 as? UKRowView }, [member.row])
                XCTAssertTrue(member.row.accessory === member.label)
                XCTAssertTrue(member.row.isAccessibilityElement)
                XCTAssertEqual(member.row.accessibilityTraits, .staticText)
                XCTAssertEqual(member.row.accessibilityValue, member.label.text)
                XCTAssertFalse(member.row.isTextAccessible)
                XCTAssertFalse(member.label.isAccessibilityElement)
                XCTAssertNil(member.row.tapTarget)
            }
        }
    }
}

// MARK: - Synthetic configured source

@MainActor
final class ConfiguredVacuumCaller: HassServiceCalling {
    var calls: [String] = []
    var targets: [String?] = []
    var hold = false
    private var continuation: CheckedContinuation<Void, Error>?
    private var started: CheckedContinuation<Void, Never>?
    struct Failure: Error {}

    func callService(_ domain: String, _ service: String, data: [String: any Sendable]) async throws {
        calls.append("\(domain).\(service)")
        targets.append(data["entity_id"] as? String)
        if hold {
            try await withCheckedThrowingContinuation {
                continuation = $0
                started?.resume()
                started = nil
            }
        }
    }

    func waitForStart() async {
        if continuation != nil { return }
        await withCheckedContinuation { started = $0 }
    }

    func complete(failing: Bool = false) {
        let current = continuation
        continuation = nil
        if failing { current?.resume(throwing: Failure()) } else { current?.resume() }
    }
}

@MainActor
enum ConfiguredVacuumFixture {
    static func descriptor(coordinatorSessionEntityId: String? = nil) throws -> ServerUIVacuumDescriptor {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var json = try JSONDecoder().decode(JSONValue.self,
            from: Data(contentsOf: apple.appendingPathComponent("Tests/HassCoreTests/ServerUIVacuumDescriptorFixture.json")))
        if let coordinatorSessionEntityId {
            json = try ServerUIRendererFixture.changing(json, path: "/coordinatorSessionEntityId", to: .string(coordinatorSessionEntityId))
        }
        return try JSONDecoder().decode(ServerUIVacuumDescriptor.self, from: JSONEncoder().encode(json))
    }

    static func json(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    /// - Parameters:
    ///   - orientation: The source's `orientation` (`sh.surface-orientation@1`), when authored.
    ///   - extra: Capability ids the content needs beyond the kind's own (the map's `controls` adds its own).
    static func publication(_ primitive: String, autoClean: Bool = false, revision: Double = 1, orientation: String? = nil, rotation: Double? = nil,
                            extra needs: [String] = [], overlayPill: Bool = false, sourceId: String = "source-robot",
                            componentId: String = "robot-control", coordinatorSessionEntityId: String? = nil) throws -> ServerUICompositionPublication {
        var root = try ServerUIRendererFixture.json()
        var descriptor = try JSONDecoder().decode(JSONValue.self,
            from: JSONEncoder().encode(descriptor(coordinatorSessionEntityId: coordinatorSessionEntityId)))
        if let rotation { descriptor = try ServerUIRendererFixture.changing(descriptor, path: "/mapRotationDegrees", to: .number(rotation)) }
        if let orientation { descriptor = try ServerUIRendererFixture.changing(descriptor, path: "/orientation", to: json(orientation)) }
        if autoClean {
            descriptor = try ServerUIRendererFixture.changing(descriptor, path: "/autoCleanControl",
                to: .object(["title": "Demo Auto-Clean", "entityId": "switch.demo_pause", "kind": "pause"]))
        }
        var sources = try XCTUnwrap(root["document"]?["dataSources"]?.array)
        sources.append(.object(["id": .string(sourceId), "kind": .string("model"),
            "model": .string("vacuum@1"), "inputs": descriptor]))
        root = try ServerUIRendererFixture.changing(root, path: "/document/dataSources", to: .array(sources))
        var nodes = try XCTUnwrap(root["document"]?["pages"]?.array?[0]["components"]?.array)
        nodes.append(.object(["id": .string(componentId), "title": .string("Demo Control"),
            "type": .string("vacuum-control"), "layout": .object(["span": .number(1)]),
            "props": .object(["sourceId": .string(sourceId), "primitive": try json(primitive)])]))
        if overlayPill {
            // The control becomes the base of an overlay with a status pill at the centre (`sh.overlay@1`).
            let base = try XCTUnwrap(nodes.popLast())
            let pill = try json(#"{"id":"centre-pill","title":"Pill","type":"status-pill","layout":{"span":1},"icon":{"type":"sf-symbol","name":"bolt.fill","rendering":"canonical","unavailable":"fallback"},"props":{"value":{"type":"literal","value":"87%"},"detail":{"type":"literal","value":""},"tone":"ok","unavailableText":"Unavailable"}}"#)
            nodes.append(.object(["id": .string("over-map"), "title": .string("Over Map"), "type": .string("overlay"),
                "layout": .object(["span": .number(1)]),
                "props": try json(#"{"anchors":[{"childId":"centre-pill","anchor":"center","inset":{"type":"token","name":"zero"}}]}"#),
                "children": .array([base, pill])]))
        }
        root = try ServerUIRendererFixture.changing(root, path: "/document/pages/0/components", to: .array(nodes))
        let kind = try json(primitive)["kind"]?.string
        let extra = kind == "auto-clean" ? ["sh.vacuum-auto-clean@1"] : kind == "map" ? ["sh.vacuum-map@1"]
            : kind == "area-editor" ? ["sh.vacuum-map@1", "sh.vacuum-area@1"]
            : kind == "outcomes" || kind == "report" ? ["sh.vacuum-outcomes@1"] : ["sh.vacuum-controls@1"]
        var capabilities = ServerUICompositionPublication.firstSliceCapabilities + ["sh.vacuum@1"] + extra + needs
        if primitive.contains("\"controls\"") { capabilities.append("sh.surface-controls@1") }
        if primitive.contains("source-command") { capabilities.append("sh.vacuum-controls@1") }
        if orientation != nil { capabilities.append("sh.surface-orientation@1") }
        if overlayPill { capabilities += ["sh.overlay@1", "sh.status-pill@1"] }
        capabilities = Array(Set(capabilities))
        root = try ServerUIRendererFixture.changing(root, path: "/capabilities", to: .array(capabilities.sorted().map(JSONValue.string)))
        root = try ServerUIRendererFixture.changing(root, path: "/revision", to: .number(revision))
        return try ServerUIRendererFixture.publication(root)
    }

    static func reportFixtures() -> [VacuumOutcomeFixtures.SourceFixture] {
        [
            VacuumOutcomeFixtures.source("D420", coordinatorSessionEntityId: "sensor.fixture_d420",
                sender: "S040/1.5", destination: "P121", reportId: "fixture-report-d420"),
            VacuumOutcomeFixtures.source("D421", coordinatorSessionEntityId: "sensor.fixture_d421",
                sender: "S041/1.5", destination: "P123", reportId: "fixture-report-d421"),
        ]
    }

    static func reportEntryId(_ fixture: VacuumOutcomeFixtures.SourceFixture) -> String {
        "\(fixture.backDestination.lowercased())-report-entry"
    }

    static func reportComponentId(_ fixture: VacuumOutcomeFixtures.SourceFixture, in modalID: String) -> String {
        "\(modalID.lowercased())-\(fixture.sourceId.lowercased())-report"
    }

    static func reportOutcomeId(_ fixture: VacuumOutcomeFixtures.SourceFixture) -> String {
        "\(fixture.sourceId.lowercased())-outcomes"
    }

    /// A complete typed publication: authored entries present S040/S041, each modal owns two same-label rows, and every row pushes
    /// to the report page whose source matches its primitive.
    static func reportPublication(_ fixtures: [VacuumOutcomeFixtures.SourceFixture]) throws -> ServerUICompositionPublication {
        enum FixtureError: Error { case invalidOwners }
        guard fixtures.count == 2,
              Set(fixtures.map(\.backDestination)).count == fixtures.count,
              Set(fixtures.map(\.destination)).count == fixtures.count else { throw FixtureError.invalidOwners }

        var root = try ServerUIRendererFixture.json()
        var pages = try XCTUnwrap(root["document"]?["pages"]?.array)
        let entryIndex = try XCTUnwrap(pages.firstIndex { $0["id"]?.string == "page-orbit" })
        var entryPage = pages[entryIndex]
        let shelf = try XCTUnwrap(pages.first { $0["id"]?.string == "page-lattice" })
        let entryTemplate = try XCTUnwrap(shelf["components"]?.array?.first { $0["id"]?.string == "node-shelf-detail" })
        let outcomeTemplate = try XCTUnwrap(pages.first { $0["id"]?.string == "page-echo" })
        let modalTemplate = try XCTUnwrap(root["document"]?["modals"]?.array?.first { $0["id"]?.string == "modal-swatch" })
        var sources = try XCTUnwrap(root["document"]?["dataSources"]?.array)

        func destination(_ fixture: VacuumOutcomeFixtures.SourceFixture) -> JSONValue {
            .object([
                "type": .string("push"),
                "pageId": .string(fixture.destination),
                "arguments": .object([:]),
                "origin": .string("sender"),
                "duplicate": .string("reuse-nearest"),
            ])
        }
        func report(_ fixture: VacuumOutcomeFixtures.SourceFixture, modalID: String) -> JSONValue {
            .object([
                "id": .string(reportComponentId(fixture, in: modalID)),
                "title": .string("Cleaning Report"),
                "type": .string("vacuum-control"),
                "layout": .object(["span": .number(1)]),
                "props": .object([
                    "sourceId": .string(fixture.sourceId),
                    "primitive": .object(["kind": .string("report"), "destination": destination(fixture)]),
                ]),
            ])
        }

        var entries: [JSONValue] = []
        var modals = [modalTemplate]
        var outcomes: [JSONValue] = []
        for (index, fixture) in fixtures.enumerated() {
            let neighboring = fixtures[(index + 1) % fixtures.count]
            let descriptor = try JSONDecoder().decode(
                JSONValue.self,
                from: JSONEncoder().encode(self.descriptor(coordinatorSessionEntityId: fixture.coordinatorSessionEntityId)))
            sources.append(.object([
                "id": .string(fixture.sourceId),
                "kind": .string("model"),
                "model": .string("vacuum@1"),
                "inputs": descriptor,
            ]))

            var entry = entryTemplate
            entry = try ServerUIRendererFixture.changing(entry, path: "/id", to: .string(reportEntryId(fixture)))
            entry = try ServerUIRendererFixture.changing(entry, path: "/title", to: .string("Open \(fixture.backDestination) report"))
            entry = try ServerUIRendererFixture.changing(entry, path: "/action", to: .object([
                "type": .string("present"),
                "modalId": .string(fixture.backDestination),
                "arguments": .object([:]),
                "ifPresented": .string("reject"),
            ]))
            entries.append(entry)

            var modal = modalTemplate
            modal = try ServerUIRendererFixture.changing(modal, path: "/id", to: .string(fixture.backDestination))
            modal = try ServerUIRendererFixture.changing(modal, path: "/title", to: .string(fixture.backDestination))
            modal = try ServerUIRendererFixture.changing(modal, path: "/components",
                to: .array([report(neighboring, modalID: fixture.backDestination), report(fixture, modalID: fixture.backDestination)]))
            modals.append(modal)

            var outcome = outcomeTemplate
            outcome = try ServerUIRendererFixture.changing(outcome, path: "/id", to: .string(fixture.destination))
            outcome = try ServerUIRendererFixture.changing(outcome, path: "/title", to: .string("Cleaning Report"))
            outcome = try ServerUIRendererFixture.changing(outcome, path: "/components", to: .array([
                .object([
                    "id": .string(reportOutcomeId(fixture)),
                    "title": .string("Room Outcomes"),
                    "type": .string("vacuum-control"),
                    "layout": .object(["span": .number(1)]),
                    "props": .object([
                        "sourceId": .string(fixture.sourceId),
                        "primitive": .object(["kind": .string("outcomes")]),
                    ]),
                ]),
            ]))
            outcomes.append(outcome)
        }

        let originalComponents = try XCTUnwrap(entryPage["components"]?.array)
        entryPage = try ServerUIRendererFixture.changing(entryPage, path: "/components", to: .array(entries + originalComponents))
        pages[entryIndex] = entryPage
        pages.append(contentsOf: outcomes)
        root = try ServerUIRendererFixture.changing(root, path: "/document/pages", to: .array(pages))
        root = try ServerUIRendererFixture.changing(root, path: "/document/modals", to: .array(modals))
        root = try ServerUIRendererFixture.changing(root, path: "/document/dataSources", to: .array(sources))
        let capabilities = Set(ServerUICompositionPublication.firstSliceCapabilities
            + ["sh.vacuum@1", "sh.vacuum-outcomes@1"])
        root = try ServerUIRendererFixture.changing(
            root, path: "/capabilities", to: .array(capabilities.sorted().map(JSONValue.string)))
        root = try ServerUIRendererFixture.changing(root, path: "/revision", to: .number(673))
        return try ServerUIRendererFixture.publication(root)
    }

    static func store(_ d: ServerUIVacuumDescriptor) -> EntityStore {
        let store = EntityStore()
        store.replaceAll([
            EntityState(entityId: d.entityId, state: "docked"),
            EntityState(entityId: d.batteryEntityId, state: "90"),
            EntityState(entityId: d.errorEntityId, state: "None"),
            EntityState(entityId: d.statusFlagEntityId, state: "ready"),
            EntityState(entityId: d.statusEntityId, state: "docked"),
            EntityState(entityId: d.passesEntityId, state: "1", attributes: ["options": .array([.string("1"), .string("2")])]),
            EntityState(entityId: d.zones[0].entityId, state: "off"),
            EntityState(entityId: "switch.demo_pause", state: "on"),
        ])
        return store
    }

    /// - Parameter leftOnly: The segment covers only the left 20 of the map's 50 columns, so a flip is visible in where a tap lands.
    static func loader(leftOnly: Bool = false) -> ValetudoMapLoader {
        let loader = ValetudoMapLoader { _ in throw URLError(.notConnectedToInternet) }
        let pixels = (0...50).flatMap { y in (0...(leftOnly ? 20 : 50)).flatMap { x in [Int32(x), Int32(y)] } }
        // A second, unconfigured segment on the right keeps the map's bounds the full width when the room covers only the left part.
        let right = (0...50).flatMap { y in (40...50).flatMap { x in [Int32(x), Int32(y)] } }
        let edge: [ValetudoMap.Layer] = leftOnly ? [.init(type: "segment", pixels: right, name: "Demo Extra", segmentId: "2")] : []
        loader.show(ValetudoMap(layers: [.init(type: "segment", pixels: pixels, name: "Demo Segment", segmentId: "1")] + edge,
            entities: [.init(type: "robot_position", points: [100, 100])], pixelSize: 5, size: (500, 500)), provenance: .live)
        return loader
    }

    static let services: Set<String> = ["vacuum.start", "vacuum.pause", "vacuum.return_to_base",
        "input_boolean.turn_on", "input_boolean.turn_off", "input_select.select_option", "script.demo_clean", "script.demo_area"]

    static func source(caller: ConfiguredVacuumCaller) throws -> UKServerUIVacuumSource {
        let d = try descriptor(), loader = loader()
        return UKServerUIVacuumSource(descriptor: d, context: UKContext(store: store(d), caller: caller),
            environment: .init(loader: { _ in loader }, services: services))
    }
}

// MARK: - Command, confirmation and draft regressions

/// Fixture-only hosted cases are compatible with the parent's iPhone, Duo and iPad test runs.
@MainActor
final class ServerUIConfiguredVacuumTests: XCTestCase {
    override func tearDown() async throws {
        HostedPage.hideTracked()
        HostedPage.resetGlobals()
        try await super.tearDown()
    }

    func testConsumableWarningAndRecoveryKeepOneReadOnlyRow() async throws {
        let store = EntityStore(), bag = UKObservationBag()
        defer { bag.removeAll() }
        func row(_ id: String, _ kind: VacuumConfig.Consumable.ValueKind) -> UKRowView {
            UKServerUIVacuumView.consumableRow(.init(title: "Part", entityId: id, icon: "mdi:brush", valueKind: kind),
                                               title: "Reading", store: store, observing: bag)
        }
        let durationID = "sensor.demo_synthetic_minutes", statusID = "sensor.demo_synthetic_condition"
        store.apply([.init(entityId: durationID, state: "601"), .init(entityId: statusID, state: "ok")])
        let duration = row(durationID, .duration), status = row(statusID, .status)
        let label = try XCTUnwrap(duration.accessory as? UILabel)
        XCTAssertTrue(duration.isAccessibilityElement)
        XCTAssertEqual(duration.accessibilityTraits, .staticText)
        XCTAssertEqual(duration.accessibilityLabel, "Reading")
        XCTAssertFalse(duration.isTextAccessible)
        XCTAssertFalse(label.isAccessibilityElement)
        XCTAssertNil(duration.tapTarget)
        XCTAssertEqual(duration.rowContent.symbol, "paintbrush")
        XCTAssertEqual(label.text, "10h left")

        // The warning threshold changes the glyph and ink even when the displayed text stays the same.
        for (raw, text, symbol, tone) in [("600", "10h left", "timer", VacuumTone.warning),
                                          ("unavailable", "Unknown", "questionmark.circle", .unavailable),
                                          ("601", "10h left", "paintbrush", .neutral)] {
            store.apply([.init(entityId: durationID, state: raw)])
            let updated = await HostedPage.settle { duration.rowContent.symbol == symbol && label.text == text }
            XCTAssertTrue(updated)
            XCTAssertTrue(duration.accessory === label)
            XCTAssertEqual(duration.accessibilityValue, text)
            let expected = UKVacuumInfoTab.tint(tone).resolvedColor(with: duration.traitCollection)
            let glyph = try XCTUnwrap(duration.rowContent.glyph)
            XCTAssertEqual(glyph.resolvedColor(with: duration.traitCollection), expected)
            XCTAssertEqual(label.textColor.resolvedColor(with: label.traitCollection), expected)
            XCTAssertEqual(status.accessibilityValue, "OK")
            XCTAssertEqual(status.rowContent.symbol, "paintbrush")
        }
        store.apply([.init(entityId: statusID, state: "fault")])
        let updated = await HostedPage.settle { status.accessibilityValue == "Fault" }
        XCTAssertTrue(updated)
        XCTAssertEqual((status.accessory as? UILabel)?.text, "Fault")
        XCTAssertEqual(status.rowContent.symbol, "exclamationmark.circle")
        XCTAssertEqual(status.accessibilityTraits, .staticText)
        XCTAssertEqual(duration.accessibilityValue, "10h left")

        for (unit, text, symbol) in [("min", "3.9h left", "timer"), ("h", "233h left", "paintbrush")] {
            store.apply([.init(entityId: durationID, state: "233", attributes: ["unit_of_measurement": .string(unit)])])
            let updated = await HostedPage.settle { duration.rowContent.symbol == symbol && label.text == text }
            XCTAssertTrue(updated)
            XCTAssertTrue(duration.accessory === label)
            XCTAssertEqual(duration.accessibilityValue, text)
            XCTAssertEqual(status.accessibilityValue, "Fault")
        }
    }

    /// The Auto-Clean switch is lowered at compile time to a bound toggle: the page draws a generic row with a switch, not the vacuum view.
    func testLoweredAutoCleanToggleMeasuresAndRetainsLiveBindingAcrossFamilyWidths() throws {
        for width: CGFloat in [355, 390, 768, 1024] {
            let store = ConfiguredVacuumFixture.store(try ConfiguredVacuumFixture.descriptor())
            let publication = try ConfiguredVacuumFixture.publication(#"{"kind":"auto-clean"}"#, autoClean: true)
            let host = try UKServerUIRenderer(publication: publication,
                context: UKContext(store: store, caller: ConfiguredVacuumCaller()), backdrop: ServerUIRendererFixture.backdrop(),
                vacuums: .init(loader: { _ in ConfiguredVacuumFixture.loader() }, services: ConfiguredVacuumFixture.services))
            let window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: width, height: 900)))
            defer { window.isHidden = true }
            let page = try ServerUIRendererFixture.root(host)
            page.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            HostedPage.layoutTracked()
            let view = try XCTUnwrap(page.nodes["robot-control"]?.view)
            XCTAssertFalse(view is UKServerUIVacuumView, "a lowered kind carries no vacuum view (width \(width))")
            let control = try XCTUnwrap(view as? UKServerUILocalControl, "width \(width)")
            let toggle = try XCTUnwrap(control.drawnControl as? UKModuleToggleRow, "the row with its glyph and subtitle is the module toggle row (width \(width))")
            XCTAssertEqual(toggle.row.rowContent.symbol, "clock.arrow.circlepath")
            XCTAssertEqual(toggle.row.rowContent.subtitle, "Paused", "the pause switch is on: width \(width)")
            XCTAssertGreaterThanOrEqual(view.systemLayoutSizeFitting(CGSize(width: width - 32, height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height, 44)
            XCTAssertFalse(toggle.isOn)
            store.apply([.init(entityId: "switch.demo_pause", state: "off")])
            XCTAssertTrue(HostedPage.until { toggle.isOn })
            XCTAssertEqual(toggle.row.rowContent.subtitle, "Enabled")
            try host.apply(publication: ConfiguredVacuumFixture.publication(#"{"kind":"auto-clean"}"#, autoClean: true, revision: 2),
                           backdrop: ServerUIRendererFixture.backdrop())
            XCTAssertTrue(page.nodes["robot-control"]?.view === view)
        }
    }

    /// The card is lowered to a state tile: it draws the robot's state and battery and carries the Start or pause disc.
    func testLoweredCardDrawsTheRobotTileAtEveryFamilyWidth() async throws {
        let primitive = #"{"kind":"card","icon":{"type":"sf-symbol","name":"fan","rendering":"canonical","unavailable":"reject"},"commands":["start_pause","dock"],"destination":{"type":"push","pageId":"page-echo","arguments":{},"origin":"sender","duplicate":"reuse-nearest"}}"#
        for width: CGFloat in [393, 466, 834] {
            let store = ConfiguredVacuumFixture.store(try ConfiguredVacuumFixture.descriptor())
            let host = try UKServerUIRenderer(publication: ConfiguredVacuumFixture.publication(primitive),
                context: UKContext(store: store, caller: ConfiguredVacuumCaller()), backdrop: ServerUIRendererFixture.backdrop(),
                vacuums: .init(loader: { _ in ConfiguredVacuumFixture.loader() }, services: ConfiguredVacuumFixture.services))
            let window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: width, height: 852)))
            defer { window.isHidden = true }
            let page = try ServerUIRendererFixture.root(host)
            await HostedPage.settle { page.nodes["robot-control"]?.view is UKGlassTileView }
            let tile = try XCTUnwrap(page.nodes["robot-control"]?.view as? UKGlassTileView, "width \(width)")
            XCTAssertEqual(tile.model.title, "Demo Control")
            XCTAssertEqual(tile.model.look?.text, "Docked", "width \(width)")
            XCTAssertEqual(tile.model.subtitle, "Docked \u{2022} 90%", "width \(width)")
            XCTAssertFalse(tile.model.actions.isEmpty, "the Start or pause and Dock discs are on the tile")
            XCTAssertNil(tile.model.fillRGB, "a docked robot keeps the neutral face (width \(width))")
            let start = try XCTUnwrap(tile.model.actions.first { $0.id == "disc:start_pause" }, "width \(width)")
            XCTAssertEqual(start.verb, "Start")
            XCTAssertEqual(start.symbol, "play.fill")
            store.apply([EntityState(entityId: "vacuum.demo_robot", state: "cleaning")])
            let purple = await HostedPage.settle { tile.model.fillRGB == 0x7A3FB0 }
            XCTAssertTrue(purple, "a working robot draws the cleaning purple (width \(width))")
            let pause = try XCTUnwrap(tile.model.actions.first { $0.id == "disc:start_pause" })
            XCTAssertEqual(pause.verb, "Pause")
            XCTAssertEqual(pause.symbol, "pause.fill")
            store.apply([EntityState(entityId: "vacuum.demo_robot", state: "docked")])
            store.apply([EntityState(entityId: "vacuum.demo_robot", state: "unavailable")])
            let landed = await HostedPage.settle { tile.model.look?.stateClass == .unknown }
            XCTAssertTrue(landed, "an unreachable robot draws the unknown face (width \(width))")
            HostedPage.hideTracked()
        }
    }

    func testDraftIsLocalDiscardRestoresAndUseRevalidatesLiveReadiness() throws {
        let source = try ConfiguredVacuumFixture.source(caller: ConfiguredVacuumCaller())
        let first = MapGridRect(x0: 5, x1: 20, y0: 5, y1: 20)
        let second = MapGridRect(x0: 10, x1: 30, y0: 10, y1: 30)
        source.controller?.areaSelection = first
        source.beginDraft()
        source.draft = second
        XCTAssertEqual(source.controller?.areaSelection, first)
        XCTAssertTrue(source.isPinned)
        source.discardDraft()
        XCTAssertEqual(source.draft, first)
        XCTAssertFalse(source.isPinned)
        source.beginDraft()
        source.draft = second
        source.controller?.store.apply([EntityState(entityId: source.descriptor.entityId, state: "cleaning")])
        XCTAssertFalse(source.useDraft())
        XCTAssertEqual(source.controller?.areaSelection, first)
        source.controller?.store.apply([EntityState(entityId: source.descriptor.entityId, state: "docked")])
        XCTAssertTrue(source.useDraft())
        XCTAssertEqual(source.controller?.areaSelection, second)
        XCTAssertEqual(source.command(.clean)?.kind, .cleanArea, "Clean follows the committed target.")
        XCTAssertFalse(source.isPinned)
    }

    func testSwitchConfirmationCannotApplyAfterItsCapturedAreaChanges() throws {
        let source = try ConfiguredVacuumFixture.source(caller: ConfiguredVacuumCaller())
        let first = MapGridRect(x0: 5, x1: 20, y0: 5, y1: 20)
        let second = MapGridRect(x0: 10, x1: 30, y0: 10, y1: 30)
        source.controller?.areaSelection = first
        let presenter = UIViewController(), window = HostedPage.show(presenter)
        defer { window.isHidden = true }
        var proceeded = false
        source.switchTarget(.rooms, from: presenter) { proceeded = true }
        let alert = try XCTUnwrap(FeatureHost.alert(on: presenter))
        XCTAssertEqual(alert.preferredStyle, .alert)
        XCTAssertEqual(alert.title, AlertCopy.switchToRooms.title)
        source.controller?.areaSelection = second
        XCTAssertTrue(FeatureHost.answer(alert, AlertCopy.switchToRooms.confirm.title))
        XCTAssertFalse(proceeded)
        XCTAssertEqual(source.controller?.areaSelection, second)
        XCTAssertNotNil(source.failure)
    }

    func testPendingSourceAndControlCannotBeRemovedByPublication() throws {
        let publication = try ConfiguredVacuumFixture.publication(#"{"kind":"status","metric":"battery"}"#)
        let d = try ConfiguredVacuumFixture.descriptor(), store = ConfiguredVacuumFixture.store(d)
        let host = try UKServerUIRenderer(publication: publication, context: UKContext(store: store, caller: ConfiguredVacuumCaller()),
            backdrop: ServerUIRendererFixture.backdrop(), vacuums: .init(services: ConfiguredVacuumFixture.services))
        let source = try XCTUnwrap(host.bindings.vacuums["source-robot"])
        source.beginDraft()
        XCTAssertThrowsError(try host.validateUpdate(ServerUIRendererFixture.publication()))
        source.discardDraft()
        XCTAssertNoThrow(try host.validateUpdate(ServerUIRendererFixture.publication()))
    }

    func testReopeningMountedEditorStartsANewPinnedDraftWithoutChangingCommittedArea() throws {
        let d = try ConfiguredVacuumFixture.descriptor(), loader = ConfiguredVacuumFixture.loader()
        let host = try UKServerUIRenderer(
            publication: ConfiguredVacuumFixture.publication(#"{"kind":"area-editor","height":650,"onUse":{"type":"back"},"discardLabel":"Discard","onDiscard":{"type":"back"}}"#),
            context: UKContext(store: ConfiguredVacuumFixture.store(d), caller: ConfiguredVacuumCaller()),
            backdrop: ServerUIRendererFixture.backdrop(),
            vacuums: .init(loader: { _ in loader }, services: ConfiguredVacuumFixture.services))
        let window = HostedPage.show(host)
        defer { window.isHidden = true }
        let page = try ServerUIRendererFixture.root(host)
        let view = try XCTUnwrap(page.nodes["robot-control"]?.view)
        let parent = try XCTUnwrap(view.superview), source = try XCTUnwrap(host.bindings.vacuums["source-robot"])
        XCTAssertTrue(source.draftActive)
        source.draft = MapGridRect(x0: 5, x1: 20, y0: 5, y1: 20)
        view.removeFromSuperview()
        XCTAssertFalse(source.draftActive)
        XCTAssertNil(source.controller?.areaSelection)
        parent.addSubview(view)
        XCTAssertTrue(source.draftActive)
        XCTAssertNil(source.draft, "Reopening starts from the committed target, not the discarded draft.")
    }

    func testRetainedOutcomeViewRefreshesForANewCapturedReport() throws {
        let d = try ConfiguredVacuumFixture.descriptor()
        let host = try UKServerUIRenderer(publication: ConfiguredVacuumFixture.publication(#"{"kind":"outcomes"}"#),
            context: UKContext(store: ConfiguredVacuumFixture.store(d), caller: ConfiguredVacuumCaller()),
            backdrop: ServerUIRendererFixture.backdrop())
        let window = HostedPage.show(host)
        defer { window.isHidden = true }
        let page = try ServerUIRendererFixture.root(host), source = try XCTUnwrap(host.bindings.vacuums["source-robot"])
        let view = try XCTUnwrap(page.nodes["robot-control"]?.view)
        guard case .typed(var report) = VacuumWhileAway.read(["while_away_outcomes": VacuumOutcomeFixtures.sample]) else {
            return XCTFail("Expected a typed synthetic report.")
        }
        let originalName = try XCTUnwrap(report.rooms.first?.roomName)
        source.openReport(report)
        XCTAssertTrue(HostedPage.until { HostedPage.labels(in: view).contains(originalName) })
        XCTAssertTrue(source.isPinned)
        source.closeReport()
        XCTAssertFalse(source.isPinned)
        report.rooms[0].roomName = "Updated Synthetic Room"
        source.openReport(report)
        XCTAssertTrue(HostedPage.until { HostedPage.labels(in: view).contains("Updated Synthetic Room") })
        XCTAssertFalse(HostedPage.labels(in: view).contains(originalName))
    }

    /// Host-independent: the real schema decoder must expand the report owners, source ids and routes exactly once.
    func testSourceExplicitReportPublicationDecodesModalOwnersAndRoutes() throws {
        typealias D = ServerUICompositionDocument
        let fixtures = ConfiguredVacuumFixture.reportFixtures()
        let publication = try ConfiguredVacuumFixture.reportPublication(fixtures)
        let decodedSources = publication.document.dataSources.compactMap { source -> (String, String)? in
            guard case let .vacuum(id, descriptor) = source,
                  let coordinator = descriptor.coordinatorSessionEntityId else { return nil }
            return (id, coordinator)
        }
        XCTAssertEqual(decodedSources.map { $0.0 }, fixtures.map(\.sourceId))
        XCTAssertEqual(decodedSources.map { $0.1 }, fixtures.map(\.coordinatorSessionEntityId))
        let entryPage = try XCTUnwrap(publication.document.pages.first {
            $0.id == publication.document.navigation.initialPageId
        })

        for (index, fixture) in fixtures.enumerated() {
            let neighboring = fixtures[(index + 1) % fixtures.count]
            let entry = try XCTUnwrap(entryPage.surface.components.compactMap { component -> D.NavigationTile? in
                guard case let .navigationTile(tile) = component else { return nil }
                return tile
            }.first { $0.node.id == ConfiguredVacuumFixture.reportEntryId(fixture) })
            guard case let .present(modalID, _, policy) = entry.action else {
                return XCTFail("Expected an authored entry for \(fixture.sender).")
            }
            XCTAssertEqual(modalID, fixture.backDestination)
            XCTAssertEqual(policy, .reject)

            let modal = try XCTUnwrap(publication.document.modals.first { $0.id == fixture.backDestination })
            XCTAssertEqual(modal.surface.id, fixture.backDestination)
            let reports = modal.surface.components.compactMap { component -> D.VacuumControl? in
                guard case let .vacuum(report) = component else { return nil }
                return report
            }
            XCTAssertEqual(reports.map(\.node.title), ["Cleaning Report", "Cleaning Report"])
            XCTAssertEqual(reports.map(\.sourceId), [neighboring.sourceId, fixture.sourceId])
            let ownID = ConfiguredVacuumFixture.reportComponentId(fixture, in: fixture.backDestination)
            let own = try XCTUnwrap(reports.first { $0.node.id == ownID })
            guard case let .report(action) = own.primitive, case let .push(route) = action else {
                return XCTFail("Expected the decoded report route at \(fixture.sender).")
            }
            XCTAssertEqual(route.pageId.literal, fixture.destination)
            XCTAssertEqual(route.origin, .sender)
            XCTAssertEqual(route.duplicate, .reuseNearest)

            let neighborID = ConfiguredVacuumFixture.reportComponentId(neighboring, in: fixture.backDestination)
            let neighbor = try XCTUnwrap(reports.first { $0.node.id == neighborID })
            guard case let .report(neighborAction) = neighbor.primitive,
                  case let .push(neighborRoute) = neighborAction else {
                return XCTFail("Expected the neighboring decoded report route at \(fixture.sender).")
            }
            XCTAssertEqual(neighborRoute.pageId.literal, neighboring.destination)
            XCTAssertNotEqual(neighborRoute.pageId.literal, fixture.destination)

            let outcome = try XCTUnwrap(publication.document.pages.first { $0.id == fixture.destination })
            let outcomeControl = try XCTUnwrap(outcome.surface.components.compactMap { component -> D.VacuumControl? in
                guard case let .vacuum(control) = component else { return nil }
                return control
            }.first)
            XCTAssertEqual(outcomeControl.node.id, ConfiguredVacuumFixture.reportOutcomeId(fixture))
            XCTAssertEqual(outcomeControl.sourceId, fixture.sourceId)
            guard case .outcomes = outcomeControl.primitive else {
                return XCTFail("Expected decoded outcomes for \(fixture.destination).")
            }
        }
    }

    /// UNEXECUTED IN THIS SHARED ENVIRONMENT: future SDK-checked modal journey only; no hosted UI path is run here.
    func testSourceExplicitReportUsesThePresentedSenderAndReturnsWithinTheSameModal() throws {
        let fixtures = ConfiguredVacuumFixture.reportFixtures()
        let publication = try ConfiguredVacuumFixture.reportPublication(fixtures)
        for fixture in fixtures {
            let d = try ConfiguredVacuumFixture.descriptor(coordinatorSessionEntityId: fixture.coordinatorSessionEntityId)
            let store = ConfiguredVacuumFixture.store(d), caller = ConfiguredVacuumCaller()
            store.apply(fixtures.map(\.entityState))
            let host = try UKServerUIRenderer(
                publication: publication,
                context: UKContext(store: store, caller: caller), backdrop: ServerUIRendererFixture.backdrop(),
                vacuums: .init(services: ConfiguredVacuumFixture.services))
            let window = HostedPage.show(host)
            defer { window.isHidden = true }
            let entryPage = try ServerUIRendererFixture.root(host)
            let entry = try XCTUnwrap(
                entryPage.nodes[ConfiguredVacuumFixture.reportEntryId(fixture)]?.view as? UKGlassTileView,
                fixture.sender)
            XCTAssertEqual(entry.model.behavior, .navigate)
            XCTAssertTrue(entry.accessibilityActivate(), "open the authored \(fixture.backDestination) entry")
            XCTAssertTrue(HostedPage.until {
                host.modal?.topViewController is UKServerUIPage && host.modal?.transitionCoordinator == nil
            })

            let modal = try XCTUnwrap(host.modal)
            let sender = try XCTUnwrap(modal.topViewController as? UKServerUIPage)
            let presentation = try XCTUnwrap(host.navigation.snapshot.presentations.first)
            let modalDefinition = try XCTUnwrap(host.publication.document.modals.first {
                $0.id == fixture.backDestination
            })
            XCTAssertEqual(presentation.modalID, fixture.backDestination)
            XCTAssertEqual(sender.presentationID, presentation.id)
            XCTAssertEqual(sender.surfaceID, fixture.backDestination)
            XCTAssertEqual(sender.root, presentation.root)
            XCTAssertEqual(sender.depth, 0)
            XCTAssertTrue(sender.definition == modalDefinition.surface)
            XCTAssertTrue(modal.viewControllers.first === sender)
            XCTAssertTrue(modal.presentingViewController != nil)

            let source = try XCTUnwrap(host.bindings.vacuums[fixture.sourceId])
            let neighboring = try XCTUnwrap(fixtures.first { $0.sourceId != fixture.sourceId })
            let neighbor = try XCTUnwrap(host.bindings.vacuums[neighboring.sourceId])
            let ownComponent = try XCTUnwrap(sender.nodes[
                ConfiguredVacuumFixture.reportComponentId(fixture, in: fixture.backDestination)
            ]?.view)
            let neighboringComponent = try XCTUnwrap(sender.nodes[
                ConfiguredVacuumFixture.reportComponentId(neighboring, in: fixture.backDestination)
            ]?.view)
            let senderRows = HostedPage.descendants(of: ownComponent).compactMap { $0 as? UKVacuumRowButton }
                .filter { $0.accessibilityIdentifier == "vacuum.report" }
            let neighboringRows = HostedPage.descendants(of: neighboringComponent).compactMap { $0 as? UKVacuumRowButton }
                .filter { $0.accessibilityIdentifier == "vacuum.report" }
            XCTAssertEqual(senderRows.count, 1, fixture.sender)
            XCTAssertEqual(neighboringRows.count, 1, neighboring.sender)
            let senderRow = try XCTUnwrap(senderRows.first, fixture.sender)
            let neighboringRow = try XCTUnwrap(neighboringRows.first, neighboring.sender)
            XCTAssertFalse(senderRow === neighboringRow)
            XCTAssertEqual(senderRow.accessibilityLabel, neighboringRow.accessibilityLabel,
                           "the neighboring row is a same-label counterexample")
            XCTAssertFalse(source.isPinned)
            XCTAssertFalse(neighbor.isPinned)
            XCTAssertTrue(caller.calls.isEmpty)
            senderRow.sendActions(for: .touchUpInside)

            XCTAssertTrue(HostedPage.until {
                modal.viewControllers.count == 2 && modal.transitionCoordinator == nil
            })
            let outcomes = try XCTUnwrap(modal.topViewController as? UKServerUIPage)
            let pushedPresentation = try XCTUnwrap(host.navigation.snapshot.presentations.first)
            XCTAssertTrue(host.modal === modal, "the authored push retains the presented controller")
            XCTAssertEqual(pushedPresentation.id, presentation.id)
            XCTAssertEqual(pushedPresentation.modalID, fixture.backDestination)
            XCTAssertEqual(pushedPresentation.pages, [fixture.destination])
            XCTAssertEqual(outcomes.presentationID, presentation.id)
            XCTAssertEqual(outcomes.surfaceID, fixture.destination)
            XCTAssertEqual(outcomes.depth, 1)
            XCTAssertEqual(source.report?.rooms.map(\.roomId), fixture.orderedResultIds)
            XCTAssertTrue(source.isPinned)
            XCTAssertNil(neighbor.report)
            XCTAssertFalse(neighbor.isPinned)
            let outcomeComponent = try XCTUnwrap(
                outcomes.nodes[ConfiguredVacuumFixture.reportOutcomeId(fixture)]?.view)
            let renderedIds = HostedPage.descendants(of: outcomeComponent)
                .compactMap(\.accessibilityIdentifier)
                .filter { $0.hasPrefix("vacuum.outcome.") }
                .map { String($0.dropFirst("vacuum.outcome.".count)) }
            XCTAssertEqual(renderedIds, fixture.orderedResultIds, fixture.destination)
            XCTAssertTrue(caller.calls.isEmpty)

            host.activate(.back, from: outcomes)
            XCTAssertTrue(HostedPage.until {
                modal.viewControllers.count == 1 && modal.transitionCoordinator == nil && source.report == nil
            })
            let returnedPresentation = try XCTUnwrap(host.navigation.snapshot.presentations.first)
            XCTAssertTrue(host.modal === modal)
            XCTAssertTrue(modal.topViewController === sender)
            XCTAssertEqual(returnedPresentation.id, presentation.id)
            XCTAssertEqual(returnedPresentation.modalID, fixture.backDestination)
            XCTAssertEqual(returnedPresentation.pages, [])
            XCTAssertEqual(sender.presentationID, presentation.id)
            XCTAssertEqual(sender.surfaceID, fixture.backDestination)
            XCTAssertFalse(source.isPinned)
            XCTAssertNil(source.report)
            XCTAssertTrue(try XCTUnwrap(sender.nodes[
                ConfiguredVacuumFixture.reportComponentId(fixture, in: fixture.backDestination)
            ]?.view).window === window)
            XCTAssertTrue(caller.calls.isEmpty, "opening, reading and returning send no service calls")
        }
    }

    func testMapRemainsNoZoomAndStatusKeepsAuthoredAccessibleTitleAtAX5() throws {
        let map = #"{"kind":"map","overlay":"rooms","height":300,"runtimeHeight":460,"label":"Demo Map","loadingText":"Reading Map","unavailableText":"No Map","locate":false}"#
        let d = try ConfiguredVacuumFixture.descriptor(), store = ConfiguredVacuumFixture.store(d), loader = ConfiguredVacuumFixture.loader()
        let host = try UKServerUIRenderer(publication: ConfiguredVacuumFixture.publication(map),
            context: UKContext(store: store, caller: ConfiguredVacuumCaller()), backdrop: ServerUIRendererFixture.backdrop(),
            vacuums: .init(loader: { _ in loader }, services: ConfiguredVacuumFixture.services))
        let window = HostedPage.show(host)
        defer { window.isHidden = true }
        let page = try ServerUIRendererFixture.root(host)
        let view = try XCTUnwrap(page.nodes["robot-control"]?.view as? UKServerUIVacuumView)
        let canvas = try XCTUnwrap(HostedPage.descendants(of: view).compactMap { $0 as? UKValetudoMapView }.first)
        XCTAssertFalse(canvas.gestureRecognizers?.contains { $0 is UIPinchGestureRecognizer } ?? false)
        XCTAssertEqual(canvas.accessibilityLabel, "Demo Map")
        XCTAssertLessThanOrEqual(view.gridHeight(forWidth: 600), 332, "The authored 300 pt map cap excludes its 16 pt insets.")
        let status = try ConfiguredVacuumFixture.publication(#"{"kind":"status","metric":"battery"}"#)
        try host.apply(publication: status, backdrop: XCTUnwrap(host.pageContext.backdrop))
        page.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        page.view.layoutIfNeeded()
        HostedPage.wait(0.1)
        XCTAssertTrue(page.nodes["robot-control"]?.view === view)
        let tile = try XCTUnwrap(HostedPage.descendants(of: view).compactMap { $0 as? UKGlassTileView }.first)
        XCTAssertEqual(tile.model.title, "Demo Control")
        XCTAssertEqual(tile.model.spokenValue, "90%")
        XCTAssertEqual(tile.model.behavior, .inert)
        XCTAssertGreaterThan(view.gridHeight(forWidth: 300), 44)
    }
}
