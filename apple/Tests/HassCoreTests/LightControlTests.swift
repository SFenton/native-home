@testable import HassCore
import HassTestSupport
import Testing

@Suite(.demoHouse)
struct LightControlTests {
    @Test func powerSendsExplicitServicesNeverToggle() {
        #expect(LightControl.power("light.demo_gym_light_item_1", on: true) == .init(domain: "light", service: "turn_on", entityId: "light.demo_gym_light_item_1"))
        #expect(LightControl.power("light.demo_gym_light_item_1", on: false).service == "turn_off")
        #expect(LightControl.power("switch.demo_entryway_light_1", on: true).domain == "switch")
        #expect(LightControl.power("scene.demo_evening", on: true).domain == "homeassistant")
    }

    /// A bare `turn_on` with only `entity_id` is what Presence Lock honors as a manual on.
    @Test func turnOnCarriesOnlyTheEntity() {
        let data = LightControl.power("light.demo_gym_light_item_1", on: true).serviceData
        #expect(data.count == 1)
        #expect(data["entity_id"] as? String == "light.demo_gym_light_item_1")
    }

}
