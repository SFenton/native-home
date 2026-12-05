#if os(iOS)
import HassCore

// MARK: - Private authenticated projection

/// Display-only values from the existing authenticated model. The session owner applies
/// `HomeAssistantSettingsView` formatting and screenshot redaction before constructing this value.
struct UKServerUIHomeAssistantSnapshot {
    /// Settings needs the formatted name, not the header's raw name, server or avatar.
    enum Account {
        case loading, unavailable, ready(String)

        init(displayedName: String?, unavailable: Bool) {
            if let displayedName { self = .ready(displayedName) }
            else { self = unavailable ? .unavailable : .loading }
        }
    }

    let address: String
    let connection: String
    let version: String?
    let houseLayout: HouseLayoutSummary
    let account: Account
    let role: String?
    let canAdminister: Bool

    func value(for key: String) -> String? {
        switch key {
        case "address": address
        case "connection": connection
        case "version": version
        case "house-layout": houseLayout.value
        case "account":
            switch account {
            case .loading: nil
            case .unavailable: "Unavailable offline"
            case .ready(let displayName): displayName
            }
        case "role": role
        default: nil
        }
    }
}
#endif
