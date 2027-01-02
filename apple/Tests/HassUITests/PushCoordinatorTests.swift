import Foundation
import HassCore
import HassTestSupport
@testable import HassUI
import SwiftUI
import Testing

/// Records what the coordinator asks of the system.
@MainActor
private final class PlatformProbe {
    var authorizationAnswer = true
    var status: PushAuthorization = .granted
    var authorizationRequests = 0
    var remoteRegistrations = 0
    var delivered: [DeliveredNotification] = []
    var removed: [[String]] = []
    var opened: [URL] = []

    var platform: PushPlatform {
        PushPlatform(
            device: { MobileAppDevice(marketingVersion: "1", build: "2", name: "Test", model: "iPhone18,1", osVersion: "27.2",
                                 deviceID: "v", apnsEnvironment: .sandbox) },
            authorization: { await MainActor.run { self.status } },
            requestAuthorization: {
                await MainActor.run {
                    self.authorizationRequests += 1
                    if self.status == .notDetermined { self.status = self.authorizationAnswer ? .granted : .denied }
                    return self.authorizationAnswer
                }
            },
            registerForRemoteNotifications: { self.remoteRegistrations += 1 },
            deliveredNotifications: { await MainActor.run { self.delivered } },
            removeDelivered: { ids in Task { @MainActor in self.removed.append(ids) } },
            openExternal: { self.opened.append($0) }
        )
    }
}

private let server = HassServer(baseURL: URL(string: "https://ha.example.com")!)
private let configJSON = #"{"available":true,"push_url":"https://relay/api/fenton_home/apns","bundle_id":"com.sfenton.home"}"#

