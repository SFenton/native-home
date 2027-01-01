import CryptoKit
import HassCore
import HassDemoHouse
import UIKit
import XCTest
@testable import HassUI

// MARK: - Isolated live preview

@MainActor
final class ServerUIPreviewTests: XCTestCase {
    private var directory: URL!

    override func setUp() async throws {
        directory = URL.temporaryDirectory.appendingPathComponent("ServerUIPreviewTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try FileManager.default.removeItem(at: directory)
    }

    func testPreviewDoesNotReadOrReplaceTheNormalSavedAccount() {
        let tokens = PreviewTokenStore()
        let session = AppSession(tokenStore: tokens, launchArguments: ["app", "--server-ui-preview"])
        XCTAssertFalse(session.isSignedIn)
        XCTAssertNil(session.tokens)
        XCTAssertNil(session.houseConfig)
        XCTAssertEqual(tokens.accesses, 0)
    }

    func testGalleryFixtureDoesNotReadOrReplaceTheNormalSavedAccount() {
        let tokens = PreviewTokenStore()
        let session = AppSession(tokenStore: tokens, launchArguments: ["app", "--gallery-fixture"])
        XCTAssertFalse(session.isSignedIn)
        XCTAssertNil(session.tokens)
        XCTAssertNil(session.houseConfig)
        XCTAssertEqual(tokens.accesses, 0)
    }

    func testGalleryFixturePinsGeneratedWeatherData() throws {
        let saved = ProcessInfo.processInfo.environment.filter {
            $0.key.hasPrefix("FENTON_GALLERY") || $0.key == "FENTON_BACKDROP_FIXTURE"
        }
        let wasPaused = UKDesign.animationsPaused
        defer {
            for key in ProcessInfo.processInfo.environment.keys
                where key.hasPrefix("FENTON_GALLERY") || key == "FENTON_BACKDROP_FIXTURE" {
                XCTAssertEqual(unsetenv(key), 0)
            }
            for (key, value) in saved { XCTAssertEqual(setenv(key, value, 1), 0) }
            GalleryFixtureClock.shared.setReferenceDate(nil)
            UKDesign.animationsPaused = wasPaused
        }
        let date = Date(timeIntervalSince1970: 1_794_615_600)
        let configuration = GalleryFixtureLaunch.Configuration(id: "weather-pinned",
            variables: ["FENTON_GALLERY": "weather"], referenceTime: date.timeIntervalSince1970)
        try JSONEncoder().encode(configuration).write(to: directory.appendingPathComponent("bootstrap.json"))
        try GalleryFixtureLaunch.prepare(at: directory)
        XCTAssertEqual(WeatherFixtures.states(condition: "rainy", night: false, airQuality: true).map(\.attributes),
                       WeatherFixtures.states(condition: "rainy", night: false, airQuality: true, now: date).map(\.attributes))
        XCTAssertEqual(WeatherFixtures.hourly(), WeatherFixtures.hourly(now: date))
        XCTAssertEqual(WeatherFixtures.daily(), WeatherFixtures.daily(now: date))
    }

    func testPreparedPreviewResolvesStagedArtworkForTheTile() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = try XCTUnwrap(UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }.pngData())
        let digest = SHA256.hash(data: image).map { String(format: "%02x", $0) }.joined()
        let assetDirectory = directory.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assetDirectory, withIntermediateDirectories: true)
        try image.write(to: assetDirectory.appendingPathComponent(digest))
        var json = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: ServerUIRendererFixture.corpus("accept/tile-artwork-asset.json")))
        let asset = try XCTUnwrap(json["document"]?["assets"]?.array?.first)
        guard case .object(var descriptor) = asset else { return XCTFail("Expected an asset descriptor") }
        descriptor["sha256"] = .string(digest)
        descriptor["source"] = .object(["type": .string("publisher"), "path": .string("/api/assets/\(digest).png")])
        descriptor["byteLength"] = .number(Double(image.count))
        descriptor["pixelWidth"] = .number(8)
        descriptor["pixelHeight"] = .number(8)
        let manifest = JSONValue.array([.object(descriptor)])
        json = try ServerUIRendererFixture.changing(json, path: "/document/assets", to: manifest)
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components/0/props/artwork/placement", to: .string("fill"))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let manifestDigest = SHA256.hash(data: try encoder.encode(manifest)).map { String(format: "%02x", $0) }.joined()
        json = try ServerUIRendererFixture.changing(json, path: "/assetManifestSha256", to: .string(manifestDigest))
        let publication = try ServerUIRendererFixture.publication(json)
        let partition = try ServerUIPublicationPartition(server: HassServer(baseURL: URL(string: "https://preview.invalid")!))
        let root = partition.storageDirectory(in: directory)
        let stager = try ServerUIAssetStager(partition: partition, partitionDirectory: root,
                                             transport: UKServerUIPreviewAssetFiles(directory: assetDirectory))
        let assets = try await stager.stage(publication, documentDigest: publication.documentSha256)
        let stagedURL = try XCTUnwrap(assets.assets.first { $0.id == "picture" }?.fileURL)
        let store = EntityStore()
        store.replaceAll([EntityState(entityId: "switch.example", state: "on")])
        let prepared = try UKServerUIPreview.Prepared(publication: publication, context: UKContext(store: store),
            assets: assets, backdrop: ServerUIRendererFixture.backdrop(), renderDirectory: root)
        let renderer = prepared.renderer
        XCTAssertEqual(renderer.stagedAssetURL("picture"), stagedURL)
        XCTAssertNil(renderer.stagedAssetURL("unknown"))
        let window = HostedPage.show(renderer)
        defer { window.isHidden = true }
        let page = try XCTUnwrap(renderer.stacks[.initial]?.viewControllers.first as? UKServerUIPage)
        await HostedPage.settle { page.nodes["tile"]?.view is UKGlassTileView }
        let tile = try XCTUnwrap(page.nodes["tile"]?.view as? UKGlassTileView)
        XCTAssertEqual(page.stagedAssetURL("picture"), stagedURL)
        XCTAssertNil(page.stagedAssetURL("unknown"))
        XCTAssertEqual(tile.model.artwork?.url, stagedURL)
        XCTAssertEqual(tile.model.artwork?.isLocal, true)
        XCTAssertEqual(tile.model.artwork?.placement, .fill)
        XCTAssertEqual(try Data(contentsOf: stagedURL), image)
        await HostedPage.settle { tile.subviews.compactMap { $0 as? UIImageView }.contains { !$0.isHidden && $0.image != nil } }
        XCTAssertTrue(tile.subviews.compactMap { $0 as? UIImageView }.contains { !$0.isHidden && $0.image != nil })
    }

    func testBootstrapRejectsMixedStateAndUntrustedLiveOrigins() throws {
        let base: [String: Any] = [:]
        func decode(_ additions: [String: Any]) throws -> UKServerUIPreview.Configuration {
            try JSONDecoder().decode(UKServerUIPreview.Configuration.self,
                from: JSONSerialization.data(withJSONObject: base.merging(additions) { $1 }))
        }
        try decode(["entities": [:]]).validate()
        let gallery: [String: Any] = ["viewerUserID": "demo", "administrator": false]
        try decode(["entities": [:], "gallery": gallery]).validate()
        try decode(["live": ["server": "https://home.example.com", "accountID": "demo"]]).validate()
        XCTAssertThrowsError(try decode(["live": ["server": "https://home.example.com", "accountID": "demo"], "gallery": gallery]).validate())
        XCTAssertThrowsError(try decode([:]).validate())
        XCTAssertThrowsError(try decode(["entities": [:], "live": ["server": "https://home.example.com", "accountID": "demo"]]).validate())
        for server in ["http://home.example.com", "https://person:secret@home.example.com",
                       "https://home.example.com/api", "https://home.example.com?token=demo", "https://home.example.com#section"] {
            XCTAssertThrowsError(try decode(["live": ["server": server, "accountID": "demo"]]).validate())
        }
    }

    func testGalleryPreviewMountsCanonicalProvidersAndSavesOnlyItsFixtureAcrossFamilies() async throws {
        let source = HouseConfigSource.active
        let original = source.current
        GalleryHouse.install(into: source)
        defer { source.set(original); HostedPage.hideTracked(); HostedPage.resetGlobals() }
        let publication = try galleryPublication()
        let partition = try ServerUIPublicationPartition(server: HassServer(baseURL: URL(string: "https://preview.invalid")!))
        let stager = try ServerUIAssetStager(partition: partition, partitionDirectory: partition.storageDirectory(in: directory),
            transport: ServerUIAssetTransport(server: HassServer(baseURL: URL(string: "https://preview.invalid")!),
                                              tokenProvider: { throw URLError(.notConnectedToInternet) }))
        let assets = try await stager.stage(publication, documentDigest: publication.documentSha256)
        let viewer = try XCTUnwrap(DemoHouse.config.chores.people.first)
        for size in [CGSize(width: 390, height: 844), CGSize(width: 466, height: 678), CGSize(width: 820, height: 1180)] {
            let store = EntityStore()
            store.replaceAll([
                EntityState(entityId: "person.demo_alex", state: "home", attributes: ["friendly_name": .string("Alex Demo")]),
                EntityState(entityId: "person.demo_sam", state: "not_home", attributes: ["friendly_name": .string("Sam Demo")]),
                EntityState(entityId: "person.demo_guest", state: "home", attributes: ["friendly_name": .string("Guest")]),
            ])
            let fixtures = try UKServerUIPreviewFixtures(configuration: .init(viewerUserID: viewer.haUserId, administrator: true), store: store)
            let prepared = try UKServerUIPreview.Prepared(publication: publication, context: fixtures.context, assets: assets,
                backdrop: ServerUIRendererFixture.backdrop(), renderDirectory: directory, fixtures: fixtures)
            let renderer = prepared.renderer
            let window = HostedPage.show(renderer, size: HostedPage.inScene(size))
            defer { window.isHidden = true }
            XCTAssertEqual(Set(fixtures.settings.keys),
                           Set(["household", "away", "profile", "preferences", "performance", "feedback-bug", "feedback-feature"]))
            XCTAssertNil(fixtures.context.connection)
            XCTAssertNil(fixtures.context.session)
            let page = try ServerUIRendererFixture.root(renderer)
            let collection = try XCTUnwrap(renderer.recordCollection("records-groceries"))
            try await collection.load()
            XCTAssertFalse(collection.records.isEmpty, collection.error ?? "The fixture returned no grocery records.")
            let collectionView = try XCTUnwrap(page.nodes["fixture-groceries"]?.view as? UKServerUICollectionView)
            await Task.yield()
            let rendered = await HostedPage.settle { !collectionView.rows.isEmpty }
            XCTAssertTrue(rendered, "Loaded \(collection.records.count) records; rendered \(collectionView.rows.count); error: \(collection.error ?? "none")")
            XCTAssertTrue(HostedPage.descendants(of: page.view).contains {
                $0.accessibilityIdentifier == "fixture-groceries"
            })
            let form = try await XCTUnwrap(fixtures.records.forms["records-groceries-add"]).open()
            let group = try XCTUnwrap(form.groups.first { $0.fields.contains { $0.key == "name" } })
            try form.set(.string("Fixture-only addition"), group: group.id, field: "name")
            let person = try XCTUnwrap(store.value(viewer.personEntityId))
            store.apply([.init(entityId: person.entityId, state: "away", attributes: person.attributes)])
            try await form.save()
            try await collection.load()
            XCTAssertTrue(collection.records.contains {
                if case .todo(let item, _) = $0 { item.summary == "Fixture-only addition" } else { false }
            })
            XCTAssertEqual(store.value(person.entityId)?.state, "away", "A todo echo must preserve newer unrelated entity values.")
            XCTAssertTrue(fixtures.feedback.submittedReports.isEmpty)
            fixtures.recordService.isCurrent = false
            do {
                try await fixtures.caller.callService("input_boolean", "turn_on", data: ["entity_id": "input_boolean.demo_unit"])
                XCTFail("An ended fixture retained device command authority")
            } catch { XCTAssertTrue(error is CancellationError) }
            do {
                _ = try await fixtures.records.forms["records-groceries-add"]?.open()
                XCTFail("An ended fixture opened another draft")
            } catch { XCTAssertTrue(error is CancellationError) }
        }
    }

    func testGalleryRejectsUnknownIdentityAndUnsupportedRecordServices() async throws {
        let source = HouseConfigSource.active
        let original = source.current
        GalleryHouse.install(into: source)
        defer { source.set(original) }
        XCTAssertThrowsError(try UKServerUIPreviewFixtures(configuration: .init(viewerUserID: "not-a-demo-user", administrator: true),
                                                         store: EntityStore()))
        let records = UKServerUIPreviewFixtureRecords(store: EntityStore())
        do {
            _ = try await records.callServiceForResponse("script", "demo_unknown", data: [:])
            XCTFail("An unsupported service was reported as successful")
        } catch { XCTAssertEqual(error as? UKServerUIPreviewFixtureRecords.Failure, .unsupportedService) }
        do {
            try await records.callService("todo", "add_item", data: ["entity_id": "todo.demo_unknown", "item": "Not added"])
            XCTFail("An unauthored list was created")
        } catch { XCTAssertEqual(error as? UKServerUIPreviewFixtureRecords.Failure, .unsupportedService) }
    }

    func testGallerySeedsOnlyAnExplicitCanonicalBedroomScenario() throws {
        let source = HouseConfigSource.active, original = source.current
        GalleryHouse.install(into: source)
        GalleryFixtureClock.shared.setReferenceDate(Date(timeIntervalSince1970: 1_794_615_600))
        defer { source.set(original); GalleryFixtureClock.shared.setReferenceDate(nil) }
        let viewer = try XCTUnwrap(DemoHouse.config.chores.people.first)
        for scenario in [BedroomFixtures.Scenario.default, .ringing] {
            let store = EntityStore()
            store.apply([.init(entityId: "sensor.demo_unrelated", state: "retained")])
            _ = try UKServerUIPreviewFixtures(configuration: .init(viewerUserID: viewer.haUserId,
                administrator: true, bedroomScenario: scenario.rawValue), store: store)
            for state in BedroomFixtures.states(scenario) {
                XCTAssertEqual(store.value(state.entityId)?.state, state.state)
                XCTAssertEqual(store.value(state.entityId)?.attributes, state.attributes)
            }
            XCTAssertEqual(store.value("sensor.demo_unrelated")?.state, "retained")
        }
        let store = EntityStore()
        XCTAssertThrowsError(try UKServerUIPreviewFixtures(configuration: .init(viewerUserID: viewer.haUserId,
            administrator: true, bedroomScenario: "misspelled"), store: store))
        XCTAssertTrue(store.allValues.isEmpty, "Rejected scenarios must not replace the caller's entity inputs.")
        _ = try UKServerUIPreviewFixtures(configuration: .init(viewerUserID: viewer.haUserId, administrator: true), store: store)
        XCTAssertNil(store.value(MasterBedroom.scheduleEntityId), "Omission must not silently select a bedroom scenario.")
    }

    private func galleryPublication() throws -> ServerUICompositionPublication {
        try ServerUIPreviewGalleryFixture.publication()
    }

    // MARK: Environment credential

    private static let secret = "env-only-secret-token-9f3a"

    func testEnvironmentTokenIsUsedAndRemovedFromTheProcessEnvironment() throws {
        let name = "FENTON_TEST_\(UUID().uuidString.prefix(8))"
        setenv(name, Self.secret, 1)
        defer { unsetenv(name) }
        let token = try UKServerUIPreview.liveCredential(environmentName: name)
        XCTAssertEqual(token, Self.secret)
        XCTAssertNil(getenv(name), "The bearer must not stay visible to child processes or later reads")
        XCTAssertNil(try UKServerUIPreview.consumeEnvironmentCredential(named: name), "A second read finds nothing")
        XCTAssertEqual(UKServerUIPreview.environmentCredentialName, "FENTON_PREVIEW_HA_TOKEN")
    }

    private func envName() -> String { "FENTON_TEST_\(UUID().uuidString.prefix(8))" }

    private func receipt() throws -> String {
        try String(contentsOf: directory.appendingPathComponent("receipt.json"), encoding: .utf8)
    }

    private func stage(_ bootstrap: String) throws {
        try Data(bootstrap.utf8).write(to: directory.appendingPathComponent("bootstrap.json"))
    }

    /// Everything the preview leaves behind that a person or a crash report could read.
    private func assertNoLeak(of secret: String, in preview: UKServerUIPreview) throws {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        for file in files where !file.hasDirectoryPath {
            XCTAssertFalse(((try? String(contentsOf: file, encoding: .utf8)) ?? "").contains(secret), "Token written to \(file.lastPathComponent)")
        }
        XCTAssertFalse("\(preview)".contains(secret))
        XCTAssertFalse(String(reflecting: preview).contains(secret))
    }

    func testTokenIsUnsetAtInitBeforeAnyStepThatCanFail() {
        let name = envName()
        setenv(name, Self.secret, 1)
        defer { unsetenv(name) }
        _ = UKServerUIPreview(directory: directory, environmentName: name)
        XCTAssertNil(getenv(name))
    }

    func testTokenIsUnsetAfterAFailedBootstrap() async throws {
        let name = envName()
        setenv(name, Self.secret, 1)
        defer { unsetenv(name) }
        let preview = UKServerUIPreview(directory: directory, environmentName: name)
        await preview.loadPublication()  // no bootstrap.json staged
        XCTAssertNil(getenv(name))
        XCTAssertTrue(try receipt().contains("\"status\" : \"failed\""))
        try assertNoLeak(of: Self.secret, in: preview)
    }

    func testTokenIsUnsetAndUnusedInFixturesMode() async throws {
        let name = envName()
        setenv(name, Self.secret, 1)
        defer { unsetenv(name) }
        try stage(#"{"entities":{}}"#)
        let preview = UKServerUIPreview(directory: directory, environmentName: name)
        await preview.loadPublication()  // no publication.json, so it fails after the fixtures branch
        XCTAssertNil(getenv(name))
        XCTAssertTrue(try receipt().contains("\"dataMode\" : \"fixtures\""))
        try assertNoLeak(of: Self.secret, in: preview)
    }

    func testLivePathUsesTheTokenAndStaysReadOnlyWithoutLeakingIt() async throws {
        let name = envName()
        setenv(name, Self.secret, 1)
        defer { unsetenv(name) }
        try stage(#"{"live":{"server":"https://home.example.com","accountID":"demo"}}"#)
        let preview = UKServerUIPreview(directory: directory, environmentName: name)
        await preview.loadPublication()  // live connection is built from the token; the missing publication then fails
        XCTAssertNil(getenv(name))
        let text = try receipt()
        XCTAssertFalse(text.contains("A one-time preview credential"), "The token reached the live path")
        XCTAssertTrue(text.contains("\"dataMode\" : \"live-read-only\""))
        XCTAssertTrue(text.contains("\"liveActionsEnabled\" : false"))
        try assertNoLeak(of: Self.secret, in: preview)
    }

    func testLiveBootstrapWithoutATokenFailsWithTheCredentialDiagnosticAndIgnoresAStrayFile() async throws {
        let name = envName()
        let stray = directory.appendingPathComponent("ha-credential")
        try Data("file-token".utf8).write(to: stray)  // the folder the preview really uses
        try stage(#"{"live":{"server":"https://home.example.com","accountID":"demo"}}"#)
        let preview = UKServerUIPreview(directory: directory, environmentName: name)
        await preview.loadPublication()
        XCTAssertTrue(try receipt().contains("A one-time preview credential (FENTON_PREVIEW_HA_TOKEN) is missing or invalid."))
        XCTAssertEqual(try Data(contentsOf: stray), Data("file-token".utf8), "The file is neither read nor deleted")
        try assertNoLeak(of: "file-token-never-read", in: preview)
    }

    func testTokenIsRemovedWhenThePreviewFlagIsAbsent() {
        let name = envName()
        setenv(name, Self.secret, 1)
        defer { unsetenv(name) }
        UKServerUIPreview.discardEnvironmentCredential(named: name)
        XCTAssertNil(getenv(name))
        // The real entry point: this test process carries no `--server-ui-preview`.
        setenv(UKServerUIPreview.environmentCredentialName, Self.secret, 1)
        defer { unsetenv(UKServerUIPreview.environmentCredentialName) }
        XCTAssertFalse(ServerUIPreviewLaunch.isEnabled())
        _ = UKGalleryRouter.requested()
        XCTAssertNil(getenv(UKServerUIPreview.environmentCredentialName))
    }

    func testMalformedEnvironmentTokenIsRemovedAndNoErrorStringContainsIt() async throws {
        for bad in ["", "two tokens \(Self.secret)"] {
            let name = envName()
            setenv(name, bad, 1)
            defer { unsetenv(name) }
            var strings: [String] = []
            do { _ = try UKServerUIPreview.consumeEnvironmentCredential(named: name); XCTFail("Accepted a malformed token") }
            catch {
                XCTAssertEqual(error as? UKServerUIPreviewLiveData.Failure, .credential)
                strings += [String(describing: error), String(reflecting: error), error.localizedDescription]
            }
            XCTAssertNil(getenv(name))
            // The same value through the entry point: diagnostic, receipt and status text.
            setenv(name, bad, 1)
            try stage(#"{"live":{"server":"https://home.example.com","accountID":"demo"}}"#)
            let preview = UKServerUIPreview(directory: directory, environmentName: name)
            await preview.loadPublication()
            strings.append(try receipt())
            XCTAssertNil(getenv(name))
            XCTAssertTrue(strings.last?.contains("is missing or invalid") == true)
            for value in strings { XCTAssertFalse(value.contains(Self.secret), "Token leaked into: \(value.prefix(80))") }
        }
    }

    func testMissingTokenFailsWithTheBootstrapCredentialErrorNotACrash() {
        let name = "FENTON_TEST_\(UUID().uuidString.prefix(8))"
        XCTAssertNil(getenv(name))
        XCTAssertThrowsError(try UKServerUIPreview.liveCredential(
            environmentName: name)) { error in
            XCTAssertEqual(error as? UKServerUIPreviewLiveData.Failure, .credential)
            XCTAssertEqual((error as? UKServerUIPreviewLiveData.Failure)?.errorDescription?.contains("FENTON_PREVIEW_HA_TOKEN"), true)
        }
    }

    func testTheTokenNeverAppearsInAnyStringTheLiveTypeProduces() async throws {
        let live = try UKServerUIPreviewLiveData(configuration: .init(server: "https://home.example.com", accountID: "demo"),
                                               credential: Self.secret, directory: directory, store: EntityStore())
        var strings = ["\(live)", String(reflecting: live), "\(live.receipt)", "\(live.caller)", String(reflecting: live.caller),
                       "\(live.connection)", "\(live.lifecycle)", "\(live.context)"]
        for failure in [UKServerUIPreviewLiveData.Failure.configuration, .credential, .commandsDisabled] {
            strings += ["\(failure)", failure.localizedDescription, failure.errorDescription ?? ""]
        }
        do { try await live.caller.callService("light", "turn_on", data: [:]) }
        catch { strings += ["\(error)", error.localizedDescription] }
        do { _ = try await live.caller.callServiceWithResponse("script", "demo_run", data: [:]) }
        catch { strings += ["\(error)", error.localizedDescription] }
        strings += ["\(live.receipt)"]
        for value in strings { XCTAssertFalse(value.contains(Self.secret), "Token leaked into: \(value.prefix(80))") }
    }

    func testLiveModeStillRejectsEveryServiceCallWhenBuiltFromTheEnvironmentToken() async throws {
        let name = "FENTON_TEST_\(UUID().uuidString.prefix(8))"
        setenv(name, Self.secret, 1)
        defer { unsetenv(name) }
        let token = try UKServerUIPreview.liveCredential(environmentName: name)
        let live = try UKServerUIPreviewLiveData(configuration: .init(server: "https://home.example.com", accountID: "demo"),
                                               credential: token, directory: directory, store: EntityStore())
        for index in 1...3 {
            do {
                if index == 2 { _ = try await live.caller.callServiceWithResponse("script", "demo_run", data: [:]) }
                else { try await live.caller.callService("light", "turn_on", data: ["entity_id": "light.demo_x"]) }
                XCTFail("A live service call was accepted")
            } catch { XCTAssertEqual(error as? UKServerUIPreviewLiveData.Failure, .commandsDisabled) }
            XCTAssertEqual(live.caller.blockedCommands, index)
        }
        XCTAssertEqual(live.connection.status, .disconnected)
    }

    func testLiveContextUsesConnectionBoxesAndKeepsValuesDuringDisconnect() throws {
        let store = EntityStore()
        let live = try UKServerUIPreviewLiveData(configuration: .init(server: "https://home.example.com", accountID: "demo"),
                                               credential: "test-only-token", directory: directory, store: store)
        let context = live.context
        XCTAssertTrue(context.store === live.connection.store)
        XCTAssertNil(context.connection, "Configured actions cannot reach the raw connection")
        XCTAssertNil(context.session)
        XCTAssertTrue(context.valuesPending)
        let sources = try ServerUIRendererFixture.publication().document.dataSources
        let bindings = UKServerUIBindings(sources: sources, context: context)
        let box = store.entity("switch.demo_lamp")
        func shown() -> String? { bindings.read(.init(sourceId: "source-power", path: ["state"], kind: .string)).value?.string }
        store.replaceAll([EntityState(entityId: box.id, state: "on")])
        XCTAssertFalse(context.valuesPending)
        XCTAssertEqual(shown(), "on")
        live.lifecycle.stop()
        XCTAssertTrue(store.entity(box.id) === box)
        XCTAssertEqual(shown(), "on")
        store.apply([EntityState(entityId: box.id, state: "off")])
        XCTAssertEqual(shown(), "off")
    }

    func testReadOnlyCallerFailsWithoutChangingLiveStateOrReportingSuccess() async throws {
        let store = EntityStore()
        store.replaceAll([EntityState(entityId: "switch.demo_lamp", state: "off")])
        let live = try UKServerUIPreviewLiveData(configuration: .init(server: "https://home.example.com", accountID: "demo"),
                                               credential: "test-only-token", directory: directory, store: store)
        do {
            try await live.caller.callService("switch", "turn_on", data: ["entity_id": "switch.demo_lamp"])
            XCTFail("A live service call was accepted")
        } catch { XCTAssertEqual(error as? UKServerUIPreviewLiveData.Failure, .commandsDisabled) }
        XCTAssertEqual(live.caller.blockedCommands, 1)
        XCTAssertEqual(store.value("switch.demo_lamp")?.state, "off")
        do {
            _ = try await live.caller.callServiceWithResponse("script", "demo_run", data: [:])
            XCTFail("The response-bearing command path accepted a live mutation")
        } catch { XCTAssertTrue(error is UKServerUIPreviewLiveData.Failure) }
        XCTAssertEqual(live.caller.blockedCommands, 2)
        XCTAssertEqual(live.connection.status, .disconnected, "The command path cannot open a socket")
    }

    func testScopedLiveReadersDoNotExposeConnectionOrAcceptAnUnauthoredForecast() async throws {
        let live = try UKServerUIPreviewLiveData(configuration: .init(server: "https://home.example.com", accountID: "demo"),
                                               credential: "test-only-token", directory: directory, store: EntityStore())
        let publication = try ServerUIRendererFixture.publication()
        let weather = live.weatherReader(for: publication.document)
        XCTAssertFalse(weather.isConnected)
        do {
            _ = try await weather.forecast(entityId: "weather.demo_not_in_publication", kind: .hourly)
            XCTFail("An unauthored forecast reached the connection")
        } catch { XCTAssertEqual(error as? ServerUIWeatherReader.Failure, .unapprovedEntity) }
        let cameras = live.cameraReader(for: publication.document, pool: ServerUICameraHostedFixture.inertPool())
        XCTAssertNil(cameras.snapshotURL("camera.demo_not_in_publication"))
        XCTAssertNil(live.context.connection)
        XCTAssertNil(live.context.session)
        XCTAssertEqual(live.caller.blockedCommands, 0)
        XCTAssertEqual(live.connection.status, .disconnected)
    }

    func testMissingScopedReaderCannotReplaceThePreparedRendererOrDurableLastGood() async throws {
        var firstJSON = try ServerUIRendererFixture.json()
        firstJSON = try ServerUIRendererFixture.changing(firstJSON, path: "/document/assets", to: .array([]))
        firstJSON = try ServerUIRendererFixture.changing(firstJSON, path: "/document/theme/background",
            to: .object(["type": "solid", "token": "shell-base@1"]))
        firstJSON = try ServerUIRendererFixture.changing(firstJSON, path: "/assetManifestSha256",
            to: .string(SHA256.hash(data: Data("[]".utf8)).map { String(format: "%02x", $0) }.joined()))
        firstJSON = try ServerUIRendererFixture.changing(firstJSON, path: "/capabilities", to: .array(
            ServerUICompositionPublication.firstSliceCapabilities.filter { $0 != "sh.assets.publisher@1" }.map(JSONValue.string)))
        let first = try ServerUIRendererFixture.publication(firstJSON)
        var json = firstJSON
        var sources = try XCTUnwrap(json["document"]?["dataSources"]?.array)
        sources.append(.object([
            "id": "unprovided-weather", "kind": "model", "model": "home-weather@1",
            "inputs": .object([
                "weatherEntityId": .object(["type": "literal", "value": "weather.demo_unit"]),
                "sunEntityId": .object(["type": "literal", "value": "sun.sun"]),
                "airQualityEntityId": .object(["type": "literal", "value": "sensor.demo_aqi"]),
                "units": "source@1",
            ]),
        ]))
        json = try ServerUIRendererFixture.changing(json, path: "/document/dataSources", to: .array(sources))
        json = try ServerUIRendererFixture.changing(json, path: "/revision", to: .number(Double(first.revision + 1)))
        json = try ServerUIRendererFixture.changing(json, path: "/capabilities", to: .array(
            (first.capabilities + ["sh.home-weather@1"]).sorted().map(JSONValue.string)))
        let second = try ServerUIRendererFixture.publication(json)
        XCTAssertNoThrow(try UKServerUIRenderer.preflight(second), "Static support is not scoped-provider readiness.")
        let events = [try UKServerUIPreview.publishedEvent(envelope: JSONEncoder().encode(firstJSON)),
                      try UKServerUIPreview.publishedEvent(envelope: JSONEncoder().encode(json))]
        let server = HassServer(baseURL: URL(string: "https://preview.invalid")!)
        let partition = try ServerUIPublicationPartition(server: server)
        let root = partition.storageDirectory(in: directory)
        let stager = try ServerUIAssetStager(partition: partition, partitionDirectory: root,
            transport: ServerUIAssetTransport(server: server, tokenProvider: { throw URLError(.notConnectedToInternet) }))
        let backdrop = try ServerUIRendererFixture.backdrop()
        let entities = EntityStore()
        let store = ServerUIPublicationStore<UKServerUIPreview.Prepared>(
            partition: partition, cacheDirectory: root,
            prepare: { publication, context in
                let assets = try await stager.stage(publication, documentDigest: publication.documentSha256,
                                                    reservingBytes: context.cacheWriteBytes)
                do {
                    return try await MainActor.run {
                        try UKServerUIPreview.Prepared(publication: publication, context: UKContext(store: entities),
                            assets: assets, backdrop: backdrop, renderDirectory: root)
                    }
                } catch {
                    let protected = await MainActor.run { context.protected.map(\.assets) }
                    try await stager.discard(assets, retaining: protected)
                    throw error
                }
            }, discard: { candidate, protected in
                let assets = await MainActor.run { (candidate.assets, protected.map(\.assets)) }
                try await stager.discard(assets.0, retaining: assets.1)
            })
        await store.bind(userID: "preview")
        await store.apply(events[0])
        XCTAssertEqual(store.status, .ready)
        let renderer = try XCTUnwrap(store.prepared?.renderer)
        let cache = try XCTUnwrap(FileManager.default.contentsOfDirectory(
            at: root.appendingPathComponent("ServerUIPublications"), includingPropertiesForKeys: nil)
            .first { $0.pathExtension == "json" })
        let saved = try Data(contentsOf: cache)
        await store.apply(events[1])
        XCTAssertEqual(store.status, .failure(.acceptanceRejected))
        XCTAssertEqual(store.current, first)
        XCTAssertTrue(store.prepared?.renderer === renderer)
        XCTAssertEqual(try Data(contentsOf: cache), saved)
        await store.reset()
    }
}

// MARK: - Saved-account access sentinel

private final class PreviewTokenStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var accesses: Int { lock.withLock { count } }

    func load() -> StoredCredentials? {
        lock.withLock { count += 1 }
        return StoredCredentials(server: HassServer(baseURL: URL(string: "http://127.0.0.1:1")!), refreshToken: "test-only")
    }
    func save(_ credentials: StoredCredentials) throws { lock.withLock { count += 1 } }
    func clear() { lock.withLock { count += 1 } }
}
