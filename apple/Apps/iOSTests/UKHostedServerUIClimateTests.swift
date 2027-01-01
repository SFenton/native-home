import HassCore
import HassDesign
import UIKit
import XCTest
@testable import HassUI

// MARK: - All-family configured climate regression

@MainActor
final class UKHostedServerUIClimateTests: XCTestCase {
    private enum SwitchFixture { case ordinary, projected, predictive }

    private func publication(_ shape: SwitchFixture = .ordinary) throws -> ServerUICompositionPublication {
        var json = try ServerUIRendererFixture.json()
        var sources = try XCTUnwrap(json["document"]?["dataSources"]?.array)
        sources += try JSONDecoder().decode([JSONValue].self, from: Data("""
            [{"id":"source-zone","kind":"model","model":"climate@1",
              "inputs":{"entityId":"climate.demo_zone","rangeCommitEntityIds":[]}},
             {"id":"source-eco","kind":"model","model":"climate@1",
              "inputs":{"entityId":"switch.demo_lamp","rangeCommitEntityIds":[]}}]
            """.utf8))
        json = try ServerUIRendererFixture.changing(json, path: "/document/dataSources", to: .array(sources))
        var nodes = try XCTUnwrap(json["document"]?["pages"]?.array?[0]["components"]?.array)
        nodes += try JSONDecoder().decode([JSONValue].self, from: Data("""
            [{"id":"dial-authored","title":"Test Zone","type":"climate-control","layout":{"span":1},
              "props":{"kind":"dial","sourceId":"source-zone","icon":"thermometer","hint":"Set this zone",
               "loadingText":"Reading zone","unavailableText":"No zone","errorText":"Try the zone again",
               "dial":{"minimum":5,"maximum":35,"step":0.5,"unit":"°C","size":"compact"}}},
             {"id":"eco-authored","title":"Zone Economy","type":"climate-control","layout":{"span":1},
              "props":{"kind":"toggle","sourceId":"source-eco","icon":"leaf","hint":"Save energy",
               "loadingText":"Reading economy","unavailableText":"Economy unavailable","errorText":"Try economy again"}}]
            """.utf8))
        if shape == .projected {
            nodes[nodes.count - 1] = try JSONDecoder().decode(JSONValue.self, from: Data("""
                {"id":"eco-authored","title":"Zone Economy","type":"bound-control","layout":{"span":1},
                 "icon":{"type":"sf-symbol","name":"leaf","rendering":"canonical","unavailable":"fallback"},
                 "binding":{"projection":"climate-toggle@1","sourceId":"source-eco"},
                 "props":{"kind":"toggle","hint":"Save energy","loadingText":"Reading economy",
                  "unavailableText":"Economy unavailable","errorText":"Try economy again"}}
                """.utf8))
        } else if shape == .predictive {
            let i = nodes.count - 1
            nodes[i] = try ServerUIRendererFixture.changing(nodes[i], path: "/props/kind", to: "explicit-switch")
            nodes[i] = try ServerUIRendererFixture.changing(nodes[i], path: "/props/status", to: .object([
                "projection": "predictive", "unit": "°C", "states": .array([.object(["state": "off", "text": "Save energy"])]),
                "fallbackText": "Idle",
            ]))
        }
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components", to: .array(nodes))
        let toggleCapabilities = shape == .projected ? ["sh.bound-control@1", "sh.bound-climate-toggle@1"] : ["sh.climate-toggle@1"]
        json = try ServerUIRendererFixture.changing(json, path: "/capabilities",
                                                   to: .array((ServerUICompositionPublication.firstSliceCapabilities
                                                    + ["sh.climate-source@1", "sh.climate-dial@1"] + toggleCapabilities).sorted().map(JSONValue.string)))
        return try ServerUIRendererFixture.publication(json)
    }