private func body(_ request: URLRequest) -> [String: Any] {
    (request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
}

private func userInfo(_ fenton: [String: Any]) -> [AnyHashable: Any] {
    ["aps": ["alert": ["title": "T"]], "fenton": fenton]
}

/// Native notifications: registration on connect and token change, sign-out, taps, buttons and commands.
@Suite(.hosted, .demoHouse)
@MainActor
struct PushCoordinatorTests {
    @Test func aSavedApnsTokenGoesOutOnlyWhilePermissionIsGranted() async throws {
        let probe = PlatformProbe()
        probe.status = .denied
        let registration = MobileAppRegistration(server: server, userID: "u1", webhookID: "w1")
        let store = InMemoryMobileAppRegistrationStore([registration], active: registration,
                                                       tokens: DeviceTokens(push: "ab", startActivity: "ee"))
        let transport = StubHTTPTransport([(200, configJSON), (200, "{}"), (200, configJSON), (200, "{}"), (200, configJSON), (200, "{}")])
        let push = PushCoordinator(platform: probe.platform, store: store, transport: transport)
        push.sessionStarted(server: server) { "token" }
        await push.didConnect(userID: "u1")
        let denied = try #require(body(transport.requests[1])["data"] as? [String: Any])
        #expect((denied["app_data"] as? [String: Any])?["push_token"] == nil, "launch with permission refused")
        #expect(probe.remoteRegistrations == 0)

        // Turned on in iOS Settings: the registration gains the saved token without waiting for the system's.
        probe.status = .granted
        await push.refreshSettings()
        let granted = try #require(body(transport.requests[3])["data"] as? [String: Any])
        #expect((granted["app_data"] as? [String: Any])?["push_token"] as? String == "ab")
        #expect((granted["app_data"] as? [String: Any])?["start_live_activity_token"] as? String == "ee")

        // Turned off again: websocket-only.
        probe.status = .denied
        await push.refreshSettings()
        await push.refreshSettings()
        #expect(transport.requests.count == 6, "an unchanged answer syncs nothing")
        let revoked = try #require(body(transport.requests[5])["data"] as? [String: Any])
        #expect((revoked["app_data"] as? [String: Any])?["push_token"] == nil)
    }

    @Test func registersOnConnectAndUpdatesOnToken() async throws {
        let probe = PlatformProbe()
        let transport = StubHTTPTransport([(200, configJSON), (201, #"{"webhook_id":"w1"}"#), (200, configJSON), (200, "{}")])
        let store = InMemoryMobileAppRegistrationStore()
        let push = PushCoordinator(platform: probe.platform, store: store, transport: transport)
        // Before a session there is nothing to register with.
        await push.didConnect(userID: "u1")
        #expect(transport.requests.isEmpty)

        push.sessionStarted(server: server) { "token" }
        await push.didRegister(deviceToken: Data([0xAB]))
        #expect(transport.requests.isEmpty, "a token alone waits for the user")
        await push.didConnect(userID: "u1")
        #expect(probe.authorizationRequests == 0, "connecting never raises the system alert")
        #expect(probe.remoteRegistrations == 1, "an already-allowed phone registers")
        #expect(store.active?.webhookID == "w1")
        let registration = try #require(body(transport.requests[1])["app_data"] as? [String: Any])
        #expect(registration["push_token"] as? String == "ab")

        // The same user again (a reconnect) does nothing; a new token updates.
        await push.didConnect(userID: "u1")
        await push.didRegister(deviceToken: Data([0xAB]))
        #expect(transport.requests.count == 2)
        await push.didRegister(deviceToken: Data([0xCD]))
        #expect(transport.requests.count == 4)
        #expect(transport.requests[3].url?.path == "/api/webhook/w1")
    }

    private func defaults() -> UserDefaults {
        let suite = "push-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test func neverAskedWaitsForTheBannerThenAsksOnATap() async throws {
        let probe = PlatformProbe()
        probe.status = .notDetermined
        let transport = StubHTTPTransport([(200, configJSON), (201, #"{"webhook_id":"w1"}"#)])
        let defaults = defaults()
        let push = PushCoordinator(platform: probe.platform, store: InMemoryMobileAppRegistrationStore(), transport: transport,
                                   defaults: defaults)
        push.sessionStarted(server: server) { "token" }
        await push.didConnect(userID: "u1")
        #expect(probe.authorizationRequests == 0 && probe.remoteRegistrations == 0)
        #expect(!push.showsPermissionBanner, "the Setup flow is about to ask, so the banner waits")
        push.setupHasShownNotifications = true  // the Setup flow showed its Notifications step and the person did not answer
        #expect(push.showsPermissionBanner)

        await push.enableNotifications()
        #expect(probe.authorizationRequests == 1 && probe.remoteRegistrations == 1)
        #expect(push.authorization == .granted && !push.showsPermissionBanner)
    }

    @Test func notNowHidesTheBannerAcrossLaunches() async throws {
        let probe = PlatformProbe()
        probe.status = .notDetermined
        let defaults = defaults()
        let push = PushCoordinator(platform: probe.platform, store: InMemoryMobileAppRegistrationStore(), defaults: defaults)
        push.sessionStarted(server: server) { "token" }
        await push.didConnect(userID: "u1")
        push.setupHasShownNotifications = true
        #expect(push.showsPermissionBanner)
        push.dismissPermissionBanner()
        #expect(!push.showsPermissionBanner)
        let relaunched = PushCoordinator(platform: probe.platform, store: InMemoryMobileAppRegistrationStore(), defaults: defaults)
        relaunched.sessionStarted(server: server) { "token" }
        await relaunched.didConnect(userID: "u1")
        #expect(!relaunched.showsPermissionBanner && relaunched.authorization == .notDetermined)
    }

    @Test func aRefusedAskLeavesNoBannerAndNoRegistration() async throws {
        let probe = PlatformProbe()
        probe.status = .notDetermined
        probe.authorizationAnswer = false
        let push = PushCoordinator(platform: probe.platform, store: InMemoryMobileAppRegistrationStore(), defaults: defaults())
        await push.enableNotifications()
        #expect(push.authorization == .denied && !push.showsPermissionBanner && probe.remoteRegistrations == 0)
    }

    @Test func deniedPermissionStillRegistersForWebsocketPushes() async throws {
        let probe = PlatformProbe()
        probe.status = .denied
        probe.authorizationAnswer = false
        let transport = StubHTTPTransport([(200, configJSON), (201, #"{"webhook_id":"w1"}"#)])
        let push = PushCoordinator(platform: probe.platform, store: InMemoryMobileAppRegistrationStore(), transport: transport)
        push.sessionStarted(server: server) { "token" }
        await push.didConnect(userID: "u1")
        #expect(probe.remoteRegistrations == 0)
        let appData = try #require(body(transport.requests[1])["app_data"] as? [String: Any])
        #expect(appData["push_url"] == nil)
    }

    @Test func disabledNeverPromptsOrRegisters() async {
        let probe = PlatformProbe()
        let transport = StubHTTPTransport([])
        let push = PushCoordinator(platform: probe.platform, store: InMemoryMobileAppRegistrationStore(), transport: transport, isEnabled: false)
        push.sessionStarted(server: server) { "token" }
        await push.didConnect(userID: "u1")
        await push.didRegister(deviceToken: Data([1]))
        #expect(probe.authorizationRequests == 0)
        #expect(transport.requests.isEmpty)
        let inert = PushCoordinator.inert()
        inert.sessionStarted(server: server) { "token" }
        await inert.didConnect(userID: "u1")
        #expect(inert.pendingRequest == nil)
    }

    @Test func sessionEndRemovesTheRegistrationAndForgetsTheSession() async throws {
        let saved = MobileAppRegistration(server: server, userID: "u1", webhookID: "w1")
        let store = InMemoryMobileAppRegistrationStore([saved], active: saved)
        let transport = StubHTTPTransport([(200, "{}")])
        let push = PushCoordinator(platform: PlatformProbe().platform, store: store, transport: transport)
        push.sessionStarted(server: server) { "token" }
        push.open(link: "/sfenton-react-dash/home?path=security")
        await push.sessionEnded()
        #expect(push.pendingRequest == nil)
        #expect(store.active == nil)
        #expect(transport.requests[0].url?.path == "/api/fenton_home/devices/unregister")
        #expect(body(transport.requests[0])["webhook_id"] as? String == "w1")
        #expect(store.registration(server: server, userID: "u1") == nil)
        // Ended twice: nothing more is sent.
        await push.sessionEnded()
        #expect(transport.requests.count == 1)
    }

    @Test func tapsAndLinkButtonsOpenPages() async throws {
        let probe = PlatformProbe()
        let push = PushCoordinator(platform: probe.platform, store: InMemoryMobileAppRegistrationStore(), transport: StubHTTPTransport([]))
        push.sessionStarted(server: server) { "token" }
        push.updateLinkPrefixes(["sfenton-react-dash"])
        let info = userInfo([
            "tag": "door", "url": "/sfenton-react-dash/home?path=security#camera-front-door",
            "actions": [["action": "OPEN_GARAGE", "title": "Garage", "uri": "/sfenton-react-dash/home?path=garage"],
                        ["action": "TRACE", "title": "Trace", "uri": "/config/automation/trace/automation.demo_x"],
                        ["action": "WEB", "title": "Web", "uri": "https://example.org/x"]],
        ])
        await push.handle(.open, userInfo: info)
        let first = try #require(push.pendingRequest)
        #expect(first.route == RouteRequest(path: "security", anchor: "camera-front-door"))
        await push.handle(.action("OPEN_GARAGE", replyText: nil), userInfo: info)
        let second = try #require(push.pendingRequest)
        #expect(second.route == RouteRequest(path: "garage"))
        #expect(second.id > first.id)
        push.didOpen(first)
        #expect(push.pendingRequest == second, "a stale request does not clear a newer one")
        push.didOpen(second)
        #expect(push.pendingRequest == nil)

        await push.handle(.action("TRACE", replyText: nil), userInfo: info)
        await push.handle(.action("WEB", replyText: nil), userInfo: info)
        #expect(probe.opened.map(\.absoluteString) == ["https://ha.example.com/config/automation/trace/automation.demo_x", "https://example.org/x"])

        // Dismissals, unknown buttons, no link, junk links and foreign notifications do nothing.
        await push.handle(.dismiss, userInfo: info)
        await push.handle(.action("MISSING", replyText: nil), userInfo: info)
        await push.handle(.open, userInfo: userInfo(["tag": "x"]))
        await push.handle(.open, userInfo: userInfo(["url": "noAction"]))
        await push.handle(.open, userInfo: ["aps": [:]])
        #expect(push.pendingRequest == nil)
        #expect(probe.opened.count == 2)
    }

    @Test func homeAssistantLinksNeedASession() {
        let probe = PlatformProbe()
        let push = PushCoordinator(platform: probe.platform, store: InMemoryMobileAppRegistrationStore(), transport: StubHTTPTransport([]))
        push.open(link: "/config/integrations")
        #expect(probe.opened.isEmpty)
    }

    @Test func buttonsFireTheNotificationActionEvent() async throws {
        let saved = MobileAppRegistration(server: server, userID: "u1", webhookID: "w1")
        let transport = StubHTTPTransport([(200, "")])
        let push = PushCoordinator(platform: PlatformProbe().platform, store: InMemoryMobileAppRegistrationStore([saved], active: saved),
                                   transport: transport)
        push.sessionStarted(server: server) { "token" }
        await push.handle(.action("REPLY", replyText: "On my way"),
                          userInfo: userInfo(["tag": "chores", "actions": [["action": "REPLY", "title": "Reply", "behavior": "textInput"]]]))
        let data = try #require(body(transport.requests[0])["data"] as? [String: Any])
        let event = try #require(data["event_data"] as? [String: Any])
        #expect(event["action"] as? String == "REPLY")
        #expect(event["tag"] as? String == "chores")
        #expect(event["reply_text"] as? String == "On my way")
    }

    @Test func clearCommandRemovesTaggedNotifications() async {
        let probe = PlatformProbe()
        probe.delivered = [DeliveredNotification(identifier: "a", tag: "door"), DeliveredNotification(identifier: "b", tag: "garage"),
                           DeliveredNotification(identifier: "c", tag: "door"), DeliveredNotification(identifier: "d", tag: nil)]
        let push = PushCoordinator(platform: probe.platform, store: InMemoryMobileAppRegistrationStore(), transport: StubHTTPTransport([]))
        #expect(await push.handleBackground(userInfo: ["aps": ["content-available": 1],
                                                        "fenton": ["v": 1, "command": "clear_notification", "tag": "door"]]))
        #expect(await push.handleBackground(userInfo: ["fenton": ["command": "clear_notification", "tag": "none"]]))
        #expect(!(await push.handleBackground(userInfo: ["fenton": ["command": "update_widgets"]])))
        #expect(!(await push.handleBackground(userInfo: ["aps": [:]])))
        await Task.yield()
        #expect(probe.removed == [["a", "c"]])
    }

    @Test func aLocationRequestRunsTheHandlerOnEveryPayloadShape() async {
        let push = PushCoordinator(platform: PlatformProbe().platform, store: InMemoryMobileAppRegistrationStore(), transport: StubHTTPTransport([]))
        let relay: [AnyHashable: Any] = ["aps": ["content-available": 1], "fenton": ["v": 1, "command": "request_location_update"]]
        let official: [AnyHashable: Any] = ["aps": ["content-available": 1], "homeassistant": ["command": "request_location_update"]]
        #expect(!(await push.handleBackground(userInfo: relay)), "No handler yet: nothing was done")
        var calls = 0
        var sent = true
        push.locationUpdateHandler = { calls += 1; return sent }
        #expect(await push.handleBackground(userInfo: relay))
        #expect(await push.handleBackground(userInfo: official))
        #expect(calls == 2)
        sent = false
        #expect(!(await push.handleBackground(userInfo: relay)), "Nothing sent maps to no data")
        #expect(calls == 3)
    }
}

/// How a notification link reaches the pending request the production host resolves against authored routes.
@Suite(.hosted, .demoHouse)
@MainActor
struct PushNavigationTests {
    private func coordinator() -> PushCoordinator {
        let push = PushCoordinator(platform: PlatformProbe().platform, store: InMemoryMobileAppRegistrationStore(), transport: StubHTTPTransport([]))
        push.sessionStarted(server: server) { "token" }
        push.updateLinkPrefixes(["sfenton-react-dash"])
        return push
    }

    @Test func aLinkAnchorRidesTheRequest() {
        let push = coordinator()
        push.open(link: "/sfenton-react-dash/home?path=studio#robot-vacuum")
        #expect(push.pendingRequest?.route == RouteRequest(path: "studio", anchor: "robot-vacuum"))
    }

    @Test func aLinkWithNoPathAsksForNoRoute() {
        let push = coordinator()
        push.open(link: "/sfenton-react-dash/home")
        #expect(push.pendingRequest?.route == RouteRequest(path: nil, anchor: nil))
    }

    @Test func anAbsoluteColdLaunchLinkWaitsForItsServerAndPublication() async throws {
        let probe = PlatformProbe()
        let push = PushCoordinator(platform: probe.platform, store: InMemoryMobileAppRegistrationStore(), transport: StubHTTPTransport([]))
        let link = "https://HA.example.com/my-dash/home?path=kitchen#counter"
        await push.handle(.open, userInfo: userInfo(["v": 2, "url": link]))
        #expect(probe.opened.isEmpty)
        #expect(push.pendingRequest == nil)

        push.sessionStarted(server: server) { "token" }
        #expect(probe.opened.isEmpty)
        #expect(push.pendingRequest == nil)
        push.updateLinkPrefixes(["my-dash"])
        let request = try #require(push.pendingRequest)
        #expect(request.route == RouteRequest(path: "kitchen", anchor: "counter"))
        #expect(request.link == link)
        #expect(probe.opened.isEmpty)
    }

    @Test func aHeldForeignLinkOpensWhenItsServerIsKnownAndSignOutDropsHeldLinks() {
        let probe = PlatformProbe()
        let push = PushCoordinator(platform: probe.platform, store: InMemoryMobileAppRegistrationStore(), transport: StubHTTPTransport([]))
        push.open(link: "https://outside.example/page")
        #expect(probe.opened.isEmpty)
        push.sessionStarted(server: server) { "token" }
        #expect(probe.opened.map(\.absoluteString) == ["https://outside.example/page"])
        push.open(link: "https://ha.example.com/my-dash/home?path=kitchen")
        #expect(push.pendingRequest == nil && probe.opened.count == 1)
        push.invalidateSession()
        push.updateLinkPrefixes(["my-dash"])
        #expect(push.pendingRequest == nil && probe.opened.count == 1)
    }

    @Test func publicationCanSettleBeforeTheServerWithoutLosingTheHeldLink() {
        let probe = PlatformProbe()
        let push = PushCoordinator(platform: probe.platform, store: InMemoryMobileAppRegistrationStore(), transport: StubHTTPTransport([]))
        push.open(link: "https://ha.example.com/my-dash/home?path=kitchen")
        push.updateLinkPrefixes(nil)
        #expect(probe.opened.isEmpty)
        push.sessionStarted(server: server) { "token" }
        #expect(probe.opened.map(\.path) == ["/my-dash/home"])
        #expect(push.pendingRequest == nil)
    }

    @Test func aRouteFromASiriPhraseOrAShortcutIsStamped() throws {
        let push = coordinator()
        push.open(RouteRequest(path: "kitchen"))
        let first = try #require(push.pendingRequest)
        push.open(RouteRequest(path: "kitchen"))
        let second = try #require(push.pendingRequest)
        #expect(first.route == second.route && second.id > first.id, "the same route twice in a row still opens")
        #expect(second.link == nil)
    }

    @Test func linkPrefixesComeFromThePublicationAndRereadAPendingLink() throws {
        let probe = PlatformProbe()
        let push = PushCoordinator(platform: probe.platform, store: InMemoryMobileAppRegistrationStore(), transport: StubHTTPTransport([]))
        push.sessionStarted(server: server) { "token" }
        // Before a publication, same-server links are held.
        push.open(link: "/my-dash/home?path=kitchen")
        #expect(push.pendingRequest == nil, "an unknown slug is a Home Assistant page, opened outside the app")
        #expect(probe.opened.isEmpty)
        push.open(link: "/sfenton-react-dash/home?path=kitchen")
        push.updateLinkPrefixes(["sfenton-react-dash"])
        let request = try #require(push.pendingRequest)
        #expect(request.link == "/sfenton-react-dash/home?path=kitchen")
        // The accepted publication authors its own slugs: the pending link is read again, now as a Home Assistant page.
        push.updateLinkPrefixes(["my-dash"])
        #expect(push.pendingRequest == nil)
        #expect(probe.opened.map(\.path) == ["/sfenton-react-dash/home"])
        push.open(link: "/my-dash/home?path=kitchen")
        #expect(push.pendingRequest?.route == RouteRequest(path: "kitchen"))
        // A later publication that authors none returns to the migration default and keeps a link that still reads the same.
        push.updateLinkPrefixes(nil)
        #expect(push.linkPrefixes == nil)
        push.invalidateSession()
        #expect(push.pendingRequest == nil && push.linkPrefixes == nil)
    }

    @Test func aPendingLinkThatStillReadsTheSameKeepsItsStamp() throws {
        let push = coordinator()
        push.open(link: "/sfenton-react-dash/home?path=kitchen")
        let request = try #require(push.pendingRequest)
        push.updateLinkPrefixes(["sfenton-react-dash", "other"])
        #expect(push.pendingRequest == request)
    }
}
