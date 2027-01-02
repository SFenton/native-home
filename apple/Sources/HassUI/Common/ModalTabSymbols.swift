import HassCore
import HassDesign

/// The icon of each modal section, the web's (`ModalIconTabNav` over the tab lists in
/// `ha-sfenton-react-dash@9ac2a46:src/constants/surfaceSemantics.ts`), mapped to SF Symbols through ``SymbolMap``.
/// ``ModalTabBar`` shows them in place of titles on iPhone (owner, 2026-10-16: "show icons like the web app"); the
/// titles stay the segments' accessible names.
enum ModalTabSymbols {
    static func mdi(for tab: BedSideSheet.Tab) -> String {
        switch tab {
        case .temperature: "mdi:thermostat" // SLEEPYPOD_MODAL_TABS, :233
        case .specialModes: "mdi:snowflake" // :239
        case .alarms: "mdi:alarm" // :245
        case .status: "mdi:information-outline" // :251
        }
    }

    static func mdi(for tab: WakeLightSheet.Tab) -> String {
        switch tab {
        case .alarms: "mdi:alarm" // components/hass/wakeLights/WakeLightModalContent.tsx:135
        case .defaults: "mdi:tune-vertical" // :136
        }
    }

    /// THERMOSTAT_MODAL_TABS, surfaceSemantics.ts:177-189.
    static func mdi(for tab: ClimateConfig.Tab) -> String { tab.icon }

    /// The SF Symbol for a section.
    static func symbol(for tab: BedSideSheet.Tab) -> String { SymbolMap.symbol(for: mdi(for: tab)) }
    static func symbol(for tab: WakeLightSheet.Tab) -> String { SymbolMap.symbol(for: mdi(for: tab)) }
    static func symbol(for tab: ClimateConfig.Tab) -> String { SymbolMap.symbol(for: mdi(for: tab)) }
}
