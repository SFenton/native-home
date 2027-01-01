import Foundation
@testable import HassCore
import Testing
import HassTestSupport

/// Pure state lines read by the room and Media page tiles.
@Suite(.demoHouse)
struct RoomRolloutCatalogTests {
    // MARK: State lines

    @Test func aScriptDeviceReadsOnOffAndTurningWhileTheHoldWaits() {
        let provider = ScriptPowerActions.all[0]
        func live(_ state: String?) -> EntityState? { state.map { EntityState(entityId: provider.activeEntityId, state: $0) } }
        #expect(provider.stateText(live: live("on"), phase: .ready) == "On")
        #expect(provider.stateText(live: live("off"), phase: .ready) == "Off")
        #expect(provider.stateText(live: live("off"), phase: .inFlight) == "Turning On…")
        #expect(provider.stateText(live: live("on"), phase: .inFlight) == "Turning Off…")
        #expect(provider.stateText(live: live("unavailable"), phase: .unavailable) == "Unavailable")
        #expect(provider.stateText(live: nil, phase: .unavailable) == "Unavailable")
        #expect(provider.stateTextCandidates.contains("Turning On…") && provider.stateTextCandidates.contains("Turning Off…"))
    }

    @Test func aSourceSaysOnTheTVWhileChosenAndNothingWhileNot() {
        typealias M = MediaRemotes.MusicRoom
        let xbox = SourceSelectActions.musicRoom(.console), fortnite = SourceSelectActions.musicRoom(.launcher)
        #expect(xbox.stateText(for: M.Source.xbox) == "On the TV")
        #expect(xbox.stateText(for: M.Source.fortnite) == "On the TV", "with Fortnite active, Xbox reads chosen too")
        #expect(fortnite.stateText(for: M.Source.fortnite) == "On the TV")
        #expect(fortnite.stateText(for: M.Source.xbox) == nil, "Xbox active does not choose Fortnite")
        #expect(xbox.stateText(for: M.Source.server) == nil && xbox.stateText(for: M.Source.off) == nil)
        #expect(xbox.stateText(for: "unavailable") == "Unavailable" && xbox.stateText(for: nil) == "Unavailable")
        for candidate in ["On the TV", "Unavailable"] { #expect(xbox.stateTextCandidates.contains(candidate)) }
    }
}