    private func noticePublication() throws -> ServerUICompositionPublication {
        var json = try ServerUIRendererFixture.json()
        var sources = try XCTUnwrap(json["document"]?["dataSources"]?.array)
        sources += try JSONDecoder().decode([JSONValue].self, from: Data("""
            [{"id":"source-notice","kind":"model","model":"climate@1",
              "inputs":{"entityId":"climate.demo_notice","rangeCommitEntityIds":[],
                "homeAway":{"modeEntityId":"sensor.demo_notice_mode","reasonEntityId":"sensor.demo_notice_reason",
                  "fallbackEntityId":"binary_sensor.demo_notice_away","vacationEntityId":"input_boolean.demo_notice_vacation"}}}]
            """.utf8))
        json = try ServerUIRendererFixture.changing(json, path: "/document/dataSources", to: .array(sources))
        var nodes = try XCTUnwrap(json["document"]?["pages"]?.array?[0]["components"]?.array)
        nodes += try JSONDecoder().decode([JSONValue].self, from: Data("""
            [{"id":"notice-authored","title":"Climate Notice","type":"climate-control","layout":{"span":1},
              "props":{"kind":"notice","sourceId":"source-notice","icon":"info.circle","hint":"","loadingText":"Reading mode",
                "unavailableText":"No mode","errorText":"Try mode again",
                "notice":{"useEffectiveMode":true,"isWarning":false,"awayText":"Zone away","vacationText":"Zone vacation",
                  "unknownText":"Unknown mode","unavailableModeText":"No mode","reasonFallback":"No reason","separator":" / "}}}]
            """.utf8))
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components", to: .array(nodes))
        json = try ServerUIRendererFixture.changing(json, path: "/capabilities",
                                                   to: .array((ServerUICompositionPublication.firstSliceCapabilities
                                                    + ["sh.climate-source@1", "sh.climate-notice@1"]).sorted().map(JSONValue.string)))
        return try ServerUIRendererFixture.publication(json)
    }

    func testConfiguredDialAndToggleRetainNativeInstancesAndAccessibleLabelsAcrossFamilyWidths() async throws {
        for size in [CGSize(width: 390, height: 844), CGSize(width: 466, height: 678),
                     CGSize(width: 951, height: 669), CGSize(width: 1024, height: 1366)] {
            let legacy = try publication()
            let projected = try publication(.projected)
            XCTAssertEqual(projected.document, legacy.document, "Both wires must drive the same native UI and commands")
            let (host, window, caller) = try ServerUIRendererFixture.host(publication: projected, size: size)
            defer { window.isHidden = true }
            host.pageContext.store.apply([
                EntityState(entityId: "climate.demo_zone", state: "heat_cool", attributes: [
                    "current_temperature": .number(21), "target_temp_low": .number(19), "target_temp_high": .number(24),
                    "temperature_unit": .string("°C")
                ])
            ])
            await HostedPage.pump(passes: 5)
            let page = try ServerUIRendererFixture.root(host)
            let control = try XCTUnwrap(page.nodes["dial-authored"]?.view)
            let dial = try XCTUnwrap(HostedPage.descendants(of: control).compactMap { $0 as? UKThermostatDial }.first)
            let toggleControl = try XCTUnwrap(page.nodes["eco-authored"]?.view)
            HostedPage.layoutTracked()
            XCTAssertGreaterThan(dial.bounds.height, HassTokens.minTarget)
            XCTAssertGreaterThanOrEqual(control.bounds.height, dial.bounds.height)
            XCTAssertGreaterThanOrEqual(toggleControl.bounds.height, HassTokens.minTarget)
            XCTAssertGreaterThanOrEqual(toggleControl.frame.minY, control.frame.maxY)
            XCTAssertEqual(dial.configuration.title, "Test Zone")
            XCTAssertEqual(dial.configuration.unit, "°C")
            XCTAssertEqual(dial.configuration.step, 0.5)
            let toggle = try XCTUnwrap(HostedDriver.controls(UISwitch.self, in: page.view).first { $0.accessibilityIdentifier == "eco-authored" })
            XCTAssertEqual(toggle.accessibilityLabel, "Zone Economy")
            XCTAssertEqual(toggle.accessibilityHint, "Save energy")
            HostedDriver.use(toggle)
            let sent = await FeatureHost.settleAsync(until: { caller.calls.contains("homeassistant.toggle") })
            XCTAssertTrue(sent)
            XCTAssertEqual(caller.data.last?["entity_id"] as? String, "switch.demo_lamp")
            XCTAssertTrue(page.nodes["dial-authored"]?.view === control)
            host.pageContext.store.apply([EntityState(entityId: "switch.demo_lamp", state: "on")])
            await HostedPage.pump(passes: 5)
            XCTAssertTrue(page.nodes["dial-authored"]?.view === control, "Live values never reconstruct the dial")
        }
    }

