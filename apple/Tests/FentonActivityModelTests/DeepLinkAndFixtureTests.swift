import Foundation
@testable import FentonActivityModel
import Testing
struct DeepLinkAndFixtureTests {
    @Test func neutralCatalogAndGroups() {
        #expect(HomeActivityFixtures.allNames.count == 25)
        #expect(HomeActivityFixtures.groups["stack"] == ["countdown", "percent", "countup", "text"])
        for name in HomeActivityFixtures.allNames { #expect(HomeActivityFixtures.fixture(name) != nil, Comment(rawValue: name)) }
        #expect(HomeActivityFixtures.fixture("fan") == nil)
    }
    @Test func genericCustomLaunch() throws {
        let data = try HomeActivityState(phase: .active).encoded().base64EncodedString()
        #expect(HomeActivityFixtures.fixtures(fromLaunchValue: data).first?.attributes.tag == "job.custom")
    }
}
