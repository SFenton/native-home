@testable import HassDesign
import Testing

struct ThermostatTileFaceTests {
    @Test func bedSidesFillWhileHeatingOrCooling() {
        #expect(ThermostatTileFace.bedSide(action: "heating", level: 3) == .init(family: .heating, isActive: true))
        #expect(ThermostatTileFace.bedSide(action: "cooling", level: -3) == .init(family: .cooling, isActive: true))
    }

    @Test func bedSidesThatAreOnFillWithTheirLevelsFamily() {
        // On near zero ("idle") still fills: Heating at or above zero, Cooling below.
        #expect(ThermostatTileFace.bedSide(action: "idle", level: 0) == .init(family: .heating, isActive: true))
        #expect(ThermostatTileFace.bedSide(action: "idle", level: -0.5) == .init(family: .cooling, isActive: true))
        #expect(ThermostatTileFace.bedSide(action: "idle", level: nil) == .init(family: .heating, isActive: true))
    }

    @Test func offBedSidesDrawTheirLevelsFamilyOnTheDarkFace() {
        #expect(ThermostatTileFace.bedSide(action: "off", level: 4) == .init(family: .heating, isActive: false))
        #expect(ThermostatTileFace.bedSide(action: "off", level: -4) == .init(family: .cooling, isActive: false))
        #expect(ThermostatTileFace.bedSide(action: "off", level: nil) == .init(family: .heating, isActive: false))
    }

    @Test func unavailableBedSidesStayNeutral() {
        #expect(ThermostatTileFace.bedSide(action: "heating", level: 5, isAvailable: false) == .init(family: .neutral, isActive: false))
        #expect(ThermostatTileFace.bedSide(action: "off", level: -5, isAvailable: false) == .init(family: .neutral, isActive: false))
    }
}
