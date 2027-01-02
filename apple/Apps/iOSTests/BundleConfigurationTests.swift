import Foundation
import XCTest

final class BundleConfigurationTests: XCTestCase {
    func testAllTargetsCarryTheOAuthClientAndMediaCategory() throws {
        let root = Bundle.main.bundleURL.deletingLastPathComponent()
        for name in ["FentonHome", "FentonHomeNotificationService", "FentonHomeNotificationContent"] {
            let bundle = name == "FentonHome" ? Bundle.main : try XCTUnwrap(Bundle(url: root.appendingPathComponent("FentonHome.app/PlugIns/\(name).appex")))
            XCTAssertEqual(bundle.object(forInfoDictionaryKey: "HASS_OAUTH_CLIENT_ID") as? String, "https://home.sfenton.app/")
            if name == "FentonHomeNotificationContent" {
                let ext = try XCTUnwrap(bundle.object(forInfoDictionaryKey: "NSExtension") as? [String: Any])
                let attrs = try XCTUnwrap(ext["NSExtensionAttributes"] as? [String: Any])
                XCTAssertEqual(attrs["UNNotificationExtensionCategory"] as? String, "fenton.media")
            }
        }
    }
}
