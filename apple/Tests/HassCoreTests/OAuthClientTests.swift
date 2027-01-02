import Foundation
import Testing
@testable import HassCore

@Suite struct OAuthClientTests {
    @Test func buildSettingAndNeutralFallback() {
        #expect(HassServer.oauthClientID(info: ["HASS_OAUTH_CLIENT_ID": "https://home.sfenton.app/"]) == "https://home.sfenton.app/")
        #expect(HassServer.oauthClientID(info: ["HASS_OAUTH_CLIENT_ID": "https://example.test"]) == "https://example.test/")
        #expect(HassServer.oauthClientID(info: [:]) == "https://app.example.com/")
        #expect(HassServer.oauthClientID(info: ["HASS_OAUTH_CLIENT_ID": "http://example.test"]) == "https://app.example.com/")
        #expect(HassServer.oauthRedirectURI(clientID: "https://example.test/") == "https://example.test/auth-callback")
    }
}
