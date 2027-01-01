#if os(iOS) && DEBUG
import HassCore
import UIKit

/// A debug-only renderer host for the generic W08 gesture journey; the UI test supplies the publication.
@MainActor
enum UKW08GestureGallery {
    private final class Caller: HassServiceCalling {
        func callService(_ domain: String, _ service: String, data: [String: any Sendable]) async throws {}
    }

    static func make() -> UIViewController {
        do {
            let environment = ProcessInfo.processInfo.environment
            guard let encoded = environment["FENTON_W08_PUBLICATION"], let data = Data(base64Encoded: encoded) else { throw Failure.publication }
            let publication = try ServerUICompositionPublication.decode(data)
            let collection = ServerUIRowCollection(); collection.maximumRecords = 500
            let rows = (0..<30).map(Self.row)
            try collection.apply(records: rows, phase: .ready)
            var flow: ServerUIFlowSession?
            if environment["FENTON_W08_PAGING"] == "1",
               let definition = publication.document.dataSources.first(where: { $0.id == "w08-flow" }),
               case .pipeline(_, let value) = definition {
                let host = ServerUIFlowHost(call: { _, _, _, data, _ in
                    try? await Task.sleep(for: .milliseconds(900))
                    let next = data["cursor"]?.string == "next"
                    return .object(["records": .array((next ? 30..<60 : 0..<30).map(Self.row)), "next": next ? .null : .string("next")])
                }, serviceResponse: { _, _ in "reads" })
                flow = .init(flow: value, collection: collection, host: host)
                flow?.start()
            }
            let context = UKGalleryChrome.context(caller: Caller())
            guard let imageContext = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let photo = imageContext.makeImage() else { throw Failure.publication }
            let backdrop = HouseBackdropStore(verifiedPhoto: photo, directory: URL.cachesDirectory.appendingPathComponent("w08-gesture"),
                                               blur: BackdropBlurSettings(defaults: .standard))
            let renderer = try UKServerUIRenderer(publication: publication, context: context, backdrop: backdrop,
                                                   collections: ["w08-flow": collection])
            if let flow { renderer.w08GestureFlow = flow }
            if let flow {
                let button = UIButton(type: .system)
                button.setTitle("Refresh", for: .normal); button.accessibilityIdentifier = "w08.refresh"
                button.configuration = .plain()
                button.configuration?.title = "Refresh"
                button.addAction(UIAction { _ in
                    button.configuration?.showsActivityIndicator = true
                    button.configuration?.title = "Refreshing"
                    button.accessibilityLabel = "Refreshing"
                    Task { @MainActor in
                        await flow.refresh()
                        button.configuration?.showsActivityIndicator = false
                        button.configuration?.title = "Refresh"
                        button.accessibilityLabel = "Refresh"
                    }
                }, for: .touchUpInside)
                renderer.view.addSubview(button)
                button.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([button.trailingAnchor.constraint(equalTo: renderer.view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
                                             button.topAnchor.constraint(equalTo: renderer.view.safeAreaLayoutGuide.topAnchor, constant: 8)])
            }
            return renderer
        } catch {
            let failure = UKGalleryNoteViewController(title: "W08 gesture fixture unavailable")
            failure.view.accessibilityIdentifier = "w08.fixture.failure"
            return failure
        }
    }

    private static func row(_ index: Int) -> JSONValue {
        .object(["id": .string("row-\(index)"), "title": .string("Item \(index + 1)"), "group": .string(["Alpha", "Beta", "Gamma"][index % 3])])
    }

    private enum Failure: Error { case publication }
}

nonisolated(unsafe) private var w08GestureFlowKey: UInt8 = 0
extension UKServerUIRenderer {
    var w08GestureFlow: ServerUIFlowSession? {
        get { objc_getAssociatedObject(self, &w08GestureFlowKey) as? ServerUIFlowSession }
        set { objc_setAssociatedObject(self, &w08GestureFlowKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }
}
#endif
