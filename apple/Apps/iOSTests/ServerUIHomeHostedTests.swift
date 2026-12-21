@testable import HassCore
import Observation
import UIKit
import XCTest
@testable import HassUI

// MARK: - Configured Home primitives

/// Synthetic, network-free journeys and AX semantics, executable unchanged on iPhone, Duo and iPad.
@MainActor
final class ServerUIHomeHostedTests: XCTestCase {
    private func json() throws -> JSONValue {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: apple.appendingPathComponent("Tests/HassCoreTests/ServerUIHomeFixture.json")))
    }

    private func publication(_ value: JSONValue? = nil) throws -> ServerUICompositionPublication {
        try ServerUICompositionPublication.decode(JSONEncoder().encode(value ?? json()))
    }

    private func makeHost(caller: any HassServiceCalling, value: JSONValue? = nil, includeDaily: Bool = false) throws -> (UKServerUIRenderer, UIWindow, UKServerUIPage) {
        let store = EntityStore()
        store.replaceAll([EntityState(entityId: "light.demo_study", state: "off")])
        let host = try UKServerUIRenderer(publication: publication(value), context: UKContext(store: store, caller: caller),
                                          backdrop: ServerUIRendererFixture.backdrop(), weatherReader: reader(includeDaily: includeDaily))
        let window = HostedPage.show(host, size: HostedPage.inScene(CGSize(width: 390, height: 844)))
        let root = try XCTUnwrap(host.stacks[.initial]?.viewControllers.first as? UKServerUIPage)
        HostedPage.layoutTracked()
        return (host, window, root)
    }

    private func reader(includeDaily: Bool = false) -> ServerUIWeatherReader {
        ServerUIWeatherReader(entityIds: ["weather.demo_forecast"]) { entity, kind in
            let forecasts: [JSONValue] = includeDaily && kind == .daily ? [
                .object(["datetime": .string(Date.now.addingTimeInterval(86_400).ISO8601Format()), "condition": .string("sunny"),
                         "temperature": .number(72), "templow": .number(60), "wind_speed": .number(9)])
            ] : []
            return .object([entity: .object(["forecast": .array(forecasts)])])
        }
    }

    func testIsolatedRendererRequiresScopedReaderAndKeepsRejectingCommandCaller() async throws {
        let caller = HomeRejectingCaller()
        let context = UKContext(store: EntityStore(), caller: caller)
        XCTAssertNil(context.connection)
        XCTAssertThrowsError(try UKServerUIRenderer(publication: publication(), context: context,
                                                    backdrop: ServerUIRendererFixture.backdrop())) {
            XCTAssertEqual(($0 as? UKServerUIRendererError)?.code, .unavailableSource)
        }
        let (host, window, _) = try makeHost(caller: caller)
        defer { window.isHidden = true }
        let source = try XCTUnwrap(host.bindings.weather["fixture-weather"])
        await source.driver.forecasts.settle()
        XCTAssertEqual(source.hourly.phase, .empty)
        XCTAssertEqual(source.daily.phase, .empty)
        XCTAssertNil(host.pageContext.connection)
        XCTAssertEqual(caller.attempts, 0, "Forecast reads never traverse the command caller.")
        let light = try XCTUnwrap(host.bindings.lights["fixture-light-source"])
        await (try light.perform(LightControl.power("light.demo_study", on: true))).value
        XCTAssertEqual(caller.attempts, 1, "The original rejecting command path is still installed.")
        let changed = try ServerUIRendererFixture.changing(json(),
            path: "/document/dataSources/1/inputs/weatherEntityId/value", to: .string("weather.demo_other"))
        XCTAssertThrowsError(try host.validateUpdate(publication(changed))) {
            XCTAssertEqual(($0 as? UKServerUIRendererError)?.code, .unavailableSource)
        }
        XCTAssertTrue(host.bindings.weather["fixture-weather"] === source)
    }

    override func tearDown() async throws {
        HostedPage.hideTracked()
        HostedPage.resetGlobals()
        try await super.tearDown()
    }

    func testGenericWeatherTextUpdatesInPlaceWithoutAWeatherPanelOrForecastRequests() async throws {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let bytes = try Data(contentsOf: ServerUIRendererFixture.corpus("reject/pending-weather-current-text.json"))
        let fixture = try JSONDecoder().decode(JSONValue.self, from: bytes)
        let selected = try ServerUIRendererFixture.changing(fixture, path: "/document/navigation/initialPageId", to: "page-echo")
        let publication = try ServerUIRendererFixture.publication(
            ServerUIRendererFixture.changing(selected, path: "/document/navigation/tabs/0/pageId", to: "page-echo")
        )
        for size in [CGSize(width: 390, height: 844), CGSize(width: 466, height: 900), CGSize(width: 1024, height: 768)] {
            let store = EntityStore()
            let context = UKContext(store: store).with { $0.valuesPending = true }
            var forecastCalls = 0
            let reader = ServerUIWeatherReader(entityIds: ["weather.demo_forecast"]) { id, _ in
                forecastCalls += 1
                return .object([id: .object(["forecast": .array([])])])
            }
            let host = try UKServerUIRenderer(publication: publication, context: context,
                backdrop: ServerUIRendererFixture.backdrop(), weatherReader: reader)
            host.tabController.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            let window = HostedPage.show(host, size: size)
            defer { window.isHidden = true }
            let detail = try ServerUIRendererFixture.root(host)
            HostedPage.layoutTracked()
            let temperature = try XCTUnwrap(detail.nodes["weather-temperature"]?.view as? UKServerUIText)
            let condition = try XCTUnwrap(detail.nodes["weather-condition"]?.view as? UKServerUIText)
            XCTAssertEqual(temperature.accessibilityLabel, "Loading")
            XCTAssertEqual(temperature.traitCollection.preferredContentSizeCategory, .accessibilityExtraExtraExtraLarge)
            store.replaceAll([EntityState(entityId: "weather.demo_forecast", state: "snowy-rainy", attributes: ["temperature": .number(-2.5)])])
            let ready = await HostedPage.settle { temperature.accessibilityLabel == "-2°" && condition.accessibilityLabel == "Wintry Mix" }
            XCTAssertTrue(ready, "\(temperature.accessibilityLabel ?? "nil"); \(condition.accessibilityLabel ?? "nil")")
            XCTAssertTrue(temperature.isAccessibilityElement && condition.isAccessibilityElement)
            XCTAssertTrue(temperature.accessibilityTraits.contains(.staticText))
            store.apply([EntityState(entityId: "weather.demo_forecast", state: "partlycloudy")])
            let missing = await HostedPage.settle { temperature.accessibilityLabel == "--" && condition.accessibilityLabel == "Partly Cloudy" }
            XCTAssertTrue(missing)
            store.apply([EntityState(entityId: "weather.demo_forecast", state: "unavailable", attributes: ["temperature": .number(72)])])
            let unavailable = await HostedPage.settle { condition.accessibilityLabel == "Weather unavailable" }
            XCTAssertTrue(unavailable)
            XCTAssertEqual(temperature.accessibilityLabel, "--")
            XCTAssertTrue(detail.nodes["weather-temperature"]?.view === temperature)
            XCTAssertEqual(forecastCalls, 0)
        }
    }

    func testGenericHeroSharesForecastDemandAndRetainsItsAccessibleRangeDuringStaleDataAndFailure() async throws {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let bytes = try Data(contentsOf: ServerUIRendererFixture.corpus("reject/pending-weather-forecast-hero.json"))
        let fixture = try JSONDecoder().decode(JSONValue.self, from: bytes)
        let selected = try ServerUIRendererFixture.changing(fixture, path: "/document/navigation/initialPageId", to: "page-echo")
        let publication = try ServerUIRendererFixture.publication(
            ServerUIRendererFixture.changing(selected, path: "/document/navigation/tabs/0/pageId", to: "page-echo")
        )
        for width: CGFloat in [390, 466, 951, 1024] {
            let feed = WeatherHeroFeed()
            let reader = ServerUIWeatherReader(entityIds: ["weather.demo_forecast"], connected: { feed.connected }) { id, kind in
                feed.calls.append(kind)
                if feed.fail { throw CocoaError(.fileReadCorruptFile) }
                let entries: [JSONValue] = feed.populated && kind == .daily
                    ? [.object(["datetime": .string(Date.now.ISO8601Format()), "temperature": .number(72.5), "templow": .number(-2.5)])] : []
                return .object([id: .object(["forecast": .array(entries)])])
            }
            let store = EntityStore()
            store.replaceAll([EntityState(entityId: "weather.demo_forecast", state: "partlycloudy", attributes: ["temperature": .number(67)])])
            let host = try UKServerUIRenderer(publication: publication, context: UKContext(store: store),
                backdrop: ServerUIRendererFixture.backdrop(), weatherReader: reader)
            host.tabController.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            let window = HostedPage.show(host, size: CGSize(width: width, height: 844))
            defer { window.isHidden = true }
            let page = try ServerUIRendererFixture.root(host)
            let provider = try XCTUnwrap(host.bindings.weather["weather-demo"])
            let hero = try XCTUnwrap(page.nodes["weather-hero"]?.view as? UKServerUISection)
            let current = try XCTUnwrap(page.nodes["weather-current"]?.view as? UKStackView)
            let temperature = try XCTUnwrap(page.nodes["weather-temperature"]?.view as? UKServerUIText)
            let condition = try XCTUnwrap(page.nodes["weather-condition"]?.view as? UKServerUIText)
            let range = try XCTUnwrap(page.nodes["weather-range"]?.view as? UKServerUIText)
            let notice = try XCTUnwrap(page.nodes["weather-notice"]?.view as? UKServerUIText)
            XCTAssertEqual(provider.driver.forecasts.liveResources["Weather.consumers"], 1)
            XCTAssertEqual(temperature.accessibilityLabel, "67°")
            XCTAssertEqual(condition.accessibilityLabel, "Partly Cloudy")
            XCTAssertFalse(hero.isAccessibilityElement)
            XCTAssertEqual(notice.accessibilityLabel, "Loading forecast")
            XCTAssertTrue(range.isHidden)
            XCTAssertTrue(range.frame.isEmpty)
            XCTAssertTrue(feed.calls.isEmpty)
            feed.connected = true
            let empty = await HostedPage.settle { notice.accessibilityLabel == "No forecast" }
            XCTAssertTrue(empty)
            XCTAssertEqual(feed.calls.count, 2)
            feed.populated = true
            provider.driver.forecasts.update(revision: "today")
            let ready = await HostedPage.settle { !range.isHidden && notice.isHidden }
            XCTAssertTrue(ready)
            XCTAssertEqual(range.accessibilityLabel, "High: 73°  Low: -2°")
            XCTAssertTrue(range.isAccessibilityElement && range.accessibilityTraits.contains(.staticText))
            HostedPage.layoutTracked()
            XCTAssertEqual(current.members.map(\.id), ["weather-temperature", "weather-condition", "weather-range"])
            XCTAssertTrue(range.superview === current)
            for view in [temperature, condition, range] {
                XCTAssertFalse(view.frame.isEmpty)
                XCTAssertTrue(current.bounds.insetBy(dx: -1, dy: -1).contains(view.frame))
            }
            let legacy = UKWeatherHeroView()
            // Both measurements offer the content box inside the sheet's safe area.
            legacy.insetsLayoutMarginsFromSafeArea = false
            let legacyFit = UKFittingBox(legacy)
            legacyFit.accessibilityElementsHidden = true
            page.view.addSubview(legacyFit)
            defer { legacyFit.removeFromSuperview() }
            legacy.update(current: provider.current, today: provider.daily.forecasts.first)
            let texts = [temperature, condition, range]
            for category: UIContentSizeCategory in [.large, .accessibilityExtraExtraExtraLarge] {
                host.tabController.traitOverrides.preferredContentSizeCategory = category
                HostedPage.layoutTracked()
                let height = hero.gridHeight(forWidth: width)
                let legacyHeight = legacyFit.gridHeight(forWidth: width)
                let installed = hero.frame
                hero.frame.size = CGSize(width: width, height: height)
                hero.layoutIfNeeded()
                let labels = legacy.arrangedSubviews.compactMap { $0 as? UILabel }
                let context = "\(category.rawValue) at \(width) pt"
                XCTAssertEqual(height, legacyHeight, accuracy: 3, context)
                XCTAssertEqual(height, current.gridHeight(forWidth: width), "The hidden notice has no height or gap")
                XCTAssertEqual(current.bounds.width, width, accuracy: 0.5, context)
                for (text, label) in zip(texts, labels) {
                    XCTAssertEqual(text.drawnFont.pointSize, label.font.pointSize, accuracy: 1, context)
                    XCTAssertEqual(text.frame.midX, width / 2, accuracy: 0.5, context)
                }
                hero.frame = installed
                hero.layoutIfNeeded()
            }
            feed.connected = false
            let stale = await HostedPage.settle { notice.accessibilityLabel == "Saved forecast - offline" && !notice.isHidden }
            XCTAssertTrue(stale)
            XCTAssertTrue(notice.isDescendant(of: hero))
            XCTAssertEqual(range.accessibilityLabel, "High: 73°  Low: -2°")
            feed.fail = true
            feed.connected = true
            provider.driver.forecasts.update(revision: "failed")
            let failed = await HostedPage.settle { notice.accessibilityLabel == "Forecast unavailable" }
            XCTAssertTrue(failed)
            XCTAssertEqual(range.accessibilityLabel, "High: 73°  Low: -2°")
            XCTAssertTrue(page.nodes["weather-range"]?.view === range)
            try host.perform(.selectTab(tabId: "tab-beta"), from: page)
            let released = await HostedPage.settle { provider.driver.forecasts.liveResources["Weather.consumers"] == 0 }
            XCTAssertTrue(released)
            XCTAssertEqual(provider.driver.forecasts.liveResources["Weather.timer"], 0)
        }
    }

    func testGenericHourlyRepeatRetainsItsPageAndAccessibleCellsOnTheSharedForecastFeed() async throws {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let bytes = try Data(contentsOf: ServerUIRendererFixture.corpus("reject/pending-weather-hourly-repeat.json"))
        let fixture = try JSONDecoder().decode(JSONValue.self, from: bytes)
        let selected = try ServerUIRendererFixture.changing(fixture, path: "/document/navigation/initialPageId", to: "page-echo")
        let publication = try ServerUIRendererFixture.publication(
            ServerUIRendererFixture.changing(selected, path: "/document/navigation/tabs/0/pageId", to: "page-echo")
        )

        let feed = WeatherHeroFeed()
        let firstHour = Date.now.addingTimeInterval(3600)
        let reader = ServerUIWeatherReader(entityIds: ["weather.demo_forecast"], connected: { feed.connected }) { id, kind in
            feed.calls.append(kind)
            if feed.fail { throw CocoaError(.fileReadCorruptFile) }
            let entries: [JSONValue] = feed.populated && kind == .hourly ? (0..<24).map { hour in
                .object(["datetime": .string(firstHour.addingTimeInterval(Double(hour) * 3600).ISO8601Format()),
                         "temperature": .number(Double(18 + hour)), "condition": .string("sunny")])
            } : []
            return .object([id: .object(["forecast": .array(entries)])])
        }

        let store = EntityStore()
        func setWeather(unit: String) {
            store.replaceAll([EntityState(entityId: "weather.demo_forecast", state: "sunny", attributes: ["temperature_unit": .string(unit)])])
        }
        setWeather(unit: "°C")
        let host = try UKServerUIRenderer(publication: publication, context: UKContext(store: store),
            backdrop: ServerUIRendererFixture.backdrop(), weatherReader: reader)
        let window = HostedPage.show(host, size: HostedPage.inScene(HostedPage.phoneSize))
        defer { window.isHidden = true }
        let page = try ServerUIRendererFixture.root(host)
        let provider = try XCTUnwrap(host.bindings.weather["weather-demo"])
        let repeatView = try XCTUnwrap(page.nodes["forecast-hours"]?.view as? UKRepeatView)
        func shows(_ copy: String) -> Bool {
            HostedPage.descendants(of: repeatView).contains { ($0 as? UILabel)?.text == copy && !$0.isHidden }
        }

        XCTAssertEqual(provider.driver.forecasts.liveResources["Weather.consumers"], 1)
        XCTAssertTrue(feed.calls.isEmpty)
        XCTAssertTrue(shows("Loading hours"))
        XCTAssertEqual(repeatView.drawnCells.count, 6)
        XCTAssertTrue(repeatView.drawnCells.allSatisfy { $0.content.accessibilityElementsHidden })
        feed.connected = true
        let empty = await HostedPage.settle { shows("No hourly forecast") }
        XCTAssertTrue(empty)
        XCTAssertEqual(feed.calls.filter { $0 == .hourly }.count, 1)
        feed.fail = true
        provider.driver.forecasts.update(revision: "hourly-failed")
        let failed = await HostedPage.settle { shows("Hourly forecast failed") }
        XCTAssertTrue(failed)

        feed.fail = false
        feed.populated = true
        provider.driver.forecasts.update(revision: "hourly-ready")
        let ready = await HostedPage.settle { repeatView.drawnCells.first?.content.accessibilityLabel == "Now Sunny 18°C" }
        XCTAssertTrue(ready)
        XCTAssertFalse(shows("Loading hours"))
        XCTAssertFalse(shows("Hourly forecast failed"))
        let cells = repeatView.drawnCells
        XCTAssertEqual(cells.count, 24)
        let first = try XCTUnwrap(cells.first?.content)
        XCTAssertEqual(first.accessibilityLabel, "Now Sunny 18°C")
        XCTAssertTrue(first.isAccessibilityElement && first.accessibilityTraits.contains(.staticText))
        let second = try XCTUnwrap(cells.dropFirst().first?.content)
        XCTAssertEqual(second.accessibilityLabel, "\(WeatherDates.hour(firstHour.addingTimeInterval(3600))) Sunny 19°C")
        let pager = try XCTUnwrap(HostedPage.descendants(of: repeatView).compactMap { $0 as? UKPagedRowView }.first)
        XCTAssertGreaterThan(pager.pageCount, 1)
        pager.firstVisible = pager.firstIndex(ofPage: 1)
        let paged = await HostedPage.settle { pager.currentPage == 1 }
        XCTAssertTrue(paged)
        let position = pager.firstVisible

        feed.connected = false
        let stale = await HostedPage.settle { shows("Saved hours") }
        XCTAssertTrue(stale)
        setWeather(unit: "°F")
        let converted = await HostedPage.settle { first.accessibilityLabel == "Now Sunny 18°F" }
        XCTAssertTrue(converted)
        XCTAssertTrue(HostedPage.descendants(of: repeatView).contains { $0 === pager })
        XCTAssertEqual(repeatView.drawnCells.map(ObjectIdentifier.init), cells.map(ObjectIdentifier.init))
        XCTAssertEqual(pager.currentPage, 1)
        XCTAssertEqual(pager.firstVisible, position)
        XCTAssertEqual(provider.driver.forecasts.liveResources["Weather.consumers"], 1)

        try host.perform(.selectTab(tabId: "tab-beta"), from: page)
        let released = await HostedPage.settle { provider.driver.forecasts.liveResources["Weather.consumers"] == 0 }
        XCTAssertTrue(released)
        XCTAssertEqual(provider.driver.forecasts.liveResources["Weather.timer"], 0)
    }

    func testGenericBriefingKeepsOrderedSpeechAndWrapsBesideTheHazardAtLargeText() async throws {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let bytes = try Data(contentsOf: ServerUIRendererFixture.corpus("reject/pending-weather-briefing-repeat.json"))
        let fixture = try JSONDecoder().decode(JSONValue.self, from: bytes)
        let selected = try ServerUIRendererFixture.changing(fixture, path: "/document/navigation/initialPageId", to: "page-echo")
        let publication = try ServerUIRendererFixture.publication(
            ServerUIRendererFixture.changing(selected, path: "/document/navigation/tabs/0/pageId", to: "page-echo")
        )
        let feed = WeatherHeroFeed()
        let reader = ServerUIWeatherReader(entityIds: ["weather.demo_forecast"], connected: { feed.connected }) { id, kind in
            feed.calls.append(kind)
            let day: [JSONValue] = kind == .daily ? [.object([
                "datetime": .string(Date.now.ISO8601Format()), "condition": .string("sunny"),
                "temperature": .number(feed.populated ? 82 : 108), "templow": .number(73), "wind_speed": .number(18)
            ])] : []
            return .object([id: .object(["forecast": .array(day)])])
        }
        let store = EntityStore()
        store.replaceAll([EntityState(entityId: "weather.demo_forecast", state: "partlycloudy", attributes: ["temperature_unit": .string("°F")])])
        let host = try UKServerUIRenderer(publication: publication, context: UKContext(store: store),
                                         backdrop: ServerUIRendererFixture.backdrop(), weatherReader: reader)
        let window = HostedPage.show(host, size: CGSize(width: 390, height: 844))
        defer { window.isHidden = true }
        let page = try ServerUIRendererFixture.root(host)
        let weather = try XCTUnwrap(host.bindings.weather["weather-demo"])
        let root = try XCTUnwrap(page.nodes["weather-briefing"]?.view as? UKStackView)
        let repeatView = try XCTUnwrap(page.nodes["briefing-narrative"]?.view as? UKRepeatView)
        let headline = try XCTUnwrap(page.nodes["briefing-headline"]?.view as? UKServerUIText)
        let caption = try XCTUnwrap(page.nodes["briefing-caption"]?.view as? UKServerUIText)
        let glyph = try XCTUnwrap(page.nodes["briefing-condition"]?.view as? UKSymbolPartView)
        let hazard = try XCTUnwrap(page.nodes["briefing-alert"]?.view as? UKSymbolPartView)
        let notice = try XCTUnwrap(page.nodes["briefing-notice"]?.view as? UKServerUIText)
        XCTAssertEqual(weather.driver.forecasts.liveResources["Weather.consumers"], 1)
        XCTAssertEqual(headline.accessibilityLabel, "Partly Cloudy")
        XCTAssertEqual(notice.accessibilityLabel, "Loading forecast")
        XCTAssertFalse(glyph.isHidden)
        XCTAssertTrue(hazard.isHidden)
        XCTAssertEqual(repeatView.drawnCells.map(\.content.accessibilityLabel), [WeatherCopy.text("briefing.unavailable")])
        XCTAssertTrue(feed.calls.isEmpty)
        feed.connected = true
        let populated = await HostedPage.settle { headline.accessibilityLabel == "Extreme Heat" && repeatView.drawnCells.count > 1 }
        XCTAssertTrue(populated)
        let frozen = try XCTUnwrap(weather.briefing)
        XCTAssertEqual(feed.calls.count, 2)
        XCTAssertEqual(Set(feed.calls), Set(WeatherForecastKind.allCases))
        let rows = repeatView.drawnCells
        XCTAssertEqual(rows.map(\.content.accessibilityLabel), frozen.sentences.map { WeatherBriefingRenderer.render($0) })
        XCTAssertEqual(caption.accessibilityLabel, "Today")
        XCTAssertTrue(headline.accessibilityTraits.contains(.header))
        XCTAssertTrue(glyph.isHidden)
        XCTAssertFalse(hazard.isHidden)
        XCTAssertFalse(hazard.isAccessibilityElement)
        XCTAssertEqual(hazard.name, "thermometer.sun.fill")
        XCTAssertEqual(hazard.applied?.rendering, .monochrome)
        XCTAssertEqual(hazard.applied?.tint, ServerUIInk(.init(rgb: .init(red: 255, green: 153, blue: 61))))
        XCTAssertTrue(notice.isHidden)
        let legacy = UKWeatherBriefingPanel()
        let legacyFit = UKFittingBox(legacy)
        legacyFit.accessibilityElementsHidden = true
        page.view.addSubview(legacyFit)
        defer { legacyFit.removeFromSuperview() }
        for category: UIContentSizeCategory in [.large, .accessibilityExtraExtraExtraLarge] {
            host.tabController.traitOverrides.preferredContentSizeCategory = category
            HostedPage.layoutTracked()
            legacy.update(briefing: frozen, current: weather.current, night: weather.sun?.isNight ?? false)
            let elements = try XCTUnwrap(legacy.accessibilityElements)
            let legacyCaption = try XCTUnwrap(elements.first as? UILabel)
            let legacyHeadline = try XCTUnwrap(elements.dropFirst().first as? UILabel)
            let legacyRows = try XCTUnwrap(elements.last as? UIStackView).arrangedSubviews
            XCTAssertEqual(legacyRows.map(\.accessibilityLabel), rows.map(\.content.accessibilityLabel))
            XCTAssertEqual(caption.drawnFont.pointSize, legacyCaption.font.pointSize, accuracy: 1)
            XCTAssertEqual(headline.drawnFont.pointSize, legacyHeadline.font.pointSize, accuracy: 1)
            let installed = root.frame
            for width: CGFloat in [390, 466, 951, 1024] {
                let context = "\(category.rawValue) at \(width) pt"
                root.frame.size = CGSize(width: width, height: root.gridHeight(forWidth: width))
                root.layoutIfNeeded()
                legacyFit.frame.size = CGSize(width: width, height: legacyFit.gridHeight(forWidth: width))
                legacyFit.layoutIfNeeded()
                let frames = ([caption, headline] as [UIView] + rows.map(\.content)).map { $0.convert($0.bounds, to: root) }
                XCTAssertTrue(zip(frames, frames.dropFirst()).allSatisfy { $0.maxY <= $1.minY }, context)
                XCTAssertTrue(frames.allSatisfy { !$0.isEmpty && root.bounds.contains($0) }, context)
                XCTAssertGreaterThan(hazard.bounds.width, 20, context)
                var legacyWrappingAdjustment: CGFloat = 0
                for (cell, legacyRow) in zip(rows, legacyRows) {
                    let row = try XCTUnwrap(cell.content as? UKStackView)
                    let bullet = try XCTUnwrap(row.members.first?.view as? UKServerUIText)
                    let sentence = try XCTUnwrap(row.members.last?.view as? UKServerUIText)
                    let legacySentence = try XCTUnwrap((legacyRow as? UIStackView)?.arrangedSubviews.last as? UILabel)
                    XCTAssertTrue(row.isAccessibilityElement && row.accessibilityTraits.contains(.staticText), context)
                    XCTAssertGreaterThan(bullet.bounds.width, 0, context)
                    XCTAssertEqual(bullet.frame.minY, sentence.frame.minY, accuracy: 0.5, context)
                    XCTAssertGreaterThanOrEqual(sentence.bounds.height, sentence.gridHeight(forWidth: sentence.bounds.width), context)
                    XCTAssertEqual(sentence.drawnFont.pointSize, legacySentence.font.pointSize, accuracy: 1, context)
                    XCTAssertEqual(sentence.bounds.width, legacySentence.bounds.width, accuracy: 1, context)
                    // Auto Layout can round widths onto different pixel boundaries or undersize a wrapping label.
                    let legacyReadingHeight = ceil(legacySentence.sizeThatFits(CGSize(width: sentence.bounds.width, height: .greatestFiniteMagnitude)).height)
                    XCTAssertEqual(row.bounds.height, legacyReadingHeight, accuracy: 1, "\(context); \(legacySentence.text ?? "")")
                    legacyWrappingAdjustment += legacyReadingHeight - legacyRow.bounds.height
                }
                XCTAssertEqual(root.bounds.height, legacyFit.bounds.height + legacyWrappingAdjustment, accuracy: 5, context)
            }
            root.frame = installed
            root.layoutIfNeeded()
        }
        feed.populated = true
        weather.driver.forecasts.update(revision: "later-forecast")
        let refreshed = await HostedPage.settle { weather.daily.forecasts.first?.temperature == 82 }
        XCTAssertTrue(refreshed)
        XCTAssertEqual(feed.calls.count, 4)
        XCTAssertEqual(weather.briefing, frozen)
        XCTAssertEqual(rows.count, repeatView.drawnCells.count)
        XCTAssertTrue(zip(rows, repeatView.drawnCells).allSatisfy { $0 === $1 })
        feed.connected = false
        let stale = await HostedPage.settle { !notice.isHidden && notice.accessibilityLabel == "Saved forecast - offline" }
        XCTAssertTrue(stale)
        XCTAssertEqual(rows.count, repeatView.drawnCells.count)
        XCTAssertTrue(zip(rows, repeatView.drawnCells).allSatisfy { $0 === $1 })
        try host.perform(.selectTab(tabId: "tab-beta"), from: page)
        let released = await HostedPage.settle { weather.driver.forecasts.liveResources["Weather.consumers"] == 0 }
        XCTAssertTrue(released)
        XCTAssertEqual(weather.driver.forecasts.liveResources["Weather.timer"], 0)
    }

    func testStatusOpensTheConfiguredOverviewPushesDetailAndReturnsWithoutSendingACommand() throws {
        let caller = HostedCaller(), (host, window, root) = try makeHost(caller: caller)
        defer { window.isHidden = true }
        let chip = try XCTUnwrap(root.nodes["fixture-chip"]?.view as? UKStatusChipView)
        XCTAssertEqual(chip.accessibilityLabel, "Study lights, All Off")
        XCTAssertTrue(chip.accessibilityTraits.contains(.button))
        chip.sendActions(for: .touchUpInside)
        HostedPage.until { host.modal?.presentingViewController != nil && host.modal?.transitionCoordinator == nil }
        let modal = try XCTUnwrap(host.modal)
        let overview = try XCTUnwrap(modal.topViewController as? UKServerUIPage)
        let room = try XCTUnwrap(overview.nodes["fixture-room"]?.view as? UKGlassTileView)
        XCTAssertTrue(room.accessibilityActivate())
        HostedPage.until { modal.transitionCoordinator == nil }
        let detail = try XCTUnwrap(modal.topViewController as? UKServerUIPage)
        XCTAssertEqual(detail.surfaceID, "fixture-detail")
        XCTAssertNotNil(detail.nodes["fixture-light"])
        XCTAssertTrue(detail.accessibilityPerformEscape())
        HostedPage.until { modal.transitionCoordinator == nil }
        XCTAssertTrue(modal.topViewController === overview)
        try host.perform(.dismiss(scope: .currentModal), from: overview)
        HostedPage.until { host.modal == nil }
        XCTAssertTrue(root.nodes["fixture-chip"]?.view === chip)
        XCTAssertTrue(caller.calls.isEmpty, "Navigation does not invoke a lighting intent")
    }

    func testLiveStatusAndAX5ReuseTheChipRailAndWeatherSource() throws {
        let (host, window, root) = try makeHost(caller: HostedCaller())
        defer { window.isHidden = true }
        let chip = try XCTUnwrap(root.nodes["fixture-chip"]?.view as? UKStatusChipView)
        let rail = try XCTUnwrap(root.nodes["fixture-rail"]?.view as? UKChipRailView)
        let source = try XCTUnwrap(host.bindings.weather["fixture-weather"])
        host.pageContext.store.apply([EntityState(entityId: "light.demo_study", state: "on")])
        HostedPage.until { chip.accessibilityLabel == "Study lights, 1 On" }
        window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        HostedPage.layoutTracked()
        XCTAssertEqual(rail.mode, .wrap)
        XCTAssertTrue(root.nodes["fixture-chip"]?.view === chip)
        XCTAssertTrue(root.nodes["fixture-rail"]?.view === rail)
        host.bindings.apply(host.publication.document.dataSources)
        XCTAssertTrue(host.bindings.weather["fixture-weather"] === source)
        XCTAssertEqual(chip.accessibilityLabel, "Study lights, 1 On")
        XCTAssertGreaterThan(chip.frame.height, 0)
    }

    func testNetworkLifetimeBlocksControlRetargetAndTitleReplacementAfterOverlayExpiry() async throws {
        let caller = HomeHostedHeldCaller()
        var base = try json()
        let capabilities = Set(try XCTUnwrap(base["capabilities"]?.array).compactMap(\.string) + ["sh.room-light-power@1"])
        base = try ServerUIRendererFixture.changing(base, path: "/capabilities", to: .array(capabilities.sorted().map(JSONValue.string)))
        base = try ServerUIRendererFixture.changing(base, path: "/document/dataSources/0/inputs/format", to: .string("room"))
        base = try ServerUIRendererFixture.changing(base, path: "/document/modals/0/components/0/children/0/props/powerSourceId", to: .string("fixture-light-source"))
        let (host, window, _) = try makeHost(caller: caller, value: base)
        defer { window.isHidden = true; caller.finish() }
        let light = try XCTUnwrap(host.bindings.lights["fixture-light-source"])
        let task = try light.perform(LightControl.power("light.demo_study", on: true))
        await caller.waitForStart()
        light.actions.overlay.reset("light.demo_study")
        XCTAssertTrue(light.hasPendingIntent)
        let retargeted = try ServerUIRendererFixture.changing(
            ServerUIRendererFixture.changing(base, path: "/document/dataSources/0/inputs/entityIds/0/value", to: .string("light.demo_other")),
            path: "/document/dataSources/2/inputs/entityId/value", to: .string("light.demo_other")
        )
        let renamed = try ServerUIRendererFixture.changing(
            base, path: "/document/modals/0/components/0/children/0/title", to: .string("Changed while in flight")
        )
        for candidateJSON in [retargeted, renamed] {
            let candidate = try publication(candidateJSON)
            XCTAssertThrowsError(try host.validateUpdate(candidate)) {
                XCTAssertEqual(($0 as? UKServerUIRendererError)?.code, .interactionBlocked)
            }
        }
        caller.finish()
        await task.value
        XCTAssertEqual(caller.target, "light.demo_study")
    }

    func testPublicationReplacesAReusedIDWithItsNewControlFamilyAndRetainsUnchangedChildren() throws {
        let (host, window, root) = try makeHost(caller: HostedCaller())
        defer { window.isHidden = true }
        let oldRail = try XCTUnwrap(root.nodes["fixture-rail"]?.view as? UKChipRailView)
        let chip = try XCTUnwrap(root.nodes["fixture-chip"]?.view)
        let weather = try XCTUnwrap(root.nodes["fixture-summary"]?.view)
        var candidate = try json()
        var components = try XCTUnwrap(candidate["document"]?["pages"]?.array?.first?["components"]?.array)
        let movedRail = try ServerUIRendererFixture.changing(components[0], path: "/id", to: .string("moved-rail"))
        components[0] = .object([
            "id": .string("fixture-rail"), "title": .string("Replacement row"), "type": .string("row"),
            "layout": .object(["span": .number(1)]),
            "props": .object([
                "primary": .object(["type": .string("literal"), "value": .string("Replacement content")]),
                "secondary": .object(["type": .string("literal"), "value": .string("")]),
                "value": .object(["type": .string("literal"), "value": .string("Ready")]),
                "accessory": .string("none"), "loadingText": .string("Loading"),
                "unavailableText": .string("Unavailable"),
            ]),
        ])
        components.append(movedRail)
        candidate = try ServerUIRendererFixture.changing(candidate, path: "/document/pages/0/components", to: .array(components))
        let capabilities = (host.publication.capabilities + ["sh.rows@1"]).sorted().map(JSONValue.string)
        candidate = try ServerUIRendererFixture.changing(candidate, path: "/capabilities", to: .array(capabilities))
        candidate = try ServerUIRendererFixture.changing(candidate, path: "/revision", to: .number(2))
        try host.apply(publication: publication(candidate), backdrop: ServerUIRendererFixture.backdrop())
        HostedPage.layoutTracked()

        let row = try XCTUnwrap(root.nodes["fixture-rail"]?.view as? UKServerUIRow)
        XCTAssertTrue(HostedPage.labels(in: row).contains("Replacement content"))
        XCTAssertNil(oldRail.window)
        XCTAssertTrue(root.nodes["fixture-chip"]?.view === chip)
        XCTAssertTrue(root.nodes["fixture-summary"]?.view === weather)

        candidate = try ServerUIRendererFixture.changing(candidate,
            path: "/document/pages/0/components/0/props/primary/value", to: .string("Updated content"))
        candidate = try ServerUIRendererFixture.changing(candidate, path: "/revision", to: .number(3))
        try host.apply(publication: publication(candidate), backdrop: ServerUIRendererFixture.backdrop())
        XCTAssertTrue(root.nodes["fixture-rail"]?.view === row)
        XCTAssertTrue(HostedPage.labels(in: row).contains("Updated content"))
    }

    func testVisibleWeatherPoliciesCannotDiscardPagingStateDuringPublication() throws {
        let (host, window, _) = try makeHost(caller: HostedCaller())
        defer { window.isHidden = true }
        let value = try ServerUIRendererFixture.changing(json(), path: "/document/pages/0/components/1/props/compactHours", to: .number(4))
        XCTAssertThrowsError(try host.validateUpdate(publication(value))) {
            XCTAssertEqual(($0 as? UKServerUIRendererError)?.code, .interactionBlocked)
        }
    }

    func testWeatherModeResetsOnlyAfterAnOptedInPresentationActuallyEnds() throws {
        for scoped in [false, true] {
            let value = try weatherModeFixture(scoped: scoped)
            let caller = HostedCaller()
            let (host, window, root) = try makeHost(caller: caller, value: value, includeDaily: true)
            defer { window.isHidden = true }
            let source = try XCTUnwrap(host.bindings.weather["fixture-weather"])
            let sheet = try openWeather("fixture-forecast", host: host, from: root)
            let picker = try weatherPicker(in: sheet, id: "fixture-hourly")
            XCTAssertEqual(picker.selectedSegmentIndex, 1, "Conditions is authored second")
            picker.selectedSegmentIndex = 0
            picker.sendActions(for: .valueChanged)
            XCTAssertTrue(HostedPage.until { HostedPage.labels(in: sheet.view).contains { $0.contains("Gusts") } })
            let daily = try XCTUnwrap(sheet.nodes["fixture-daily"]?.view)
            XCTAssertTrue(HostedPage.until {
                HostedPage.descendants(of: daily).contains { $0.accessibilityLabel?.contains(" wind ") == true }
            }, "The same hourly selection drives the daily rows")

            if scoped {
                try host.perform(.push(.init(pageId: "fixture-forecast-level", arguments: .init(),
                                             origin: .sender, duplicate: .reuseNearest)), from: sheet)
                XCTAssertTrue(HostedPage.until {
                    let top = host.modal?.topViewController as? UKServerUIPage
                    return top?.surfaceID == "fixture-forecast-level" && host.modal?.transitionCoordinator == nil
                })
                let level = try XCTUnwrap(host.modal?.topViewController as? UKServerUIPage)
                XCTAssertEqual(try weatherPicker(in: level, id: "fixture-hourly-level").selectedSegmentIndex, 0,
                               "The pushed panel shares Wind rather than using its own initial Precipitation")
                try host.perform(.back, from: level)
                XCTAssertTrue(HostedPage.until {
                    host.modal?.topViewController === sheet && host.modal?.transitionCoordinator == nil
                })
            }
            let revised = try ServerUIRendererFixture.changing(value, path: "/revision", to: .number(2))
            let next = try publication(revised)
            XCTAssertThrowsError(try host.validateUpdate(next)) {
                XCTAssertEqual(($0 as? UKServerUIRendererError)?.code, .interactionBlocked,
                               "The existing open-sheet publication guard still applies")
            }
            host.pageContext.store.apply([EntityState(entityId: "weather.demo_forecast", state: "rainy",
                                                       attributes: ["wind_speed_unit": "km/h"])])
            XCTAssertTrue(HostedPage.until { HostedPage.labels(in: sheet.view).contains("Speed (km/h) · Gusts") })
            XCTAssertEqual(picker.selectedSegmentIndex, 0, "Live state and a blocked revision do not reset Wind")
            XCTAssertTrue(try weatherPicker(in: sheet, id: "fixture-hourly") === picker)
            XCTAssertTrue(host.bindings.weather["fixture-weather"] === source)

            try host.perform(.dismiss(scope: .currentModal), from: sheet)
            XCTAssertTrue(HostedPage.until { host.modal == nil })
            try host.apply(publication: next, backdrop: ServerUIRendererFixture.backdrop())
            if scoped {
                let other = try openWeather("fixture-other-forecast", host: host, from: root)
                XCTAssertEqual(try weatherPicker(in: other, id: "fixture-hourly-other").selectedSegmentIndex, 2,
                               "A separate modal using the same forecast starts at its own authored mode")
                try host.perform(.dismiss(scope: .currentModal), from: other)
                XCTAssertTrue(HostedPage.until { host.modal == nil })
            }
            let reopened = try openWeather("fixture-forecast", host: host, from: root)
            XCTAssertNotEqual(reopened.presentationID, sheet.presentationID)
            XCTAssertEqual(try weatherPicker(in: reopened, id: "fixture-hourly").selectedSegmentIndex, scoped ? 1 : 0)
            XCTAssertTrue(host.bindings.weather["fixture-weather"] === source, "The shared forecast source survives both presentations")
            if scoped {
                let reopenedPicker = try weatherPicker(in: reopened, id: "fixture-hourly")
                reopenedPicker.selectedSegmentIndex = 0
                reopenedPicker.sendActions(for: .valueChanged)
                let modal = try XCTUnwrap(host.modal)
                let presentation = try XCTUnwrap(modal.presentationController)
                let presenter = try XCTUnwrap(modal.presentingViewController)
                presenter.dismiss(animated: false)
                XCTAssertTrue(HostedPage.until { modal.presentingViewController == nil })
                // UIKit reports the completed swipe only after the sheet goes away.
                presentation.delegate?.presentationControllerDidDismiss?(presentation)
                XCTAssertTrue(HostedPage.until { host.modal == nil })
                let afterSwipe = try openWeather("fixture-forecast", host: host, from: root)
                XCTAssertEqual(try weatherPicker(in: afterSwipe, id: "fixture-hourly").selectedSegmentIndex, 1)
            }
            XCTAssertTrue(caller.calls.isEmpty)
            HostedPage.hideTracked()
        }
    }

    func testAnAdaptiveWeatherPresentationKeepsWindBetweenTheColumnAndSheet() throws {
        var value = try weatherModeFixture(scoped: true)
        let change = ServerUIRendererFixture.changing
        value = try change(value, "/document/pages/0/navigation", .object([
            "type": .string("navigation-columns"), "placeholder": .string("Select an Item"),
            "standalone": .bool(false), "onDemand": .bool(true)
        ]))
        value = try change(value, "/document/modals/1/presentation/adaptive", .bool(true))
        let capabilities = try XCTUnwrap(value["capabilities"]?.array?.compactMap(\.string))
        value = try change(value, "/capabilities", .array(
            (capabilities + ["sh.adaptive-presentation@1", "sh.navigation-columns@1"]).sorted().map(JSONValue.string)))
        let (host, window, root) = try makeHost(caller: HostedCaller(), value: value)
        defer { window.isHidden = true }
        window.frame.size = HostedPage.splitSize
        func useWidth(_ width: UIUserInterfaceSizeClass) {
            host.setOverrideTraitCollection(UITraitCollection(horizontalSizeClass: width), forChild: host.tabController)
            HostedPage.layoutTracked()
            host.columnGeometryChanged()
        }
        useWidth(.regular)
        XCTAssertTrue(HostedPage.until { root.wantsColumns })
        try host.perform(.present(modalId: "fixture-forecast", arguments: .init(), ifPresented: .reject), from: root)
        let column = {
            root.columns?.entries.last?.controller as? UKServerUIPage
        }
        XCTAssertTrue(HostedPage.until { column()?.presentationID != nil && root.columns?.isTransitioning == false })
        let page = try XCTUnwrap(column())
        let picker = try weatherPicker(in: page, id: "fixture-hourly")
        picker.selectedSegmentIndex = 0
        picker.sendActions(for: .valueChanged)
        XCTAssertTrue(HostedPage.until { HostedPage.labels(in: page.view).contains { $0.contains("Gusts") } })

        let revised = try change(value, "/revision", .number(2))
        try host.apply(publication: publication(revised), backdrop: ServerUIRendererFixture.backdrop())
        XCTAssertTrue(column() === page)
        XCTAssertEqual(try weatherPicker(in: page, id: "fixture-hourly").selectedSegmentIndex, 0)

        useWidth(.compact)
        XCTAssertTrue(HostedPage.until {
            host.modal?.topViewController === page && host.modal?.presentingViewController != nil
                && host.modal?.transitionCoordinator == nil
        })
        XCTAssertEqual(try weatherPicker(in: page, id: "fixture-hourly").selectedSegmentIndex, 0)
        useWidth(.regular)
        XCTAssertTrue(HostedPage.until { host.modal == nil && column() === page && root.columns?.isTransitioning == false })
        XCTAssertEqual(try weatherPicker(in: page, id: "fixture-hourly").selectedSegmentIndex, 0)
    }

    private func weatherModeFixture(scoped: Bool) throws -> JSONValue {
        var value = try json()
        guard scoped else { return value }
        let change = ServerUIRendererFixture.changing
        value = try change(value, "/document/modals/1/presentation/weatherModeScope", .string("presentation"))
        var modals = try XCTUnwrap(value["document"]?["modals"]?.array)
        var alternate = try change(modals[1], "/id", .string("fixture-other-forecast"))
        let hourly = try XCTUnwrap(alternate["components"]?.array?.first)
        let precipitation = try change(hourly, "/props/initialMode", .string("precipitation"))
        alternate = try change(alternate, "/components", .array([try change(precipitation, "/id", .string("fixture-hourly-other"))]))
        modals.append(alternate)
        var level: [String: JSONValue] = try XCTUnwrap({
            if case .object(let fields) = alternate { return fields }
            return nil
        }())
        level.removeValue(forKey: "presentation")
        level["id"] = "fixture-forecast-level"
        level["components"] = .array([try change(precipitation, "/id", .string("fixture-hourly-level"))])
        value = try change(value, "/document/modals", .array(modals))
        value = try change(value, "/document/levels", .array([.object(level)]))
        let capabilities = try XCTUnwrap(value["capabilities"]?.array?.compactMap(\.string))
        return try change(value, "/capabilities",
                          .array((capabilities + ["sh.weather-mode-scope@1", ServerUIGlobalChrome.sheetLevels]).sorted().map(JSONValue.string)))
    }

    private func weatherPicker(in page: UKServerUIPage, id: String) throws -> UISegmentedControl {
        let node = try XCTUnwrap(page.nodes[id]?.view)
        return try XCTUnwrap(HostedPage.descendants(of: node).compactMap { $0 as? UISegmentedControl }.first)
    }

    private func openWeather(_ id: String, host: UKServerUIRenderer, from root: UKServerUIPage) throws -> UKServerUIPage {
        try host.perform(.present(modalId: id, arguments: .init(), ifPresented: .reject), from: root)
        XCTAssertTrue(HostedPage.until { host.modal?.presentingViewController != nil && host.modal?.transitionCoordinator == nil })
        return try XCTUnwrap(host.modal?.topViewController as? UKServerUIPage)
    }

    func testWeatherGroundFollowsWeatherAndSunBehindTheSameAccessibleSheet() throws {
        let baseline = try json()
        let ground = "/document/modals/1/layout/ground"
        let scene: JSONValue = .object(["type": .string("scene"), "preset": .string("weather-atmosphere@1"),
                                       "sourceId": .string("fixture-weather")])
        var value = try ServerUIRendererFixture.changing(baseline, path: ground, to: scene)
        let capabilities = (try publication().capabilities + ["sh.surface-ground@1"]).sorted()
        value = try ServerUIRendererFixture.changing(value, path: "/capabilities", to: .array(capabilities.map(JSONValue.string)))
        let caller = HostedCaller()
        let (host, window, root) = try makeHost(caller: caller, value: value)
        defer { window.isHidden = true }
        let store = host.pageContext.store
        store.apply([EntityState(entityId: "weather.demo_forecast", state: "sunny"),
                     EntityState(entityId: "sun.demo_sun", state: "above_horizon")])
        let summary = try XCTUnwrap(root.nodes["fixture-summary"]?.view)
        let openForecast = try XCTUnwrap(HostedPage.descendants(of: summary).first {
            $0.accessibilityIdentifier == "home.weather.card"
        } as? UIControl)
        openForecast.sendActions(for: .touchUpInside)
        XCTAssertTrue(HostedPage.until { host.modal?.presentingViewController != nil && host.modal?.transitionCoordinator == nil })
        let page = try XCTUnwrap(host.modal?.topViewController as? UKServerUIPage)
        let atmosphere = try XCTUnwrap(page.weatherAtmosphere)
        let hourly = try XCTUnwrap(page.nodes["fixture-hourly"]?.view)
        let scroll = try XCTUnwrap(page.pageScroll)
        HostedPage.layoutTracked()
        XCTAssertTrue(page.view.subviews.first === atmosphere, "The rail and forecast content stay above the full-bleed ground.")
        XCTAssertEqual(atmosphere.frame, page.view.bounds)
        XCTAssertTrue(atmosphere.accessibilityElementsHidden)
        XCTAssertFalse(atmosphere.isAccessibilityElement)
        XCTAssertFalse(atmosphere.isUserInteractionEnabled)
        XCTAssertEqual(atmosphere.scene, .sunny)
        XCTAssertEqual(page.view.backgroundColor, atmosphere.baseColor)

        store.apply([EntityState(entityId: "sun.demo_sun", state: "below_horizon")])
        XCTAssertTrue(HostedPage.until { atmosphere.scene == .night })
        XCTAssertEqual(page.view.backgroundColor, atmosphere.baseColor)
        let normalGround = atmosphere.baseColor
        page.traitOverrides.accessibilityContrast = .high
        XCTAssertTrue(HostedPage.until { atmosphere.baseColor != normalGround })
        XCTAssertEqual(page.view.backgroundColor, atmosphere.baseColor)
        store.apply([EntityState(entityId: "weather.demo_forecast", state: "rainy")])
        XCTAssertTrue(HostedPage.until { atmosphere.scene == .rain })
        XCTAssertEqual(page.view.backgroundColor, atmosphere.baseColor)
        store.apply([EntityState(entityId: "weather.demo_forecast", state: "unavailable")])
        XCTAssertTrue(HostedPage.until { atmosphere.scene == .neutral })
        XCTAssertTrue(host.modal?.topViewController === page)
        XCTAssertTrue(page.weatherAtmosphere === atmosphere)
        XCTAssertTrue(page.nodes["fixture-hourly"]?.view === hourly)
        XCTAssertTrue(page.pageScroll === scroll)
        XCTAssertTrue(caller.calls.isEmpty)

        try host.perform(.dismiss(scope: .currentModal), from: page)
        XCTAssertTrue(HostedPage.until { host.modal == nil })
        XCTAssertTrue(atmosphere.isHidden)
        let lights = try XCTUnwrap(root.nodes["fixture-chip"]?.view as? UKStatusChipView)
        lights.sendActions(for: .touchUpInside)
        XCTAssertTrue(HostedPage.until { host.modal?.presentingViewController != nil && host.modal?.transitionCoordinator == nil })
        let overview = try XCTUnwrap(host.modal?.topViewController as? UKServerUIPage)
        XCTAssertNil(overview.weatherAtmosphere)
    }

    func testExtractedWeatherCardSpeaksAuthoredEmptyCopyAndKeepsItsHeaderAction() throws {
        let card = UKWeatherCardContentView(isNarrow: false, onOpen: nil)
        card.emptyLabel = "No synthetic forecast"
        card.openLabel = "Inspect synthetic forecast."
        var opened = 0
        card.onOpen = { opened += 1 }
        let current = WeatherCurrent(entity: EntityState(entityId: "weather.demo_forecast", state: "rainy",
                                                        attributes: ["temperature": .number(18), "temperature_unit": .string("°C")]))
        card.apply(current: current, night: false, feed: WeatherForecastFeed(phase: .empty), today: nil, briefing: nil)
        let button = try XCTUnwrap(HostedPage.descendants(of: card).first { $0.accessibilityIdentifier == "home.weather.card" } as? UIControl)
        XCTAssertTrue(button.accessibilityTraits.contains(.button))
        XCTAssertTrue(button.accessibilityLabel?.contains("Inspect synthetic forecast.") == true)
        XCTAssertTrue(HostedPage.labels(in: card).contains("No synthetic forecast"))
        button.sendActions(for: .touchUpInside)
        XCTAssertEqual(opened, 1)
        card.onOpen = nil
        card.apply(current: current, night: false, feed: WeatherForecastFeed(phase: .empty), today: nil, briefing: nil)
        XCTAssertTrue(button.accessibilityTraits.contains(.staticText))
    }

    func testWeatherCardRetainsHoursAcrossHeaderAndForecastMetadataUpdates() throws {
        let card = UKWeatherCardContentView(isNarrow: false, onOpen: nil)
        let controller = UIViewController()
        controller.view = card
        let window = HostedPage.show(controller, size: HostedPage.inScene(HostedPage.phoneSize))
        defer { window.isHidden = true }
        let forecasts = [WeatherForecast(condition: "sunny", temperature: 18)]
        var current = WeatherCurrent(condition: "sunny", temperature: 18, temperatureUnit: "°C")
        func apply(_ forecasts: [WeatherForecast], updatedAt: Date) {
            card.apply(current: current, night: false, feed: .init(forecasts: forecasts, phase: .ready, updatedAt: updatedAt),
                       today: nil, briefing: nil)
            HostedPage.layoutTracked()
        }
        func firstHour() throws -> UIView {
            try XCTUnwrap(HostedPage.descendants(of: card).first { $0.accessibilityIdentifier == "home.weather.hour.0" })
        }

        apply(forecasts, updatedAt: Date(timeIntervalSince1970: 1))
        let original = try firstHour()
        current = WeatherCurrent(condition: "rainy", temperature: 20, temperatureUnit: "°C")
        apply(forecasts, updatedAt: Date(timeIntervalSince1970: 2))
        XCTAssertTrue(try firstHour() === original, "The same hourly forecast keeps its accessibility element.")
        let header = try XCTUnwrap(HostedPage.descendants(of: card).first { $0.accessibilityIdentifier == "home.weather.card" })
        XCTAssertTrue(header.accessibilityLabel?.contains("20°C") == true)

        current.temperatureUnit = "°F"
        apply(forecasts, updatedAt: Date(timeIntervalSince1970: 3))
        let fahrenheit = try firstHour()
        XCTAssertTrue(fahrenheit.accessibilityLabel?.contains("18°F") == true)
        apply([WeatherForecast(condition: "cloudy", temperature: 65)], updatedAt: Date(timeIntervalSince1970: 4))
        XCTAssertTrue(try firstHour().accessibilityLabel?.contains("65°F") == true)
    }

    /// The Studio-authored card borrows the same forecast and opens the same sheet without taking over the pager.
    func testAuthoredSummaryMatchesTheWeatherCardAndKeepsItsPager() async throws {
        UKMotion.reduceMotionOverride = true
        defer { UKMotion.reduceMotionOverride = nil }
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let bytes = try Data(contentsOf: ServerUIRendererFixture.corpus("reject/pending-weather-summary-card-editable.json"))
        let fixture = try JSONDecoder().decode(JSONValue.self, from: bytes)
        let selected = try ServerUIRendererFixture.changing(fixture, path: "/document/navigation/initialPageId", to: "page-echo")
        let publication = try ServerUIRendererFixture.publication(
            ServerUIRendererFixture.changing(selected, path: "/document/navigation/tabs/0/pageId", to: "page-echo"))
        let feed = WeatherHeroFeed()
        let firstHour = Date.now.addingTimeInterval(3600)
        let reader = ServerUIWeatherReader(entityIds: ["weather.demo_forecast"], connected: { feed.connected }) { id, kind in
            feed.calls.append(kind)
            if feed.fail { throw CocoaError(.fileReadCorruptFile) }
            let entries: [JSONValue]
            if !feed.populated { entries = [] }
            else if kind == .daily {
                entries = [.object(["datetime": .string(Date.now.ISO8601Format()), "condition": .string("rainy"),
                                    "temperature": .number(108), "templow": .number(-20)])]
            } else {
                entries = (0..<24).map { index in
                    .object(["datetime": .string(firstHour.addingTimeInterval(Double(index) * 3600).ISO8601Format()),
                             "condition": .string("sunny"), "temperature": .number(Double(18 + index))])
                }
            }
            return .object([id: .object(["forecast": .array(entries)])])
        }
        let store = EntityStore()
        func weather(_ condition: String, temperature: Double = -2.5) -> EntityState {
            EntityState(entityId: "weather.demo_forecast", state: condition,
                        attributes: ["temperature": .number(temperature), "temperature_unit": .string("°C")])
        }
        store.replaceAll([weather("partlycloudy"), EntityState(entityId: "sun.demo_sun", state: "above_horizon")])
        let host = try UKServerUIRenderer(publication: publication, context: UKContext(store: store),
            backdrop: ServerUIRendererFixture.backdrop(), weatherReader: reader)
        let window = HostedPage.show(host, size: HostedPage.phoneSize)
        defer { window.isHidden = true }
        let page = try ServerUIRendererFixture.root(host)
        let source = try XCTUnwrap(host.bindings.weather["weather-demo"])
        func view<T: UIView>(_ id: String, as type: T.Type) throws -> T {
            try XCTUnwrap(page.nodes[id]?.view as? T, id)
        }
        let card = try view("weather-summary", as: UKStackView.self)
        let header = try view("summary-header", as: UKStackView.self)
        let range = try view("summary-today", as: UKStackView.self)
        let blank = try view("summary-blank-today", as: UKStackView.self)
        let condition = try view("summary-condition", as: UKServerUIText.self)
        let numeral = try view("summary-numeral", as: UKServerUIText.self)
        let glyph = try view("summary-glyph", as: UKSymbolPartView.self)
        let briefing = try view("summary-briefing", as: UKServerUIText.self)
        let repeatView = try view("summary-hourly", as: UKRepeatView.self)
        let action = try XCTUnwrap(card.accessibilityElements?.first as? UIAccessibilityElement)
        let legacy = UKWeatherCardContentView(isNarrow: false, onOpen: {})
        legacy.openLabel = "Open forecast."
        legacy.loadingLabel = "Loading forecast"
        legacy.emptyLabel = "No forecast"
        legacy.accessibilityElementsHidden = true
        page.view.insertSubview(legacy, at: 0)
        defer { legacy.removeFromSuperview() }

        func verifyFit(_ phase: String, widths: [(CGFloat, UIUserInterfaceSizeClass)]) throws {
            legacy.apply(current: source.current, night: source.sun?.isNight ?? false, feed: source.hourly,
                         today: source.daily.forecasts.first, briefing: source.briefing)
            for category: UIContentSizeCategory in [.large, .accessibilityExtraExtraExtraLarge] {
                window.traitOverrides.preferredContentSizeCategory = category
                for (width, sizeClass) in widths {
                    window.traitOverrides.horizontalSizeClass = sizeClass
                    HostedPage.layoutTracked()
                    let installed = card.frame
                    defer { card.frame = installed; card.setNeedsLayout() }
                    let context = "\(phase), \(category.rawValue), \(width) pt, size class \(sizeClass.rawValue)"
                    card.frame.size = CGSize(width: width, height: card.gridHeight(forWidth: width))
                    legacy.frame.size = CGSize(width: width, height: legacy.gridHeight(forWidth: width))
                    card.layoutIfNeeded()
                    legacy.layoutIfNeeded()
                    func match(_ actual: CGRect, _ expected: CGRect, _ part: String) {
                        XCTAssertEqual(actual.minX, expected.minX, accuracy: 0.5, "\(context): \(part) x")
                        XCTAssertEqual(actual.minY, expected.minY, accuracy: 0.5, "\(context): \(part) y")
                        XCTAssertEqual(actual.width, expected.width, accuracy: 0.5, "\(context): \(part) width")
                        XCTAssertEqual(actual.height, expected.height, accuracy: 0.5, "\(context): \(part) height")
                    }
                    let legacyButton = try XCTUnwrap(legacy.accessibilityElements?.first as? UIControl)
                    let legacyTicker = try XCTUnwrap(legacy.subviews.first { $0 is UKTickerLabel })
                    let legacyRange = try XCTUnwrap(legacy.subviews.first { $0.accessibilityIdentifier == "home.weather.today" })
                    let legacyGlyph = try XCTUnwrap(legacy.subviews.first { $0 is UKWeatherGlyphView })
                    let legacyNumeral = try XCTUnwrap(legacy.subviews.first { $0.accessibilityIdentifier == "home.weather.numeral" })
                    let legacyBriefing = try XCTUnwrap(legacy.subviews.first { $0.accessibilityIdentifier == "home.weather.briefing" })
                    XCTAssertEqual(action.accessibilityLabel, legacyButton.accessibilityLabel, context)
                    match(action.accessibilityFrameInContainerSpace, legacyButton.frame, "open target")
                    match(header.frame, legacyButton.frame, "header")
                    match(condition.convert(condition.bounds, to: card), legacyTicker.frame, "condition")
                    let glyphFrame = glyph.convert(glyph.bounds, to: card)
                    XCTAssertEqual(glyphFrame.minX, legacyGlyph.frame.minX, accuracy: 0.5, context)
                    XCTAssertEqual(glyphFrame.minY, legacyGlyph.frame.minY, accuracy: 0.5, context)
                    XCTAssertEqual(glyphFrame.height, legacyGlyph.frame.height, accuracy: 0.5, context)
                    XCTAssertEqual(glyph.intrinsicContentSize.width, legacyGlyph.frame.width, accuracy: 1, "\(context): trimmed glyph width")
                    match(numeral.convert(numeral.bounds, to: card), legacyNumeral.frame, "numeral")
                    XCTAssertEqual(range.isAccessibilityElement && !range.isHidden, legacyRange.isAccessibilityElement, context)
                    let visibleRange = legacyRange.isAccessibilityElement ? range : blank
                    XCTAssertEqual(visibleRange.bounds.height, legacyRange.bounds.height, accuracy: 0.5, context)
                    XCTAssertEqual(visibleRange.convert(visibleRange.bounds, to: card).minY, legacyRange.frame.minY, accuracy: 0.5, context)
                    XCTAssertEqual(briefing.isHidden, legacyBriefing.isHidden, context)
                    if !briefing.isHidden { match(briefing.frame, legacyBriefing.frame, "briefing") }
                    XCTAssertEqual(numeral.drawnFont.pointSize, category == .large ? 64 : 96, accuracy: 0.5, context)
                    XCTAssertEqual(glyph.drawnPoints, category == .large ? 40 : 80, accuracy: 0.5, context)
                    XCTAssertEqual(card.bounds.height, legacy.bounds.height, accuracy: 0.5, context)
                    XCTAssertEqual(card.members.filter { !$0.view.isHidden }.map(\.id), !briefing.isHidden
                        ? ["summary-header", "summary-briefing", "summary-hourly"] : ["summary-header", "summary-hourly"])
                    if !source.hourly.forecasts.isEmpty {
                        let oldHour = try XCTUnwrap(HostedPage.descendants(of: legacy).first { $0.accessibilityIdentifier == "home.weather.hour.0" })
                        let newHour = try XCTUnwrap(repeatView.drawnCells.first)
                        XCTAssertTrue(newHour.isDescendant(of: repeatView), context)
                        match(newHour.convert(newHour.bounds, to: card), oldHour.convert(oldHour.bounds, to: legacy), "first hour")
                        XCTAssertEqual(newHour.content.accessibilityLabel, oldHour.accessibilityLabel, context)
                        let oldTexts = oldHour.subviews.compactMap { $0 as? UILabel }
                        let newTexts = HostedPage.descendants(of: newHour).compactMap { $0 as? UKServerUIText }
                        XCTAssertEqual(newTexts.count, 2, context)
                        XCTAssertEqual(newTexts.map(\.accessibilityLabel), oldTexts.map(\.text), context)
                        for (new, old) in zip(newTexts, oldTexts) {
                            match(new.convert(new.bounds, to: newHour), old.frame, old.text ?? "hour text")
                        }
                        let newSymbol = try XCTUnwrap(HostedPage.descendants(of: newHour).compactMap { $0 as? UKSymbolPartView }.first)
                        let oldSymbol = try XCTUnwrap(oldHour.subviews.first { $0 is UKWeatherGlyphView })
                        let symbolFrame = newSymbol.convert(newSymbol.bounds, to: newHour)
                        XCTAssertEqual(symbolFrame.midX, oldSymbol.frame.midX, accuracy: 0.5, context)
                        XCTAssertEqual(symbolFrame.minY, oldSymbol.frame.minY, accuracy: 0.5, context)
                        XCTAssertEqual(symbolFrame.height, oldSymbol.frame.height, accuracy: 0.5, context)
                        XCTAssertEqual(newSymbol.intrinsicContentSize.width, oldSymbol.frame.width, accuracy: 1, "\(context): trimmed hour symbol width")
                    }
                }
            }
        }

        let columns: [(CGFloat, UIUserInterfaceSizeClass)] = [(345, .compact), (345, .regular), (780, .regular)]
        XCTAssertEqual(source.driver.forecasts.liveResources["Weather.consumers"], 1)
        XCTAssertEqual(repeatView.drawnCells.count, 24)
        XCTAssertEqual((repeatView.accessibilityElements?.first as? UIAccessibilityElement)?.accessibilityLabel, "Loading forecast")
        try verifyFit("loading", widths: columns)
        feed.connected = true
        let empty = await HostedPage.settle { HostedPage.labels(in: repeatView).contains("No forecast") }
        XCTAssertTrue(empty)
        XCTAssertEqual(Set(feed.calls), Set(WeatherForecastKind.allCases))
        XCTAssertEqual(feed.calls.count, 2)
        try verifyFit("empty", widths: columns)
        feed.fail = true
        source.driver.forecasts.update(revision: "failed")
        let failed = await HostedPage.settle { HostedPage.labels(in: repeatView).contains(WeatherCopy.forecastFailure(.hourly)) }
        XCTAssertTrue(failed)
        try verifyFit("failed", widths: columns)
        feed.fail = false
        feed.populated = true
        source.driver.forecasts.update(revision: "ready")
        let ready = await HostedPage.settle { repeatView.drawnCells.first?.content.accessibilityLabel == "Now Sunny 18°C" && !briefing.isHidden }
        XCTAssertTrue(ready)
        XCTAssertEqual(range.accessibilityLabel, "Today Rain H:108°  L:-20°")
        XCTAssertTrue(action.accessibilityTraits.contains(.button))
        XCTAssertFalse(card.isAccessibilityElement || header.isAccessibilityElement)
        XCTAssertTrue(condition.superview?.accessibilityElementsHidden == true && numeral.superview?.accessibilityElementsHidden == true)
        XCTAssertEqual(repeatView.drawnCells.count, 24)
        try verifyFit("ready", widths: columns + [(225, .compact)])

        store.apply([weather("extremely-long-condition-with-several-words", temperature: -108)])
        let longCondition = await HostedPage.settle { numeral.accessibilityLabel == "-108°" }
        XCTAssertTrue(longCondition)
        try verifyFit("long condition", widths: columns)
        UKMotion.reduceMotionOverride = false
        NotificationCenter.default.post(name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        await HostedPage.pump()
        try verifyFit("long condition, motion allowed", widths: columns)
        UKMotion.reduceMotionOverride = true
        NotificationCenter.default.post(name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)

        window.traitOverrides.preferredContentSizeCategory = .large
        window.traitOverrides.horizontalSizeClass = .compact
        HostedPage.layoutTracked()
        let strip = try XCTUnwrap(HostedPage.descendants(of: repeatView).compactMap { $0 as? UKPagedRowView }.first)
        let cells = repeatView.drawnCells.map(ObjectIdentifier.init)
        strip.firstVisible = strip.firstIndex(ofPage: 1)
        XCTAssertEqual(strip.currentPage, 1)
        let stripPoint = strip.convert(CGPoint(x: strip.bounds.midX, y: strip.bounds.midY), to: card)
        let hit = card.hitTest(stripPoint, with: nil)
        XCTAssertTrue(hit === strip || hit?.isDescendant(of: strip) == true)
        XCTAssertTrue(card.hitTest(CGPoint(x: 4, y: 4), with: nil) === card)
        feed.connected = false
        let retained = await HostedPage.settle { source.isStale(source.hourly) }
        XCTAssertTrue(retained)
        XCTAssertEqual(repeatView.drawnCells.map(ObjectIdentifier.init), cells)
        XCTAssertEqual(strip.currentPage, 1)
        XCTAssertFalse(HostedPage.labels(in: repeatView).contains("Saved forecast - offline"))
        XCTAssertTrue(action.accessibilityActivate())
        let presented = await HostedPage.settle { host.modal?.presentingViewController != nil && host.modal?.transitionCoordinator == nil }
        XCTAssertTrue(presented)
        let modal = try XCTUnwrap(host.modal?.topViewController as? UKServerUIPage)
        XCTAssertEqual(modal.surfaceID, "modal-swatch")
        XCTAssertTrue(modal.accessibilityPerformEscape())
        let dismissed = await HostedPage.settle { host.modal == nil }
        XCTAssertTrue(dismissed)
        XCTAssertTrue(page.nodes["weather-summary"]?.view === card)
        XCTAssertEqual(strip.currentPage, 1)
        XCTAssertNoThrow(try host.perform(.selectTab(tabId: "tab-beta"), from: page))
        let released = await HostedPage.settle { source.driver.forecasts.liveResources["Weather.consumers"] == 0 }
        XCTAssertTrue(released)
    }

    /// Current-only Summary fields need no forecasts. All forecast fields share one lease while visible and keep retained values.
    func testGenericSummaryReadsFollowTheSunAndReuseOneForecastLease() async throws {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let directory = apple.appendingPathComponent("Tests/HassCoreTests/ContractCorpus/reject")
        func publication(_ suffix: String) throws -> ServerUICompositionPublication {
            let wire = try Data(contentsOf: ServerUIRendererFixture.corpus("reject/pending-weather-summary-\(suffix).json"))
            let fixture = try JSONDecoder().decode(JSONValue.self, from: wire)
            let selected = try ServerUIRendererFixture.changing(fixture, path: "/document/navigation/initialPageId", to: "page-echo")
            return try ServerUIRendererFixture.publication(
                ServerUIRendererFixture.changing(selected, path: "/document/navigation/tabs/0/pageId", to: "page-echo"))
        }
        let feed = WeatherHeroFeed()
        let reader = ServerUIWeatherReader(entityIds: ["weather.demo_forecast"], connected: { feed.connected }) { id, kind in
            feed.calls.append(kind)
            if feed.fail { throw CocoaError(.fileReadCorruptFile) }
            let hours = kind == .hourly ? 1.0 : 24.0
            let entries: [JSONValue] = (0..<3).map { index in
                .object(["datetime": .string(Date.now.addingTimeInterval(Double(index) * hours * 3600).ISO8601Format()),
                         "temperature": .number(16.5), "templow": .number(-2.5), "condition": .string("rainy")])
            }
            return .object([id: .object(["forecast": .array(entries)])])
        }
        let store = EntityStore()
        store.replaceAll([
            EntityState(entityId: "weather.demo_forecast", state: "partlycloudy",
                        attributes: ["temperature": .number(-2.5), "temperature_unit": .string("°C")]),
            EntityState(entityId: "sun.demo_sun", state: "above_horizon"),
        ])
        do {
            feed.connected = true
            let host = try UKServerUIRenderer(publication: publication("current"), context: UKContext(store: store),
                backdrop: ServerUIRendererFixture.backdrop(), weatherReader: reader)
            let window = HostedPage.show(host, size: HostedPage.inScene(HostedPage.phoneSize))
            defer { window.isHidden = true }
            let page = try ServerUIRendererFixture.root(host)
            let icon = try XCTUnwrap(page.nodes["current-glyph"]?.view as? UKSymbolPartView)
            let temperature = try XCTUnwrap(page.nodes["current-reading"]?.view as? UKServerUIText)
            XCTAssertEqual(icon.name, "cloud.sun.fill")
            XCTAssertEqual(temperature.accessibilityLabel, "-2°C")
            store.apply([EntityState(entityId: "sun.demo_sun", state: "below_horizon")])
            let night = await HostedPage.settle { icon.name == "cloud.moon.fill" }
            XCTAssertTrue(night)
            XCTAssertTrue(page.nodes["current-glyph"]?.view === icon)
            XCTAssertTrue(feed.calls.isEmpty)
        }
        feed.connected = false
        let host = try UKServerUIRenderer(publication: publication("forecast"), context: UKContext(store: store),
            backdrop: ServerUIRendererFixture.backdrop(), weatherReader: reader)
        let window = HostedPage.show(host, size: HostedPage.inScene(HostedPage.phoneSize))
        defer { window.isHidden = true }
        let page = try ServerUIRendererFixture.root(host)
        let source = try XCTUnwrap(host.bindings.weather["weather-demo"])
        let range = try XCTUnwrap(page.nodes["range"]?.view as? UKServerUIText)
        let spoken = try XCTUnwrap(page.nodes["range-spoken"]?.view as? UKServerUIText)
        let briefing = try XCTUnwrap(page.nodes["briefing-first"]?.view as? UKServerUIText)
        XCTAssertEqual(source.driver.forecasts.liveResources["Weather.consumers"], 1)
        XCTAssertEqual(spoken.accessibilityLabel, "--")
        XCTAssertEqual(briefing.accessibilityLabel, "--")
        feed.connected = true
        let ready = await HostedPage.settle { spoken.accessibilityLabel == "Today Rain H:17°  L:-2°" && briefing.accessibilityLabel != "--" }
        XCTAssertTrue(ready)
        XCTAssertEqual(range.accessibilityLabel, "H:17°  L:-2°")
        XCTAssertEqual(Set(feed.calls), [.hourly, .daily])
        XCTAssertEqual(feed.calls.count, 2)
        let firstSentence = try XCTUnwrap(source.briefing?.sentences.first)
        XCTAssertNotEqual(firstSentence.key, "briefing.unavailable")
        XCTAssertEqual(briefing.accessibilityLabel, WeatherBriefingRenderer.render(firstSentence))

        feed.fail = true
        source.driver.forecasts.update(revision: "summary-failed")
        let failed = await HostedPage.settle { source.daily.error != nil }
        XCTAssertTrue(failed)
        XCTAssertEqual(spoken.accessibilityLabel, "Today Rain H:17°  L:-2°")
        XCTAssertTrue(page.nodes["range"]?.view === range)
        try host.perform(.selectTab(tabId: "tab-beta"), from: page)
        let released = await HostedPage.settle { source.driver.forecasts.liveResources["Weather.consumers"] == 0 }
        XCTAssertTrue(released)
    }

    func testWeatherSourceRejectsMissingCallerInsteadOfShowingEndlessSuccessfulLoading() throws {
        let p = try publication()
        guard case .homeWeather(_, let configuration) = p.document.dataSources[1] else { return XCTFail("Weather fixture") }
        let source = UKServerUIWeatherSource(configuration: configuration, context: UKContext(store: EntityStore()))
        XCTAssertEqual(source.hourly.phase, .error)
        XCTAssertNotNil(source.hourly.error)
        let feed = WeatherForecastFeed(forecasts: [WeatherForecast(temperature: 18)], phase: .ready,
                                      updatedAt: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(source.isStale(feed, now: Date(timeIntervalSince1970: WeatherForecastStore.timeToLive + 1)))
        XCTAssertFalse(source.isStale(WeatherForecastFeed(), now: Date()))
    }
}

// MARK: - Hosted providers

@MainActor
@Observable
private final class WeatherHeroFeed {
    var connected = false
    var populated = false
    var fail = false
    var calls: [WeatherForecastKind] = []
}

@MainActor
private final class HomeRejectingCaller: HassServiceCalling {
    private(set) var attempts = 0
    func callService(_ domain: String, _ service: String, data: [String: any Sendable]) async throws {
        attempts += 1
        throw NSError(domain: "PreviewCommandsRejected", code: 1)
    }
}

@MainActor
private final class HomeHostedHeldCaller: HassServiceCalling {
    private var completion: CheckedContinuation<Void, Never>?
    private var started: CheckedContinuation<Void, Never>?
    private(set) var target: String?

    func callService(_ domain: String, _ service: String, data: [String: any Sendable]) async throws {
        target = data["entity_id"] as? String
        await withCheckedContinuation {
            completion = $0
            started?.resume()
            started = nil
        }
    }

    func waitForStart() async {
        if completion != nil { return }
        await withCheckedContinuation { started = $0 }
    }

    func finish() { completion?.resume(); completion = nil }
}
