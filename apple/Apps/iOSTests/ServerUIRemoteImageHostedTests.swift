import Foundation
import HassCore
import UIKit
import XCTest
@testable import HassUI

@MainActor
final class ServerUIRemoteImageHostedTests: XCTestCase {
    private struct Reader: ServerUIReading {
        var viewer: ServerUIViewer? { nil }
        func read(sourceId: String, path: [String]) -> ServerUIReadResult { .unavailable }
        func viewerPersonState() -> ServerUIReadResult { .unavailable }
    }
    func testRemoteImageMeasuresAndLabels() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Tests/HassCoreTests/ContractCorpus/accept/http-remote-image-valid.json")
        let publication = try ServerUICompositionPublication.decode(Data(contentsOf: fixture))
        let image = try XCTUnwrap(publication.document.pages.flatMap(\.surface.components).compactMap { component -> ServerUIRemoteImage? in
            if case .remoteImage(let value) = component { value } else { nil }
        }.first)
        let view = UKServerUIRemoteImage()
        view.configure(image, server: nil, reader: Reader(), action: {})
        XCTAssertEqual(view.gridHeight(forWidth: 100), 75, accuracy: 0.01)
        XCTAssertEqual(view.layer.cornerRadius, 0)
        XCTAssertEqual(view.accessibilityLabel, "Image")
        XCTAssertTrue(view.isAccessibilityElement)
    }
}