    func testSwitchKeepsItsActionHintWhenUnavailableWithoutRepeatingPredictiveStatus() async throws {
        for size in [CGSize(width: 390, height: 844), CGSize(width: 466, height: 678), CGSize(width: 1024, height: 1366)] {
            for shape in [SwitchFixture.projected, .predictive] {
                let (host, window, caller) = try ServerUIRendererFixture.host(publication: publication(shape), size: size)
                defer { window.isHidden = true }
                let page = try ServerUIRendererFixture.root(host)
                let toggle = try XCTUnwrap(HostedDriver.controls(UISwitch.self, in: page.view).first { $0.accessibilityIdentifier == "eco-authored" })
                for state in ["off", "unavailable", "off"] {
                    host.pageContext.store.apply([EntityState(entityId: "switch.demo_lamp", state: state)])
                    await HostedPage.pump(passes: 5)
                    let ready = state == "off"
                    XCTAssertEqual(toggle.isEnabled, ready)
                    XCTAssertEqual(toggle.accessibilityHint, shape == .predictive && ready ? "" : "Save energy")
                    if shape == .predictive {
                        XCTAssertEqual(toggle.accessibilityLabel, ready ? "Zone Economy, Save energy" : "Zone Economy, Economy unavailable")
                    }
                }
                XCTAssertTrue(caller.calls.isEmpty)
            }
        }
    }

