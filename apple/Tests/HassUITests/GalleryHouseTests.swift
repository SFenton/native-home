@testable import HassCore
import HassDemoHouse
@testable import HassUI
import Testing

/// The DEBUG gallery draws the synthetic demo house: its fixtures key their states by the ids the facades answer with, so the
/// pages are populated whichever house is installed. Every test scopes its own source, so none touches `HouseConfigSource.shared`.
@MainActor
struct GalleryHouseTests {
    @Test func installingFillsAndUninstallingClearsTheGivenSource() {
        let source = HouseConfigSource()
        GalleryHouse.install(into: source)
        #expect(source.current == DemoHouse.config)
        GalleryHouse.install(into: source)
        #expect(source.current == DemoHouse.config, "installing twice leaves the same document")
        GalleryHouse.uninstall(from: source)
        #expect(source.current == nil)
    }

    @Test func galleryFixturesNeverIndexAShortHouseList() {
        // A document with no fans or rooms must not trap a gallery fixture.
        var bare = DemoHouse.config
        bare.roomDevices.bathroomFans = []
        let source = HouseConfigSource()
        source.set(bare)
        HouseConfigSource.$scoped.withValue(source) {
            let fixtures = RoomDeviceFixture.all()
            #expect(!fixtures.contains { fixture in
                if case .fan = fixture.kind { return true }
                return false
            }, "no fan in the document, no fan fixture")
            #expect(bare.rooms.shared.wakeLightPage.sheet.isEmpty == false)
        }
    }
}