    func testAX5UnavailableDialRemainsReadableAndCannotSendCommands() throws {
        let (host, window, caller) = try ServerUIRendererFixture.host(publication: publication())
        defer { window.isHidden = true }
        let page = try ServerUIRendererFixture.root(host)
        host.setOverrideTraitCollection(UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge), forChild: host.tabController)
        page.view.setNeedsLayout()
        page.view.layoutIfNeeded()
        let control = try XCTUnwrap(page.nodes["dial-authored"]?.view)
        let dial = try XCTUnwrap(HostedPage.descendants(of: control).compactMap { $0 as? UKThermostatDial }.first)
        HostedPage.layoutTracked()
        XCTAssertGreaterThan(dial.bounds.height, HassTokens.minTarget)
        XCTAssertGreaterThanOrEqual(control.bounds.height, dial.bounds.height)
        XCTAssertFalse(dial.configuration.acceptsInput)
        XCTAssertTrue(control.accessibilityIdentifier == "dial-authored")
        XCTAssertTrue(caller.calls.isEmpty)
    }

    func testClimateNoticeKeepsOneAccessibleChildAcrossFamilies() async throws {
        for size in [CGSize(width: 390, height: 844), CGSize(width: 466, height: 678),
                     CGSize(width: 951, height: 669), CGSize(width: 1024, height: 1366)] {
            let (host, window, _) = try ServerUIRendererFixture.host(publication: noticePublication(), size: size)
            defer { window.isHidden = true }
            host.pageContext.store.apply([
                EntityState(entityId: "climate.demo_notice", state: "heat_cool"),
                EntityState(entityId: "sensor.demo_notice_mode", state: "unknown"),
                EntityState(entityId: "sensor.demo_notice_reason", state: "Nobody home"),
                EntityState(entityId: "binary_sensor.demo_notice_away", state: "off"),
                EntityState(entityId: "input_boolean.demo_notice_vacation", state: "off"),
            ])
            await HostedPage.pump(passes: 5)
            let control = try XCTUnwrap(ServerUIRendererFixture.root(host).nodes["notice-authored"]?.view)
            let notice = try XCTUnwrap(HostedPage.descendants(of: control).compactMap { $0 as? UKClimateNoticeView }.first)
            XCTAssertFalse(control.isAccessibilityElement, "the notice itself owns the accessible node (\(size))")
            XCTAssertTrue(notice.isAccessibilityElement)
            XCTAssertEqual(notice.accessibilityLabel, "Unknown mode / Nobody home", "\(size)")
            XCTAssertEqual(notice.accessibilityIdentifier, "notice-authored")
        }
    }

    func testEveryClimateKindKeepsItsPerCellIdentifierAcrossFamilies() async throws {
        let sizes = [CGSize(width: 390, height: 844), CGSize(width: 466, height: 678),
                     CGSize(width: 951, height: 669), CGSize(width: 1024, height: 1366)]
        for size in sizes {
            let regular = try publication()
            let (host, window, _) = try ServerUIRendererFixture.host(publication: regular, size: size)
            defer { window.isHidden = true }
            for component in regular.document.pages[0].surface.components {
                guard case .climate(let definition) = component else { continue }
                let adapter = try XCTUnwrap(host.bindings.climates[definition.props.sourceId])
                let control = UKServerUIClimateControl()
                control.accessibilityIdentifier = definition.node.id + ".cell-a"
                control.configure(definition, adapter: adapter, context: host.pageContext)
                XCTAssertEqual(control.accessibilityIdentifier, definition.node.id + ".cell-a", "\(definition.node.id) \(size)")
            }

            let notices = try noticePublication()
            let (noticeHost, noticeWindow, _) = try ServerUIRendererFixture.host(publication: notices, size: size)
            defer { noticeWindow.isHidden = true }
            let definition = try XCTUnwrap(notices.document.pages[0].surface.components.compactMap {
                if case .climate(let control) = $0 { return control }
                return nil
            }.last)
            let adapter = try XCTUnwrap(noticeHost.bindings.climates[definition.props.sourceId])
            let control = UKServerUIClimateControl()
            control.accessibilityIdentifier = "notice-authored.cell-a"
            control.configure(definition, adapter: adapter, context: noticeHost.pageContext)
            noticeHost.pageContext.store.apply([
                EntityState(entityId: "climate.demo_notice", state: "heat_cool"),
                EntityState(entityId: "sensor.demo_notice_mode", state: "unknown"),
                EntityState(entityId: "sensor.demo_notice_reason", state: "Nobody home"),
                EntityState(entityId: "binary_sensor.demo_notice_away", state: "off"),
                EntityState(entityId: "input_boolean.demo_notice_vacation", state: "off"),
            ])
            await HostedPage.pump(passes: 5)
            let notice = try XCTUnwrap(HostedPage.descendants(of: control).compactMap { $0 as? UKClimateNoticeView }.first)
            XCTAssertEqual(control.accessibilityIdentifier, "notice-authored.cell-a", "\(size)")
            XCTAssertEqual(notice.accessibilityIdentifier, "notice-authored.cell-a", "\(size)")
        }
    }

    func testPublicationCannotRemoveCommandControlDuringRealCommandLifetime() throws {
        let (host, window, _) = try ServerUIRendererFixture.host(publication: publication())
        defer { window.isHidden = true }
        let adapter = try XCTUnwrap(host.bindings.climates["source-zone"])
        adapter.setEditing(true, controlID: "dial-authored")
        XCTAssertThrowsError(try host.validateUpdate(ServerUIRendererFixture.publication())) {
            XCTAssertEqual(($0 as? UKServerUIRendererError)?.code, .interactionBlocked)
        }
        adapter.setEditing(false, controlID: "dial-authored")
    }

    private func genericClimatePresentation() throws -> ServerUICompositionPublication {
        func value(_ text: String) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) }
        var json = try ServerUIRendererFixture.json()
        let sources = try XCTUnwrap(json["document"]?["dataSources"]?.array) + XCTUnwrap(value("""
            [{"id":"source-zone","kind":"model","model":"climate@1",
              "inputs":{"entityId":"climate.demo_zone","rangeCommitEntityIds":[],"homeAway":{
                "modeEntityId":"sensor.demo_mode","reasonEntityId":"sensor.demo_reason",
                "fallbackEntityId":"binary_sensor.demo_away","vacationEntityId":"input_boolean.demo_vacation"}}}]
            """).array)
        json = try ServerUIRendererFixture.changing(json, path: "/document/dataSources", to: .array(sources))
        let nodes = try XCTUnwrap(json["document"]?["pages"]?.array?[0]["components"]?.array) + XCTUnwrap(value("""
            [{"id":"zone-menus","title":"Demo Zone","type":"bound-control","layout":{"span":1},
              "icon":{"type":"sf-symbol","name":"thermometer","rendering":"canonical","unavailable":"fallback"},
              "binding":{"projection":"climate-menus@1","sourceId":"source-zone"},
              "props":{"kind":"choice","hint":"","loadingText":"Reading zone","unavailableText":"No zone","errorText":"Try again",
                "menus":{"modeLabel":"Zone Mode","fanLabel":"Zone Fan",
                  "modes":[{"value":"cool","label":"Cool","icon":"snowflake","detail":""},
                           {"value":"heat","label":"Heat","icon":"flame","detail":""},
                           {"value":"dry","label":"Dry","icon":"drop","detail":""}],
                  "fans":[{"value":"auto","label":"Auto","icon":"fan","detail":""},
                          {"value":"low","label":"Quiet","icon":"fan","detail":""}]}}},
             {"id":"zone-notice","title":"Away Status","type":"inline-alert","layout":{"span":1},
              "icon":{"type":"sf-symbol","name":"house","rendering":"canonical","unavailable":"fallback"},
              "binding":{"projection":"climate-away@1","sourceId":"source-zone"},
              "props":{"hint":"","loadingText":"Reading mode","unavailableText":"No mode","errorText":"Try again",
                "notice":{"useEffectiveMode":true,"isWarning":true,"awayText":"Away","vacationText":"Vacation",
                  "unknownText":"Unknown","unavailableModeText":"No mode","reasonFallback":"No explanation","separator":": "}}}]
            """).array)
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components", to: .array(nodes))
        let caps = ServerUICompositionPublication.firstSliceCapabilities
            + ["sh.bound-control@1", "sh.climate-source@1", "sh.bound-climate-menus@1", "sh.inline-alert-climate-away@1"]
        json = try ServerUIRendererFixture.changing(json, path: "/capabilities", to: .array(caps.sorted().map(JSONValue.string)))
        return try ServerUIRendererFixture.publication(json)
    }

    func testGenericMenusAndNoticePreserveTypedCommandsAndAccessibilityAcrossFamilyWidths() async throws {
        let publication = try genericClimatePresentation()
        for size in [CGSize(width: 390, height: 844), CGSize(width: 466, height: 678),
                     CGSize(width: 951, height: 669), CGSize(width: 1024, height: 1366)] {
            let (host, window, caller) = try ServerUIRendererFixture.host(publication: publication, size: size)
            defer { window.isHidden = true }
            func update(_ mode: String, modes: [String] = ["heat", "cool"], fans: [String] = ["low", "auto"],
                        fan: String = "auto", status: String = "unknown") async {
                host.pageContext.store.apply([
                    EntityState(entityId: "climate.demo_zone", state: mode, attributes: [
                        "hvac_modes": .array(modes.map(JSONValue.string)), "fan_modes": .array(fans.map(JSONValue.string)),
                        "fan_mode": .string(fan), "away_mode_active": .bool(false)
                    ]),
                    EntityState(entityId: "sensor.demo_mode", state: status),
                    EntityState(entityId: "sensor.demo_reason", state: "Presence not reported"),
                    EntityState(entityId: "binary_sensor.demo_away", state: "on"),
                    EntityState(entityId: "input_boolean.demo_vacation", state: "on"),
                ])
                await HostedPage.pump(passes: 5)
            }
            await update("heat")
            let page = try ServerUIRendererFixture.root(host)
            let hub = try XCTUnwrap(page.nodes["zone-menus"]?.view)
            let alert = try XCTUnwrap(page.nodes["zone-notice"]?.view)
            let pickers = HostedPage.descendants(of: hub).compactMap { $0 as? UKDropdownButton }
            let mode = try XCTUnwrap(pickers.first { $0.accessibilityIdentifier == "zone-menus.mode" })
            let fan = try XCTUnwrap(pickers.first { $0.accessibilityIdentifier == "zone-menus.fan" })
            let notice = { HostedPage.descendants(of: alert).compactMap { $0 as? UKClimateNoticeView }.first }
            let actions = { (picker: UKDropdownButton) in (picker.menu?.children ?? []).compactMap { $0 as? UIAction } }
            HostedPage.layoutTracked()
            XCTAssertEqual(mode.accessibilityLabel, "Zone Mode")
            XCTAssertEqual(mode.accessibilityValue, "Heat")
            XCTAssertEqual(fan.accessibilityLabel, "Zone Fan")
            XCTAssertEqual(fan.accessibilityValue, "Auto")
            for picker in [mode, fan] {
                XCTAssertGreaterThanOrEqual(picker.bounds.width, HassTokens.minTarget)
                XCTAssertGreaterThanOrEqual(picker.bounds.height, HassTokens.minTarget)
            }
            XCTAssertEqual(notice()?.accessibilityLabel, "Unknown: Presence not reported")
            XCTAssertEqual(actions(mode).map(\.title), ["Cool", "Heat"])
            XCTAssertEqual(actions(mode).map(\.state), [.off, .on])
            XCTAssertEqual(actions(fan).map(\.title), ["Auto", "Quiet"])
            try XCTUnwrap(actions(mode).first).performWithSender(nil, target: nil)
            let modeSent = await FeatureHost.settleAsync(until: { caller.calls == ["climate.set_hvac_mode"] })
            XCTAssertTrue(modeSent)
            XCTAssertEqual(caller.data.last?["entity_id"] as? String, "climate.demo_zone")
            XCTAssertEqual(caller.data.last?["hvac_mode"] as? String, "cool")
            try XCTUnwrap(actions(fan).last).performWithSender(nil, target: nil)
            let fanSent = await FeatureHost.settleAsync(until: { caller.calls.last == "climate.set_fan_mode" })
            XCTAssertTrue(fanSent)
            XCTAssertEqual(caller.data.last?["entity_id"] as? String, "climate.demo_zone")
            XCTAssertEqual(caller.data.last?["fan_mode"] as? String, "low")
            let stale = try XCTUnwrap(actions(mode).last)
            await update("cool", modes: ["cool"], fans: [], fan: "low", status: "Away")
            XCTAssertTrue(fan.isHidden)
            XCTAssertEqual(notice()?.accessibilityLabel, "Vacation")
            stale.performWithSender(nil, target: nil)
            let adapter = try XCTUnwrap(host.bindings.climates["source-zone"])
            let refused = await FeatureHost.settleAsync(until: { adapter.failureCount == 1 })
            XCTAssertTrue(refused)
            XCTAssertEqual(caller.calls, ["climate.set_hvac_mode", "climate.set_fan_mode"])
            await update("cool", modes: ["cool"], status: "Home")
            XCTAssertTrue(alert.isHidden)
            XCTAssertTrue(page.nodes["zone-menus"]?.view === hub)
        }
    }
}
